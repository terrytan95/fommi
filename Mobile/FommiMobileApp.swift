import SwiftUI

@main
struct FommiMobileApp: App {
    var body: some Scene {
        WindowGroup {
            ControllerRoot()
        }
    }
}

struct ControllerRoot: View {
    @State private var id = UUID()
    @Environment(\.scenePhase) private var phase
    private let store = ControllerStore.shared

    var body: some View {
        ZStack {
            if store.inputOwner == id, let lock = store.model.appLock {
                if lock.isLocked {
                    AppLockScreen(lock: lock, demo: store.model.demo)
                        .preferredColorScheme(store.model.appearance.scheme)
                } else {
                    PrimaryController(store: store).modifier(FommiColors(model: store.model))
                        .environment(\.controllerID, id)
                        .accessibilityHidden(phase != .active && lock.protectsPrivacy)
                }
            } else if store.inputOwner != nil {
                ContentUnavailableView(L("Fommi is open in another window"), systemImage: "macwindow.on.rectangle")
            } else { ProgressView() }
        }
        .background {
            ScenePrivacy(id: id, concealed: store.inputOwner != id || store.model.accessLocked)
                .allowsHitTesting(false)
        }
        .environment(\.locale, store.model.language.locale)
        .onChange(of: store.model.language, initial: true) { _, language in Translations.shared.language = language }
        .modifier(WidgetIntegration(store: store, owner: id))
        .onChange(of: phase, initial: true) { _, state in
            if state == .background && store.inputOwner == id { WidgetRequest.shared.route = nil }
            store.update(id, phase: state)
            ExternalDisplay.shared.refresh()
        }
        .onChange(of: store.inputOwner) { _, owner in
            if owner == nil { store.update(id, phase: phase) }
        }
        .onChange(of: store.externalSource) { _, _ in ExternalDisplay.shared.refresh() }
        .onDisappear {
            if store.inputOwner == id { WidgetRequest.shared.route = nil }
            store.update(id, phase: phase, disappearing: true)
            ExternalDisplay.shared.refresh()
        }
    }
}

private struct PrimaryController: View {
    @Environment(\.fommiTheme) private var theme
    let store: ControllerStore
    private var model: Workspace { store.model }
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var phase
    @State private var confirmExit = false

