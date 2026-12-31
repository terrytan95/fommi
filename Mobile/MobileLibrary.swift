import SwiftUI

struct MobileLibrary: View {
    @Environment(\.fommiTheme) private var theme
    @Bindable var model: Workspace
    let section: SectionID
    let toggleDemo: () -> Void
    @State private var searching = false
    @State private var scanning = false
    @FocusState private var searchFocus: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid

    private var items: [Computer] {
        switch section {
        case .recent: model.filtered(model.library.recent)
        case .all: model.filtered(model.library.computers)
        case .favorites: model.filtered(model.library.pinned)
        case .settings, .tailscale: []
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                if searching { search }
                Text(section == .recent ? L("Pick up where you left off") : section.title)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                notice
                let pinned = model.filtered(model.library.pinned)
                if section == .recent && !pinned.isEmpty {
                    featured(Array(pinned.prefix(2)))
                }
                if items.isEmpty {
                    empty
                } else {
                    if section == .recent {
                        Text(L("Recent connections"))
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(items) { computer in
                            row(computer)
                            if items.last?.id != computer.id { Divider().padding(.leading, 65) }
                        }
                    }
                }
            }
            .frame(maxWidth: 960, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .fullScreenCover(isPresented: $scanning) {
            PairingScanner(model: model).preferredColorScheme(model.appearance.scheme)
        }
        .background(Mist())
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button { model.panel = .picture(nil) } label: {
                    Label(L("Default picture settings"), systemImage: "slider.horizontal.3")
                }.accessibilityIdentifier("library.picture")
                if !model.demo && !model.library.computers.isEmpty {
                    Menu {
                        Button { model.panel = .pairingCode } label: {
                            Label(L("Pair with a Mac"), systemImage: "laptopcomputer")
                        }
                        Button { scanning = true } label: {
                            Label(L("Scan QR code"), systemImage: "qrcode.viewfinder")
                        }.accessibilityIdentifier("library.scan")
                    } label: {
                        Label(L("Pair a computer"), systemImage: "link")
                    }.accessibilityIdentifier("library.pair")
                        .disabled(model.storageError || model.session.target != nil)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    searching.toggle()
                    if searching { searchFocus = true } else { model.search = "" }
                } label: { Label(L("Search"), systemImage: "magnifyingglass") }
                Button { model.panel = .computer(nil) } label: {
                    Label(L("Add computer"), systemImage: "plus")
                }.accessibilityIdentifier("library.add")
            }
        }
    }

    private var search: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("Search computers"), text: $model.search)
                .focused($searchFocus).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button {
                model.search = ""
                searching = false
            } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel(L("Close search"))
        }
        .padding(.horizontal, 14).frame(minHeight: 46).controlGlass(solid)
    }

    @ViewBuilder private var notice: some View {
        if let problem = model.session.problem {
            HStack(alignment: .top) {
                Image(systemName: "info.circle")
                Text(problem.message).font(.callout)
                Spacer()
                Button { model.session.finish(nil) } label: { Image(systemName: "xmark.circle") }
                    .accessibilityLabel(L("Dismiss"))
            }.padding(14).background(.secondary.opacity(0.1), in: .rect(cornerRadius: 18))
        }
        if let target = model.library.computer(model.session.pending) {
            VStack(alignment: .leading, spacing: 10) {
                Text(target.displayName).font(.headline).lineLimit(2)
                Text(model.session.phase.title)
                HStack {
                    if model.demo { Button(L("Show first frame")) { model.deliverDemoFrame() } }
                    Spacer()
                    Button(L("Cancel")) { model.disconnect(.cancelled) }
                }.buttonStyle(.bordered)
            }.padding(14).background(theme.soft.opacity(0.12), in: .rect(cornerRadius: 18))
        }
    }

    private func featured(_ computers: [Computer]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14) {
                ForEach(computers) { computer in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            ComputerArtwork(model: model, computer: computer, width: 82, featured: true)
                            Spacer()
                            DeviceMenu(model: model, computer: computer)
                        }
                        Text(computer.displayName).font(.title3.bold()).lineLimit(1)
                        ConnectionLabel(model: model, computer: computer, dot: true).font(.subheadline)
                        Button(model.connectLabel(computer.id)) { model.performPrimary(computer.id) }
                            .buttonStyle(PrimaryButton(wide: true))
                            .accessibilityIdentifier("featured.connect." + computer.kind.rawValue)
                    }
                    .padding(17)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        if computers.count == 1 { return min(width, 445) }
                        return width >= 480 ? (width - 16) / 2 : max(205, width - 46)
                    }
                    .background(theme.soft.opacity(0.12), in: .rect(cornerRadius: 24))
                    .overlay(RoundedRectangle(cornerRadius: 24).stroke(theme.soft.opacity(0.56)))
                }
            }.scrollTargetLayout().padding(1)
        }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
    }

    private func row(_ computer: Computer) -> some View {
        HStack(spacing: 9) {
            Button { model.performPrimary(computer.id) } label: {
                HStack(spacing: 11) {
                    ComputerArtwork(model: model, computer: computer, width: 53)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(computer.displayName).font(.headline).lineLimit(2)
                        ConnectionLabel(model: model, computer: computer, dot: true).font(.subheadline)
                        if model.session.target != computer.id, computer.lastUsed != nil {
                            Text(model.lastUsed(computer)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 66).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(model.connectLabel(computer.id))
            DeviceMenu(model: model, computer: computer)
        }.padding(.vertical, 8)
    }

    private var empty: some View {
        VStack(spacing: 15) {
            if !model.search.isEmpty {
                Text(L("No matching computers")).font(.title3.bold())
                Button(L("Clear search")) { model.search = "" }
            } else if model.library.computers.isEmpty {
                DeviceArt(kind: .laptop, width: 135)
                Text(L("Add your first computer")).font(.title2.bold())
                Text(L("Add a LAN or Tailscale address, or enter a six-digit pairing code."))
                    .foregroundStyle(.secondary)
                if !model.demo {
                    Button { model.panel = .pairingCode } label: {
                        Label(L("Pair with a Mac"), systemImage: "laptopcomputer")
                    }.buttonStyle(PrimaryButton()).accessibilityIdentifier("empty.pair")
                        .disabled(model.storageError || model.session.target != nil)
                    Button { scanning = true } label: {
                        Label(L("Scan QR code"), systemImage: "qrcode.viewfinder")
                    }.frame(minHeight: 44).accessibilityIdentifier("empty.scan")
                        .disabled(model.storageError || model.session.target != nil)
                }
                Button(L("Add computer")) { model.panel = .computer(nil) }
                    .buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier("empty.add")
                if !model.demo {
                    Button(L("Explore in Demo"), action: toggleDemo)
                        .frame(minHeight: 44).accessibilityIdentifier("empty.demo")
                }
            } else {
                Text(section == .favorites ? L("Star a computer to pin it here.") : L("No successful connections yet."))
                Button(L("All computers")) { model.navigate(.all) }.buttonStyle(.bordered)
            }
        }
        .multilineTextAlignment(.center).padding(.vertical, 30).frame(maxWidth: .infinity)
    }
}
