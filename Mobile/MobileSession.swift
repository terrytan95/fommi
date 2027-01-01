import Combine
import GameController
import SwiftUI
import UIKit

extension UIPasteboard {
    @MainActor var fommiText: String? {
        guard UIApplication.shared.applicationState == .active, numberOfItems == 1, hasStrings,
              !contains(pasteboardTypes: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"])
        else { return nil }
        return string
    }
}

// Scope rotation to the window hosting this canvas, including when another display is attached.
private struct LandscapeRequest: UIViewRepresentable {
    final class Anchor: UIView {
        private weak var scene: UIWindowScene?
        private var original: UIInterfaceOrientationMask?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window?.windowScene !== scene else { return }
            if let original { scene?.requestGeometryUpdate(.iOS(interfaceOrientations: original)) }
            original = nil
            scene = window?.windowScene
            guard let scene else { return }
            let orientation = scene.effectiveGeometry.interfaceOrientation
            guard orientation.isPortrait else { return }
            original = orientation == .portrait ? .portrait : .portraitUpsideDown
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { [weak self] _ in
                // Split-view windows can refuse rotation. Keep fullscreen usable in place.
                self?.original = nil
            }
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) {}
}

// Reuse the decoded picture. Navigating this overview never sends a pointer event.
private struct PictureOverview: View {
    let session: Session

    var body: some View {
        let transform = session.transform
        if transform.canPan, session.phase == .connected, let frame = session.media.currentDisplay(at: .now) {
            let size = CGSize(width: min(112, 86 * session.frameAspect), height: min(86, 112 / session.frameAspect))
            let corner = transform.imagePoint(.zero)
            let scale = transform.magnification
            let center = transform.imagePoint(.init(x: 0.5, y: 0.5))
            let position = scale.width > scale.height ? center.x : center.y
            VideoSurface(frame: frame, cursor: nil, reportsPresentation: false)
                .frame(width: size.width, height: size.height)
                .overlay(.black.opacity(0.28))
                .overlay(alignment: .topLeading) {
                    Rectangle().strokeBorder(.white, lineWidth: 2)
                        .background(.white.opacity(0.12))
                        .frame(width: size.width / scale.width, height: size.height / scale.height)
                        .offset(x: corner.x * size.width, y: corner.y * size.height)
                }
                .clipShape(.rect(cornerRadius: 4))
                .padding(4).background(.black.opacity(0.78), in: .rect(cornerRadius: 8))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    session.blur()
                    session.transform.center(on: .init(
                        x: (event.location.x - max(4, (44 - size.width) / 2)) / size.width,
                        y: (event.location.y - max(4, (44 - size.height) / 2)) / size.height))
                })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Picture overview"))
                .accessibilityValue(Text(Double(position), format: .percent.precision(.fractionLength(0))))
                .accessibilityHint(L("Drag to move around the desktop."))
                .accessibilityIdentifier("session.overview")
                .accessibilityAdjustableAction { direction in
                    session.blur()
                    let step: CGFloat = direction == .increment ? -0.5 : 0.5
                    session.transform.pan(by: scale.width > scale.height
                        ? CGPoint(x: step, y: 0) : CGPoint(x: 0, y: step))
                }
                .privacySensitive()
        }
    }
}