    var body: some View {
        @Bindable var workspace = model
        Group {
            if model.canvas {
                MobileSession(model: model)
            } else if sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad {
                split
            } else {
                tabs
            }
        }
        .id(ObjectIdentifier(model))
        .preferredColorScheme(model.appearance.scheme)
        .sheet(item: $workspace.panel) { panel in
            if panel == .controls {
                ControlSettings(model: model).preferredColorScheme(model.appearance.scheme)
            } else if panel == .voice {
                VoicePanel(model: model).preferredColorScheme(model.appearance.scheme)
            } else if panel == .pairingCode {
                PairingInviteView(model: model).preferredColorScheme(model.appearance.scheme)
            } else if case .computer(let id?) = panel, let computer = model.library.computer(id) {
                ComputerEditor(model: model, computer: computer).preferredColorScheme(model.appearance.scheme)
            } else {
                let sheet = ScrollView { panelContent(panel) }
                    .scrollDismissesKeyboard(.interactively)
                    .padding(22).background(Mist())
                    .presentationDetents(detents(for: panel))
                    .presentationDragIndicator(.visible)
                // Keep the sheet's identity stable when rotation or multitasking changes its width.
                if panel == .computer(nil), UIDevice.current.userInterfaceIdiom == .pad {
                    sheet.presentationSizing(.page)
                } else {
                    sheet
                }
            }
        }
        .computerSwitchAlert(model)
        .alert(L("Exit Demo?"), isPresented: $confirmExit) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Exit Demo"), role: .destructive) { switchMode() }
        } message: { Text(L("This ends the demo session and discards temporary changes.")) }
        .overlay {
            if !model.demo, phase != .active, model.session.established {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                    .overlay { Label(L("Picture paused"), systemImage: "lock.shield").font(.headline) }
            }
        }
        .task(id: ObjectIdentifier(model)) { await model.refreshPins() }
        #if FOMMI_SCENE_ACCESSORY
        .background {
            if #available(iOS 27, *) { DisplayAccessory(enabled: store.externalSource != nil).allowsHitTesting(false) }
        }
        #endif
    }

    private func detents(for panel: Panel) -> Set<PresentationDetent> {
        if case .picture(let computer) = panel { return [.height(computer == nil ? 410 : 520), .large] }
        return panel == .computer(nil) || panel == .pairing
            ? [.large] : [.medium, .large]
    }

    @ViewBuilder private func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .computer(let id): ComputerEditor(model: model, computer: model.library.computer(id))
        case .picture(let id): PictureEditor(model: model, computer: model.library.computer(id))
        case .pairing: PairingCard(model: model)
        case .pairingCode, .controls, .voice: EmptyView()
        case .keyboard: RemoteKeyboard(model: model)
        case .files:
            if let files = model.session.files, let peer = model.library.computer(model.session.target) {
                FilePanel(files: files, peer: peer.displayName)
            }
        case .permission, .incoming: Text(L("This device is a controller only."))
        }
    }

    private var section: Binding<SectionID> {
        Binding(get: { model.section }, set: { model.navigate($0) })
    }

    private var tabs: some View {
        TabView(selection: section) {
            ForEach(model.sections, id: \.self) { page in
                Tab(value: page) {
                    NavigationStack { content(page) }
                } label: {
                    Label { Text(page == .all ? L("Computers") : page.title) } icon: { page.icon(size: 24) }
                }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .tabBarMinimizeBehavior(.onScrollDown)
    }

    private var split: some View {
        NavigationSplitView {
            ScrollView {
                LibraryNavigation(model: model)
                    .padding(.horizontal, 12).padding(.vertical, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Mist())
            .navigationTitle("Fommi")
            .navigationSplitViewColumnWidth(min: 210, ideal: 245, max: 310)
            .safeAreaInset(edge: .bottom) {
                Label(L("Controller only"), systemImage: "ipad").font(.callout)
                    .foregroundStyle(.secondary).padding()
            }
        } detail: {
            content(model.section)
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func content(_ page: SectionID) -> some View {
        Group {
            if page == .settings {
                ControllerSettings(model: model, toggleDemo: toggleDemo)
            } else if page == .tailscale {
                TailnetPage(model: model)
            } else {
                MobileLibrary(model: model, section: page, toggleDemo: toggleDemo)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 7) {
                    if model.library.computers.isEmpty && [.recent, .all, .favorites].contains(page) {
                        Text(page.title).font(.headline)
                    } else {
                        Mascot(size: 25)
                        if !model.demo || sizeClass == .regular { Text("Fommi").font(.headline) }
                    }
                    if model.demo { DemoTag() }
                }.fixedSize()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.session.established, let target = model.library.computer(model.session.target) {
                Button { model.openSession() } label: {
                    HStack {
                        Image(systemName: "arrow.uturn.backward")
                        Text(L("Return to session")).fontWeight(.semibold)
                        Spacer()
                        Text(target.displayName).lineLimit(1).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.glass(.regular.tint(theme.soft.opacity(0.22))))
                .controlSize(.large).padding(.horizontal, 16).padding(.vertical, 6)
                .accessibilityIdentifier("session.return")
            } else if let target = model.library.computer(model.session.recovery?.target) {
                HStack(spacing: 8) {
                    Button {
                        guard phase == .active, model.session.recovery?.target == target.id else { return }
                        if model.section == .settings || model.section == .tailscale { model.navigate(.recent) }
                        model.connect(target.id)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(String(format: L("Reconnect to %@"), target.displayName))
                                    .fontWeight(.semibold).lineLimit(2)
                                Text(model.session.problem == .ended ? L("Session ended in the background.")
                                     : model.session.problem?.message ?? "")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "arrow.clockwise") }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.glass(.regular.tint(theme.soft.opacity(0.22))))
                    .buttonBorderShape(.roundedRectangle(radius: 18))
                    .accessibilityIdentifier("session.reconnect")
                    Button {
                        model.clipboardMarker = nil
                        model.session.finish(nil)
                    } label: { Image(systemName: "xmark") }
                        .buttonStyle(.glass).accessibilityLabel(L("Dismiss"))
                        .accessibilityIdentifier("session.reconnect.dismiss")
                }
                .controlSize(.large).padding(.horizontal, 16).padding(.vertical, 6)
                .disabled(phase != .active || model.pairingByCode)
            }
            if model.storageError {
                Text(L("Saved data couldn’t be read. It is preserved. Changes won’t be saved."))
                    .font(.callout).padding(.horizontal)
            }
        }
    }

    private func toggleDemo() {
        guard model.canToggleDemo else { return }
        if model.demo && model.needsQuitConfirmation { confirmExit = true } else { switchMode() }
    }

    private func switchMode() {
        guard model.canToggleDemo else { return }
        model.shutdown()
        store.model = model.demo ? Workspace() : Workspace(demoAt: .now, appearance: model.appearance,
            language: model.language, colorTheme: model.colorTheme, frostedBackground: model.frostedBackground)
    }
}

struct FittedPanel<Content: View, Actions: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions
    @State private var contentHeight: CGFloat = 0
    @State private var actionHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                content
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 8)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .frame(idealHeight: contentHeight > 0 ? contentHeight : nil)
            HStack(spacing: 12) { actions }
                .buttonStyle(.glass).buttonSizing(.flexible).controlSize(.large)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { actionHeight = $0 }
        }
        .background(Mist())
        .presentationSizing(.form.fitted(horizontal: false, vertical: true))
        .presentationDetents(contentHeight > 0 && actionHeight > 0 ? [.height(contentHeight + actionHeight)] : [.medium])
        .presentationDragIndicator(.visible)
    }
}

