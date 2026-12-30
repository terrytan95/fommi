import ServiceManagement
import SwiftUI

struct LoginItem: View {
    @State private var status = SMAppService.mainApp.status
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { status == .enabled }, set: { change($0) })) {
                HStack(spacing: 9) {
                    SettingSymbol(name: "power")
                    Text(L("Open Fommi at login"))
                    Spacer()
                }
            }.toggleStyle(.switch).disabled(status == .requiresApproval)
            if status == .requiresApproval {
                HStack {
                    Text(L("Allow Fommi in Login Items to finish setup."))
                    Button(L("Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
                    Button(L("Remove request")) { change(false) }
                }
            } else if failed || status == .notFound {
                HStack {
                    Text(failed ? L("Couldn’t update Login Items. Check the app location and system settings.")
                                : L("If registration fails, add Fommi in Login Items."))
                        .foregroundStyle(.secondary)
                    Button(L("Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
                }
            } else {
                Text(L("Sharing stays off until you enable it. Unlock this Mac using macOS."))
                    .foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
    }

    private func change(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            failed = false
        } catch { failed = true }
        status = SMAppService.mainApp.status
    }
}
