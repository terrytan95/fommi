import SwiftUI

struct SetupCard: View {
    @Environment(\.fommiTheme) private var theme
    @Bindable var model: Workspace

    private var step: SetupStep { model.setup ?? .welcome }
    private var index: Int { model.steps.firstIndex(of: step) ?? 0 }
    private var canAdvance: Bool { model.library.roles.controller || model.library.roles.host }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 17) {
                    switch step {
                    case .welcome:
                        Mascot(size: 88)
                        heading(L("Welcome to Fommi"), L("Keep your computers together and pick up where you left off."))
                        DeviceArt(kind: .laptop, width: 138)
                        Text(L("Connect by address and verify both devices before sharing."))
                            .foregroundStyle(.secondary)
                        advance(L("Continue"))
                    case .roles:
                        Mascot(size: 60)
                        heading(L("How will you use this Mac?"), L("Choose one or both. You can change this in Settings."))
                        RolePicker(model: model).frame(width: 470)
                        advance(L("Continue")).disabled(!canAdvance)
                    case .permission(let capability):
                        PermissionCard(model: model, capability: capability)
                    case .check:
                        Mascot(size: 60)
                        heading(L("Check this Mac"), L("Only local permissions are checked. No connection has been tested."))
                        if model.library.roles.host {
                            ForEach(model.library.roles.permissions, id: \.self) { capability in
                                HStack {
                                    Label(capability.title, systemImage: capability.icon)
                                    Spacer()
                                    Text(model.permissionStatus(capability))
                                }.frame(width: 410)
                            }
                            Button(L("Check again")) { model.recheck() }
                        } else {
                            Label(L("A controller needs no local screen or input permission."),
                                  systemImage: "checkmark.circle").font(.headline)
                        }
                        Text(L("Local discovery, screen capture and remote input are not running."))
                            .foregroundStyle(.secondary)
                        advance(L("Continue"))
                    case .ready:
                        Mascot(size: 77)
                        heading(L("Local setup complete"), L("You can add computers and save preferences."))
                        Label(L("Sharing is off until you allow new connections."), systemImage: "lock.shield").font(.headline)
                        if model.library.roles.host && !model.host.missing.isEmpty {
                            Text(L("Some permissions still need attention. Review them in Settings."))
                        }
                        Button(L("Open Fommi")) { model.endSetup() }.buttonStyle(PrimaryButton())
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .frame(maxWidth: .infinity).padding(.horizontal, 26).padding(.vertical, 20)
                .containerRelativeFrame(.vertical, alignment: .center) { length, _ in max(length, 468) }
            }
            Divider()
            HStack {
                Button { model.setup = model.steps[max(index - 1, 0)] } label: {
                    Label(L("Back"), systemImage: "chevron.left")
                }.disabled(index == 0)
                Spacer()
                if case .permission(let capability) = step {
                    Button(model.host.permissions[capability] == .available ? L("Continue") : L("Skip this step")) {
                        next()
                    }
                }
                if step != .ready { Button(L("Set up later")) { model.endSetup() } }
            }
            .buttonStyle(.glass).controlSize(.large).padding(.horizontal, 23).frame(height: 65)
            .overlay {
                HStack(spacing: 11) {
                    ForEach(model.steps.indices, id: \.self) { offset in
                        Circle().fill(offset == index ? theme.soft : Color.secondary.opacity(0.29))
                            .frame(width: offset == index ? 12 : 9, height: offset == index ? 12 : 9)
                    }
                }.accessibilityElement().accessibilityLabel(String(format: L("Step %d of %d"), index + 1, model.steps.count))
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
        Button(label, action: next).buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction).padding(.top, 9)
    }

    private func next() {
        if index + 1 < model.steps.count { model.setup = model.steps[index + 1] }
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
            Text(L("This saves your role preference. It does not grant access or start sharing."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct PermissionCard: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let capability: Capability
    @State private var feedback: MacPermissions.Feedback?
    @State private var restarting = false

    private var guidance: MacPermissions.Feedback? {
        let result = model.host.permissions[capability]
        guard result != .available else { return nil }
        if capability == .input && feedback != .restartFailed && feedback != .manual,
           result == .limited || feedback == .verify { return .restart }
        return feedback
    }

    var body: some View {
        let result = model.host.permissions[capability] ?? .unchecked
        VStack(spacing: 13) {
            if model.demo { DemoTag() }
            Mascot(size: 55)
            Text(capability.title).font(.system(size: 35, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text(capability == .screen
                 ? L("Screen access lets you share the main display after approving a request.")
                 : L("Remote input lets a trusted device use the keyboard and mouse on this Mac."))
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 515).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                VStack(spacing: 9) {
                    Mascot(size: 52)
                    Text("Fommi.app").font(.headline)
                }
                .frame(width: 150, height: 116)
                .background(theme.soft.opacity(0.12), in: .rect(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.soft.opacity(0.65)))
                Image(systemName: "arrow.right").font(.title2).foregroundStyle(.secondary)
                guide
            }.padding(.vertical, 4)
            Text(MacPermissions.path(capability)).font(.callout.weight(.medium))
                .multilineTextAlignment(.center).textSelection(.enabled)
            Text(capability == .input
                 ? L("If macOS asks which apps to control, choose only the ones you need.")
                 : L("Select the matching app if listed. Confirm the path before granting access to a development build."))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 590).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Button(L("Open System Settings")) {
                    feedback = MacPermissions.open(capability)
                }.buttonStyle(PrimaryButton())
                if result != .available && !(capability == .input && result == .limited) {
                    Button(L("Request access")) {
                        feedback = model.requestAccess(capability)
                    }
                    .buttonStyle(.glass).controlSize(.large)
                    .accessibilityIdentifier("permission.request")
                }
                Button(L("Check again")) {
                    model.recheck(capability)
                    feedback = model.host.permissions[capability] == .available ? nil : .verify
                }.buttonStyle(.glass).controlSize(.large)
            }.disabled(model.demo || restarting)
            if let guidance {
                Label(guidance.message, systemImage: guidance == .settings ? "gearshape" : "info.circle")
                    .font(.callout.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .frame(maxWidth: 560)
                    .background(theme.soft.opacity(0.15), in: .rect(cornerRadius: 12))
                    .accessibilityIdentifier("permission.feedback")
            }
            HStack(spacing: 14) {
                Button(L("Show Fommi in Finder")) {
                    if let url = MacPermissions.applicationURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }.disabled(MacPermissions.applicationURL == nil || model.demo)
                Label(model.permissionStatus(capability), systemImage: result == .available ? "checkmark.circle" : "circle.dashed")
                    .foregroundStyle(.secondary).accessibilityIdentifier("permission.status")
            }
            if guidance == .restart && model.canRestartForInput {
                Button(L("Restart and check again")) {
                    guard !restarting else { return }
                    restarting = true
                    Task {
                        if !(await FommiApp.restartForInput(model)) { feedback = .restartFailed }
                        restarting = false
                    }
                }
                .buttonStyle(PrimaryButton()).disabled(restarting || MacPermissions.applicationURL == nil)
                .accessibilityIdentifier("permission.restart")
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

    private var guide: some View {
        VStack(spacing: 10) {
            Text(L("Guide preview")).font(.callout.weight(.medium))
            HStack(spacing: 12) {
                VStack(spacing: 8) {
                    Image(systemName: "gearshape").font(.title2)
                    Capsule().fill(.secondary.opacity(0.2)).frame(width: 43, height: 6)
                    Capsule().fill(theme.soft.opacity(0.45)).frame(width: 52, height: 12)
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach([Capability.screen, .input], id: \.self) { item in
                        HStack {
                            Label(item.title, systemImage: item.icon).font(.callout)
                            Spacer()
                            Image(systemName: "switch.2").foregroundStyle(.secondary)
                        }.fontWeight(item == capability ? .semibold : .regular)
                        if item == .screen { Divider() }
                    }
                }.padding(11).background(.background.opacity(0.9), in: .rect(cornerRadius: 10))
            }
        }
        .padding(12).frame(width: 345)
        .background(.secondary.opacity(0.07), in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.secondary.opacity(0.2)))
        .accessibilityElement(children: .ignore).accessibilityLabel(L("Guide preview"))
    }
}

struct MacSettings: View {
    @Bindable var model: Workspace
    let app: FommiApp

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(L("Settings")).font(.system(size: 32, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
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
                        if !model.demo {
                            Divider()
                            SnapshotSetting(snapshots: model.snapshots)
                            Divider()
                            LoginItem()
                        }
                    }
                    if !model.demo {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(SnapshotSetting.explanation, systemImage: "photo.on.rectangle")
                            Label(L("Sharing stays off until you enable it. Unlock this Mac using macOS."), systemImage: "power")
                        }
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                    }
                }
                if !model.demo {
                    group(L("Pair devices")) {
                        SettingsLink(title: L("Show a pairing code"), icon: "number.square") {
                            model.panel = .controlCode
                        }.accessibilityIdentifier("settings.showCode")
                        Divider()
                        SettingsLink(title: L("Pair a mobile device"), icon: "iphone.and.arrow.forward") {
                            model.panel = .pairingCode
                        }
                    }.disabled(model.storageError || model.needsQuitConfirmation || model.incoming != nil)
                }
                VStack(alignment: .leading, spacing: 8) {
                    SettingsHeading(title: L("Remote access"))
                    RolePicker(model: model)
                }
                sharing
                if !model.demo && model.library.roles.host {
                    VStack(alignment: .leading, spacing: 8) {
                        group(L("Clipboard")) {
                            Toggle(isOn: $model.clipboardEnabled) {
                                SettingLabel(title: L("Receive clipboard text"), icon: "doc.on.clipboard")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.toggleStyle(.switch).settingsRow().accessibilityIdentifier("settings.clipboard")
                        }
                        Text(L("Controllers can replace this Mac’s clipboard with plain text during a control session. Reconnect after enabling. Turning this off stops new writes immediately."))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                    group(L("Fommi Relay")) { BridgeSettings(model: model) }
                }
                if model.library.roles.host { permissions }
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
            }.buttonStyle(.plain).disabled(model.demo)
        }
    }
}
