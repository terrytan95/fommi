import SwiftUI

struct LibraryPage: View {
    @Environment(\.fommiTheme) private var theme
    @Bindable var model: Workspace
    let app: FommiApp
    @State private var searching = false
    @FocusState private var focusSearch: Bool
    @State private var clearing = false

    var body: some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width < 730
            let padding: CGFloat = narrow ? 22 : 32
            VStack(spacing: 0) {
                actions(narrow, padding: padding)
                if let problem = model.connectionNotice {
                    HStack {
                        Image(systemName: "info.circle")
                        Text(model.noticeText(problem)).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if problem == .chooseController {
                            Button(L("Settings")) { model.navigate(.settings) }
                        } else if !model.demo, let id = model.session.recovery?.target ?? model.session.problemTarget {
                            Button(L("Try again")) { model.connect(id) }
                        }
                        Button { model.session.finish(nil) } label: { Image(systemName: "xmark") }
                            .actionStyle(circle: true).accessibilityLabel(L("Dismiss"))
                    }
                    .padding(12).background(.secondary.opacity(0.09), in: .rect(cornerRadius: 13))
                    .padding(.horizontal, padding)
                }
                if model.session.pending != nil {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(model.library.computer(model.session.pending)?.displayName ?? "").lineLimit(1)
                        Text(model.session.phase.title)
                        Spacer()
                        if model.demo { Button(L("Show first frame")) { model.deliverDemoFrame() } }
                        Button(L("Cancel")) { model.disconnect(.cancelled) }
                    }.padding(.horizontal, padding).padding(.vertical, 8)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: narrow ? 20 : 26) {
                        if model.section == .recent {
                            let cards = model.filtered(model.library.pinned)
                            if !cards.isEmpty {
                                FeaturedComputers(computers: Array(cards.prefix(2))) { computer in
                                    FavoriteCard(model: model, computer: computer)
                                }
                            }
                        }
                        if !items.isEmpty {
                            if model.section == .recent {
                                HStack {
                                    Text(L("Recent connections"))
                                        .font(.system(size: 25, weight: .bold, design: .rounded))
                                    Spacer()
                                    Menu {
                                        Button(L("Clear recent connections…")) { clearing = true }
                                    } label: {
                                        Label(L("More actions"), systemImage: "ellipsis")
                                            .labelStyle(.iconOnly).glassMenuIcon(28)
                                    }
                                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                                }.padding(.top, 6)
                            }
                            rows(narrow)
                        } else {
                            empty
                        }
                    }.padding(.horizontal, padding).padding(.top, 12).padding(.bottom, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(model.library.computers.isEmpty ? .center : .top, for: .alignment)
                if let selected = model.library.computer(model.selection),
                   model.section != .recent || !model.filtered(model.library.pinned).prefix(2).contains(selected) {
                    if items.contains(where: { $0.id == selected.id }) {
                        Divider()
                        HStack {
                            Text(selected.displayName).lineLimit(1).fontWeight(.medium).help(selected.displayName)
                            Spacer()
                            Button(L("Picture settings")) { model.panel = .picture(selected.id) }.buttonStyle(.glass)
                            Button(model.connectLabel(selected.id)) { model.performPrimary(selected.id) }
                                .buttonStyle(PrimaryButton())
                        }.padding(.horizontal, padding).padding(.vertical, 12)
                    }
                }
            }
            .animateLayout(searching)
            .animateLayout(model.selection != nil)
            .onKeyPress(.return) {
                guard !focusSearch, let id = model.selection,
                      (items + model.filtered(model.library.pinned)).contains(where: { $0.id == id })
                else { return .ignored }
                model.performPrimary(id)
                return .handled
            }
            .alert(L("Clear recent connections?"), isPresented: $clearing) {
                Button(L("Cancel"), role: .cancel) {}
                Button(L("Clear"), role: .destructive) { model.library.clearRecents() }
            } message: { Text(model.snapshots.enabled
                ? L("Recent connections and saved snapshots will be cleared. Computers, favorites and preferences will be kept.")
                : L("Computers, favorites and preferences will be kept.")) }
        }
        .pageArrival(model.section)
    }

    private var items: [Computer] {
        switch model.section {
        case .recent: model.filtered(model.library.recent)
        case .all: model.filtered(model.library.computers)
        case .favorites: model.filtered(model.library.pinned)
        case .settings, .tailscale: []
        }
    }

    private func actions(_ narrow: Bool, padding: CGFloat) -> some View {
        let title = model.section == .recent && !model.library.computers.isEmpty
            ? L("Pick up where you left off") : model.section.title
        return HStack(spacing: 10) {
            if !searching {
                Text(title)
                    .font(.system(size: narrow ? 25 : 30, weight: .bold, design: .rounded))
                    .lineLimit(2).minimumScaleFactor(0.82).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if !narrow || !searching {
                Button { model.panel = .picture(nil) } label: {
                    Label(L("Picture settings"), systemImage: "slider.horizontal.3")
                }
                .help(L("Picture settings"))
            }
            if searching {
                TextField(L("Search computers"), text: $model.search)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 240).focused($focusSearch)
                    .onExitCommand { searching = false; model.search = "" }
            }
            Button {
                searching.toggle()
                if searching { focusSearch = true } else { model.search = "" }
            } label: {
                Image(systemName: searching ? "xmark" : "magnifyingglass").frame(width: 16)
            }.buttonBorderShape(.circle).accessibilityLabel(searching ? L("Close search") : L("Search"))
                .keyboardShortcut("f", modifiers: .command)
            Button { model.panel = .computer(nil) } label: {
                Label(L("Add"), systemImage: "plus")
            }.keyboardShortcut("n", modifiers: .command)
                .buttonStyle(.glassProminent).tint(theme.strong)
        }
        .buttonStyle(.glass).controlSize(.large)
        .padding(.horizontal, padding).padding(.top, 24).padding(.bottom, 14)
        .background(Color.clear.contentShape(.rect).gesture(WindowDragGesture()))
    }

    private func rows(_ narrow: Bool) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(L("Computer")).frame(maxWidth: .infinity, alignment: .leading)
                Text(L("Connection")).frame(width: narrow ? 128 : 172, alignment: .leading)
                if !narrow { Text(L("Last used")).frame(width: 102, alignment: .leading) }
                Color.clear.frame(width: 61, height: 1)
            }.padding(.leading, 40).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.bottom, 10)
            ForEach(items) { computer in
                Divider().padding(.leading, 28)
                ComputerRow(model: model, computer: computer, narrow: narrow)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            if !model.search.isEmpty {
                Image(systemName: "magnifyingglass").font(.largeTitle)
                Text(L("No matching computers")).font(.title2.bold())
                Button(L("Clear search")) { model.search = "" }
            } else if model.library.computers.isEmpty {
                LibraryWelcome(model: model, toggleDemo: app.toggleDemo)
            } else {
                model.section.icon(size: 32).font(.largeTitle).foregroundStyle(.secondary)
                Text(model.section == .favorites ? L("Star a computer to pin it here.") : L("No successful connections yet."))
                    .font(.headline)
                Button(L("All devices")) { model.navigate(.all) }.buttonStyle(.glass)
            }
        }.frame(maxWidth: .infinity, minHeight: 270)
    }
}

