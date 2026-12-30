import SwiftUI

struct MobileSession: View {
    let model: Workspace
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                        actions.labelStyle(.iconOnly)
                    }
                    .padding(.horizontal, 15).controlGlass(solid, radius: 24).padding(.bottom, 12)
                }
                if portrait {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            SessionCanvas(model: model)
                                .aspectRatio(16.0 / 9, contentMode: .fit).clipShape(.rect(cornerRadius: 16))
                            if model.pictureOpen { SessionPicture(model: model) }
                            else {
                                Label(L("Rotate for a larger picture"), systemImage: "rotate.right")
                                    .font(.headline)
                                Text(model.demo ? L("The demo picture stays on this device. Touch and keyboard input are not forwarded.") :
                                        model.session.canControl ? L("Tap to click, hold for a right click, drag to move and use two fingers to scroll.") :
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.pictureOpen)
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
        HStack(spacing: 9) {
            Button { model.navigate(.all) } label: {
                Label(L("Computers"), systemImage: "desktopcomputer").frame(minWidth: 44, minHeight: 44)
            }.accessibilityIdentifier("session.computers")
            Button { model.session.blur(); model.pictureOpen.toggle() } label: {
                Label(L("Picture"), systemImage: "slider.horizontal.3")
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.mintLeaf.opacity(model.pictureOpen ? 0.21 : 0), in: .capsule)
            }.accessibilityIdentifier("session.picture")
            if model.session.canControl {
                Button { model.panel = .keyboard } label: {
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
