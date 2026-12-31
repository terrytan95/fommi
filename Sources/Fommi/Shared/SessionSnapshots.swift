import Foundation
import SwiftUI

/// A saved preview never participates in the live stream or in device discovery.
@MainActor @Observable
final class SessionSnapshots {
    struct Key: Codable, Hashable, Sendable {
        let device: UUID
        let peer: Data
        let connected: Date
    }

    private struct Record: Codable, Sendable {
        let key: Key
        let jpeg: Data
    }

    private static let preference = "Fommi.sessionSnapshots"
    private let storage: UserDefaults?
    private let folder: URL
    @ObservationIgnored private var pending: [UUID: Task<Void, Never>] = [:]
    private(set) var enabled: Bool
    private(set) var failed = false
    private(set) var revisions: [UUID: UUID] = [:]

    init(storage: UserDefaults?, folder: URL? = nil) {
        self.storage = storage
        self.folder = folder ?? URL.applicationSupportDirectory
            .appending(path: "dev.terrytan.Fommi/SessionSnapshots", directoryHint: .isDirectory)
        enabled = storage?.bool(forKey: Self.preference) == true
    }

    func setEnabled(_ value: Bool) {
        guard let storage, value != enabled else { return }
        // Never revive an old file if a previous cleanup was interrupted.
        if !value {
            enabled = false
            storage.set(false, forKey: Self.preference)
        }
        clear()
        if value && !failed {
            enabled = true
            storage.set(true, forKey: Self.preference)
        }
    }

    private func clear() {
        guard storage != nil else { return }
        for task in pending.values { task.cancel() }
        pending.removeAll()
        revisions.removeAll()
        failed = false
        remove(folder)
    }

    func forget(_ id: UUID) {
        guard enabled else { return }
        pending.removeValue(forKey: id)?.cancel()
        revisions[id] = nil
        remove(file(id))
    }

    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString) }

    private func remove(_ url: URL) {
        do { try FileManager.default.removeItem(at: url) }
        catch CocoaError.fileNoSuchFile { }
        catch { failed = true }
    }

    func save(_ frame: DisplayFrame, for key: Key) {
        guard enabled else { return }
        pending[key.device]?.cancel()
        pending[key.device] = Task { [weak self] in
            let data = try? await Self.thumbnail(frame, key: key)
            // Commit on the same actor as opt-out, history clearing and unpairing.
            guard let self, !Task.isCancelled, enabled else { return }
            pending[key.device] = nil
            do {
                guard let data else { throw Problem.capture }
                var directory = folder
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
                #if os(iOS)
                try data.write(to: file(key.device), options: [.atomic, .completeFileProtection])
                #else
                try data.write(to: file(key.device), options: .atomic)
                #endif
                revisions[key.device] = UUID()
            } catch { failed = true }
        }
    }

    @concurrent private static func thumbnail(_ frame: DisplayFrame, key: Key) async throws -> Data {
        try Task.checkCancellation()
        guard let source = frame.image else { throw Problem.capture }
        let scale = min(1, 384 / CGFloat(max(source.width, source.height)))
        let width = max(1, Int(CGFloat(source.width) * scale))
        let height = max(1, Int(CGFloat(source.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Problem.capture }
        context.interpolationQuality = .medium
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { throw Problem.capture }
        let jpeg = try await FrameCodec.encode(image)
        return try PropertyListEncoder().encode(Record(key: key, jpeg: jpeg))
    }

    func load(_ key: Key) async -> CGImage? {
        guard enabled else { return nil }
        return try? await Self.read(file(key.device), key: key)
    }

    @concurrent private static func read(_ url: URL, key: Key) async throws -> CGImage? {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 512 * 1024 else { return nil }
        let record = try PropertyListDecoder().decode(Record.self, from: Data(contentsOf: url))
        guard record.key == key else { return nil }
        return try await FrameCodec.decode(record.jpeg, resolution: .r800x600)
    }
}

struct SnapshotSetting: View {
    let snapshots: SessionSnapshots

    static var explanation: String {
        L("Save one thumbnail per computer on this device after connecting. It may show private content. Turning this off deletes all snapshots.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(get: { snapshots.enabled }, set: snapshots.setEnabled)) {
                #if os(macOS)
                SettingLabel(title: L("Save session snapshots"), icon: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                #else
                Label(L("Save session snapshots"), systemImage: "photo.on.rectangle")
                #endif
            }
            .toggleStyle(.switch)
            .settingsRow()
            .accessibilityHint(Self.explanation)
            .accessibilityIdentifier("settings.snapshots")
            if snapshots.failed {
                Label(L("Couldn’t save or remove snapshots. Check device storage."), systemImage: "exclamationmark.triangle")
                    .font(.footnote).padding(.bottom, 8)
            }
        }
    }
}

struct ComputerArtwork: View {
    let model: Workspace
    let computer: Computer
    let width: CGFloat
    var featured = false
    #if os(iOS)
    @Environment(\.scenePhase) private var phase
    #endif

    private var key: SessionSnapshots.Key? {
        #if os(iOS)
        guard phase == .active else { return nil }
        #endif
        guard model.snapshots.enabled, let peer = model.pins[computer.id],
              let connected = computer.lastUsed else { return nil }
        return .init(device: computer.id, peer: peer.bytes, connected: connected)
    }

    var body: some View {
        if let key {
            SavedArtwork(snapshots: model.snapshots, key: key, kind: computer.kind, width: width, featured: featured)
                .id(key)
        } else {
            DeviceArt(kind: computer.kind, width: width)
        }
    }
}

private struct SavedArtwork: View {
    let snapshots: SessionSnapshots
    let key: SessionSnapshots.Key
    let kind: DeviceKind
    let width: CGFloat
    let featured: Bool
    @State private var preview: CGImage?

    var body: some View {
        Group {
            if let preview {
                #if os(iOS)
                let width = featured ? 110 : width
                #endif
                VStack(spacing: 4) {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                        .frame(width: width, height: width * 0.60)
                        .background(.black)
                        .clipShape(.rect(cornerRadius: 7))
                        .overlay(alignment: .bottomTrailing) {
                            if !featured {
                                Image(systemName: "clock").font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white).padding(3).background(.black.opacity(0.78), in: .circle)
                                    .padding(2)
                            }
                        }
                    if featured {
                        Label(L("Last session"), systemImage: "clock")
                            .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).frame(width: width)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Last session snapshot"))
                .accessibilityIdentifier("computer.snapshot")
                .help(L("Last session snapshot"))
                .privacySensitive()
            } else {
                DeviceArt(kind: kind, width: width)
            }
        }
        .task(id: snapshots.revisions[key.device]) {
            let image = await snapshots.load(key)
            if !Task.isCancelled { preview = image }
        }
    }
}
