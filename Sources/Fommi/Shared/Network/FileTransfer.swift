import Foundation
import Observation

struct FileMessage: Codable, Sendable {
    static let chunkSize = 4096
    enum Action: Codable, Sendable {
        case offer(name: String, count: Int)
        case request(offset: Int)
        case chunk(offset: Int, bytes: Data)
        case saved, cancel, failed
    }
    let id: UUID
    let action: Action
}

@MainActor @Observable
final class FileTransfer {
    enum Phase {
        case idle, reading, waiting, incoming, opening, sending, receiving, confirming, saving
        case sent, saved, cancelled, failed, tooLarge, exists
    }

    private(set) var phase = Phase.idle
    private(set) var name = ""
    private(set) var count = 0
    private(set) var offset = 0
    private(set) var selection = UUID()
    private var id: UUID?
    private let allowed: @MainActor @Sendable () -> Bool
    private let send: (FileMessage) -> Bool
    @ObservationIgnored private var bytes = Data()
    @ObservationIgnored private var folder: SelectedFile.Folder?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var deadline = ContinuousClock.now

    var busy: Bool { id != nil }

    init(allowed: @escaping @MainActor @Sendable () -> Bool, send: @escaping (FileMessage) -> Bool) {
        self.allowed = allowed
        self.send = send
    }

    isolated deinit {
        work?.cancel()
        timer?.cancel()
    }

    func pick(_ url: URL?, selection: UUID) {
        guard self.selection == selection, !busy || phase == .incoming else { return }
        guard let url, allowed() else { finish(.failed, notify: .failed); return }
        if phase == .incoming {
            phase = .opening
            work = Task {
                do {
                    let destination = try await SelectedFile.Folder.openFolder(url)
                    guard !Task.isCancelled else { return }
                    guard allowed() else { finish(.failed, notify: .failed); return }
                    folder = destination
                    phase = .receiving
                    bytes.reserveCapacity(count)
                    emit(.request(offset: 0))
                } catch { if !Task.isCancelled { finish(.failed, notify: .failed) } }
            }
        } else {
            id = UUID()
            name = url.lastPathComponent
            count = 0
            phase = .reading
            work = Task {
                do {
                    let data = try await SelectedFile.read(url)
                    guard !Task.isCancelled else { return }
                    bytes = data
                    count = data.count
                    phase = .waiting
                    emit(.offer(name: name, count: count))
                } catch {
                    if !Task.isCancelled { finish(error as? SelectedFile.Failure == .tooLarge ? .tooLarge : .failed) }
                }
            }
        }
        arm()
    }

    func receive(_ message: FileMessage) {
        guard allowed() else { finish(.failed); return }
        if case let .offer(name, count) = message.action {
            guard !busy, SelectedFile.validName(name), (0...SelectedFile.limit).contains(count) else {
                _ = send(.init(id: message.id, action: .failed))
                return
            }
            id = message.id
            selection = UUID()
            self.name = name
            self.count = count
            phase = .incoming
            arm()
            return
        }
        // Cancellation can cross one in-flight chunk or request.
        guard message.id == id else { return }
        switch message.action {
        case .cancel: finish(.cancelled)
        case .failed: finish(.failed)
        case .saved where phase == .confirming:
            finish(.sent)
        case .request(let start) where phase == .waiting || phase == .sending:
            guard start == offset, work == nil else {
                finish(.failed, notify: .failed)
                return
            }
            phase = .sending
            // Only one small JSON chunk per receiver credit. Leave time for pulls and input.
            work = Task {
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
                guard !Task.isCancelled, id == message.id, phase == .sending, bytes.count == count else { return }
                offset = min(start + FileMessage.chunkSize, count)
                if offset == count { phase = .confirming }
                emit(.chunk(offset: start, bytes: bytes.subdata(in: start..<offset)))
            }
        case let .chunk(start, data) where phase == .receiving:
            guard start == offset, data.count == min(FileMessage.chunkSize, count - offset), let folder else {
                finish(.failed, notify: .failed)
                return
            }
            bytes.append(data)
            offset += data.count
            if offset < count { emit(.request(offset: offset)); return }
            phase = .saving
            work = Task { [bytes, name] in
                do {
                    try await folder.save(bytes, named: name, canCommit: allowed)
                    if !Task.isCancelled { finish(.saved, notify: .saved) }
                } catch {
                    if !Task.isCancelled {
                        finish(error as? SelectedFile.Failure == .exists ? .exists : .failed, notify: .failed)
                    }
                }
            }
        default: finish(.failed, notify: .failed)
        }
    }

    func cancel() { if busy { finish(.cancelled, notify: .cancel) } }

    func stop() { finish(.cancelled) }

    private func emit(_ action: FileMessage.Action) {
        work = nil
        guard let id, allowed(), send(.init(id: id, action: action)) else { finish(.failed); return }
        arm()
    }

    private func arm() {
        deadline = .now + .seconds(60)
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while let until = self?.deadline {
                do { try await Task.sleep(until: until, clock: .continuous) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if deadline <= .now { finish(.failed, notify: .failed); return }
            }
        }
    }

    private func finish(_ result: Phase, notify: FileMessage.Action? = nil) {
        let previous = phase == .reading ? nil : id
        id = nil
        selection = UUID()
        work?.cancel()
        work = nil
        timer?.cancel()
        timer = nil
        folder = nil
        bytes = Data()
        offset = 0
        phase = result
        if let previous, let notify, allowed() { _ = send(.init(id: previous, action: notify)) }
    }
}
