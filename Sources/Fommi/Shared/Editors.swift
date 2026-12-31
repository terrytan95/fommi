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
        _enteringCode = State(initialValue: computer == nil && model.codeAttempt != nil)
    }

    private var record: Computer {
        Computer(id: original?.id ?? UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                 addresses: Computer.endpoints(extra.isEmpty ? addresses : addresses + "," + extra) ?? [],
                 kind: kind, nickname: nickname)
    }

    @State private var more = false
    @State private var extra = ""
    @State private var enteringCode: Bool
    @FocusState private var focus: Field?
    private enum Field { case address, name }
    #if os(iOS)
    @State private var scanning = false
    #endif

    var body: some View {
        if original != nil {
            #if os(iOS)
            FittedPanel { edit } actions: { editActions }
            #else
            edit
            #endif
        } else {
            Group {
                if enteringCode {
                    CodeEntry(model: model, initial: Computer.endpoints(addresses)?.first ?? "",
                              back: { enteringCode = false })
                } else {
                    quickAdd
                }
            }
            .pageArrival(enteringCode)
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
                    Image(systemName: "xmark").font(.headline)
                        #if os(iOS)
                        .frame(width: 36, height: 36).background(.secondary.opacity(0.12), in: .circle)
                        #endif
                }
                .actionStyle(circle: true).keyboardShortcut(.cancelAction)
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
                }.labelStyle(.iconOnly).actionStyle(circle: true).accessibilityIdentifier("computer.paste")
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
                    Image(systemName: "pencil")
                        #if os(iOS)
                        .frame(width: 34, height: 38)
                        #endif
                }.accessibilityLabel(L("Edit name")).actionStyle(circle: true)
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
                .actionStyle().font(.subheadline.weight(.medium))
            }
            #if os(macOS)
            identityNote
            #endif
        }
        .controlSize(.large)
        .animateLayout(more)
        .onAppear {
            #if os(macOS)
            focus = .address
            #endif
        }
    }

    private var identityNote: some View {
        Label(L("Saving an address does not pair the device. Connecting shares this device’s name with the computer."), systemImage: "checkmark.shield")
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHint(L("Verify identity when connecting."))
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
                Image(systemName: "chevron.right").rotationEffect(.degrees(more ? 90 : 0)).foregroundStyle(.secondary)
            }
            #if os(iOS)
            .frame(minHeight: 38)
            #endif
            .contentShape(.rect)
        }.actionStyle().accessibilityIdentifier("computer.more")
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
                Text(L("Edit computer")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if model.demo { DemoTag() }
            }
            #if os(iOS)
            SettingsCard(verticalInset: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    names
                    Divider()
                    SettingLine(title: L("Computer type"), icon: kind.symbol, id: "computer.kind") {
                        typePicker.labelsHidden()
                    }
                }
            }
            SettingsCard(verticalInset: 14) { addressField }
            identityNote
            #else
            names
            addressField
            typePicker
            Text(L("Saving an address does not pair the device. Connecting shares this device’s name with the computer."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                editActions
            }
            #endif
        }
        #if os(macOS)
        .textFieldStyle(.roundedBorder).controlSize(.large)
        #else
        .textFieldStyle(.plain)
        #endif
    }

    @ViewBuilder private var names: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Name")).font(.headline)
            TextField(L("Computer name"), text: $name).accessibilityIdentifier("computer.name")
            if !name.isEmpty && (name.count > 128 || name.trimmingCharacters(in: .whitespaces).isEmpty) {
                Text(L("Use a name with 1 to 128 characters.")).foregroundStyle(.red)
            }
        }
        #if os(iOS)
        Divider()
        #endif
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Nickname")).font(.headline)
            TextField(L("Optional, only on this device"), text: $nickname)
                .accessibilityIdentifier("computer.nickname")
            if (record.nickname?.count ?? 0) > 64 {
                Text(L("Use up to 64 characters.")).foregroundStyle(.red)
            }
        }
    }

    private var addressField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Addresses")).font(.headline)
            TextField(L("Host name or IP address"), text: $addresses, axis: .vertical)
                .accessibilityIdentifier("computer.addresses")
                .lineLimit(1...4).autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never).keyboardType(.asciiCapable)
                #endif
            Text(L("Separate up to eight LAN or Tailscale addresses with commas."))
                .font(.callout).foregroundStyle(.secondary)
            if !addresses.isEmpty && Computer.endpoints(addresses) == nil {
                Text(L("Check each host name or IP. Omit URLs, ports and credentials.")).foregroundStyle(.red)
            }
        }
    }

    private var typePicker: some View {
        Picker(L("Computer type"), selection: $kind) {
            ForEach(DeviceKind.allCases, id: \.self) { item in Text(item.title).tag(item) }
        }
    }

    @ViewBuilder private var editActions: some View {
        Button(L("Cancel")) { model.panel = nil }.keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("computer.cancel")
        Button(L("Save")) { model.saveComputer(record) }.accessibilityIdentifier("computer.save")
            #if os(iOS)
            .buttonStyle(PrimaryButton(wide: true))
            #else
            .buttonStyle(PrimaryButton())
            #endif
            .keyboardShortcut(.defaultAction)
            .disabled(!record.valid || model.storageError)
    }
}

