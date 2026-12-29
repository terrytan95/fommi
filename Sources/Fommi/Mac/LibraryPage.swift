import SwiftUI

struct LibraryPage: View {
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
                actions(narrow)
                if let problem = model.session.problem {
                    HStack {
                        Image(systemName: "info.circle")
                        Text(problem.message).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if problem == .chooseController {
                            Button(L("Settings")) { model.navigate(.settings) }
                        } else if !model.demo {
                            Button(L("Open Demo")) { app.toggleDemo() }
                        }
                        Button { model.session.finish(nil) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel(L("Dismiss"))
                    }
                    .padding(12).background(.secondary.opacity(0.09), in: .rect(cornerRadius: 13))
                    .padding(.horizontal, padding)
                }
                if model.session.pending != nil {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(model.library.computer(model.session.pending)?.name ?? "").lineLimit(1)
                        Text(model.session.phase.title)
                        Spacer()
                        if model.demo { Button(L("Show first frame")) { model.deliverDemoFrame() } }
                        Button(L("Cancel")) { model.disconnect(.cancelled) }
                    }.padding(.horizontal, padding).padding(.vertical, 8)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: narrow ? 20 : 26) {
                        Text(model.section == .recent ? L("Pick up where you left off") : model.section.title)
                            .font(.system(size: narrow ? 28 : 34, weight: .bold, design: .rounded))
                            .accessibilityAddTraits(.isHeader)
                        if model.section == .recent {
                            let cards = model.filtered(model.library.pinned)
                            if !cards.isEmpty {
                                HStack(spacing: 15) {
                                    ForEach(cards.prefix(2)) { computer in
                                        FavoriteCard(model: model, computer: computer, narrow: narrow)
                                    }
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
                                    } label: { Label(L("More actions"), systemImage: "ellipsis.circle") }
                                    .menuStyle(.borderlessButton).labelStyle(.iconOnly).fixedSize()
                                }.padding(.top, 6)
                            }
                            rows(narrow)
                        } else {
                            empty
                        }
                    }.padding(.horizontal, padding).padding(.top, 12).padding(.bottom, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let selected = model.library.computer(model.selection),
                   model.section != .recent || !model.filtered(model.library.pinned).prefix(2).contains(selected) {
                    if items.contains(where: { $0.id == selected.id }) {
                        Divider()
                        HStack {
                            Text(selected.name).lineLimit(1).fontWeight(.medium).help(selected.name)
                            Spacer()
                            Button(L("Picture settings")) { model.panel = .picture(selected.id) }.buttonStyle(.glass)
                            Button(model.connectLabel(selected.id)) { model.performPrimary(selected.id) }
                                .buttonStyle(PrimaryButton())
                        }.padding(.horizontal, padding).padding(.vertical, 12)
                    }
                }
            }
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
            } message: { Text(L("Computers, favorites and preferences will be kept.")) }
        }
    }

    private var items: [Computer] {
        switch model.section {
        case .recent: model.filtered(model.library.recent)
        case .all: model.filtered(model.library.computers)
        case .favorites: model.filtered(model.library.pinned)
        case .settings: []
        }
    }

    private func actions(_ narrow: Bool) -> some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            if !narrow || !searching {
                Button { model.panel = .picture(nil) } label: {
                    Label(L("Picture settings"), systemImage: "slider.horizontal.3")
                }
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
            }.accessibilityLabel(searching ? L("Close search") : L("Search"))
                .keyboardShortcut("f", modifiers: .command)
            Button { model.panel = .computer(nil) } label: {
                Label(L("Add"), systemImage: "plus")
            }.keyboardShortcut("n", modifiers: .command)
                .buttonStyle(.glassProminent).tint(Color.pine)
        }
        .buttonStyle(.glass).controlSize(.large)
        .padding(.horizontal, 22).padding(.vertical, 16)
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
                DeviceArt(kind: .laptop, width: 112)
                Text(L("Add your first computer")).font(.title2.bold())
                Text(L("Save a name, addresses and picture preferences. Pairing and discovery are unavailable in this build."))
                    .frame(maxWidth: 380).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button(L("Add computer")) { model.panel = .computer(nil) }.buttonStyle(PrimaryButton())
                if !model.demo {
                    Button(L("Explore in Demo")) { app.toggleDemo() }.buttonStyle(.link)
                }
            } else {
                Image(systemName: model.section.symbol).font(.largeTitle).foregroundStyle(.secondary)
                Text(model.section == .favorites ? L("Star a computer to pin it here.") : L("No successful connections yet."))
                    .font(.headline)
                Button(L("All computers")) { model.navigate(.all) }.buttonStyle(.glass)
            }
        }.frame(maxWidth: .infinity, minHeight: 270)
    }
}

