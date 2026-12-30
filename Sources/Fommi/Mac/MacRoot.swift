import SwiftUI

struct MacRoot: View {
    @Environment(\.fommiTheme) private var theme
    @Bindable var model: Workspace
    let app: FommiApp
    @Environment(\.accessibilityReduceMotion) private var noMotion

    var body: some View {
        VStack(spacing: 0) {
            titlebar
            Divider()
            if model.storageError {
                Label(L("Saved data couldn’t be read. It is preserved. Changes won’t be saved."),
                      systemImage: "exclamationmark.triangle").padding(8)
            }
            Incoming(model: model)
            if model.setup != nil {
                SetupCard(model: model)
            } else if model.canvas {
                MacSession(model: model, app: app)
            } else {
                HStack(spacing: 0) {
                    Sidebar(model: model)
                    Divider()
                    if model.section == .settings { MacSettings(model: model, app: app) }
                    else if model.section == .tailscale { TailnetPage(model: model) }
                    else { LibraryPage(model: model, app: app) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Mist())
        .ignoresSafeArea(.container, edges: .top)

        .sheet(item: $model.panel) { panel in
            Group {
                switch panel {
                case .computer(let id): ComputerEditor(model: model, computer: model.library.computer(id))
                case .picture(let id): PictureEditor(model: model, computer: model.library.computer(id))
                case .permission(let capability):
                    VStack(spacing: 18) {
                        PermissionCard(model: model, capability: capability)
                        Button(L("Done")) { model.panel = nil }.keyboardShortcut(.defaultAction)
                    }.frame(width: 630)
                case .pairing: PairingCard(model: model)
                case .incoming: PairingCard(model: model, incoming: true)
                case .keyboard: RemoteKeyboard(model: model)
                case .pairingCode: PairingInviteView(model: model)
                case .controlCode: ShowControlCode(model: model)
                }
            }
            .padding(26)
            .frame(width: panel.isPermission ? 690 : panel == .computer(nil) ? nil : 470)
            .background(Mist()).onAppear { model.session.blur() }
        }
        .alert(L("Switch computer?"), isPresented: Binding(get: { model.switchTarget != nil },
                                                            set: { if !$0 { model.switchTarget = nil } }),
               presenting: model.library.computer(model.switchTarget)) { target in
            Button(L("Cancel"), role: .cancel) { model.switchTarget = nil }
            Button(L("End and switch"), role: .destructive) { model.confirmSwitch(to: target.id) }
        } message: { target in
            Text(String(format: L("The current session will end before connecting to %@."), target.displayName))
        }
        .environment(\.locale, model.language.locale)
        .onChange(of: model.language) { _, _ in app.updateLanguage() }
        .task { await model.refreshPins() }
        .onChange(of: model.appearance, initial: true) { _, mode in app.applyAppearance(mode) }
        .onChange(of: model.section) { _, _ in model.session.blur() }
        .animation(noMotion ? nil : .easeInOut(duration: 0.18), value: model.setup)
    }

    private var titlebar: some View {
        HStack(spacing: 12) {
            if model.canvas || model.setup != nil {
                Mascot(size: 25)
                Text("Fommi").font(.system(size: 17, weight: .bold, design: .rounded))
            }
            if model.canvas, let target = model.library.computer(model.session.target) {
                Divider().frame(height: 20)
                DeviceArt(kind: target.kind, width: 39)
                Text(target.displayName).lineLimit(1).font(.headline).help(target.displayName)
                ConnectionLabel(model: model, computer: target, dot: true).fixedSize()
                Text(model.session.canControl ? L("Control allowed") : L("View only")).foregroundStyle(.secondary).fixedSize()
            }
            Spacer()
            if !model.canvas && model.session.established {
                Button { model.openSession() } label: {
                    Label(L("Return to session"), systemImage: "arrow.uturn.backward")
                }.buttonStyle(.glass)
            }
            if model.demo {
                DemoTag()
                Button { app.previewMenu() } label: {
                    Image(systemName: "menubar.rectangle").font(.title3)
                }.buttonStyle(.plain).accessibilityLabel(L("Menu preview")).help(L("Menu preview"))
                DemoMenu(model: model, app: app)
            }
        }
        .padding(.leading, 87).padding(.trailing, 16).frame(height: 46)
        .background(theme.soft.opacity(0.07))
    }
}

private extension Panel {
    var isPermission: Bool { if case .permission = self { true } else { false } }
}

struct Incoming: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    var openWindow: (() -> Void)? = nil
    var body: some View {
        if let request = model.incoming {
            HStack {
                Image(systemName: "lock.shield")
                Text(L("Screen sharing request")).font(.headline)
                Spacer()
                Button(L("Decline")) { model.service?.reply(request.id, allowControl: nil) }
                Button(L("Review")) { openWindow?(); model.panel = .incoming }
                    .buttonStyle(.glass).disabled(model.panel != nil)
            }.padding(10).background(theme.soft.opacity(0.16))
        }
        ForEach(model.host.guests) { guest in
            HStack {
                Image(systemName: "person.crop.circle")
                Text(guest.name).lineLimit(1).fontWeight(.medium)
                Text(guest.awaitingFrame ? L("Waiting for the first frame") :
                        guest.canControl ? L("Controlling this Mac") : L("Viewing this Mac"))
                    .font(.callout)
                Spacer()
                Button(L("Stop control"), role: .destructive) { model.stopGuest(guest.id) }
            }.padding(.horizontal, 14).padding(.vertical, 8).background(.orange.opacity(0.12))
        }
    }
}

struct DemoMenu: View {
    @Bindable var model: Workspace
    let app: FommiApp
    var body: some View {
        Menu {
            if model.session.established {
                if let key = model.session.key {
                    if model.session.phase == .connected {
                        Button(L("Pause picture")) { model.session.invalidate(key, reason: .paused) }
                        Button(L("Show reconnecting")) { model.session.invalidate(key, reason: .reconnecting) }
                        Button(L("Revoke sharing")) { model.session.invalidate(key, reason: .revoked) }
                    } else {
                        Button(L("Resume demo")) { model.deliverDemoFrame() }
                    }
                    Button(L("Simulate session loss")) { model.disconnect(.lost) }
                }
            } else if model.session.pending != nil {
                Button(L("Show first frame")) { model.deliverDemoFrame() }
            } else {
                Toggle(L("Wait for demo approval"), isOn: $model.waitInDemo)
            }
            if model.host.guests.isEmpty {
                Button(L("Simulate incoming control")) {
                    model.host.guests = [.init(name: "iPad", canControl: true)]
                }
            }
            if let id = model.selection, model.paths[id] != nil, id != model.session.target {
                Button(L("Toggle reachability")) {
                    if case .available = model.paths[id] { model.paths[id] = .unreachable }
                    else { model.paths[id] = .available(.lan, checkedAt: .now) }
                }
            }
            Divider()
            Button(L("Exit Demo")) { app.toggleDemo() }
        } label: {
            Label(L("Demo options"), systemImage: "ellipsis.circle")
        }.labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize()
    }
}

struct Sidebar: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    @Environment(\.accessibilityReduceTransparency) var solid
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 11) {
                Mascot(size: 37)
                Text("Fommi").font(.system(size: 24, weight: .bold, design: .rounded))
            }.padding(.leading, 12).padding(.vertical, 24)
            ForEach(model.sections, id: \.self) { section in
                let selected = model.section == section
                Button { model.navigate(section) } label: {
                    HStack(spacing: 13) {
                        section.icon(size: 23).frame(width: 23).font(.system(size: 18))
                        Text(section.title).font(.system(size: 16, weight: selected ? .semibold : .regular))
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 43, alignment: .leading)
                    .contentShape(.rect)
                    .background(theme.soft.opacity(selected ? 0.31 : 0), in: .rect(cornerRadius: 13))
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
            Divider()
            Button {
                model.navigate(.settings)
                if model.library.roles.host && model.host.missing.count == 1 {
                    model.panel = model.host.missing.first.map(Panel.permission)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "laptopcomputer").font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("This Mac")).fontWeight(.semibold)
                        Text(model.sharingStatus).foregroundStyle(.secondary).font(.callout)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10).contentShape(.rect)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.bottom, 9).frame(width: 201)
        .background(solid ? AnyShapeStyle(.background) : AnyShapeStyle(.ultraThinMaterial))
        .background(theme.soft.opacity(0.12))
    }
}
