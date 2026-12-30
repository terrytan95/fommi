import Combine
import GameController
import SwiftUI

struct MobileSession: View {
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
        GeometryReader { proxy in
            let portrait = proxy.size.height > proxy.size.width
            VStack(spacing: 0) {
                if !portrait && proxy.size.height < 485 {
                    HStack {
                        identity(portrait: portrait)
                        Spacer(minLength: 4)
                        actions.labelStyle(.iconOnly)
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
                if ExternalDisplay.shared.presenting && model.controls.externalDisplay {
                    externalPad
                    if model.pictureOpen { ScrollView { SessionPicture(model: model).padding(14) } }
                } else if portrait {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            SessionCanvas(model: model)
                                .aspectRatio(16.0 / 9, contentMode: .fit).clipShape(.rect(cornerRadius: 16))
                            if model.pictureOpen { SessionPicture(model: model) }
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
                        SessionCanvas(model: model)
                        if model.pictureOpen {
                            Divider()
                            ScrollView { SessionPicture(model: model).padding(16) }
                                .frame(width: min(314, proxy.size.width * 0.46))
                        }
                    }.frame(maxHeight: .infinity)
                }
            }
        }
        .background(Mist())
        .onReceive(deviceChanges) { _ in
            model.session.blur()
            hardwareKeyboard = GCKeyboard.coalesced != nil
        }
        .onChange(of: phase) { _, value in
            if value == .active { hardwareKeyboard = GCKeyboard.coalesced != nil }
        }
        .onChange(of: model.session.editingText) { _, editing in
            guard editing, phase == .active, !hardwareKeyboard, model.controls.keyboardForText,
                  model.session.canControl, model.panel == nil else { return }
            model.panel = .keyboard
            model.automaticKeyboard = true
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.pictureOpen)
    }

    private var externalPad: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 25).fill(Color.mintLeaf.opacity(0.09))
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
            Button { model.navigate(.all) } label: {
                Label(L("Computers"), systemImage: "desktopcomputer").frame(minWidth: 44, minHeight: 44)
            }.accessibilityIdentifier("session.computers")
            Button { model.session.blur(); model.pictureOpen.toggle() } label: {
                Label(L("Picture"), systemImage: "slider.horizontal.3")
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.mintLeaf.opacity(model.pictureOpen ? 0.21 : 0), in: .capsule)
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
                Button { model.session.blur(); model.panel = .keyboard } label: {
                    Label(L("Keyboard"), systemImage: "keyboard").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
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