private struct FavoriteCard: View {
    let model: Workspace
    let computer: Computer
    let narrow: Bool
    @Environment(\.accessibilityReduceMotion) var noMotion

    var body: some View {
        let selected = model.selection == computer.id
        HStack(spacing: narrow ? 9 : 16) {
            DeviceArt(kind: computer.kind, width: narrow ? 72 : 108)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 3) {
                    Text(computer.name).font(.system(size: narrow ? 16 : 19, weight: .bold))
                        .lineLimit(1).help(computer.name)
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
        .padding(.horizontal, narrow ? 12 : 18)
        .frame(maxWidth: .infinity, minHeight: narrow ? 126 : 135, alignment: .leading)
        .background(Color.mintLeaf.opacity(selected ? 0.12 : 0.015), in: .rect(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(selected ? Color.mintLeaf : .secondary.opacity(0.24)))
        .contentShape(.rect).onTapGesture { model.selection = computer.id }
        .focusable().onKeyPress(.space) { model.selection = computer.id; return .handled }
        .accessibilityElement(children: .contain).accessibilityLabel(computer.name)
        .accessibilityAction(named: L("Select")) { model.selection = computer.id }
        .animation(noMotion ? nil : .easeOut(duration: 0.16), value: selected)
    }
}

private struct ComputerRow: View {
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
                    DeviceArt(kind: computer.kind, width: narrow ? 46 : 63)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(computer.name).font(.system(size: 16, weight: .semibold))
                            .lineLimit(1).help(computer.name)
                        if narrow { Text(model.lastUsed(computer)).font(.caption).foregroundStyle(.secondary) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    ConnectionLabel(model: model, computer: computer)
                        .frame(width: narrow ? 128 : 172, alignment: .leading)
                    if !narrow {
                        Text(model.lastUsed(computer)).frame(width: 102, alignment: .leading)
                    }
                }.frame(minHeight: narrow ? 60 : 67).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityAddTraits(model.selection == computer.id ? .isSelected : [])
                .onKeyPress(.return) { model.performPrimary(computer.id); return .handled }
            HStack(spacing: 12) {
                Button { model.library.toggleFavorite(computer.id) } label: {
                    Image(systemName: saved ? "star.fill" : "star")
                        .foregroundStyle(saved ? Color.mintLeaf : .secondary)
                }.buttonStyle(.plain).accessibilityLabel(saved ? L("Remove favorite") : L("Add favorite"))
                DeviceMenu(model: model, computer: computer)
            }.frame(width: 61)
        }
        .background(Color.mintLeaf.opacity(model.selection == computer.id ? 0.08 : 0),
                    in: .rect(cornerRadius: 10))
    }
}

struct DeviceMenu: View {
    let model: Workspace
    let computer: Computer
    var body: some View {
        Menu {
            Button(model.connectLabel(computer.id)) { model.performPrimary(computer.id) }
            Button(L("Picture settings")) { model.panel = .picture(computer.id) }
            Button(L("Edit computer")) { model.panel = .computer(computer.id) }
            if let index = model.library.favorites.firstIndex(of: computer.id) {
                Divider()
                Button(L("Move up")) { model.library.moveFavorite(computer.id, by: -1) }.disabled(index == 0)
                Button(L("Move down")) { model.library.moveFavorite(computer.id, by: 1) }
                    .disabled(index + 1 == model.library.favorites.count)
                Button(L("Remove favorite")) { model.library.toggleFavorite(computer.id) }
            } else {
                Button(L("Add favorite")) { model.library.toggleFavorite(computer.id) }
            }
        } label: {
            Label(L("Computer actions"), systemImage: "ellipsis")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly)
            .frame(width: 22).accessibilityLabel(L("Computer actions") + " · " + computer.name)
    }
}
