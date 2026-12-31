import SwiftUI

struct MacSession: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let app: FommiApp

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { _ in
                HStack(spacing: 12) {
                    if let target = model.library.computer(model.session.target) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(target.displayName).font(.headline).lineLimit(1).help(target.displayName)
                            HStack(spacing: 6) {
                                ConnectionLabel(model: model, computer: target, dot: true)
                                Text(model.session.canControl ? L("Control allowed") : L("View only"))
                            }
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize()
                        }
                        .frame(minWidth: 156, maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect).gesture(WindowDragGesture())
                    }
                    ViewThatFits(in: .horizontal) {
                        controls.fixedSize()
                        controls.labelStyle(.iconOnly).buttonBorderShape(.circle)
                    }.layoutPriority(1)
                    if model.demo { DemoTools(model: model, app: app) }
                }
                .padding(.leading, 86).padding(.trailing, 16).frame(maxHeight: .infinity)
            }.frame(height: 62).pageArrival(model.session.target)
            HStack(spacing: 0) {
                if model.drawerOpen, let current = model.library.computer(model.session.target) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ComputerSwitcher(model: model, current: current)
                        }
                        .buttonStyle(.glass).controlSize(.large).padding(9)
                    }.frame(width: 176)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    Divider()
                }
                SessionCanvas(model: model)
                if model.pictureOpen {
                    Divider()
                    ScrollView { SessionPicture(model: model).padding(.horizontal, 18).padding(.vertical, 12) }.frame(width: 334)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animateLayout(model.pictureOpen)
            .animateLayout(model.drawerOpen)
        }
    }

    private var controls: some View {
        HStack(spacing: 9) {
            Button { model.navigate(.all) } label: {
                Label(L("Computers"), systemImage: "desktopcomputer")
            }.help(L("Computers"))
            Button {
                model.drawerOpen.toggle()
                model.session.blur()
            } label: {
                Image(systemName: "sidebar.left")
            }
            .buttonStyle(.glass(.regular.tint(model.drawerOpen ? theme.soft.opacity(0.3) : nil)))
            .buttonBorderShape(.circle)
            .accessibilityLabel(L("Switch computer")).help(L("Switch computer"))
            .accessibilityAddTraits(model.drawerOpen ? .isSelected : [])
            Button {
                model.pictureOpen.toggle()
                model.session.blur()
            } label: {
                Label(L("Picture"), systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.glass(.regular.tint(model.pictureOpen ? theme.soft.opacity(0.3) : nil)))
            .help(L("Picture"))
            .accessibilityAddTraits(model.pictureOpen ? .isSelected : [])
            if let files = model.session.files {
                FileButton(model: model, files: files).labelStyle(.iconOnly)
            }
            Button { model.panel = .keyboard } label: {
                Label(L("Keyboard"), systemImage: "keyboard")
            }.help(L("Keyboard"))
            Button { app.fullScreen() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }.buttonBorderShape(.circle).accessibilityLabel(L("Full screen")).help(L("Full screen"))
            Button(role: .destructive) { model.disconnect() } label: {
                Label(L("Disconnect"), systemImage: "rectangle.portrait.and.arrow.right")
                    .foregroundStyle(.red)
            }.help(L("Disconnect"))
        }
        .font(.system(size: 14, weight: .medium))
        .buttonStyle(.glass).controlSize(.large)
    }
}
