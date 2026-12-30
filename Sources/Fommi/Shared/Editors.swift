import SwiftUI

struct ComputerEditor: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let original: Computer?
    @State private var name: String
    @State private var nickname: String
    @State private var addresses: String
    @State private var kind: DeviceKind

    init(model: Workspace, computer: Computer?) {
        self.model = model
        original = computer
        _name = State(initialValue: computer?.name ?? "")
        _nickname = State(initialValue: computer?.nickname ?? "")
        _addresses = State(initialValue: computer?.addresses.joined(separator: ", ") ?? "")
        _kind = State(initialValue: computer?.kind ?? .desktop)
    }

    private var record: Computer {
        Computer(id: original?.id ?? UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                 addresses: Computer.endpoints(extra.isEmpty ? addresses : addresses + "," + extra) ?? [],
                 kind: kind, nickname: nickname)
    }

    @State private var more = false
    @State private var extra = ""
    @State private var enteringCode = false
    @FocusState private var focus: Field?
    private enum Field { case address, name }
    #if os(iOS)
    @State private var scanning = false
    #endif

    var body: some View {
        if original != nil {
            edit
        } else {
            Group {
                if enteringCode {
                    CodeEntry(model: model, initial: Computer.endpoints(addresses)?.first ?? "",
                              back: { enteringCode = false })
                } else {
                    quickAdd
                }
            }
            #if os(macOS)
            .frame(width: enteringCode ? 610 : 458)
            #else
            .frame(maxWidth: 540)
            .fullScreenCover(isPresented: $scanning) {
                PairingScanner(model: model).preferredColorScheme(model.appearance.scheme)
            }
            #endif
        }
    }

    private var quickAdd: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text(L("Add computer")).font(.system(.title, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if model.demo { DemoTag() }
                Button { model.panel = nil } label: {
                    Image(systemName: "xmark").font(.headline).frame(width: 36, height: 36)
                        .background(.secondary.opacity(0.12), in: .circle)
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                .accessibilityLabel(L("Cancel")).accessibilityIdentifier("computer.cancel")
            }
            HStack(spacing: 12) {
                Image(systemName: "globe").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(L("Host name or IP address"), text: $addresses)
                    .focused($focus, equals: .address).textFieldStyle(.plain)
                    .accessibilityIdentifier("computer.addresses")
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never).keyboardType(.asciiCapable)
                    #endif
                    .onChange(of: addresses) { old, new in
                        if name.isEmpty || name == Computer.suggestedName(for: old) {
                            name = Computer.suggestedName(for: new)
                        }
                    }
                PasteButton(payloadType: String.self) { values in
                    if let value = values.first { addresses = value.trimmingCharacters(in: .whitespacesAndNewlines) }
                }.labelStyle(.iconOnly).buttonStyle(.plain).accessibilityIdentifier("computer.paste")
            }
            .padding(.horizontal, 14).frame(minHeight: 54)
            .background(.background.opacity(0.62), in: .rect(cornerRadius: 15))
            .overlay { RoundedRectangle(cornerRadius: 15).stroke(theme.soft.opacity(focus == .address ? 1 : 0.55), lineWidth: 1.7) }
            HStack(spacing: 12) {
                DeviceArt(kind: kind, width: 39).accessibilityHidden(true)
                TextField(L("Computer name"), text: $name)
                    .font(.headline).focused($focus, equals: .name).textFieldStyle(.plain)
                    .accessibilityLabel(L("Name")).accessibilityIdentifier("computer.name")
                Button { focus = .name } label: {
                    Image(systemName: "pencil").frame(width: 34, height: 38)
                }.accessibilityLabel(L("Edit name")).buttonStyle(.plain)
            }.padding(.horizontal, 8)
            Divider()
            #if os(macOS)
            HStack { moreOptions; Spacer(); save }
            #else
            moreOptions
            #endif
            if more {
                VStack(alignment: .leading, spacing: 11) {
                    TextField(L("Nickname"), text: $nickname)
                        .accessibilityIdentifier("computer.nickname")
                    Picker(L("Computer type"), selection: $kind) {
                        ForEach(DeviceKind.allCases, id: \.self) { item in Text(item.title).tag(item) }
                    }
                    TextField(L("Additional addresses"), text: $extra, axis: .vertical)
                        .accessibilityIdentifier("computer.extra").autocorrectionDisabled().lineLimit(1...3)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.asciiCapable)
                        #endif
                    Text(L("Separate up to eight LAN or Tailscale addresses with commas."))
                        .font(.footnote).foregroundStyle(.secondary)
                }.textFieldStyle(.roundedBorder)
            }
            if !addresses.isEmpty && record.addresses.isEmpty {
                Text(L("Check each host name or IP. Omit URLs, ports and credentials.")).foregroundStyle(.red)
            } else if name.count > 128 {
                Text(L("Use a name with 1 to 128 characters.")).foregroundStyle(.red)
            } else if (record.nickname?.count ?? 0) > 64 {
                Text(L("Use up to 64 characters.")).foregroundStyle(.red)
            }
            Divider()
            #if os(iOS)
            identityNote
            save
            #endif
            if !model.demo {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 13) { destinations }
                    VStack(spacing: 10) { destinations }
                }
                .buttonStyle(.plain).font(.subheadline.weight(.medium))
            }
            #if os(macOS)
            identityNote
            #endif
        }
        .controlSize(.large)
        .onAppear {
            #if os(macOS)
            focus = .address
            #endif
        }
    }

    private var identityNote: some View {
        Label(L("Verify identity when connecting."), systemImage: "checkmark.shield")
            .font(.callout).foregroundStyle(.secondary)
            .accessibilityHint(L("Saving an address does not pair it. Verify both fingerprints when you connect."))
    }

    private var moreOptions: some View {
        Button {
            focus = nil
            more.toggle()
        } label: {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("More options")).font(.headline)
                    #if os(iOS)
                    Text(L("Nickname, computer type and addresses")).font(.footnote).foregroundStyle(.secondary)
                    #endif
                }
                #if os(iOS)
                Spacer()
                #endif
                Image(systemName: more ? "chevron.down" : "chevron.right").foregroundStyle(.secondary)
            }.frame(minHeight: 38).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityIdentifier("computer.more")
    }

    private var save: some View {
        Button(L("Save computer")) { model.saveComputer(record) }
            #if os(macOS)
            .buttonStyle(PrimaryButton())
            #else
            .buttonStyle(PrimaryButton(wide: true))
            #endif
            .keyboardShortcut(.defaultAction).accessibilityIdentifier("computer.save")
            .disabled(!record.valid || model.storageError)
    }

    @ViewBuilder private var destinations: some View {
        Button {
            focus = nil
            enteringCode = true
        } label: {
            Label(L("Pairing code"), systemImage: "number.square")
                .fixedSize().frame(maxWidth: .infinity, minHeight: 44)
        }.accessibilityIdentifier("computer.code")
        .disabled(model.storageError || model.session.target != nil)
        #if os(iOS)
        Button { scanning = true } label: {
            Label(L("Scan QR code"), systemImage: "qrcode.viewfinder")
                .fixedSize().frame(maxWidth: .infinity, minHeight: 44)
        }.accessibilityIdentifier("computer.scan")
        .disabled(model.storageError || model.session.target != nil)
        #else
        Divider().frame(height: 21)
        #endif
        Button { model.navigate(.tailscale) } label: {
            Label { Text(verbatim: "Tailscale") } icon: { TailscaleMark(size: 19) }
                .fixedSize().frame(maxWidth: .infinity, minHeight: 44)
        }.accessibilityIdentifier("computer.tailnet")
    }

    private var edit: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                DeviceArt(kind: kind, width: 56)
                Text(L("Edit computer")).font(.title2.bold())
                Spacer()
                if model.demo { DemoTag() }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Name")).font(.headline)
                TextField(L("Computer name"), text: $name).accessibilityIdentifier("computer.name")
                    .textFieldStyle(.roundedBorder)
                if !name.isEmpty && (name.count > 128 || name.trimmingCharacters(in: .whitespaces).isEmpty) {
                    Text(L("Use a name with 1 to 128 characters.")).foregroundStyle(.red)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Nickname")).font(.headline)
                TextField(L("Optional, only on this device"), text: $nickname)
                    .accessibilityIdentifier("computer.nickname").textFieldStyle(.roundedBorder)
                if (record.nickname?.count ?? 0) > 64 {
                    Text(L("Use up to 64 characters.")).foregroundStyle(.red)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Addresses")).font(.headline)
                TextField(L("Host name or IP address"), text: $addresses, axis: .vertical)
                    .accessibilityIdentifier("computer.addresses")
                    .lineLimit(1...4).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never).keyboardType(.asciiCapable)
                    #endif
                Text(L("Separate up to eight LAN or Tailscale addresses with commas."))
                    .font(.callout).foregroundStyle(.secondary)
                if !addresses.isEmpty && Computer.endpoints(addresses) == nil {
                    Text(L("Check each host name or IP. Omit URLs, ports and credentials.")).foregroundStyle(.red)
                }
            }
            Picker(L("Computer type"), selection: $kind) {
                ForEach(DeviceKind.allCases, id: \.self) { item in Text(item.title).tag(item) }
            }
            Text(L("Saving an address does not pair it. Verify both fingerprints when you connect."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Cancel")) { model.panel = nil }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("computer.cancel")
                Button(L("Save")) { model.saveComputer(record) }.accessibilityIdentifier("computer.save")
                    .buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
                    .disabled(!record.valid || model.storageError)
            }
        }.controlSize(.large)
    }
}

