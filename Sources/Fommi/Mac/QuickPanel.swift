import AppKit
import SwiftUI

struct WindowGlass: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let glass = NSVisualEffectView()
        glass.material = material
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
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                ScrollView { content }
            }
            .frame(maxHeight: 496)
            .pageArrival(model.session.established)
        }
        .font(.system(size: 14))
        .padding(18).frame(width: 348).fixedSize(horizontal: false, vertical: true)
        .background {
            if reduceTransparency {
                Color(nsColor: NSColor.windowBackgroundColor.withAlphaComponent(1)).ignoresSafeArea()
            } else {
                WindowGlass(material: .popover)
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

    @ViewBuilder private var content: some View {
        if model.session.established, let target = model.library.computer(model.session.target) {
            peek(target)
        } else {
            quickList
        }
    }

    private var quickList: some View {
        let items = model.library.quickList(showing: model.session.pending)
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("Computers")).font(.headline).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            if items.isEmpty {
                Text(model.setup != nil ? L("Finish setup or choose Set up later.") :
                        L("Favorites and recent connections will appear here."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(model.setup != nil ? L("Continue setup") : L("All devices")) {
                    if model.setup == nil { model.navigate(.all) }
                    app.showWindow()
                }.buttonStyle(PrimaryButton(wide: true))
            }
            ForEach(items) { computer in
                Button {
                    if model.session.pending == computer.id { model.disconnect(.cancelled); return }
                    model.navigate(.all)
                    model.connect(computer.id)
                    app.showWindow()
                } label: {
                    HStack(spacing: 14) {
                        DeviceArt(kind: computer.kind, width: 42)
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
                .buttonStyle(PressFeedback())
                .help(computer.displayName)
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label(L("This Mac"), systemImage: "laptopcomputer").font(.headline)
                    Spacer()
                    Text(model.sharingStatus).foregroundStyle(.secondary).font(.callout)
                }
                SharingControls(model: model).controlSize(.small)
            }
            .padding(12).background(.primary.opacity(0.05), in: .rect(cornerRadius: 16))
            Incoming(model: model, openWindow: app.showWindow)
            HStack(spacing: 10) {
                Button { openHome() } label: {
                    Label(L("Open Fommi"), systemImage: "arrow.up.right.square")
                }.keyboardShortcut("0").buttonStyle(.glassProminent).tint(theme.strong)
                Button(L("Quit Fommi")) { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .controlSize(.large).buttonSizing(.flexible)
        }
    }

    private func peek(_ computer: Computer) -> some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.9)
                    if model.session.previewVisible, let image = model.session.preview {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                        if !model.demo && model.session.live {
                            Text(L("Live")).padding(7).background(.regularMaterial, in: .capsule).padding(8)
                        }
                    } else {
                        Text(model.session.phase == .connected ? L("Preview unavailable") : model.session.phase.title)
                            .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.frame(width: 312, height: 176)
                    .accessibilityLabel(model.demo ? L("Demo desktop · View only") : L("Session picture"))
                HStack(spacing: 10) {
                    DeviceArt(kind: computer.kind, width: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(computer.displayName).font(.headline).lineLimit(1).help(computer.displayName)
                        ConnectionLabel(model: model, computer: computer, dot: true).font(.callout)
                    }
                    Spacer(minLength: 0)
                    Text(model.session.canControl ? L("Control allowed") : L("View only"))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(.primary.opacity(0.06), in: .capsule)
                }.padding(12)
            }
            .background(theme.soft.opacity(0.13))
            .clipShape(.rect(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.10)))

            HStack(spacing: 10) {
                Button { model.openSession(); app.showWindow() } label: {
                    Label(L("Open session"), systemImage: "arrow.up.right")
                }.buttonStyle(PrimaryButton(wide: true))
                Button(role: .destructive) { model.disconnect() } label: {
                    Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right")
                        .foregroundStyle(.red)
                }.controlSize(.large)
            }
            Incoming(model: model, openWindow: app.showWindow)
            HStack(spacing: 8) {
                tool(L("Picture settings"), "slider.horizontal.3") {
                    model.openSession(picture: true)
                    app.showWindow()
                }
                tool(L("Switch computer"), "desktopcomputer") {
                    if model.library.computers.count > 1 {
                        model.openSession()
                        model.session.blur()
                        model.drawerOpen = true
                    } else { model.navigate(.all) }
                    app.showWindow()
                }
                tool(L("Open Fommi"), "house") { openHome() }
            }
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption.weight(.medium)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.9).padding(.horizontal, 6)
            }
            .frame(maxWidth: .infinity, minHeight: 59)
            .contentShape(.rect(cornerRadius: 16))
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(PressFeedback())
        .accessibilityLabel(title)
    }

    private func openHome() {
        if model.setup == nil { model.navigate(.recent) }
        app.showWindow()
    }
}
