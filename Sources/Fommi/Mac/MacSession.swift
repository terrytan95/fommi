import SwiftUI

struct MacSession: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let app: FommiApp
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var noMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 15) {
                Button { model.navigate(.all) } label: { Label(L("Computers"), systemImage: "desktopcomputer") }
                Button {
                    model.drawerOpen.toggle()
                    model.session.blur()
                } label: { Image(systemName: "sidebar.left") }.accessibilityLabel(L("Toggle computer list"))
                Divider().frame(height: 20)
                Button {
                    model.pictureOpen.toggle()
                    model.session.blur()
                } label: {
                    Label(L("Picture"), systemImage: "display.2")
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(theme.soft.opacity(model.pictureOpen ? 0.29 : 0), in: .capsule)
                }
                Button { model.panel = .keyboard } label: { Label(L("Keyboard"), systemImage: "keyboard") }
                Button { app.fullScreen() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .accessibilityLabel(L("Full screen")).help(L("Full screen"))
                Divider().frame(height: 20)
                Button(role: .destructive) { model.disconnect() } label: {
                    Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right")
                }.foregroundStyle(.red)
            }
            .font(.system(size: 14, weight: .medium)).buttonStyle(.plain)
            .padding(.horizontal, 21).frame(height: 44).controlGlass(solid, radius: 24).padding(.vertical, 14)
            HStack(spacing: 0) {
                if model.drawerOpen {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(model.library.computers) { computer in
                                Button { model.connect(computer.id) } label: {
                                    Label(computer.displayName, systemImage: computer.kind.symbol)
                                        .lineLimit(1).help(computer.displayName).padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(theme.soft.opacity(model.session.target == computer.id ? 0.23 : 0),
                                                    in: .rect(cornerRadius: 10))
                                }.buttonStyle(.plain)
                            }
                        }.padding(9)
                    }.frame(width: 176)
                    Divider()
                }
                SessionCanvas(model: model)
                if model.pictureOpen {
                    Divider()
                    ScrollView { SessionPicture(model: model).padding(18) }.frame(width: 282)
                }
            }
        }.animation(noMotion ? nil : .easeInOut(duration: 0.18), value: model.pictureOpen)
            .animation(noMotion ? nil : .easeInOut(duration: 0.18), value: model.drawerOpen)
    }
}
