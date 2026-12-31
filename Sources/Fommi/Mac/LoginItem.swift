import ServiceManagement
import SwiftUI

struct LoginItem: View {
    @State private var status = SMAppService.mainApp.status
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(get: { status == .enabled }, set: { change($0) })) {
                SettingLabel(title: L("Open Fommi at login"), icon: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).settingsRow().disabled(status == .requiresApproval)
            if status == .requiresApproval || failed || status == .notFound {
                HStack(spacing: 10) {
                    Group {
                        if status == .requiresApproval {
                            Text(L("Allow Fommi in Login Items to finish setup."))
                        } else {
                            Text(failed ? L("Couldn’t update Login Items. Check the app location and system settings.")
                                        : L("If registration fails, add Fommi in Login Items."))
                        }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(L("Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
                    if status == .requiresApproval {
                        Button(L("Remove request")) { change(false) }
                    }
                }
                .padding(.leading, 28).padding(.bottom, 12)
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