struct PictureControls: View {
    @Binding var value: Picture
    let capabilities: PictureCapabilities

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            field(L("Resolution"), id: "picture.resolution") {
                Picker(L("Resolution"), selection: $value.resolution) {
                    ForEach(Picture.Resolution.allCases, id: \.self) { item in
                        if item == .auto || item == value.resolution ||
                            capabilities.supports(Picture(resolution: item)) {
                            Text(item.title).tag(item)
                                .disabled(!capabilities.supports(Picture(resolution: item, rate: value.rate)))
                        }
                    }
                }
            }
            field(L("Frame rate"), id: "picture.rate") {
                Picker(L("Frame rate"), selection: $value.rate) {
                    ForEach(Picture.Rate.allCases, id: \.self) { item in
                        if item == .auto || item == value.rate || capabilities.supports(Picture(rate: item)) {
                            let prefersSixty = capabilities.supports(Picture(resolution: value.resolution, rate: .sixty))
                            Text(item == .auto && prefersSixty ? L("Auto · 60 fps") : item.title).tag(item)
                                .disabled(!capabilities.supports(Picture(resolution: value.resolution, rate: item)))
                        }
                    }
                }
            }
            if capabilities.pairs.isEmpty {
                Text(L("Only Auto is available until both devices report support. No picture settings are active."))
                    .foregroundStyle(.secondary)
            } else {
                Text(L("The picture fits within the selected size without stretching. Frame rates are limits."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .pickerStyle(.menu)
        .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder
    private func field(_ title: String, id: String, @ViewBuilder picker: () -> some View) -> some View {
        #if os(iOS)
        HStack {
            Text(title).accessibilityIdentifier(id + ".label")
            Spacer()
            picker().labelsHidden().accessibilityLabel(title).accessibilityIdentifier(id)
        }
        #else
        picker()
        #endif
    }

}

struct PictureEditor: View {
    let model: Workspace
    let computer: Computer?
    @State private var draft: Picture
    @State private var useDefaults: Bool

    init(model: Workspace, computer: Computer?) {
        self.model = model
        self.computer = computer
        _draft = State(initialValue: computer?.picture ?? model.library.defaults)
        _useDefaults = State(initialValue: computer != nil && computer?.picture == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Image(systemName: "slider.horizontal.3")
                Text(computer == nil ? L("Default picture settings") : L("Picture settings"))
                    .font(.title2.bold())
                Spacer()
                if model.demo { DemoTag() }
            }
            if let computer {
                Text(computer.displayName).font(.headline).lineLimit(2)
                Toggle(L("Use app defaults"), isOn: $useDefaults)
                    .onChange(of: useDefaults) { _, use in if use { draft = model.library.defaults } }
            }
            PictureControls(value: $draft, capabilities: model.capabilities).disabled(useDefaults)
            Text(L("Resolution controls the transmitted picture. The remote display mode and local zoom stay unchanged."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Cancel")) { model.panel = nil }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("picture.cancel")
                Button(L("Save")) {
                    if let computer { model.library.update(computer.id) { $0.picture = useDefaults ? nil : draft } }
                    else { model.library.defaults = draft }
                    model.panel = nil
                }
                .buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction).disabled(model.storageError)
            }
        }.controlSize(.large)
    }
}

struct SessionPicture: View {
    let model: Workspace

    var body: some View {
        let state = model.session.picture
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(L("Session picture")).font(.headline)
                    .accessibilityIdentifier("session.picture.heading")
                Spacer()
                Button { model.pictureOpen = false } label: {
                    Image(systemName: "xmark.circle.fill")
                }.buttonStyle(.plain).accessibilityLabel(L("Close picture settings"))
            }
            if model.demo || model.session.supportsQuality {
                Picker(L("Stream quality"), selection: Binding(get: { model.streamQuality }, set: { model.streamQuality = $0 })) {
                    ForEach(StreamQuality.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.menu).accessibilityIdentifier("session.quality")
            }
            Text(L("Transmission target")).font(.subheadline.weight(.medium))
            PictureControls(value: Binding(get: { model.session.picture.requested },
                                           set: { model.applyPicture($0) }),
                            capabilities: state.capabilities)
                .disabled(model.session.phase != .connected || state.requestID != nil)
            Divider()
            if state.status == .unsupported || state.status == .failed {
                Label(L("Couldn’t apply this combination. The previous settings are still in use."),
                      systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if state.status == .applying { ProgressView(L("Applying…")) }
            if let applied = state.applied, model.session.phase == .connected {
                Text(model.demo ? L("Demo result") : L("Applied")).font(.headline)
                Text(applied.resolution.title + " · " + String(format: L("Up to %@"), applied.rate.title))
                if !model.demo, let frame = model.session.media.display {
                    let codec = model.session.receivedVideo.map { " · " + $0.label } ?? ""
                    Text(L("Received") + " · \(frame.width) × \(frame.height)" + codec)
                    if let report = model.session.measurements {
                        Text(report.summary).font(.caption.monospacedDigit())
                    }
                    if let latency = model.firstFrameMS {
                        Text(String(format: L("First frame after approval · %d ms"), latency)).font(.callout)
                    }
                    if let address = model.endpoint {
                        Label(address, systemImage: "lock.shield").font(.callout).textSelection(.enabled)
                        Text(L("TLS 1.3 · Route not verified")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(L("Measured frame rate") + " · " + (state.measuredFPS.map {
                    String(format: L("%.1f fps"), $0)
                } ?? L("Not measured"))).foregroundStyle(.secondary)
            } else {
                Text(L("No active picture")).foregroundStyle(.secondary)
            }
            if let target = model.session.target {
                let saved = model.library.computer(target)?.picture == state.requested
                Button(saved ? L("Saved for this computer") : L("Save for this computer")) {
                    model.library.update(target) { $0.picture = state.requested }
                }.disabled(saved || state.status != .applied || model.session.phase != .connected || model.storageError)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SessionCanvas: View {
    let model: Workspace
    var fill = false
    var inputSuspended = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.opacity(0.94)
                if model.session.phase == .connected, let frame = model.session.media.currentDisplay(at: .now) {
                    let viewport = Viewport(size: proxy.size,
                                            pixels: .init(width: frame.width, height: frame.height), fill: fill)
                    #if os(iOS)
                    MobileFrame(model: model, frame: frame, size: viewport.bounds.size,
                                coverage: viewport.coverage, inputSuspended: inputSuspended)
                    #else
                    VideoSurface(frame: frame, cursor: model.session.remoteCursor)
                        .frame(width: viewport.bounds.width, height: viewport.bounds.height)
                        .accessibilityHidden(true)
                        .overlay {
                            if !model.demo && model.session.canControl {
                                RemoteSurface(model: model)
                            }
                        }
                    #endif
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "display.trianglebadge.exclamationmark").font(.largeTitle)
                        Text(model.session.phase == .connected ? L("Preview unavailable") : model.session.phase.title)
                            .font(.headline)
                        if model.demo {
                            Button(L("Resume demo")) { model.deliverDemoFrame() }.buttonStyle(PrimaryButton())
                        }
                    }.foregroundStyle(.white)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.demo ? L("Demo desktop · View only") : L("Session picture"))
    }
}

struct DeviceMenu: View {
    let model: Workspace
    let computer: Computer
    @State private var forgetting = false
    var body: some View {
        Menu {
            Button(model.connectLabel(computer.id)) { model.performPrimary(computer.id) }
            Button(L("Picture settings")) { model.panel = .picture(computer.id) }
            Button(L("Edit computer")) { model.panel = .computer(computer.id) }
                .disabled(model.session.target == computer.id)
            if !model.demo, model.pins[computer.id] != nil {
                Button(L("Forget pairing…"), role: .destructive) { forgetting = true }
                    .disabled(model.session.target == computer.id)
            }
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
            #if os(iOS)
            Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 44, minHeight: 44)
            #else
            Label(L("Computer actions"), systemImage: "ellipsis")
            #endif
        }
        #if os(macOS)
        .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly).frame(width: 22)
        #endif
        .accessibilityLabel(L("Computer actions") + " · " + computer.displayName)
        .confirmationDialog(L("Forget this pairing?"), isPresented: $forgetting, titleVisibility: .visible) {
            Button(L("Forget pairing"), role: .destructive) { Task { await model.forgetPairing(computer.id) } }
        } message: {
            Text(L("The next connection will require a new identity check. Addresses and preferences stay saved."))
        }
    }
}