private struct FavoriteCard: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let computer: Computer
    @Environment(\.accessibilityReduceMotion) var noMotion
    @FocusState private var focused: Bool

    var body: some View {
        let selected = model.selection == computer.id
        let shape = RoundedRectangle(cornerRadius: 19)
        HStack(spacing: 9) {
            ComputerArtwork(model: model, computer: computer, width: 64, featured: true)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 3) {
                    Text(computer.displayName).font(.system(size: 16, weight: .bold))
                        .lineLimit(1).help(computer.displayName)
                    Spacer(minLength: 0)
                    DeviceMenu(model: model, computer: computer)
                }
                ConnectionLabel(model: model, computer: computer, dot: true)
                if selected {
                    Button(model.connectLabel(computer.id)) { model.performPrimary(computer.id) }
                        .buttonStyle(PrimaryButton(wide: true)).frame(maxWidth: 175)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .leading)
        .background(theme.soft.opacity(selected ? 0.22 : 0), in: shape)
        .background(.background, in: shape)
        .overlay {
            shape.strokeBorder(focused ? theme.strong : selected ? theme.soft : .primary.opacity(0.1),
                               lineWidth: focused ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(.rect)
        .onTapGesture(count: 2) { model.connect(computer.id) }
        .onTapGesture { model.selection = computer.id }
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.space) { model.selection = computer.id; return .handled }
        .accessibilityElement(children: .contain).accessibilityLabel(computer.displayName)
        .accessibilityAction(named: L("Select")) { model.selection = computer.id }
        .animation(noMotion ? nil : FommiMotion.feedback, value: selected)
    }
}

private struct ComputerRow: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let computer: Computer
    let narrow: Bool

    var body: some View {
        let saved = model.library.favorites.contains(computer.id)
        HStack(spacing: 8) {
            Button {
                model.selection = computer.id
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(model.status(computer).available ? Color.mintLeaf : .secondary.opacity(0.4))
                        .frame(width: 11, height: 11).frame(width: 26)
                    ComputerArtwork(model: model, computer: computer, width: narrow ? 46 : 63)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(computer.displayName).font(.system(size: 16, weight: .semibold))
                            .lineLimit(1).help(computer.displayName)
                        if narrow { Text(model.lastUsed(computer)).font(.caption).foregroundStyle(.secondary) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    ConnectionLabel(model: model, computer: computer)
                        .frame(width: narrow ? 128 : 172, alignment: .leading)
                    if !narrow {
                        Text(model.lastUsed(computer)).frame(width: 102, alignment: .leading)
                    }
                }.frame(minHeight: narrow ? 60 : 67).contentShape(.rect)
            }.buttonStyle(RowPressStyle(radius: 10)).accessibilityAddTraits(model.selection == computer.id ? .isSelected : [])
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.connect(computer.id) })
                .onKeyPress(.return) { model.performPrimary(computer.id); return .handled }
                .accessibilityAction(named: L("Connect")) { model.connect(computer.id) }
            HStack(spacing: 8) {
                Button { model.library.toggleFavorite(computer.id) } label: {
                    Image(systemName: saved ? "star.fill" : "star")
                        .foregroundStyle(saved ? theme.soft : .secondary)
                }.actionStyle(circle: true).controlSize(.small).accessibilityLabel(saved ? L("Remove favorite") : L("Add favorite"))
                DeviceMenu(model: model, computer: computer)
            }.frame(width: 61)
        }
        .background(theme.soft.opacity(model.selection == computer.id ? 0.08 : 0),
                    in: .rect(cornerRadius: 10))
    }
}
