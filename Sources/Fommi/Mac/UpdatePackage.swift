import CryptoKit
import Darwin
import Foundation
import Security

struct UpdatePackage: Equatable, Sendable {
    let patch: UInt16
    let asset: Asset
    var version: String { "0.0.\(patch)" }

    struct Asset: Decodable, Equatable, Sendable {
        let id, size: Int
        let name, state: String
        let digest: String?
    }

    private struct Release: Decodable {
        let tag_name: String
        let draft, prerelease: Bool
        let assets: [Asset]
    }

    enum Failure: Error { case unavailable, invalid, install }

    static func parse(_ data: Data, installed: UInt16) throws -> Self? {
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              !release.draft, !release.prerelease, release.tag_name.first == "v",
              let patch = DesktopUpdates.patch(String(release.tag_name.dropFirst())) else { throw Failure.invalid }
        guard patch > installed else { return nil }
        let matches = release.assets.filter { $0.name == "Fommi-0.0.\(patch)-Installer.dmg" }
        guard matches.count == 1, let asset = matches.first, asset.id > 0, asset.state == "uploaded",
              (1...128*1024*1024).contains(asset.size),
              asset.digest?.wholeMatch(of: /sha256:[0-9a-f]{64}/) != nil else { throw Failure.invalid }
        return Self(patch: patch, asset: asset)
    }

    @concurrent static func latest(installed: UInt16) async throws -> Self? {
        let data = try await Self.readResponse(request(for: nil), limit: 1024 * 1024, configuration: .ephemeral)
        return try parse(data, installed: installed)
    }

    final class Image: Sendable {
        let file: URL

        init() throws {
            let files = FileManager.default
            let folder = files.temporaryDirectory.resolvingSymlinksInPath()
                .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            file = folder.appending(path: "Fommi.dmg")
            guard files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                rmdir(folder.path)
                throw Failure.unavailable
            }
        }

        deinit { remove() }

