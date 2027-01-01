import SwiftUI

private struct SetupAction: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title).fontWeight(.semibold)
                Image(systemName: "arrow.forward").accessibilityHidden(true)
            }.padding(.horizontal, 9).padding(.vertical, 3)
        }.buttonStyle(PrimaryButton())
    }
}

struct MobilePairingButton: View {
    let model: Workspace

    var body: some View {
        Button { model.panel = .pairingCode } label: {
            Label(L("Pair a mobile device"), systemImage: "qrcode")
                .frame(minWidth: 190, minHeight: 27)
        }
        .buttonStyle(.glass).controlSize(.large)
        .disabled(model.storageError || model.needsQuitConfirmation || model.incoming != nil)
        .accessibilityIdentifier("pairing.mobile")
    }
}

struct SetupCard: View {
    @Environment(\.fommiTheme) private var theme
    @Bindable var model: Workspace

    private var step: SetupStep { model.setup ?? .welcome }
    private var index: Int { model.steps.firstIndex(of: step) ?? 0 }
    private var canAdvance: Bool { model.library.roles.controller || model.library.roles.host }

    private var missing: Capability? { !model.demo && model.library.roles.host ? model.host.missing.first : nil }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { available in
                ScrollView {
                    VStack(spacing: 17) {
                        switch step {
                        case .welcome:
                            Mascot(size: 88)
                            heading(L("Welcome to Fommi"), L("Keep your computers together and pick up where you left off."))
                            DeviceArt(kind: .laptop, width: 138)
                            if !model.demo {
                                Text(L("A QR code saves this Mac. A six-digit code allows one control session."))
                                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                                    .frame(maxWidth: 450)
                                MobilePairingButton(model: model)
                            }
                            advance(L("Continue setup"))
                        case .roles:
                            Mascot(size: 60)
                            heading(L("How will you use this Mac?"), L("Choose one or both. You can change this in Settings."))
                            RolePicker(model: model).frame(width: 470)
                            advance(L("Continue")).disabled(!canAdvance)
                        case .permission(let capability):
                            PermissionCard(model: model, capability: capability)
                                .id(capability)
                            if model.demo || model.host.permissions[capability] == .available {
                                advance(L("Continue"))
                            }
                        case .check:
                            Mascot(size: 60)
                            heading(L("Check this Mac"), L("Only local permissions are checked. No connection has been tested."))
                            if model.library.roles.host {
                                SettingsCard {
                                    ForEach(model.library.roles.permissions, id: \.self) { capability in
                                        if capability != .screen { Divider() }
                                        HStack {
                                            SettingLabel(title: capability.title, icon: capability.icon)
                                            Spacer()
                                            permissionBadge(model, capability)
                                        }.settingsRow()
                                    }
                                }.frame(maxWidth: 550)
                            } else {
                                Label(L("A controller needs no local screen or input permission."),
                                      systemImage: "checkmark.circle").font(.headline)
                            }
                            if let missing {
                                if missing == .input {
                                    advance(L("Continue without setting up input"))
                                }
                                HStack {
                                    Button(L("Review permissions")) { model.setup = .permission(missing) }
                                    Button(L("Check again")) { model.recheck() }
                                }.buttonStyle(.glass).controlSize(.large)
                            } else {
                                advance(L("Continue"))
                            }
                        case .ready:
                            Mascot(size: 77)
                            if missing == .screen {
                                heading(L("Review permissions"), L("Some permissions still need attention. Review them in Settings."))
                                SetupAction(title: L("Review permissions")) { model.setup = .permission(.screen) }
                            } else {
                                heading(L("Local setup complete"), missing == .input
                                        ? L("Remote input is unverified. You can check again in Settings.")
                                        : L("You can add computers and save preferences."))
                                if model.library.roles.host {
                                    Label(L("Sharing is off until you allow new connections."), systemImage: "lock.shield").font(.headline)
                                }
                                advance(model.library.roles.host && !model.demo ? L("Open sharing settings") : L("Open Fommi"))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.horizontal, 26).padding(.vertical, 20)
                    .frame(minHeight: available.size.height)
                    .pageArrival(step)
                }
            }
            Divider()
            HStack {
                if index > 0 {
                    Button { model.setup = model.steps[index - 1] } label: {
                        Label(L("Back"), systemImage: "chevron.left")
                    }
                }
                Spacer()
                if !model.demo, case .permission(let capability) = step, model.host.permissions[capability] != .available {
                    Button(L("Skip this step")) { model.advanceSetup() }
                }
                if step != .ready || missing == .screen {
                    Button(L("Set up later")) { model.endSetup() }.buttonStyle(PressFeedback()).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.glass).controlSize(.large).padding(.horizontal, 23).frame(height: 65)
            .overlay {
                HStack(spacing: 11) {
                    ForEach(model.steps.indices, id: \.self) { offset in
                        Circle().fill(offset == index ? theme.soft : Color.secondary.opacity(0.29))
                            .frame(width: offset == index ? 12 : 9, height: offset == index ? 12 : 9)
                    }
                }.animateLayout(index)
                .accessibilityElement().accessibilityLabel(String(format: L("Step %d of %d"), index + 1, model.steps.count))
            }
        }.task(id: step) { if step == .check { model.recheck() } }
    }

    private func heading(_ title: String, _ body: String) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: 36, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
            Text(body).font(.title3).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center)
    }

    private func advance(_ label: String) -> some View {
        SetupAction(title: label) { model.advanceSetup() }.keyboardShortcut(.defaultAction)
    }
}