struct MobileSession: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    @Environment(\.scenePhase) private var phase
    @ScaledMetric(relativeTo: .body) private var toolWidth: CGFloat = 44
    @State private var hardwareKeyboard = GCKeyboard.coalesced != nil
    @State private var pendingCopy: Int?
    private var readyCopy: Int? {
        clipboardSession == nil || model.session.clipboardState == .sending ? nil : pendingCopy
    }
    private var clipboardSession: StreamKey? {
        phase == .active ? model.automaticClipboardSession : nil
    }

    private func shareCopy(starting: Bool) {
        guard let key = clipboardSession, UIApplication.shared.applicationState == .active else { return }
        let board = UIPasteboard.general
        let count = board.changeCount
        guard model.session.media.currentDisplay(at: .now) != nil, model.session.clipboardState != .sending,
              model.newCopy(count, starting: starting), let text = board.fommiText,
              clipboardSession == key, board.changeCount == count,
              UIApplication.shared.applicationState == .active else { return }
        model.viewer?.sendClipboard(text)
    }
    private var deviceChanges: some Publisher<Notification, Never> {
        let events: [Notification.Name] = [.GCKeyboardDidConnect, .GCKeyboardDidDisconnect,
                                         .GCMouseDidConnect, .GCMouseDidDisconnect]
        return Publishers.MergeMany(events.map { NotificationCenter.default.publisher(for: $0) })
            .receive(on: RunLoop.main)
    }

    var body: some View {
        Group {
            if fullScreen && !external {
                immersiveCanvas
                    .background { LandscapeRequest().allowsHitTesting(false) }
            } else {
                normalCanvas
            }
        }
        .statusBarHidden(fullScreen)
        .onChange(of: clipboardSession, initial: true) { _, key in
            pendingCopy = nil
            if key != nil { shareCopy(starting: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { note in
            guard clipboardSession != nil, let board = note.object as? UIPasteboard,
                  board === UIPasteboard.general else { return }
            pendingCopy = board.changeCount
        }
        .task(id: readyCopy) {
            guard let count = readyCopy, let key = clipboardSession else { return }
            if let deadline = model.session.nextClipboardWrite {
                try? await Task.sleep(until: deadline, clock: .continuous)
            }
            guard !Task.isCancelled, clipboardSession == key, readyCopy == count else { return }
            pendingCopy = nil
            shareCopy(starting: false)
        }
        .persistentSystemOverlays(fullScreen ? .hidden : .automatic)
        .onChange(of: external) { _, _ in setFullScreen(false) }
        .onChange(of: model.session.key?.attempt) { _, _ in setFullScreen(false) }
        .onDisappear { if fullScreen { setFullScreen(false) } }
        .sheet(isPresented: Binding(get: { fullScreen && model.pictureOpen },
                                     set: { if !$0 { model.pictureOpen = false } })) {
            ScrollView { SessionPicture(model: model).padding(20) }
                .background(Mist())
                .presentationDetents([.height(610), .large])
                .presentationDragIndicator(.visible)
        }
        .onReceive(deviceChanges) { _ in
            model.session.blur()
            hardwareKeyboard = GCKeyboard.coalesced != nil
        }
        .onChange(of: phase) { _, value in
            if value == .active { hardwareKeyboard = GCKeyboard.coalesced != nil }
        }
        .onChange(of: model.session.editingText) { _, editing in
            guard editing, model.pendingSwitch == nil, phase == .active, !hardwareKeyboard, model.controls.keyboardForText,
                  model.session.canControl, model.panel == nil, !(fullScreen && model.pictureOpen) else { return }
            model.panel = .keyboard
            model.automaticKeyboard = true
        }
    }

    @State private var fullScreen = false
    @State private var fill = false
    @State private var collapsed = false
    @State private var toolbarBelow = false
    private var externalID: UUID? { ControllerStore.shared.presentedID }
    private var external: Bool { externalID != nil }

    private func setFullScreen(_ value: Bool) {
        guard value != fullScreen else { return }
        model.session.blur()
        model.pictureOpen = false
        model.session.transform = PictureTransform()
        fill = false
        collapsed = false
        fullScreen = value
    }

    private var immersiveCanvas: some View {
        GeometryReader { proxy in
            // Use the same full window and rotation for the video, touch surface and tools.
            let safe = proxy.safeAreaInsets
            let width = proxy.size.width + safe.leading + safe.trailing
            let height = proxy.size.height + safe.top + safe.bottom
            let turn = height > width
            let inset = turn ? EdgeInsets(top: safe.trailing, leading: safe.top,
                                          bottom: safe.leading, trailing: safe.bottom) : safe
            ZStack {
                SessionCanvas(model: model, fill: fill, inputSuspended: model.pictureOpen)
                    .environment(\.fullScreenPicture, true)
                    .accessibilityIdentifier("session.fullscreen.canvas")
                    .privacySensitive()
                    .padding(fill ? EdgeInsets() : inset)
                ZStack {
                    VStack {
                        if toolbarBelow { Spacer() }
                        HStack(alignment: .center, spacing: 5) {
                            if model.demo { DemoTag() }
                            Spacer(minLength: 0)
                            floatingTools
                        }
                        if !toolbarBelow { Spacer() }
                    }.padding(.horizontal, 10).padding(.vertical, 6)
                    if !collapsed && !model.pictureOpen {
                        PictureOverview(session: model.session)
                            .padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity,
                                   alignment: toolbarBelow ? .topLeading : .bottomLeading)
                    }
                }
                .padding(inset)
                .animateLayout(toolbarBelow)
            }
            .frame(width: turn ? height : width, height: turn ? width : height)
            .rotationEffect(.degrees(turn ? 90 : 0))
            .position(x: width / 2 - safe.leading, y: height / 2 - safe.top)
        }
        .ignoresSafeArea(.keyboard)
        .background(Color.black.ignoresSafeArea())
        .accessibilityAction(.escape) { setFullScreen(false) }
    }

    private var floatingTools: some View {
        HStack(spacing: 9) {
            if !collapsed {
                Button { setFullScreen(false) } label: {
                    Label(L("Exit full screen"), systemImage: "arrow.down.right.and.arrow.up.left")
                        .sessionTool(floating: true)
                }.accessibilityIdentifier("session.exitFullscreen")
                Button {
                    model.session.blur()
                    model.session.transform = PictureTransform()
                    fill.toggle()
                } label: {
                    Label(fill ? L("Fit picture") : L("Fill screen"), systemImage: fill ? "aspectratio" : "arrow.up.left.and.arrow.down.right")
                        .sessionTool(floating: true)
                }
                .accessibilityIdentifier(fill ? "session.fit" : "session.fill")
                .accessibilityHint(fill ? L("Drag the overview to see the edges.") : "")
                if model.session.canControl {
                    keyboardButton(floating: true)
                }
                Menu {
                    if let files = model.session.files {
                        FileButton(model: model, files: files)
                    }
                    Button { model.session.blur(); model.pictureOpen = true } label: {
                        Label(L("Picture"), systemImage: "slider.horizontal.3")
                    }.accessibilityIdentifier("session.fullscreen.picture")
                    Button { model.session.blur(); model.panel = .controls } label: {
                        Label(L("Controls"), systemImage: "hand.tap")
                    }
                    if model.session.canControl {
                        if hardwareKeyboard && model.controls.showEscape {
                            Button(L("Escape key")) { model.sendControlKeys(RemoteInput.chord(41)) }
                        }
                        Button { model.session.blur(); model.panel = .voice } label: {
                            Label(L("Voice button"), systemImage: "mic")
                        }
                    }
                    Button { toolbarBelow.toggle() } label: {
                        Label(toolbarBelow ? L("Move toolbar up") : L("Move toolbar down"),
                              systemImage: toolbarBelow ? "arrow.up" : "arrow.down")
                    }
                    Divider()
                    if model.library.computers.count > 1, let current = model.library.computer(model.session.target) {
                        Menu {
                            ComputerSwitcher(model: model, current: current)
                        } label: {
                            Label(L("Switch computer"), systemImage: "arrow.left.arrow.right")
                        }
                    }
                    Button { model.navigate(.all) } label: {
                        Label(L("Computers"), systemImage: "desktopcomputer")
                    }
                    Button(role: .destructive) { model.disconnect() } label: {
                        Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } label: {
                    Label(L("More actions"), systemImage: model.session.files?.phase == .incoming ? "arrow.down.doc.fill" : "ellipsis")
                        .sessionTool(floating: true)
                }
                .accessibilityIdentifier("session.fullscreen.more")
            }
            Button { collapsed.toggle() } label: {
                Label(collapsed ? L("Show toolbar") : L("Hide toolbar"),
                      systemImage: collapsed ? "chevron.left" : "chevron.right")
                    .sessionTool(floating: true)
            }.accessibilityIdentifier("session.toolbar")
        }
        .font(.body.weight(.semibold))
        .labelStyle(.iconOnly)
        .buttonStyle(PressFeedback())
        .animateLayout(collapsed)
        .pageArrival(model.session.target)
    }

    private func keyboardButton(floating: Bool) -> some View {
        Button { model.session.blur(); model.panel = .keyboard } label: {
            Label(L("Keyboard"), systemImage: "keyboard").labelStyle(.iconOnly)
                .sessionTool(floating: floating)
        }.accessibilityIdentifier("session.keyboard")
    }

    private var normalCanvas: some View {
        GeometryReader { proxy in
            let portrait = proxy.size.height > proxy.size.width
            VStack(spacing: 0) {
                if !portrait && proxy.size.height < 485 {
                    HStack(spacing: 12) {
                        identity(portrait: portrait)
                        actionRow(compact: true).layoutPriority(1)
                    }.padding(.horizontal, 12).padding(.vertical, 6)
                } else {
                    identity(portrait: portrait).padding(.horizontal, 16).padding(.vertical, 8)
                    actionRow(compact: false)
                        .padding(.horizontal, 8).padding(.bottom, 14)
                }
                if let externalID {
                    externalPad(externalID)
                    if model.pictureOpen { ScrollView { SessionPicture(model: model).padding(14) } }
                } else if portrait {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            SessionCanvas(model: model)
                                .accessibilityIdentifier("session.canvas")
                                .aspectRatio(model.session.frameAspect, contentMode: .fit).clipShape(.rect(cornerRadius: 16))
                            if model.pictureOpen { SessionPicture(model: model).frame(maxWidth: 620).frame(maxWidth: .infinity) }
                            else {
                                Label(L("Rotate for a larger picture"), systemImage: "rotate.right")
                                    .font(.headline)
                                Text(model.demo ? L("The demo picture stays on this device. Touch and keyboard input are not forwarded.") :
                                        model.session.canControl ? model.controls.touch == .direct ? L("Tap where you want to click. Slide one finger to drag.") :
                                        L("Slide to move the pointer. Tap to click at the pointer. Use two fingers to scroll.") :
                                        L("The host allowed viewing only."))
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }.padding(16)
                    }.scrollDisabled(model.session.canControl && !model.pictureOpen)
                } else {
                    HStack(spacing: 0) {
                        SessionCanvas(model: model).accessibilityIdentifier("session.canvas")
                        if model.pictureOpen {
                            Divider()
                            ScrollView { SessionPicture(model: model).padding(16) }
                                .frame(width: min(340, proxy.size.width * 0.46))
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }.frame(maxHeight: .infinity)
                }
            }
        }
        .animateLayout(model.pictureOpen)
        .background(Mist())
    }

    private func externalPad(_ displayID: UUID) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 25).fill(theme.soft.opacity(0.09))
            VStack(spacing: 10) {
                Image(systemName: "display").font(.title)
                Text(L("Picture on external display")).font(.headline)
                Text(model.session.canControl ? L("Slide to move the pointer. Tap to click at the pointer. Use two fingers to scroll.") :
                        L("The host allowed viewing only.")).foregroundStyle(.secondary)
            }.padding().multilineTextAlignment(.center).allowsHitTesting(false)
            if model.session.canControl { RemoteSurface(model: model, displayID: displayID) }
        }
        .overlay(alignment: .bottomTrailing) { ResetZoom(session: model.session) }
        .padding(12).accessibilityIdentifier("session.externalPad")
    }

    private func identity(portrait: Bool) -> some View {
        HStack(spacing: 9) {
            if let target = model.library.computer(model.session.target) {
                if model.library.computers.count > 1 {
                    Menu {
                        ComputerSwitcher(model: model, current: target)
                    } label: {
                        DeviceArt(kind: target.kind, width: 42)
                            .frame(width: 44, height: 44)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "chevron.down.circle.fill")
                                    .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                            }
                    }
                    .accessibilityLabel(L("Switch computer"))
                    .accessibilityValue(target.displayName)
                    .accessibilityIdentifier("session.switch")
                } else {
                    DeviceArt(kind: target.kind, width: 42)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(target.displayName).font(.headline).lineLimit(1)
                        .accessibilityIdentifier(portrait ? "session.portrait" : "session.landscape")
                    Text(model.session.phase.title + " · " + (model.session.canControl ? L("Control allowed") : L("View only"))).font(.caption)
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let files = model.session.files {
                FileButton(model: model, files: files).labelStyle(.iconOnly).controlSize(.large).buttonStyle(.glass)
            }
            if model.demo { DemoTag() }
        }
    }

    private func actionRow(compact: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            if !compact {
                HStack(spacing: 12) { actions(titled: true) }
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: true, vertical: false)
            }
            HStack(spacing: 10) { actions(titled: false) }
                .labelStyle(.iconOnly).fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 8) { actions(titled: false) }
                .labelStyle(.iconOnly).fixedSize(horizontal: true, vertical: false)
            // Keep Disconnect in view on narrow phones with a hardware Escape key.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(90, toolWidth)), spacing: 10)],
                      spacing: 8) { actions(titled: false) }
                .labelStyle(.iconOnly).frame(width: 206)
        }
        .font(.body.weight(.medium)).buttonStyle(PressFeedback())
        .pageArrival(model.session.target)
    }

    @ViewBuilder private func actions(titled: Bool) -> some View {
        Group {
            if !external {
                Button { setFullScreen(true) } label: {
                    Label(L("Full screen"), systemImage: "arrow.up.left.and.arrow.down.right")
                        .labelStyle(.iconOnly).sessionTool()
                }.accessibilityIdentifier("session.fullscreen")
            }
            Button { model.navigate(.all) } label: {
                Label(L("Computers"), systemImage: "desktopcomputer").sessionTool(titled: titled)
            }.accessibilityIdentifier("session.computers")
            Button { model.session.blur(); model.pictureOpen.toggle() } label: {
                Label(L("Picture"), systemImage: "slider.horizontal.3")
                    .sessionTool(titled: titled, selected: model.pictureOpen)
            }.accessibilityIdentifier("session.picture")
                .accessibilityAddTraits(model.pictureOpen ? .isSelected : [])
            Button { model.session.blur(); model.panel = .controls } label: {
                Label(L("Controls"), systemImage: "hand.tap").sessionTool(titled: titled)
            }.accessibilityIdentifier("session.controls")
            if model.session.canControl {
                if hardwareKeyboard && model.controls.showEscape {
                    Button { model.sendControlKeys(RemoteInput.chord(41)) } label: {
                        Text("Esc").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5).sessionTool()
                    }.accessibilityLabel(L("Escape key"))
                }
                Button { model.session.blur(); model.panel = .voice } label: {
                    Label(L("Voice button"), systemImage: "mic").labelStyle(.iconOnly).sessionTool()
                }.accessibilityIdentifier("session.voice")
                keyboardButton(floating: false)
            }
            if model.demo, let key = model.session.key {
                Menu {
                    if model.session.phase == .connected {
                        Button(L("Pause picture")) { model.session.invalidate(key, reason: .paused) }
                        Button(L("Show reconnecting")) { model.session.invalidate(key, reason: .reconnecting) }
                        Button(L("Revoke sharing")) { model.session.invalidate(key, reason: .revoked) }
                    } else {
                        Button(L("Resume demo")) { model.deliverDemoFrame() }
                    }
                    Button(L("Simulate session loss")) { model.disconnect(.lost) }
                } label: {
                    Label(L("Demo options"), systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                        .sessionTool()
                }.accessibilityIdentifier("session.options")
            }
            Button(role: .destructive) { model.disconnect() } label: {
                Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right")
                    .sessionTool(titled: titled, destructive: true)
            }.accessibilityIdentifier("session.disconnect")
        }
    }
}
