import SwiftUI

struct MacSession: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let app: FommiApp
    @Environment(\.accessibilityReduceMotion) private var noMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { model.navigate(.all) } label: {
                    Label(L("Computers"), systemImage: "desktopcomputer")
                }
                Button {
                    model.drawerOpen.toggle()
                    model.session.blur()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .buttonStyle(.glass(.regular.tint(model.drawerOpen ? theme.soft.opacity(0.3) : nil)))
                .buttonBorderShape(.circle)
                .accessibilityLabel(L("Toggle computer list")).help(L("Toggle computer list"))
                .accessibilityAddTraits(model.drawerOpen ? .isSelected : [])
                Button {
                    model.pictureOpen.toggle()
                    model.session.blur()
                } label: {
                    Label(L("Picture"), systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.glass(.regular.tint(model.pictureOpen ? theme.soft.opacity(0.3) : nil)))
                .accessibilityAddTraits(model.pictureOpen ? .isSelected : [])
                Button { model.panel = .keyboard } label: {
                    Label(L("Keyboard"), systemImage: "keyboard")
                }
                Button { app.fullScreen() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }.buttonBorderShape(.circle).accessibilityLabel(L("Full screen")).help(L("Full screen"))
                Button(role: .destructive) { model.disconnect() } label: {
                    Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right")
                        .foregroundStyle(.red)
                }
            }
            .font(.system(size: 14, weight: .medium))
            .buttonStyle(.glass).controlSize(.large)
            .padding(.horizontal, 16).padding(.vertical, 14)
            HStack(spacing: 0) {
                if model.drawerOpen {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(model.library.computers) { computer in
                                Button { model.connect(computer.id) } label: {
                                    Label(computer.displayName, systemImage: computer.kind.symbol)
                                        .lineLimit(1).help(computer.displayName)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.glass(.regular.tint(model.session.target == computer.id ? theme.soft.opacity(0.3) : nil)))
                                .controlSize(.large)
                            }
                        }.padding(9)
                    }.frame(width: 176)
                    Divider()
                }
                SessionCanvas(model: model)
                if model.pictureOpen {
                    Divider()
                    ScrollView { SessionPicture(model: model).padding(18) }.frame(width: 334)
                }
            }
        }.animation(noMotion ? nil : .easeInOut(duration: 0.18), value: model.pictureOpen)
            .animation(noMotion ? nil : .easeInOut(duration: 0.18), value: model.drawerOpen)
    }
}
