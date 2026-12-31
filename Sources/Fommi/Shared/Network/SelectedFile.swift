import Darwin
import Foundation

enum SelectedFile {
    static let limit = 8 * 1024 * 1024
    enum Failure: Error { case invalid, tooLarge, exists }

    static func validName(_ name: String) -> Bool {
        (1...255).contains(name.utf8.count) && name.unicodeScalars.first != "." &&
        name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
        name.rangeOfCharacter(from: .controlCharacters.union(.newlines)
            .union(CharacterSet(charactersIn: "/\\:"))) == nil
    }

    @concurrent static func read(_ url: URL) async throws -> Data {
        guard url.isFileURL, validName(url.lastPathComponent) else { throw Failure.invalid }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fd = open(url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.invalid }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Failure.invalid }
        guard (0...limit).contains(Int(info.st_size)) else { throw Failure.tooLarge }
        try Task.checkCancellation()
        let data = try file.read(upToCount: Int(info.st_size) + 1) ?? Data()
        guard data.count <= limit else { throw Failure.tooLarge }
        guard data.count == info.st_size else { throw Failure.invalid }
        return data
    }

    // Pin the selected directory before requesting any bytes. Never resolve a peer path.
    final class Folder: Sendable {
        private let scope: URL?
        private let directory: FileHandle

        @concurrent static func openFolder(_ url: URL) async throws -> Folder {
            try Folder(url)
        }

        private init(_ url: URL) throws {
            guard url.isFileURL else { throw Failure.invalid }
            scope = url.startAccessingSecurityScopedResource() ? url : nil
            let fd = open(url.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else {
                scope?.stopAccessingSecurityScopedResource()
                throw Failure.invalid
            }
            directory = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        }

        deinit { scope?.stopAccessingSecurityScopedResource() }

        @concurrent func save(_ data: Data, named name: String, canCommit: @MainActor @Sendable () -> Bool) async throws {
            guard validName(name), data.count <= limit else { throw Failure.invalid }
            try Task.checkCancellation()
            let dir = directory.fileDescriptor
            let temp = ".fommi-" + UUID().uuidString
            let fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw Failure.invalid }
            do {
                let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try file.write(contentsOf: data)
                try file.close()
                guard await canCommit() else { throw Failure.invalid }
                try Task.checkCancellation()
                guard renameatx_np(dir, temp, dir, name, UInt32(RENAME_EXCL)) == 0 else {
                    throw errno == EEXIST ? Failure.exists : Failure.invalid
                }
            } catch {
                unlinkat(dir, temp, 0)
                throw error
            }
        }
    }
}
