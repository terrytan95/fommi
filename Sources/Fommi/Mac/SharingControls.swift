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
            if !model.demo && model.library.roles.host && !model.hostDisplays.isEmpty &&
                (model.hostDisplays.count > 1 || model.sharedDisplay?.isMain != true) {
                if size == .small {
                    displayPicker
                } else {
                    SettingLine(title: L("Display to share"), icon: "display", id: "sharing.display") {
                        displayPicker.labelsHidden().controlSize(.large)
                    }
                    .font(.body)
                    Divider()
                }
            }
            if !model.demo, model.library.roles.host, model.tailnet.binding?.hasPrefix("local:") == true {
                sharingToggle(L("Allow my Tailscale devices"), icon: "person.crop.circle", isOn: Binding(
                    get: { model.allowAccountAccess },
                    set: { enabled in
                        if enabled { model.sharingInterruption = nil }
                        model.allowAccountAccess = enabled
                        model.updateAccountSharing()
                    }
                ))
                Text(L("Devices signed in to your Tailscale account can access the main display without approval. Turn this off to end that access."))
                    .foregroundStyle(.secondary)
                if model.accountListenerBinding != nil, model.sharingInterruption != nil {
                    Button(L("Resume Tailscale access")) {
                        model.sharingInterruption = nil
                        model.updateAccountSharing()
                    }
                }
                Divider()
            }
            sharingToggle(model.accountBinding == nil ? L("Allow new connections") : L("Allow other connections"),
                          icon: "person.badge.plus", isOn: Binding(
                get: { model.host.accepting },
                set: { model.allowConnections($0) }
            )).disabled(!model.demo && (!model.library.roles.host || model.sharedDisplay == nil || model.startingHost))
            if model.demo {
                Text(L("Turning this off keeps existing demo sessions open."))
            } else if !model.library.roles.host {
                Text(L("Enable the host role in Settings to accept requests."))
            } else if model.hostDisplays.isEmpty {
                Text(L("Connect a display or turn off mirroring to share."))
            } else if model.sharedDisplay == nil {
                Text(L("Choose a display before allowing connections."))
            } else if model.host.permissions[.screen] != .available {
                Text(L("Check screen permission before accepting requests. Input is optional."))
            } else if model.sharedDisplay?.isMain == false {
                Text(L("This display requires approval or a one-time code for each session. Turning this off keeps current guests connected."))
            } else {
                Text(L("Trusted devices can reconnect without approval. Turning this off keeps current guests connected."))
            }
            if model.displayLocked && model.hostDisplays.count > 1 {
                Text(L("To switch displays, turn off new connections and stop any guest."))
                    .foregroundStyle(.secondary)
            }
            if let issue = model.hostIssue {
                Label(issue.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if !model.demo && model.library.roles.host {
                if model.host.listening {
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

    private var displayPicker: some View {
        Picker(L("Display to share"), selection: Binding(
            get: { model.sharedDisplay },
            set: { if let display = $0 { model.selectDisplay(display) } }
        )) {
            if model.sharedDisplay == nil {
                Text(L("Choose a display")).tag(nil as HostDisplay?).disabled(true)
            }
            ForEach(model.hostDisplays) { display in
                Text(verbatim: display.title).tag(Optional(display))
            }
        }
        .pickerStyle(.menu).lineLimit(1).truncationMode(.middle)
        .disabled(model.displayLocked)
        .help(model.sharedDisplay?.title ?? L("Choose a display"))
        .accessibilityIdentifier("sharing.display")
    }
}

struct TrustedDevices: View {
    let model: Workspace
    @State private var confirming = false
    @State private var selected: TrustedDevice?
    @State private var revokeFailed = false

    var body: some View {
        DisclosureGroup(L("Trusted devices")) {
            VStack(alignment: .leading, spacing: 12) {
                if revokeFailed {
                    Label(L("Trust may still be saved. Keep sharing off and try revoking again."), systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if model.trustReadFailed {
                    HStack {
                        Text(L("Couldn’t read trusted devices."))
                        Button(L("Try again")) { model.refreshTrust() }
                    }
                } else if model.trustedDevices.isEmpty {
                    Text(L("No trusted devices")).foregroundStyle(.secondary)
                } else {
                    Text(L("With sharing and the required permissions enabled, trusted devices can view the main display, use the keyboard and pointer, detect text field focus and resize windows without asking."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(L("Clipboard and relay access depend on separate settings."))
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(model.trustedDevices) { device in
                        Divider()
                        row(device)
                    }
                    Divider()
                    Text(L("Ending a session keeps any saved trust.")).font(.callout).foregroundStyle(.secondary)
                    Button(L("Revoke all"), role: .destructive) { selected = nil; confirming = true }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            // Reading Keychain can prompt. Only do it when the user opens this list.
            .onAppear { model.refreshTrust() }
        }
        .disclosureGroupStyle(FullRowDisclosure())
        .confirmationDialog(selected == nil ? L("Revoke trust for all devices and end their current sessions?") :
                            L("Revoke trust for this device and end its current session?"),
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(selected == nil ? L("Revoke all") : L("Revoke"), role: .destructive) {
                revokeFailed = !model.revokeTrust(selected)
            }
        } message: {
            if model.accountBinding != nil {
                Text(L("To also block access through your Tailscale account, turn off Allow my Tailscale devices."))
            }
            if let selected {
                Text(verbatim: selected.displayName + "\n" + selected.controller.display)
            }
        }
    }

    private func row(_ device: TrustedDevice) -> some View {
        let guest = model.guest(for: device)
        return HStack(spacing: 10) {
            Image(systemName: "checkmark.shield").foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: device.displayName).fontWeight(.medium).lineLimit(2)
                Text(verbatim: device.controller.display).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .accessibilityLabel(L("Controller fingerprint")).accessibilityValue(device.controller.display)
                if let guest {
                    Text(guest.canControl ? L("Current session · Control") : L("Current session · View only"))
                        .font(.callout).foregroundStyle(.tint)
                }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let guest {
                Button(L("End session"), role: .destructive) { model.stopGuest(guest.id) }
                    .accessibilityLabel(String(format: L("End session with %@"), device.displayName))
                    .accessibilityHint(L("Ending a session keeps any saved trust."))
            }
            Button(L("Revoke"), role: .destructive) { selected = device; confirming = true }
                .accessibilityLabel(String(format: L("Revoke trust for %@"), device.displayName))
                .accessibilityValue(device.controller.display)
        }
        .controlSize(.small).privacySensitive()
    }
}
