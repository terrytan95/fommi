import SwiftUI
import SystemConfiguration

enum HostName {
    static var local: String? {
        guard let host = SCDynamicStoreCopyLocalHostName(nil) as String? else { return nil }
        return host + ".local"
    }
}

struct SharingControls: View {
    @Environment(\.controlSize) private var size
    let model: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { model.host.accepting || model.startingHost },
                set: { model.allowConnections($0) }
            )) {
                if size == .small {
                    Text(L("Allow new connections")).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    SettingLabel(title: L("Allow new connections"), icon: "person.badge.plus")
                        .font(.body).settingsRow()
                }
            }.toggleStyle(.switch)
                .disabled(!model.demo && !model.library.roles.host)
            if model.demo {
                Text(L("Turning this off keeps existing demo sessions open."))
            } else if !model.library.roles.host {
                Text(L("Enable the host role in Settings to accept requests."))
            } else if model.host.permissions[.screen] != .available {
                Text(L("Check screen permission before accepting requests. Input is optional."))
            } else {
                Text(L("Trusted devices can reconnect without approval. Turning this off keeps current guests connected."))
            }
            if let issue = model.hostIssue {
                Label(issue.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}

struct TrustedDevices: View {
    let model: Workspace
    @State private var confirming = false
    @State private var selected: TrustedDevice?

    var body: some View {
        DisclosureGroup(L("Trusted devices")) {
            VStack(alignment: .leading, spacing: 12) {
                Text(model.trustedDevices.isEmpty ? L("No trusted devices") :
                     L("These devices can control this computer without asking while sharing is on."))
                    .foregroundStyle(.secondary)
                ForEach(model.trustedDevices, id: \.controller.bytes) { device in
                    HStack {
                        Label(device.controller.display, systemImage: "checkmark.shield").font(.callout.monospaced())
                        Spacer()
                        Button(L("Revoke")) { selected = device; confirming = true }
                    }
                }
                if !model.trustedDevices.isEmpty {
                    Button(L("Revoke all"), role: .destructive) { selected = nil; confirming = true }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        }
        .disclosureGroupStyle(FullRowDisclosure())
        .onAppear { model.refreshTrust() }
        .confirmationDialog(L("Revoke access and end the affected session?"), isPresented: $confirming,
                            titleVisibility: .visible) {
            Button(selected == nil ? L("Revoke all") : L("Revoke"), role: .destructive) { model.revokeTrust(selected) }
        }
    }
}