private struct PastePermissionGuide: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var feedback: String?
    private func report(_ message: String) {
        feedback = message
        AccessibilityNotification.Announcement(message).post()
    }

    var body: some View {
        FittedPanel {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Allow pasting without asking?")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(L("In Settings → Apps → Fommi → Paste from Other Apps, choose Allow. You can change this anytime."))
                Divider()
                Text(L("Don’t see the option?")).font(.headline)
                Text(L("Copy non-sensitive text in another app, then test here. The system may ask to paste once. This test won’t save or send the text."))
                    .font(.callout)
                Button(L("Test paste")) {
                    report(UIPasteboard.general.fommiText == nil
                        ? L("No text read. Copy plain text or check your paste setting.")
                        : L("Paste worked this time. Choose Allow in Settings to stop future prompts."))
                }.buttonStyle(.glass).controlSize(.large)
                if let feedback {
                    Text(feedback).font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            Button(L("Cancel"), role: .cancel) { dismiss() }
            Button(L("Open Settings")) {
                let fallback = L("Open Settings manually and follow the path above.")
                guard let settings = URL(string: UIApplication.openSettingsURLString) else { return report(fallback) }
                openURL(settings) { opened in
                    if opened { dismiss() }
                    else { report(fallback) }
                }
            }.buttonStyle(PrimaryButton(wide: true))
        }
    }
}

private struct ControllerSettings: View {
    @Bindable var model: Workspace
    let toggleDemo: () -> Void
    @State private var clearing = false
    @State private var showingPasteGuide = false