        func remove() {
            unlink(file.path)
            rmdir(file.deletingLastPathComponent().path)
        }
    }

    @concurrent func download(configuration: URLSessionConfiguration = .ephemeral) async throws -> Image {
        let image = try Image()
        let hash = try await Self.readResponse(Self.request(for: self), limit: asset.size, configuration: configuration,
                                               file: FileHandle(forWritingTo: image.file))
        try verifyDigest(hash)
        return image
    }

    private func verifyDigest(_ hash: Data) throws {
        guard asset.digest == "sha256:" + hash.map({ String(format: "%02x", $0) }).joined()
        else { throw Failure.invalid }
    }

    func verify(_ image: Image) throws {
        let reader = try FileHandle(forReadingFrom: image.file)
        defer { try? reader.close() }
        var hash = SHA256()
        var remaining = asset.size
        // Release FileHandle's temporary buffers on each read, even on a long-lived worker.
        while let chunk = try autoreleasepool(invoking: { try reader.read(upToCount: 65536) }), !chunk.isEmpty {
            try Task.checkCancellation()
            guard chunk.count <= remaining else { throw Failure.invalid }
            remaining -= chunk.count
            hash.update(data: chunk)
        }
        guard remaining == 0 else { throw Failure.invalid }
        try verifyDigest(Data(hash.finalize()))
    }

    // Construct both URLs locally. A release can describe an asset, never choose a server.
    static func request(for package: Self?) -> URLRequest {
        let url: URL
        if let package {
            url = URL(string: "https://github.com/terrytan95/fommi/releases/download/v\(package.version)/\(package.asset.name)")!
        } else {
            url = URL(string: "https://api.github.com/repos/terrytan95/fommi/releases/latest")!
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Fommi-macOS", forHTTPHeaderField: "User-Agent")
        request.setValue(package == nil ? "application/vnd.github+json" : "application/octet-stream",
                         forHTTPHeaderField: "Accept")
        return request
    }

    static func allowsRedirect(from source: URL?, to destination: URL?) -> Bool {
        guard source?.host == "github.com", let destination else { return false }
        return destination.scheme == "https" && destination.host == "release-assets.githubusercontent.com"
            && (destination.port == nil || destination.port == 443)
            && destination.user == nil && destination.password == nil
    }

    @concurrent static func releaseNotes(page: Int) async throws -> [ReleaseNote] {
        var request = request(for: nil)
        request.url = URL(string: "https://api.github.com/repos/terrytan95/fommi/releases?per_page=30&page=\(page)")!
        let data = try await readResponse(request, limit: 1024 * 1024, configuration: .ephemeral)
        return try JSONDecoder().decode([ReleaseNote].self, from: data)
    }

    private static func readResponse(_ request: URLRequest, limit: Int,
                                     configuration: URLSessionConfiguration, file: FileHandle? = nil) async throws -> Data {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        let reader = BoundedHTTP(limit: limit, invalid: Failure.invalid, file: file, redirect: allowsRedirect) { http in
            guard http.url == request.url || allowsRedirect(from: request.url, to: http.url) else { throw Failure.invalid }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        }
        return try await reader.read(request, configuration: configuration)
    }

    @discardableResult
    static func run(_ path: String, _ arguments: [String], limit: Int = 65536, cancellable: Bool = false) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = pipe
        try process.run()
        // One owner for Process. Poll even when the disk utility is silent.
        let deadline = ContinuousClock.now + .seconds(120)
        let reader = pipe.fileHandleForReading
        defer {
            try? reader.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var output = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while descriptor.fd >= 0 || process.isRunning {
            if cancellable { try Task.checkCancellation() }
            guard ContinuousClock.now < deadline else { throw Failure.unavailable }
            let result = poll(&descriptor, 1, 100)
            if result == 0 || (result < 0 && errno == EINTR) { continue }
            guard result > 0 else { throw Failure.unavailable }
            let count = read(descriptor.fd, &buffer, buffer.count)
            if count == 0 { descriptor.fd = -1; continue }
            if count < 0 && errno == EINTR { continue }
            guard count > 0, output.count + count <= limit else { throw Failure.invalid }
            output.append(buffer, count: count)
        }
        guard process.terminationStatus == 0 else { throw Failure.unavailable }
        return output
    }

    // A release digest protects the download. Only the running app's Apple signing
    // requirement can authorize the replacement, including every architecture.
    func validate(_ candidate: URL) throws {
        var current: SecCode?, requirement: SecRequirement?
        var apple: SecRequirement?, running: SecStaticCode?
        guard SecCodeCopySelf([], &current) == errSecSuccess, let current,
              SecRequirementCreateWithString("anchor apple generic and identifier \"dev.terrytan.Fommi\"" as CFString,
                                             [], &apple) == errSecSuccess, let apple,
              SecCodeCheckValidity(current, [], apple) == errSecSuccess,
              SecCodeCopyStaticCode(current, [], &running) == errSecSuccess, let running,
              SecCodeCopyDesignatedRequirement(running, [], &requirement) == errSecSuccess, let requirement
        else { throw Failure.invalid }
        try validateCandidate(candidate, requirement: requirement, apple: apple)
    }

    func validateCandidate(_ candidate: URL, requirement: SecRequirement, apple: SecRequirement) throws {
        var newCode: SecStaticCode?
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard candidate.resolvingSymlinksInPath() == candidate.standardizedFileURL,
              SecStaticCodeCreateWithPath(candidate as CFURL, [], &newCode) == errSecSuccess, let newCode,
              SecStaticCodeCheckValidity(newCode, flags, requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(newCode, flags, apple) == errSecSuccess,
              let bundle = Bundle(url: candidate), let info = bundle.infoDictionary,
              let architectures = bundle.executableArchitectures,
              architectures.contains(NSNumber(value: CPU_TYPE_ARM64)),
              architectures.contains(NSNumber(value: CPU_TYPE_X86_64)),
              info["CFBundleShortVersionString"] as? String == version,
              info["CFBundleExecutable"] as? String == "Fommi",
              let minimum = info["LSMinimumSystemVersion"] as? String,
              minimum.wholeMatch(of: /[0-9]+\.[0-9]+(\.[0-9]+)?/) != nil,
              minimum.compare("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", options: .numeric) != .orderedDescending
        else { throw Failure.invalid }
    }

    @concurrent func stage(_ download: Image, beside app: URL) async throws -> URL {
        try verify(download)
        let files = FileManager.default
        let image = download.file
        let volume = image.deletingLastPathComponent().appending(path: "Volume", directoryHint: .isDirectory)
        // Never recursively delete a mount point, even on a failed detach.
        defer {
            rmdir(volume.path)
            withExtendedLifetime(download) {}
        }
        try Self.run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                        "-mountpoint", volume.path, image.path])
        defer {
            if (try? Self.run("/usr/bin/hdiutil", ["detach", volume.path])) == nil {
                _ = try? Self.run("/usr/bin/hdiutil", ["detach", "-force", volume.path])
            }
        }
        try Task.checkCancellation()
        let source = volume.appending(path: "Fommi.app", directoryHint: .isDirectory)
        try validate(source)
        let folder = app.deletingLastPathComponent().appending(path: ".fommi-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let copy = folder.appending(path: "Fommi.app", directoryHint: .isDirectory)
            try files.copyItem(at: source, to: copy)
            try validate(copy)
            return copy
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }
}
