import AppKit
import Security

enum TailnetClient {
    // The signed desktop app ships its own CLI. Never search PATH or execute a user-provided path.
    private static let appURL = URL(fileURLWithPath: "/Applications/Tailscale.app", isDirectory: true)

    private static func verifiedExecutable() throws -> URL {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"W5364U7YZB\" and " +
            "(identifier \"io.tailscale.ipn.macsys\" or identifier \"io.tailscale.ipn.macos\")"
        guard let url = Bundle(url: appURL)?.executableURL,
              url.resolvingSymlinksInPath().path == appURL.path + "/Contents/MacOS/Tailscale",
              SecStaticCodeCreateWithPath(appURL as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { throw TailnetError.client }
        return url
    }

    @MainActor static func signIn() async throws {
        _ = try await Task.detached { try verifiedExecutable() }.value
        try Task.checkCancellation()
        _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: .init())
    }

    @concurrent static func directory() async throws -> TailnetSnapshot {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = try verifiedExecutable()
        process.arguments = ["status", "--json"]
        process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "TAILSCALE_BE_CLI": "1"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: stop)
        defer {
            stop.cancel()
            if process.isRunning { process.terminate() }
            try? pipe.fileHandleForReading.close()
        }
        return try await withTaskCancellationHandler {
            var data = Data()
            while let chunk = try pipe.fileHandleForReading.read(upToCount: 65_536), !chunk.isEmpty {
                guard data.count + chunk.count <= 16_777_216 else { throw TailnetError.invalid }
                data.append(chunk)
            }
            process.waitUntilExit()
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else { throw TailnetError.signedOut }
            return try TailnetSnapshot.client(data)
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
