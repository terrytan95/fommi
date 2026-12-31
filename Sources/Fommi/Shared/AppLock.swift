import Foundation
import Observation

@MainActor @Observable
final class AppLock {
    enum Purpose: Equatable { case unlock, change(Bool) }
    enum Issue: Error { case cancelled, failed, unavailable, storage }

    private let read: @MainActor () async throws -> Bool
    private let write: @MainActor (Bool) async throws -> Void
    private let authenticate: @MainActor (Purpose) async throws -> Void
    private(set) var enabled: Bool?
    private(set) var isLocked = true
    private(set) var issue: Issue?
    private(set) var operation: Task<Void, Never>?
    private var active = false
    private var saving = false
    private var pendingUnlock = false

    // Unknown Keychain state must protect both the app and any exported previews.
    var protectsPrivacy: Bool { enabled != false || saving }

    init(read: @escaping @MainActor () async throws -> Bool, write: @escaping @MainActor (Bool) async throws -> Void,
         authenticate: @escaping @MainActor (Purpose) async throws -> Void) {
        self.read = read
        self.write = write
        self.authenticate = authenticate
    }

    func setActive(_ active: Bool) {
        self.active = active
        guard active, issue == nil else { return }
        if pendingUnlock {
            pendingUnlock = false
            isLocked = false
        } else { unlock() }
    }

    func background() {
        active = false
        pendingUnlock = false
        operation?.cancel()
        operation = nil
        // A Keychain write may already have committed. Re-read before admitting another window.
        if saving { enabled = nil; saving = false }
        isLocked = enabled != false
        issue = nil
    }

    func unlock() {
        guard active, isLocked, operation == nil else { return }
        perform(.unlock)
    }

    func change(to value: Bool) {
        guard active, !isLocked, enabled != value, operation == nil else { return }
        perform(.change(value))
    }

    private func perform(_ purpose: Purpose) {
        issue = nil
        operation = Task {
            defer {
                if !Task.isCancelled { saving = false; operation = nil }
            }
            do {
                if enabled == nil {
                    let saved = try await read()
                    guard !Task.isCancelled else { return }
                    enabled = saved
                    if !saved { isLocked = false; return }
                }
                guard active, !Task.isCancelled else { return }
                try await authenticate(purpose)
                guard !Task.isCancelled else { return }
                switch purpose {
                case .unlock:
                    // The system prompt can finish before the scene becomes active again.
                    if active { isLocked = false } else { pendingUnlock = true }
                case .change(let value):
                    saving = true
                    try await write(value)
                    guard !Task.isCancelled else { return }
                    enabled = value
                }
            } catch {
                guard !Task.isCancelled else { return }
                issue = error as? Issue ?? .storage
            }
        }
    }
}
