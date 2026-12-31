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
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease, release.tag_name.first == "v",
              let patch = DesktopUpdates.patch(String(release.tag_name.dropFirst())) else { throw Failure.invalid }
        guard patch > installed else { return nil }
        let matches = release.assets.filter { $0.name == "Fommi-0.0.\(patch)-Installer.dmg" }
        guard matches.count == 1, let asset = matches.first, asset.id > 0, asset.state == "uploaded",
              (1...128*1024*1024).contains(asset.size),
              asset.digest?.wholeMatch(of: /sha256:[0-9a-f]{64}/) != nil else { throw Failure.invalid }
        return Self(patch: patch, asset: asset)
    }

    @concurrent static func latest(installed: UInt16) async throws -> Self? {
        try parse(github("latest", limit: 1024 * 1024), installed: installed)
    }

    @concurrent func download() async throws -> Data {
        let data = try Self.github("assets/\(asset.id)", limit: asset.size, binary: true)
        try verify(data)
        return data
    }

    func verify(_ data: Data) throws {
        guard data.count == asset.size,
              asset.digest == "sha256:" + SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined()
        else { throw Failure.invalid }
    }

    private static func github(_ resource: String, limit: Int, binary: Bool = false) throws -> Data {
        let paths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh"]
        guard let gh = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw Failure.unavailable
        }
        let accept = binary ? "application/octet-stream" : "application/vnd.github+json"
        return try run(gh, ["api", "--hostname", "github.com", "repos/terrytan95/fommi/releases/\(resource)",
                            "-H", "Accept: \(accept)"], limit: limit, cancellable: true)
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
        // One owner for Process. Poll even when gh is silent so cancellation and
        // timeout never depend on the next network byte.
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
        var current: SecCode?, requirement: SecRequirement?, newCode: SecStaticCode?
        var apple: SecRequirement?, running: SecStaticCode?
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard candidate.resolvingSymlinksInPath() == candidate.standardizedFileURL,
              SecCodeCopySelf([], &current) == errSecSuccess, let current,
              SecRequirementCreateWithString("anchor apple generic and identifier \"dev.terrytan.Fommi\"" as CFString,
                                             [], &apple) == errSecSuccess, let apple,
              SecCodeCheckValidity(current, [], apple) == errSecSuccess,
              SecCodeCopyStaticCode(current, [], &running) == errSecSuccess, let running,
              SecCodeCopyDesignatedRequirement(running, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(candidate as CFURL, [], &newCode) == errSecSuccess, let newCode,
              SecStaticCodeCheckValidity(newCode, flags, requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(newCode, flags, apple) == errSecSuccess,
              let info = Bundle(url: candidate)?.infoDictionary,
              info["CFBundleShortVersionString"] as? String == version,
              info["CFBundleExecutable"] as? String == "Fommi",
              let minimum = info["LSMinimumSystemVersion"] as? String,
              minimum.wholeMatch(of: /[0-9]+\.[0-9]+(\.[0-9]+)?/) != nil,
              minimum.compare("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", options: .numeric) != .orderedDescending
        else { throw Failure.invalid }
    }

    @concurrent func stage(_ data: Data, beside app: URL) async throws -> URL {
        try verify(data)
        let files = FileManager.default
        let scratch = files.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let image = scratch.appending(path: asset.name)
        let volume = scratch.appending(path: "Volume", directoryHint: .isDirectory)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            try? files.removeItem(at: image)
            // Never recursively delete a mount point, even on a failed detach.
            rmdir(volume.path)
            rmdir(scratch.path)
        }
        try data.write(to: image, options: .atomic)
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