struct PictureControls: View {
    @Environment(\.isEnabled) private var enabled
    @Binding var value: Picture
    let capabilities: PictureCapabilities

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsHeading(title: L("Transmission target"))
            SettingsCard {
                field(L("Resolution"), icon: "display", id: "picture.resolution", text: value.resolution.title) {
                    Picker(L("Resolution"), selection: $value.resolution) {
                        ForEach(Picture.Resolution.menuOrder, id: \.self) { item in
                            if item == .auto || item == value.resolution ||
                                capabilities.supports(Picture(resolution: item)) {
                                Text(item.title).tag(item)
                                    .disabled(!capabilities.supports(Picture(resolution: item, rate: value.rate)))
                            }
                        }
                    }
                }
                Divider().padding(.leading, 28)
                field(L("Frame rate"), icon: "speedometer", id: "picture.rate", text: rateTitle) {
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
            }
            Text(capabilities.pairs.isEmpty
                 ? L("Only Auto is available until both devices report support. No picture settings are active.")
                 : L("The picture fits within the selected size without stretching. Frame rates are limits."))
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 3)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var rateTitle: String {
        let sixty = capabilities.supports(Picture(resolution: value.resolution, rate: .sixty))
        return value.rate == .auto && sixty ? L("Auto · 60 fps") : value.rate.title
    }

    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    private func field(_ title: String, icon: String, id: String, text: String,
                       @ViewBuilder picker: () -> some View) -> some View {
        SettingLine(title: title, icon: icon, id: id) {
            #if os(macOS)
            picker().pickerStyle(.menu).labelsHidden()
                .accessibilityLabel(title).accessibilityIdentifier(id)
            #else
            Menu { picker() } label: {
                HStack(spacing: 6) {
                    Text(text).font(.callout.weight(.medium)).monospacedDigit()
                    if enabled {
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.bold())
                    }
                }
                .foregroundStyle(enabled ? theme.accent(scheme) : Color.secondary)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .menuIndicator(.hidden).actionStyle()
            .accessibilityLabel(title).accessibilityValue(text).accessibilityIdentifier(id)
            #endif
        }.foregroundStyle(enabled ? Color.primary : Color.secondary)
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
                SettingSymbol(name: "slider.horizontal.3")
                Text(computer == nil ? L("Default picture settings") : L("Picture settings"))
                    .font(.title2.bold())
                Spacer()
                if model.demo { DemoTag() }
            }
            if let computer {
                SettingsCard {
                    Label(computer.displayName, systemImage: computer.kind.symbol)
                        .font(.headline).lineLimit(2).padding(.vertical, 10)
                    Divider()
                    Toggle(isOn: $useDefaults) {
                        HStack {
                            Text(L("Use app defaults"))
                            Spacer()
                        }
                    }.toggleStyle(.switch)
                        .padding(.vertical, 8)
                        .onChange(of: useDefaults) { _, use in if use { draft = model.library.defaults } }
                }
            }
            PictureControls(value: $draft, capabilities: model.capabilities).disabled(useDefaults)
            Label(L("Resolution controls the transmitted picture. The remote display mode and local zoom stay unchanged."), systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 14) {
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

struct StreamDiagnostics: View {
    let report: StreamReport
    let history: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(L("Decoded"), value: String(format: L("%.1f fps"), report.decodedFPS))
            if let shown = report.shownFPS {
                LabeledContent(L("Displayed"), value: String(format: L("%.1f fps"), shown))
            }
            if history.count > 1 {
                let peak = max(60, history.max() ?? 0)
                Canvas { context, size in
                    var path = Path()
                    for (i, fps) in history.enumerated() {
                        let point = CGPoint(x: size.width * Double(i) / Double(history.count - 1),
                                            y: size.height * (1 - fps / peak))
                        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    context.stroke(path, with: .style(.tint), lineWidth: 2)
                }
                .frame(height: 38).padding(.vertical, 3)
                .accessibilityHidden(true)
                Text(L("Recent decode rate") + String(format: " · %.1f–%.1f fps", history.min() ?? 0, history.max() ?? 0))
                    .font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent(L("QUIC frame share"), value: String(format: "%.1f%%", report.quicPercent))
            if let note = report.pathNote { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct SessionPicture: View {
    let model: Workspace
    var body: some View {
        let state = model.session.picture
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L("Session picture")).font(.system(.title2, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("session.picture.heading")
                Spacer()
                Button { model.pictureOpen = false } label: {
                    Image(systemName: "xmark").font(.callout.bold())
                        #if os(iOS)
                        .frame(width: 29, height: 29).background(.primary.opacity(0.075), in: .circle)
                        .frame(width: 44, height: 44)
                        #endif
                        .contentShape(.rect)
                }.actionStyle(circle: true).accessibilityLabel(L("Close picture settings"))
            }
            if !model.demo, model.session.audio != .unavailable, let viewer = model.viewer {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: Binding(get: { model.session.audio.id != nil }, set: { viewer.setAudio($0) })) {
                        Label(L("Play system audio"), systemImage: "speaker.wave.2")
                    }
                    .toggleStyle(.switch).accessibilityIdentifier("session.systemAudio")
                    Group {
                        switch model.session.audio {
                        case .waiting:
                            Text(L("Waiting for audio from the Mac. Remote input pauses until approval."))
                        case .stopped:
                            Text(L("System audio stopped. Turn it on to request it again."))
                        case .off:
                            Text(L("Requires approval on the Mac for each request."))
                        default: EmptyView()
                        }
                    }.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.demo || model.session.supportsQuality {
                PicturePresetMenu(model: model)
            }
            SessionPickers(model: model, key: model.session.key, selection: state.requested,
                           capabilities: state.capabilities)
                .equatable()
                .disabled(model.session.phase != .connected || state.requestID != nil)
            if state.status == .unsupported || state.status == .failed {
                Label(L("Couldn’t apply this combination. The previous settings are still in use."),
                      systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if state.status == .applying { ProgressView(L("Applying…")) }
            if let applied = state.applied, model.session.phase == .connected {
                SessionResult(model: model, applied: applied, fps: state.measuredFPS)
            } else {
                Label(L("No active picture"), systemImage: "display").foregroundStyle(.secondary)
            }
            if let target = model.session.target {
                let saved = model.library.computer(target)?.picture == state.requested
                Button {
                    model.library.update(target) { $0.picture = state.requested }
                } label: {
                    Label(saved ? L("Saved for this computer") : L("Save for this computer"),
                          systemImage: saved ? "checkmark" : "bookmark")
                        .multilineTextAlignment(.center).padding(.vertical, 6)
                }
                .buttonStyle(PrimaryButton(wide: true))
                .disabled(saved || state.status != .applied || model.session.phase != .connected || model.storageError)
                .accessibilityIdentifier("session.picture.save")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Open menus must not be replaced by a new binding on every video or statistics update.
private struct SessionPickers: View, Equatable {
    let model: Workspace
    let key: StreamKey?
    let selection: Picture
    let capabilities: PictureCapabilities

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.key == rhs.key && lhs.selection == rhs.selection &&
            lhs.capabilities == rhs.capabilities
    }

    var body: some View {
        PictureControls(value: Binding(get: { selection }, set: { value in
            guard model.session.key == key, model.session.phase == .connected else { return }
            model.applyPicture(value)
        }), capabilities: capabilities)
    }
}

private struct SessionResult: View {
    let model: Workspace
    let applied: Picture
    let fps: Double?
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsHeading(title: model.demo ? L("Demo result") : L("Applied"))
            SettingsCard {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Text(applied.resolution.title).font(.system(.title3, design: .rounded, weight: .bold))
                            .fixedSize()
                        Spacer(minLength: 0)
                        rateLimit(applied).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(applied.resolution.title).font(.headline)
                        rateLimit(applied)
                    }
                }.monospacedDigit().padding(.vertical, 10)
                Divider()
                SettingLine(title: L("Measured frame rate"), icon: "waveform.path.ecg", id: "session.fps") {
                    Text(fps.map { String(format: L("%.1f fps"), $0) } ?? L("Not measured"))
                        .fontWeight(.medium).foregroundStyle(fps == nil ? Color.secondary : theme.accent(scheme))
                        .monospacedDigit()
                }.font(.callout)
                if !model.demo, let size = model.session.receivedSize {
                    Divider()
                    DisclosureGroup(L("Connection details")) {
                        VStack(alignment: .leading, spacing: 9) {
                            if let bridge = model.viaBridge {
                                metric(L("Fommi Relay"), bridge)
                            }
                            let codec = model.session.receivedVideo.map { " · " + $0.label } ?? ""
                            metric(L("Received"), "\(Int(size.width)) × \(Int(size.height))" + codec)
                            if let report = model.session.measurements {
                                StreamDiagnostics(report: report, history: model.session.recentFPS)
                                let path = report.usedDatagrams ? "QUIC + TCP" : "TCP"
                                metric(report.embedded ? "Tailscale · " + path : path, String(format: "%.2f Mbps", report.mbps))
                                if let ms = report.roundTripMS { metric("RTT", String(format: "%.1f ms", ms)) }
                                if let ms = report.jitterMS { metric(L("Jitter"), String(format: "%.1f ms", ms)) }
                                if let ms = report.encodeMS { metric(L("Encode"), String(format: "%.1f ms", ms)) }
                                metric(L("Decode"), String(format: "%.1f ms", report.decodeMS))
                                if let ms = report.presentMS { metric(L("Decode to display"), String(format: "%.1f ms", ms)) }
                                if report.lostFrames > 0 {
                                    metric(L("Frame gaps / recoveries"), "\(report.lostFrames) / \(report.recovered)")
                                }
                            }
                            if let latency = model.firstFrameMS {
                                Text(String(format: L("First frame after approval · %d ms"), latency))
                            }
                            if let address = model.endpoint {
                                Divider()
                                Text(address).textSelection(.enabled)
                            }
                        }.font(.callout).monospacedDigit().padding(.vertical, 9)
                    }.disclosureGroupStyle(FullRowDisclosure()).font(.callout.weight(.medium))
                    if model.endpoint != nil {
                        Label(L("TLS 1.3 · Route not verified"), systemImage: "lock.shield")
                            .font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
                    }
                }
            }
        }
    }

    private func rateLimit(_ value: Picture) -> some View {
        Text(String(format: L("Up to %@"), value.rate.title))
            .font(.caption.weight(.semibold)).foregroundStyle(theme.accent(scheme))
            .padding(.horizontal, 9).padding(.vertical, 5).background(theme.soft.opacity(0.18), in: .capsule)
    }

    private func metric(_ name: String, _ value: String) -> some View {
        LabeledContent(name) { Text(value).foregroundStyle(.primary) }
            .foregroundStyle(.secondary)
    }
}

struct SessionCanvas: View {
    let model: Workspace
    #if os(macOS)
    @Environment(\.displayScale) private var displayScale
    #endif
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
                    VideoSurface(frame: frame, cursor: model.session.canvasCursor)
                        .frame(width: viewport.bounds.width, height: viewport.bounds.height)
                        .onChange(of: viewport.bounds.size.applying(.init(scaleX: displayScale, y: displayScale)), initial: true) { _, size in
                            guard !model.demo, model.session.supportsQuality else { return }
                            model.session.viewportPixels = max(size.width, size.height) > 1920 ? size : nil
                        }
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
                // Panel animations must never keep an invalidated desktop frame on screen.
                .transaction { $0.animation = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.demo ? L("Demo desktop · View only") : L("Session picture"))
    }
}

struct DeviceMenu: View {
    let model: Workspace
    let computer: Computer
    @State private var forgetting = false
    @State private var deletion: Computer?
    @State private var deletionFailed = false
    @State private var showingStatus = false
    var body: some View {
        Menu {
            Button(model.connectLabel(computer.id)) { model.performPrimary(computer.id) }
            if !model.demo {
                Button(L("Connection status")) { showingStatus = true }
                    .accessibilityIdentifier("computer.status")
            }
            Button(L("Picture settings")) { model.panel = .picture(computer.id) }
            Button(L("Edit computer")) { model.panel = .computer(computer.id) }
                .disabled(model.session.target == computer.id)
            if !model.demo {
                BridgeRouteMenu(model: model, computer: computer)
            }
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
            Divider()
            Button(role: .destructive) { deletion = computer } label: {
                Label(L("Delete device…"), systemImage: "trash")
            }
            .disabled(!model.canDeleteDevice(computer))
        } label: {
            #if os(iOS)
            Image(systemName: "ellipsis").font(.body.weight(.semibold))
                .frame(width: 44, height: 44).contentShape(.circle)
                .glassEffect(.regular.interactive(), in: .circle)
            #else
            Label(L("Computer actions"), systemImage: "ellipsis")
                .labelStyle(.iconOnly).glassMenuIcon(26)
            #endif
        }
        #if os(macOS)
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        #endif
        .accessibilityLabel(L("Computer actions") + " · " + computer.displayName)
        .disabled(model.deletingDevice == computer.id)
        .alert(String(format: L("Delete “%@”?"), deletion?.displayName ?? ""),
               isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
               presenting: deletion) { record in
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Delete device"), role: .destructive) {
                Task {
                    do { try await model.deleteDevice(record) }
                    catch { deletionFailed = true }
                }
            }
            .disabled(!model.canDeleteDevice(record))
        } message: { _ in
            Text(L("This removes the saved device, its pairing, favorites entry, history and snapshot from this device only."))
        }
        .alert(L("Couldn’t delete device"), isPresented: $deletionFailed) {
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Check that the device is idle and Keychain is unlocked, then try again."))
        }
        .popover(isPresented: $showingStatus) {
            DeviceStatus(model: model, computer: computer)
        }
        .confirmationDialog(L("Forget this pairing?"), isPresented: $forgetting, titleVisibility: .visible) {
            Button(L("Forget pairing"), role: .destructive) { Task { await model.forgetPairing(computer.id) } }
        } message: {
            Text(L("The next connection will require a new identity check. Addresses and preferences stay saved."))
        }
    }
}

private struct DeviceStatus: View {
    let model: Workspace
    let computer: Computer
    @State private var selection: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(iOS)
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(idealWidth: 340, maxWidth: 420)
        .presentationDetents([.medium, .large])
        #else
        content.frame(width: 340)
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(computer.displayName).font(.headline).lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(L("Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ConnectionLabel(model: model, computer: computer)
            if model.session.target != computer.id {
                let result = model.recentPath(computer.id)
                if let result {
                    if let address = result.address, computer.addresses.count > 1 {
                        Text(String(format: L("Checked %@"), address)).privacySensitive()
                    }
                    Text(result.outcome.guidance(forCheck: result.address != nil))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                if !model.library.roles.controller {
                    Text(Problem.chooseController.message)
                } else if computer.bridge?.automatic == false {
                    Text(L("Relay only. Connect to test the bridge and host together."))
                } else if let first = computer.addresses.first {
                    let address = selection.flatMap { computer.addresses.contains($0) ? $0 : nil } ?? result?.address ?? first
                    if computer.addresses.count > 1 {
                        Picker(L("Addresses"), selection: Binding(get: { address }, set: { selection = $0 })) {
                            ForEach(computer.addresses, id: \.self) { Text($0) }
                        }.privacySensitive().disabled(model.paths[computer.id] == .probing)
                    } else {
                        Text(first).font(.callout.monospaced()).privacySensitive()
                    }
                    Text(L("Checks this address directly without requesting access. Results expire after 30 seconds."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(L("Check Fommi")) {
                        selection = address
                        model.checkDevice(computer.id, address: address)
                    }
                    .buttonStyle(PrimaryButton(wide: true))
                    .disabled(!model.canCheck(computer))
                    .accessibilityIdentifier("computer.check")
                }
            }
        }
        .padding(20)
    }
}
