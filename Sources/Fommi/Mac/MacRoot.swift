import SwiftUI

struct MacRoot: View {
    @Bindable var model: Workspace
    let app: FommiApp
    @Environment(\.accessibilityReduceMotion) private var noMotion
    @Environment(\.fommiFrost) private var frost

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if model.storageError {
                    Label(L("Saved data couldn’t be read. It is preserved. Changes won’t be saved."),
                          systemImage: "exclamationmark.triangle").padding(8)
                }
                Incoming(model: model)
            }.padding(.leading, 86)
            if model.setup != nil {
                if model.demo || model.session.established {
                    HStack(spacing: 12) {
                        Spacer()
                        if model.session.established {
                            Button(L("Return to session")) { model.openSession() }
                        }
                        if model.demo { DemoTools(model: model, app: app) }
                    }
                    .padding(.horizontal, 18).padding(.top, 10)
                }
                SetupCard(model: model).padding(.top, model.demo || model.session.established ? 0 : 32)
            } else if model.canvas {
                MacSession(model: model, app: app)
            } else {
                HStack(spacing: 0) {
                    Sidebar(model: model, app: app)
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
                case .files:
                    if let files = model.session.files, let peer = model.library.computer(model.session.target) {
                        FilePanel(files: files, peer: peer.displayName)
                    }
                case .guestFiles:
                    if let files = model.guestFiles, let peer = model.host.guests.first {
                        FilePanel(files: files, peer: peer.name)
                    }
                case .pairingCode: PairingInviteView(model: model)
                case .controlCode: ShowControlCode(model: model)
                }
            }
            .buttonStyle(.glass)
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
        .onChange(of: frost, initial: true) { _, enabled in app.applyFrost(enabled) }
        .onChange(of: model.section) { _, _ in model.session.blur() }
        .animation(noMotion ? nil : .easeInOut(duration: 0.18), value: model.setup)
    }
}

struct DemoTools: View {
    let model: Workspace
    let app: FommiApp
    @State private var anchor = CGRect.zero

    var body: some View {
        HStack(spacing: 9) {
            DemoTag()
            Button { app.previewMenu(at: anchor) } label: {
                Image(systemName: "menubar.rectangle")
            }
            .actionStyle(circle: true).controlSize(.large)
            .accessibilityLabel(L("Menu preview")).help(L("Menu preview"))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { anchor = $0 }
            DemoMenu(model: model, app: app)
        }.fixedSize()
    }
}

private extension Panel {
    var isPermission: Bool { if case .permission = self { true } else { false } }
}

struct Incoming: View {
    let model: Workspace
    var openWindow: (() -> Void)? = nil
    var body: some View {
        if let request = model.incoming {
            HStack {
                Image(systemName: "lock.shield").foregroundStyle(.tint)
                Text(L("Screen sharing request")).font(.headline)
                Spacer()
                Button(L("Decline")) { model.service?.reply(request.id, allowControl: nil) }
                Button(L("Review")) { openWindow?(); model.panel = .incoming }
                    .disabled(model.panel != nil)
            }.buttonStyle(.glass).padding(.horizontal, 14).padding(.vertical, 8)
        }
        ForEach(model.host.guests) { guest in
            HStack {
                Image(systemName: "person.crop.circle.fill").foregroundStyle(.tint)
                Text(guest.name).lineLimit(1).fontWeight(.medium)
                Text(guest.awaitingFrame ? L("Waiting for the first frame") :
                        guest.canControl ? L("Controlling this Mac") : L("Viewing this Mac"))
                    .font(.callout)
                Spacer()
                if let files = model.guestFiles {
                    FileButton(model: model, files: files, panel: .guestFiles, openWindow: openWindow)
                        .buttonStyle(.glass).labelStyle(.iconOnly)
                }
                Button(L("Stop control"), role: .destructive) { model.stopGuest(guest.id) }
                    .buttonStyle(.glass).fixedSize()
            }.padding(.horizontal, 14).padding(.vertical, 8)
            if !model.demo, let request = guest.audio {
                AudioApproval(model: model, request: request).id(request.id)
            }
        }
    }
}

private struct AudioApproval: View {
    let model: Workspace
    let request: Host.Guest.AudioRequest
    @State private var ready = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !request.allowed {
                Text(L("Share this Mac’s system audio, including notifications, for this session? The microphone stays off."))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if request.allowed {
                    Label(L("System audio allowed"), systemImage: "speaker.wave.2")
                }
                Spacer()
                Button(request.allowed ? L("Stop audio") : L("Decline")) {
                    model.service?.answerAudio(request.id, allow: false)
                }
                if !request.allowed {
                    Button(L("Share system audio")) { model.service?.answerAudio(request.id, allow: true) }
                        .disabled(!ready).accessibilityIdentifier("host.allowSystemAudio")
                        .task {
                            // Let already posted input drain before enabling the local decision.
                            try? await Task.sleep(for: .milliseconds(350))
                            if !Task.isCancelled { ready = true }
                        }
                }
            }.buttonStyle(.glass)
        }.padding(.horizontal, 14).padding(.bottom, 8)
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
            Label(L("Demo options"), systemImage: "ellipsis")
                .labelStyle(.iconOnly).glassMenuIcon(28)
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

struct Sidebar: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let app: FommiApp
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Mascot(size: 33)
                Text("Fommi").font(.system(size: 23, weight: .bold, design: .rounded))
            }
            .padding(.leading, 12).padding(.top, 36).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect).gesture(WindowDragGesture())

            LibraryNavigation(model: model)

            Spacer(minLength: 0)
            if model.session.established {
                Button { model.openSession() } label: {
                    Label(L("Return to session"), systemImage: "arrow.uturn.backward")
                }.buttonStyle(PrimaryButton(wide: true))
            }
            if model.demo {
                DemoTools(model: model, app: app).frame(maxWidth: .infinity)
            }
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
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.bottom, 9).frame(width: 201)
        .background(solid ? AnyShapeStyle(.background) : AnyShapeStyle(.ultraThinMaterial))
        .background(theme.soft.opacity(0.12))
    }
}