extension Workspace {
    func openSharingSettings() {
        navigate(.settings)
        revealSharing = true
    }

    func advanceSetup(using check: (Capability) -> Access = MacPermissions.preflight) {
        guard let setup, let index = steps.firstIndex(of: setup) else { return }
        if setup == .roles || setup == .check || setup == .ready { recheck(using: check) }
        if (setup == .check || setup == .ready), !demo, library.roles.host, host.permissions[.screen] != .available {
            self.setup = .permission(.screen)
        } else if setup == .ready {
            endSetup(openSharing: library.roles.host && !demo)
        } else {
            self.setup = steps.dropFirst(index + 1).first { step in
                guard case .permission(let item) = step else { return true }
                return demo || host.permissions[item] != .available
            }
        }
    }
}

struct RolePicker: View {
    @Bindable var model: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsCard(verticalInset: 0) {
                Toggle(isOn: $model.library.roles.controller) {
                    SettingLabel(title: L("Control other computers"), icon: "display.2")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.settingsRow().disabled(model.session.target != nil)
                Divider()
                Toggle(isOn: $model.library.roles.host) {
                    SettingLabel(title: L("Allow this Mac to be controlled"), icon: "laptopcomputer")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.settingsRow().disabled(!model.host.guests.isEmpty)
                .onChange(of: model.library.roles.host) { _, enabled in
                    if !enabled { model.stopSharing() }
                }
            }
            .toggleStyle(.switch)
            Text(L("Hosting allows your own linked Tailscale devices to connect by default. You can turn this off in Sharing."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

@MainActor private func permissionBadge(_ model: Workspace, _ capability: Capability) -> some View {
    let granted = model.host.permissions[capability] == .available
    return Label(model.permissionStatus(capability), systemImage: granted ? "checkmark.circle.fill" : "circle.dashed")
        .font(.callout.weight(.medium))
        .foregroundStyle(granted ? Color.primary : Color.secondary)
        .accessibilityIdentifier(model.setup == .check ? "permission.status." + capability.rawValue : "permission.status")
}

struct PermissionCard: View {
    let model: Workspace
    let capability: Capability
    @State private var feedback: MacPermissions.Feedback?
    @State private var restarting = false

    var body: some View {
        let result = model.host.permissions[capability] ?? .unchecked
        let granted = result == .available
        let restart = capability == .input && result == .limited
        let canRestart = restart && model.canRestartForInput && MacPermissions.applicationURL != nil
        let requestFirst = feedback == nil && !restart
        VStack(spacing: 14) {
            if model.demo { DemoTag() }
            Mascot(size: 52)
            Text(capability.title).font(.system(size: 30, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text(capability == .screen
                 ? L("Screen access lets you share the selected display after approving a request.")
                 : L("Remote input lets a trusted device use the keyboard and mouse on this Mac."))
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 515).fixedSize(horizontal: false, vertical: true)
            SettingsCard {
                HStack(spacing: 10) {
                    Mascot(size: 28)
                    Text("Fommi.app").font(.headline)
                    Spacer()
                    permissionBadge(model, capability)
                }.padding(.vertical, 10)
                if !granted && !model.demo {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Label(MacPermissions.path(capability), systemImage: "gearshape")
                            .font(.callout.weight(.semibold)).textSelection(.enabled)
                        Text(capability == .input
                             ? L("If macOS asks which apps to control, choose only the ones you need.")
                             : L("Select the matching app if listed. Confirm the path before granting access to a development build."))
                            .font(.callout).foregroundStyle(.secondary)
                    }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
                }
            }.frame(maxWidth: 548)
            if !granted && !model.demo {
                if let hint = feedback == .restartFailed || feedback == .manual ? feedback : (restart ? .restart : feedback) {
                    Text(hint.message).font(.callout).multilineTextAlignment(.center)
                        .frame(maxWidth: 520).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("permission.feedback")
                }
                HStack(spacing: 12) {
                    Button(L("Check again")) {
                        model.recheck(capability)
                        feedback = model.host.permissions[capability] == .available ? nil : .verify
                    }.accessibilityIdentifier("permission.recheck")
                    if canRestart {
                        SetupAction(title: L("Restart and check again")) {
                            guard !restarting else { return }
                            restarting = true
                            Task {
                                if !(await FommiApp.restartForInput(model)) { feedback = .restartFailed }
                                restarting = false
                            }
                        }.accessibilityIdentifier("permission.restart")
                    } else if requestFirst {
                        SetupAction(title: L("Request access")) {
                            feedback = model.requestAccess(capability)
                        }.accessibilityIdentifier("permission.request")
                    } else {
                        SetupAction(title: L("Open System Settings")) { feedback = MacPermissions.open(capability) }
                    }
                }.buttonStyle(.glass).controlSize(.large).disabled(restarting)
                HStack(spacing: 20) {
                    if requestFirst || canRestart {
                        Button(L("Open System Settings")) { feedback = MacPermissions.open(capability) }
                    } else if !restart {
                        Button(L("Request access")) { feedback = model.requestAccess(capability) }
                            .accessibilityIdentifier("permission.request")
                    }
                    Button(L("Show Fommi in Finder")) {
                        if let url = MacPermissions.applicationURL {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }.disabled(MacPermissions.applicationURL == nil)
                }.buttonStyle(.link).font(.callout).disabled(restarting)
            }
            Text(model.demo ? L("Demo never requests or grants permissions.") :
                    L("Preflight cannot verify every app, display or future session."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: capability) {
            feedback = nil
            model.recheck(capability)
        }
        .onChange(of: result) { _, access in
            if access == .available { feedback = nil }
        }
    }
}

struct MacSettings: View {
    @Bindable var model: Workspace
    let app: FommiApp

    var body: some View {
        ScrollViewReader { reader in
            settings.onChange(of: app.updates.reveal, initial: true) { _, requested in
                guard requested, !model.demo else { return }
                reader.scrollTo("settings.updates", anchor: .top)
                app.updates.reveal = false
            }.onChange(of: model.revealSharing, initial: true) { _, requested in
                guard requested else { return }
                reader.scrollTo("settings.remoteAccess", anchor: .top)
                model.revealSharing = false
            }
        }
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(L("Settings")).font(.system(size: 32, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                if !model.demo {
                    if model.identityExpiring {
                        Label(L("This device’s identity expires soon or has expired. You’ll need to pair again after renewal."), systemImage: "exclamationmark.triangle")
                    }
                    SettingsCard(verticalInset: 0) {
                        SoftwareUpdateRows(updates: app.updates, model: model) { app.canInstallUpdate }
                    }.id("settings.updates")
                }
                group(L("Personalization")) {
                    SettingLine(title: L("Appearance"), icon: "circle.lefthalf.filled", id: "settings.appearance") {
                        AppearancePicker(selection: $model.appearance).labelsHidden()
                    }
                    Divider()
                    ColorThemeSetting(selection: $model.colorTheme, demo: model.demo)
                    Divider()
                    FrostSetting(enabled: $model.frostedBackground)
                    Divider()
                    SettingLine(title: L("Language"), icon: "globe", id: "settings.language") {
                        LanguagePicker(selection: $model.language).labelsHidden().controlSize(.large)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    group(L("Session settings")) {
                        SettingsLink(title: L("Default picture settings"), icon: "slider.horizontal.3") {
                            model.panel = .picture(nil)
                        }.accessibilityIdentifier("settings.picture")
                        Divider()
                        TransportSetting(mode: $model.transportMode)
                        if !model.demo {
                            Divider()
                            SnapshotSetting(snapshots: model.snapshots)
                            Divider()
                            LoginItem()
                        }
                    }
                    if !model.demo {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(TransportSetting.explanation, systemImage: "arrow.left.arrow.right")
                            Label(SnapshotSetting.explanation, systemImage: "photo.on.rectangle")
                            Label(L("Sharing stays off until you enable it. Unlock this Mac using macOS."), systemImage: "power")
                        }
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                    }
                }
                if !model.demo {
                    VStack(alignment: .leading, spacing: 8) {
                        group(L("Pair devices")) {
                            SettingsLink(title: L("Pair a mobile device"), icon: "qrcode") {
                                model.panel = .pairingCode
                            }.accessibilityIdentifier("settings.pairMobile")
                            Divider()
                            SettingsLink(title: L("Show a pairing code"), icon: "number.square") {
                                model.panel = .controlCode
                            }.accessibilityIdentifier("settings.showCode")
                        }.disabled(model.storageError || model.needsQuitConfirmation || model.incoming != nil)
                        Text(L("A QR code saves this Mac. A six-digit code allows one control session."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    SettingsHeading(title: L("Remote access"))
                    RolePicker(model: model)
                }.id("settings.remoteAccess")
                if model.library.roles.host { permissions }
                sharing
                if !model.demo && model.library.roles.host {
                    VStack(alignment: .leading, spacing: 8) {
                        group(L("Clipboard")) {
                            Toggle(isOn: $model.clipboardEnabled) {
                                SettingLabel(title: L("Receive clipboard text"), icon: "doc.on.clipboard")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.toggleStyle(.switch).settingsRow().accessibilityIdentifier("settings.clipboard")
                            Divider()
                            Toggle(isOn: $model.host.sharesClipboard) {
                                SettingLabel(title: L("Allow clipboard reads for the next session"), icon: "doc.on.doc")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .toggleStyle(.switch).settingsRow().accessibilityIdentifier("settings.clipboardRead")
                            .disabled(!model.host.sharesClipboard && (!model.host.guests.isEmpty || model.incoming != nil))
                        }
                        Text(L("Controllers can replace this Mac’s clipboard with plain text during a control session. Reconnect after enabling. Turning this off stops new writes immediately."))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                        Text(L("Enable before connecting. A controller can request plain text up to 4 KB, including passwords or codes. Turn off anytime to block new requests."))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                    group(L("Fommi Relay")) { BridgeSettings(model: model) }
                }
                VStack(alignment: .leading, spacing: 7) {
                    group(L("Tools")) {
                        SettingsLink(title: L("Run setup"), icon: "list.bullet.clipboard") {
                            model.library.finishedSetup = false
                            model.setup = .welcome
                        }.disabled(model.needsQuitConfirmation || model.host.accepting || model.startingHost)
                        Divider()
                        SettingsLink(title: model.demo ? L("Exit Demo") : L("Open Demo"), icon: "play.rectangle") {
                            app.toggleDemo()
                        }.disabled(!model.canToggleDemo || model.startingHost)
                    }
                    Text(L("Demo uses a separate, temporary library. Its sample desktops cannot control a computer."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.padding(30).frame(maxWidth: 745, alignment: .leading)
        }.frame(maxWidth: .infinity).onAppear { model.recheck() }
            .onChange(of: model.library.roles.host) { _, _ in model.recheck() }
    }

    private func group(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsHeading(title: title)
            SettingsCard(verticalInset: 0) { rows() }
        }
    }

    private var sharing: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SettingsHeading(title: L("This Mac"))
                Spacer()
                Text(model.sharingStatus).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            SettingsCard(verticalInset: 0) {
                SharingControls(model: model).padding(.bottom, 10)
                if !model.demo {
                    Divider()
                    TrustedDevices(model: model)
                    if model.host.accepting {
                        Divider()
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L("Use this Mac’s host name or IP address. Fommi listens on TCP port 49271."))
                                .font(.callout).foregroundStyle(.secondary)
                            if let name = HostName.local { Text(name).textSelection(.enabled).monospaced() }
                        }.padding(.vertical, 10)
                    }
                }
            }
            Text(L("Discovery is off. Input Monitoring is not requested.")).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var permissions: some View {
        group(L("Permissions")) {
            ForEach(model.library.roles.permissions, id: \.self) { item in
                HStack {
                    SettingLabel(title: item.title, icon: item.icon)
                    Spacer()
                    Text(model.permissionStatus(item)).foregroundStyle(.secondary)
                    Button(L("Review")) { model.panel = .permission(item) }
                }.settingsRow()
                Divider()
            }
            Button { model.recheck() } label: {
                SettingLabel(title: L("Check again"), icon: "arrow.clockwise")
                    .settingsRow().foregroundStyle(.tint).opacity(model.demo ? 0.45 : 1)
            }.buttonStyle(PressFeedback()).disabled(model.demo)
        }
    }
}
