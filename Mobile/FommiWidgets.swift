import Foundation
import Security
import WidgetKit
import SwiftUI

@MainActor
enum FommiWidgets {
    // Call on initial load and changes to the library, workspace or lock setting.
    static func sync(from model: Workspace, appLockEnabled: Bool) async -> Bool {
        guard !model.demo else { return true }
        let library = model.library
        func entry(_ computer: Computer) -> WidgetComputer {
            let kind: WidgetComputer.Kind = switch computer.kind {
            case .mini: .mini
            case .pc: .pc
            case .laptop: .laptop
            case .desktop: .desktop
            }
            return WidgetComputer(id: computer.id, displayName: computer.displayName,
                                  kind: kind, hideNames: appLockEnabled)
        }
        let catalog: WidgetCatalog
        if model.storageError || !library.valid {
            catalog = WidgetCatalog(recent: [], others: [])
        } else {
            let recent = library.recent.map(entry)
            let recentIDs = Set(recent.map(\.id))
            catalog = WidgetCatalog(recent: recent,
                                    others: library.computers.filter { !recentIDs.contains($0.id) }.map(entry))
        }
        revision += 1
        return await writer.publish(catalog, revision: revision)
    }

    static func handleRequest(in store: ControllerStore, owner: UUID) {
        guard store.activeOwner == owner, let route = WidgetRequest.shared.route else { return }
        let model = store.model
        if model.accessLocked && model.appLock?.issue == nil { return }
        WidgetRequest.shared.route = nil
        guard let id = route.target(ready: store.canOpenDevice(in: owner) && !model.storageError &&
                                    model.library.roles.controller && model.panel == nil &&
                                    !model.pairingByCode && model.pendingSwitch == nil,
                                    last: model.library.recent.first?.id,
                                    saved: { model.library.computer($0)?.valid == true }) else { return }
        if model.session.target == nil {
            model.navigate(model.library.computer(id)?.lastUsed == nil ? .all : .recent)
        }
        model.connect(id)
    }

    private static let writer = Writer()
    private static var revision = 0

    private actor Writer {
        private var latest = 0

        func publish(_ catalog: WidgetCatalog, revision: Int) -> Bool {
            // Actor scheduling can reorder a named snapshot and a later lock change.
            guard revision > latest, var query = WidgetKeychain.query else { return false }
            latest = revision
            // The extension may have rendered an empty timeline while the device was locked.
            defer { WidgetCenter.shared.reloadTimelines(ofKind: WidgetCatalog.kind) }
            if WidgetKeychain.read() == catalog { return true }
            let data = try? JSONEncoder().encode(catalog)
            if let data {
                let changes: [CFString: Any] = [kSecValueData: data,
                    kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
                let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
                if status == errSecSuccess { return true }
                if status == errSecItemNotFound {
                    query.merge(changes) { _, new in new }
                    return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
                }
            }
            // Don't retain a previous named snapshot if its replacement fails.
            SecItemDelete(query as CFDictionary)
            return false
        }
    }
}

struct WidgetIntegration: ViewModifier {
    let store: ControllerStore
    let owner: UUID
    @Environment(\.scenePhase) private var phase

    private struct Snapshot: Equatable {
        let devices: [Computer]
        let enabled: Bool?
        let empty: Bool
    }

    func body(content: Content) -> some View {
        let model = store.model
        let lock = model.appLock
        let active = phase == .active && store.activeOwner == owner
        let snapshot = Snapshot(devices: model.library.computers, enabled: lock?.enabled,
                                empty: model.demo || model.storageError)
        // Ownership survives brief interruptions. Only a full return or a catalog change needs a reload.
        let sync = store.inputOwner == owner && lock?.enabled != nil && lock?.enabled == lock?.protectsPrivacy
        return content
            .task(id: sync ? snapshot : nil) {
                guard sync, !Task.isCancelled, store.inputOwner == owner, let lock = store.model.appLock,
                      lock.enabled == lock.protectsPrivacy else { return }
                _ = await FommiWidgets.sync(from: store.model, appLockEnabled: lock.protectsPrivacy)
            }
            .onChange(of: active ? WidgetRequest.shared.route : nil, initial: true) { _, _ in
                if active { FommiWidgets.handleRequest(in: store, owner: owner) }
            }
            .onChange(of: model.accessLocked) { _, locked in
                if active && !locked { FommiWidgets.handleRequest(in: store, owner: owner) }
            }
            .onChange(of: lock?.issue) { _, issue in
                if store.inputOwner == owner && issue != nil { WidgetRequest.shared.route = nil }
            }
    }
}
