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
            sharingToggle(L("Allow new connections"), icon: "person.badge.plus", isOn: Binding(
                get: { model.host.accepting || model.startingHost },
                set: { model.allowConnections($0) }
            )).disabled(!model.demo && !model.library.roles.host)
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
            if !model.demo && model.library.roles.host {
                if model.host.accepting {
                    Divider()
                    let note = L("Keeps the display on until you stop accepting requests. Auto-lock may be delayed. Lock or sleep ends sharing.")
                    sharingToggle(L("Keep this Mac awake"), icon: "sun.max", isOn: Binding(
                        get: { model.sharingPower.active },
                        set: { model.service?.setKeepAwake($0) }
                    ))
                    .accessibilityHint(note)
                    .accessibilityIdentifier("sharing.keepAwake")
                    Text(note).foregroundStyle(.secondary)
                    if model.sharingPower.unavailable {
                        Label(L("Couldn’t prevent idle sleep. Your Mac’s sleep settings still apply."),
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                } else if let reason = model.sharingInterruption {
                    Label(reason.message, systemImage: "pause.circle").foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    private func sharingToggle(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            if size == .small {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                SettingLabel(title: title, icon: icon).font(.body).settingsRow()
            }
        }.toggleStyle(.switch)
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
                        Label(device.displayName, systemImage: "checkmark.shield").lineLimit(2)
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
