import Combine
import GameController
import SwiftUI

// Reuse the decoded picture. Navigating this overview never sends a pointer event.
private struct PictureOverview: View {
    let session: Session

    var body: some View {
        let transform = session.transform
        if transform.canPan, session.phase == .connected, let frame = session.media.current(at: .now) {
            let size = CGSize(width: min(112, 86 * session.frameAspect), height: min(86, 112 / session.frameAspect))
            let corner = transform.imagePoint(.zero)
            let scale = transform.magnification
            let center = transform.imagePoint(.init(x: 0.5, y: 0.5))
            let position = scale.width > scale.height ? center.x : center.y
            Image(decorative: frame, scale: 1)
                .resizable().frame(width: size.width, height: size.height)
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
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var hardwareKeyboard = GCKeyboard.coalesced != nil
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
            } else {
                normalCanvas
            }
        }
        .statusBarHidden(fullScreen)
        .persistentSystemOverlays(fullScreen ? .hidden : .automatic)
        .onChange(of: external) { _, _ in setFullScreen(false) }
        .onChange(of: model.session.key) { _, _ in setFullScreen(false) }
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
            guard editing, phase == .active, !hardwareKeyboard, model.controls.keyboardForText,
                  model.session.canControl, model.panel == nil, !(fullScreen && model.pictureOpen) else { return }
            model.panel = .keyboard
            model.automaticKeyboard = true
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.pictureOpen)
    }

    @State private var fullScreen = false
    @State private var fill = true
    @State private var collapsed = false
    @State private var toolbarBelow = false
    private var external: Bool { ExternalDisplay.shared.presenting && model.controls.externalDisplay }

    private func setFullScreen(_ value: Bool) {
        guard value != fullScreen else { return }
        model.session.blur()
        model.pictureOpen = false
        model.session.transform = PictureTransform()
        collapsed = false
        fullScreen = value
    }

    private var immersiveCanvas: some View {
        ZStack {
            SessionCanvas(model: model, fill: fill, inputSuspended: model.pictureOpen)
                .ignoresSafeArea(.container)
                .accessibilityIdentifier("session.fullscreen.canvas")
                .privacySensitive()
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
        .background(Color.black.ignoresSafeArea())
        .accessibilityAction(.escape) { setFullScreen(false) }
    }

    private var floatingTools: some View {
        HStack(spacing: 0) {
            if !collapsed {
                Button { setFullScreen(false) } label: {
                    Label(L("Exit full screen"), systemImage: "arrow.down.right.and.arrow.up.left")
                        .frame(width: 44, height: 44)
                }.accessibilityIdentifier("session.exitFullscreen")
                Button {
                    model.session.blur()
                    model.session.transform = PictureTransform()
                    fill.toggle()
                } label: {
                    Label(fill ? L("Fit picture") : L("Fill screen"), systemImage: fill ? "aspectratio" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44, height: 44)
                }
                .accessibilityIdentifier(fill ? "session.fit" : "session.fill")
                .accessibilityHint(fill ? L("Drag the overview to see the edges.") : "")
                if model.session.canControl {
                    keyboardButton
                }
                Menu {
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
                    Button { model.navigate(.all) } label: {
                        Label(L("Computers"), systemImage: "desktopcomputer")
                    }
                    Button(role: .destructive) { model.disconnect() } label: {
                        Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } label: {
                    Label(L("More actions"), systemImage: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityIdentifier("session.fullscreen.more")
            }
            Button { collapsed.toggle() } label: {
                Label(collapsed ? L("Show toolbar") : L("Hide toolbar"),
                      systemImage: collapsed ? "chevron.left" : "chevron.right")
                    .frame(width: 44, height: 44)
            }.accessibilityIdentifier("session.toolbar")
        }
        .font(.system(size: 17, weight: .semibold))
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .tint(.white)
        .background(.black.opacity(solid ? 1 : 0.78), in: .capsule)
        .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }

    private var keyboardButton: some View {
        Button { model.session.blur(); model.panel = .keyboard } label: {
            Label(L("Keyboard"), systemImage: "keyboard").frame(width: 44, height: 44)
        }.accessibilityIdentifier("session.keyboard")
    }

    private var normalCanvas: some View {
        GeometryReader { proxy in
            let portrait = proxy.size.height > proxy.size.width
            VStack(spacing: 0) {
                if !portrait && proxy.size.height < 485 {
                    HStack {
                        identity(portrait: portrait)
                        ViewThatFits(in: .horizontal) {
                            actions.labelStyle(.iconOnly).fixedSize(horizontal: true, vertical: false)
                            ScrollView(.horizontal, showsIndicators: false) { actions.labelStyle(.iconOnly) }
                        }.layoutPriority(1)
                    }.padding(.horizontal, 10)
                } else {
                    identity(portrait: portrait).padding(.horizontal, 16).padding(.vertical, 8)
                    ViewThatFits(in: .horizontal) {
                        actions.fixedSize(horizontal: true, vertical: false)
                        actions.labelStyle(.iconOnly).fixedSize(horizontal: true, vertical: false)
                        ScrollView(.horizontal, showsIndicators: false) { actions.labelStyle(.iconOnly) }
                    }
                    .padding(.horizontal, 15).controlGlass(solid, radius: 24).padding(.bottom, 12)
                }
                if external {
                    externalPad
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
                        }
                    }.frame(maxHeight: .infinity)
                }
            }
        }
        .background(Mist())
    }

    private var externalPad: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 25).fill(theme.soft.opacity(0.09))
            VStack(spacing: 10) {
                Image(systemName: "display").font(.title)
                Text(L("Picture on external display")).font(.headline)
                Text(model.session.canControl ? L("Slide to move the pointer. Tap to click at the pointer. Use two fingers to scroll.") :
                        L("The host allowed viewing only.")).foregroundStyle(.secondary)
            }.padding().multilineTextAlignment(.center).allowsHitTesting(false)
            if model.session.canControl { RemoteSurface(model: model, externalTrackpad: true) }
        }.padding(12).accessibilityIdentifier("session.externalPad")
    }

    private func identity(portrait: Bool) -> some View {
        HStack(spacing: 9) {
            if let target = model.library.computer(model.session.target) {
                DeviceArt(kind: target.kind, width: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(target.displayName).font(.headline).lineLimit(1)
                        .accessibilityIdentifier(portrait ? "session.portrait" : "session.landscape")
                    Text(model.session.phase.title + " · " + (model.session.canControl ? L("Control allowed") : L("View only"))).font(.caption)
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if model.demo { DemoTag() }
        }
    }

    private var actions: some View {
        HStack(spacing: 3) {
            if !external {
                Button { setFullScreen(true) } label: {
                    Label(L("Full screen"), systemImage: "arrow.up.left.and.arrow.down.right")
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }.accessibilityIdentifier("session.fullscreen")
            }
            Button { model.navigate(.all) } label: {
                Label(L("Computers"), systemImage: "desktopcomputer").frame(minWidth: 44, minHeight: 44)
            }.accessibilityIdentifier("session.computers")
            Button { model.session.blur(); model.pictureOpen.toggle() } label: {
                Label(L("Picture"), systemImage: "slider.horizontal.3")
                    .frame(minWidth: 44, minHeight: 44)
                    .background(theme.soft.opacity(model.pictureOpen ? 0.21 : 0), in: .capsule)
            }.accessibilityIdentifier("session.picture")
            Button { model.session.blur(); model.panel = .controls } label: {
                Label(L("Controls"), systemImage: "hand.tap").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }.accessibilityIdentifier("session.controls")
            if model.session.canControl {
                if hardwareKeyboard && model.controls.showEscape {
                    Button("Esc") { model.sendControlKeys(RemoteInput.chord(41)) }
                        .accessibilityLabel(L("Escape key")).frame(minWidth: 40, minHeight: 44)
                }
                Button { model.session.blur(); model.panel = .voice } label: {
                    Label(L("Voice button"), systemImage: "mic").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }.accessibilityIdentifier("session.voice")
                keyboardButton.labelStyle(.iconOnly)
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
                        .frame(minWidth: 44, minHeight: 44)
                }.accessibilityIdentifier("session.options")
            }
            Button(role: .destructive) { model.disconnect() } label: {
                Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right")
                    .frame(minWidth: 44, minHeight: 44)
            }.accessibilityIdentifier("session.disconnect")
        }.font(.subheadline.weight(.medium))
    }
}