    var body: some View {
        List {
            Section {
                AppearancePicker(selection: $model.appearance)
                ColorThemeSetting(selection: $model.colorTheme, demo: model.demo)
                    .listRowInsets(.vertical, 6)
                if !model.demo { AppIconSetting().listRowInsets(.vertical, 6) }
                FrostSetting(enabled: $model.frostedBackground).listRowInsets(.vertical, 6)
                LanguagePicker(selection: $model.language)
            } header: {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L("Settings")).font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(Color(uiColor: .label)).accessibilityAddTraits(.isHeader)
                    if !model.demo && model.identityExpiring {
                        Label(L("This device’s identity expires soon or has expired. You’ll need to pair again after renewal."), systemImage: "exclamationmark.triangle")
                            .textCase(nil)
                    }
                    Text(L("Personalization"))
                }
            }
            Section {
                SettingsLink(title: L("Controls"), icon: "hand.tap") { model.panel = .controls }
                    .accessibilityIdentifier("settings.controls").listRowInsets(.vertical, 6)
                SettingsLink(title: L("Default picture settings"), icon: "slider.horizontal.3") {
                    model.panel = .picture(nil)
                }.accessibilityIdentifier("settings.picture").listRowInsets(.vertical, 6)
                TransportSetting(mode: $model.transportMode)
            } header: {
                Text(L("Session settings"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(TransportSetting.explanation).fixedSize(horizontal: false, vertical: true)
                    Label(L("Controller only"), systemImage: "iphone.and.arrow.forward")
                        .font(.footnote.weight(.semibold))
                    Text(L("This device can control a computer. It can’t share its own screen."))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !model.demo {
                Section {
                    Toggle(isOn: $model.clipboardEnabled) {
                        SettingLabel(title: L("Send new copies to Mac"), icon: "doc.on.clipboard")
                    }.accessibilityIdentifier("settings.clipboard")
                    SettingsLink(title: L("Paste from other apps"), icon: "arrow.up.forward.app") {
                        showingPasteGuide = true
                    }.listRowInsets(.vertical, 6)
                } header: {
                    Text(L("Clipboard"))
                } footer: {
                    Text(L("New copies of plain text (up to 4 KB) replace the Mac clipboard during control. After switching apps, return to the same Mac within 60 seconds to share the latest copy. Avoid copying passwords or codes. Enable receiving on the Mac first."))
                }
            }
            Section {
                Button(role: .destructive) { clearing = true } label: {
                    Label(L("Clear recent connections…"), systemImage: "clock.arrow.circlepath")
                }.disabled(model.library.recent.isEmpty)
                if !model.demo { SnapshotSetting(snapshots: model.snapshots).listRowInsets(.vertical, 6) }
            } header: {
                Text(L("History"))
            } footer: {
                if !model.demo { Text(SnapshotSetting.explanation).fixedSize(horizontal: false, vertical: true) }
            }
            if !model.demo, let lock = model.appLock { AppLockSetting(lock: lock) }
            Section {
                Button(action: toggleDemo) {
                    Label(model.demo ? L("Exit Demo") : L("Open Demo"), systemImage: "play.rectangle")
                }
                .accessibilityIdentifier("settings.demo")
                .disabled(!model.canToggleDemo)
                if model.demo && model.session.target == nil {
                    Toggle(L("Wait for demo approval"), isOn: Binding(get: { model.waitInDemo },
                                                                    set: { model.waitInDemo = $0 }))
                }
            } header: {
                Text(L("Demo"))
            } footer: {
                Text(L("Demo uses a separate, temporary library. Its sample desktops cannot control a computer."))
            }
        }
        .environment(\.defaultMinListRowHeight, 56)
        .listStyle(.insetGrouped).listSectionSpacing(22).textCase(nil)
        .scrollContentBackground(.hidden).pageArrival(SectionID.settings).background(Mist())
        .sheet(isPresented: $showingPasteGuide) { PastePermissionGuide() }
        .alert(L("Clear recent connections?"), isPresented: $clearing) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Clear"), role: .destructive) { model.library.clearRecents() }
        } message: { Text(model.snapshots.enabled
                ? L("Recent connections and saved snapshots will be cleared. Computers, favorites and preferences will be kept.")
                : L("Computers, favorites and preferences will be kept.")) }
    }
}
