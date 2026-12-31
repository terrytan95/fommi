import AppKit
import SwiftUI

// Keep the material active when the status item opens over another app.
private struct PopoverGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        return glass
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct QuickPanel: View {
    @Environment(\.fommiTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: Workspace
    let app: FommiApp

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Mascot(size: 34)
                Text("Fommi").font(.system(size: 21, weight: .bold, design: .rounded))
                Spacer()
                if model.demo { DemoTag() }
                Button {
                    model.setup = nil
                    model.navigate(.settings)
                    app.showWindow()
                } label: { Image(systemName: "gearshape").font(.system(size: 17)) }
                    .actionStyle(circle: true).accessibilityLabel(L("Settings"))
            }
            if model.session.established, let target = model.library.computer(model.session.target) {
                peek(target)
            } else {
                quickList
            }
        }
        .font(.system(size: 14))
        .padding(18).frame(width: 348).fixedSize(horizontal: false, vertical: true)
        .background {
            if reduceTransparency {
                Color(nsColor: NSColor.windowBackgroundColor.withAlphaComponent(1)).ignoresSafeArea()
            } else {
                PopoverGlass()
                    .overlay {
                        // Keep secondary labels legible even over a bright window in dark mode.
                        LinearGradient(colors: scheme == .dark
                            ? [theme.ink.opacity(0.54), .black.opacity(0.43)]
                            : [theme.soft.opacity(0.10), .white.opacity(0.22), .clear],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .buttonStyle(.glass).buttonBorderShape(.capsule)
    }

    private var quickList: some View {
        let items = model.library.quickList(showing: model.session.pending)
        return VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text(L("Computers")).font(.headline).foregroundStyle(.secondary).padding(.top, 4)
            if items.isEmpty {
                Text(model.setup != nil ? L("Finish setup or choose Set up later.") :
                        L("Favorites and recent connections will appear here."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(model.setup != nil ? L("Continue setup") : L("All computers")) {
                    if model.setup == nil { model.navigate(.all) }
                    app.showWindow()
                }.buttonStyle(.glass).padding(.bottom, 6)
            }
            ForEach(items) { computer in
                Button {
                    if model.session.pending == computer.id { model.disconnect(.cancelled); return }
                    model.navigate(.all)
                    model.connect(computer.id)
                    app.showWindow()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: computer.kind == .mini ? "desktopcomputer" : computer.kind.symbol)
                            .font(.system(size: 21)).frame(width: 28)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(computer.displayName).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            ConnectionLabel(model: model, computer: computer, dot: true).font(.callout)
                        }
                        Spacer()
                        if model.session.pending == computer.id { Text(L("Cancel")) }
                        else { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal, 12).frame(minHeight: 54).contentShape(.rect)
                    .glassEffect(.regular.tint(model.selection == computer.id ? theme.soft.opacity(0.24) : nil)
                        .interactive(), in: .rect(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .help(computer.displayName)
            }
            Divider()
            HStack {
                Image(systemName: "laptopcomputer").font(.title2)
                Text(L("This Mac")).font(.headline)
                Spacer()
                Text(model.sharingStatus).foregroundStyle(.secondary).font(.callout)
            }
            SharingControls(model: model).controlSize(.small)
            Incoming(model: model, openWindow: app.showWindow)
            Divider()
            HStack(spacing: 10) {
                Button(L("Open Fommi")) { openHome() }.keyboardShortcut("0")
                Button(L("Quit Fommi")) { NSApp.terminate(nil) }.keyboardShortcut("q")
            }.buttonSizing(.flexible)
        }
    }

    private func peek(_ computer: Computer) -> some View {
        VStack(spacing: 13) {
            HStack(spacing: 10) {
                DeviceArt(kind: computer.kind, width: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(computer.displayName).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    ConnectionLabel(model: model, computer: computer, dot: true)
                }
                Spacer()
            }.padding(11).background(theme.soft.opacity(0.14), in: .rect(cornerRadius: 16))
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.9)
                if model.session.previewVisible, let image = model.session.preview {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                    if model.demo { DemoTag().padding(9) }
                    else if model.session.live {
                        Text(L("Live")).padding(7).background(.regularMaterial, in: .capsule).padding(8)
                    }
                } else {
                    Text(model.session.phase == .connected ? L("Preview unavailable") : model.session.phase.title)
                        .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(width: 312, height: 176).clipShape(.rect(cornerRadius: 14))
                .accessibilityLabel(model.demo ? L("Demo desktop · View only") : L("Session picture"))
            Button(L("Open session")) { model.openSession(); app.showWindow() }
                .buttonStyle(PrimaryButton(wide: true))
            Button(role: .destructive) { model.disconnect() } label: {
                Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right").foregroundStyle(.red)
            }.buttonSizing(.flexible)
            Incoming(model: model, openWindow: app.showWindow)
            Divider()
            Button {
                model.openSession(picture: true)
                app.showWindow()
            } label: {
                HStack {
                    Label(L("Picture settings"), systemImage: "slider.horizontal.3")
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }.contentShape(.rect)
            }
            Divider()
            HStack {
                Button { model.navigate(.all); app.showWindow() } label: {
                    Label(L("Switch computer"), systemImage: "desktopcomputer")
                }
                Spacer()
                Button { openHome() } label: {
                    Label(L("Open Fommi"), systemImage: "arrow.up.right.square")
                }
            }.font(.system(size: 13))
        }
    }

    private func openHome() {
        if model.setup == nil { model.navigate(.recent) }
        app.showWindow()
    }
}
