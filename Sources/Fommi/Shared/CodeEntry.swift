import Network
import SwiftUI

struct PairTickets: View {
    private static let illustration = Mascot.artwork("PairingTickets")
    var body: some View {
        Self.illustration.resizable().interpolation(.high).scaledToFit().accessibilityHidden(true)
    }
}

private extension Color {
    static func codeSurface(_ scheme: ColorScheme) -> Color {
        .white.opacity(scheme == .dark ? 0.085 : 0.84)
    }
}

struct DigitBoxes: View {
    @Environment(\.fommiTheme) private var theme
    let value: String
    let focused: Bool
    var grouped = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let characters = Array(value)
        let accent: Color = theme.accent(scheme)
        HStack(spacing: grouped ? 8 : 7) {
            ForEach(0..<6, id: \.self) { index in
                if grouped && index == 3 {
                    Capsule().fill(.secondary.opacity(0.5)).frame(width: 10, height: 3)
                }
                let active = focused && index == min(5, characters.count)
                Text(index < characters.count ? String(characters[index]) : " ")
                    .font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.35)
                    .frame(maxWidth: .infinity, minHeight: grouped ? 62 : 54)
                    .background(grouped ? Color.codeSurface(scheme) : theme.soft.opacity(0.13),
                                in: .rect(cornerRadius: 13))
                    .shadow(color: .black.opacity(grouped ? 0.045 : 0), radius: 3, y: 2)
                    .overlay {
                        RoundedRectangle(cornerRadius: 13)
                            .stroke(active ? accent : grouped ? .primary.opacity(0.13) : theme.soft.opacity(0.35),
                                    lineWidth: active ? 2 : 1)
                    }
            }
        }
        .privacySensitive()
    }
}

@MainActor @Observable
private final class NearbyCodeHosts {
    private(set) var hosts: [NWEndpoint] = []
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let current = NWBrowser(for: .bonjour(type: PairDigits.service, domain: nil), using: .tcp)
        browser = current
        current.browseResultsChangedHandler = { [weak self, weak current] results, _ in
            let endpoints = Set(results.map(\.endpoint).filter { $0.codeName != nil })
            Task { @MainActor in
                guard let self, let current, self.browser === current else { return }
                self.hosts = endpoints.sorted { ($0.codeName ?? "") < ($1.codeName ?? "") }
            }
        }
        current.start(queue: FommiTLS.io)
    }

    func stop() {
        browser?.cancel()
        browser = nil
        hosts = []
    }
}

struct CodeEntry: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let initial: String
    let back: () -> Void
    @State private var discovery = NearbyCodeHosts()
    @State private var selected: NWEndpoint?
    @State private var manual = false
    @State private var address = ""
    @State private var code = ""
    @State private var trust = false
    @State private var issue: String?
    private var attempt: CodeAttempt? { model.codeAttempt }
    @FocusState private var focused: Bool
    #if os(iOS)
    @State private var scanning = false
    @FocusState private var editingAddress: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.horizontalSizeClass) private var widthClass
    private var accent: Color { theme.accent(scheme) }
    private var compact: Bool { focused || editingAddress || heightClass == .compact }
    private var typingCode: Bool { focused && widthClass == .compact }
    @Environment(\.scenePhase) private var phase
    #else
    private let typingCode = false
    #endif

    private var destination: String? {
        guard let values = Computer.endpoints(address), values.count == 1 else { return nil }
        return values.first
    }
    private var service: NWEndpoint? {
        guard !manual else { return nil }
        if let selected { return discovery.hosts.contains(selected) ? selected : nil }
        return discovery.hosts.count == 1 ? discovery.hosts.first : nil
    }

    private var explanation: String {
        trust ? L("Approve once on the computer to reconnect without asking while sharing is on.") :
            L("Enter the six-digit code shown on your computer to control it for one session.")
    }

    var body: some View {
        VStack(spacing: typingCode ? 7 : 14) {
            #if os(macOS)
            HStack(spacing: 22) {
                PairTickets().frame(width: 194)
                Divider().frame(height: 206)
                fields
            }
            Divider()
            HStack(spacing: 14) {
                useAddress
                Spacer()
                cancel
                submit
            }
            #else
            HStack {
                cancel
                Spacer()
                Button { scanning = true } label: {
                    Label(L("Scan QR code"), systemImage: "qrcode.viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 15).frame(minHeight: 44)
                        .background(accent.opacity(0.09), in: .capsule)
                }
                .buttonStyle(PressFeedback()).foregroundStyle(accent)
                .accessibilityIdentifier("code.scan").disabled(attempt != nil)
            }
            .fullScreenCover(isPresented: $scanning) { PairingScanner(model: model) }
            VStack(spacing: 10) {
                if !compact {
                    PairTickets().frame(height: 154)
                        .shadow(color: theme.soft.opacity(0.2), radius: 15, y: 8)
                        .padding(.bottom, 4)
                }
                if !typingCode {
                    Text(L("Pair a computer"))
                        .font(.system(compact ? .title2 : .largeTitle, design: .rounded, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                }
                Text(explanation)
                    .font(typingCode ? .subheadline : .body).foregroundStyle(.primary.opacity(0.76))
                    .multilineTextAlignment(.center).frame(maxWidth: 348)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, compact ? 0 : 6)
            fields
            VStack(spacing: 8) {
                submit
                useAddress
            }
            .padding(.top, compact ? 0 : 12)
            #endif
        }
        .animateLayout(manual)
        .onAppear {
            address = attempt?.address ?? initial
            manual = !address.isEmpty
            if let attempt {
                selected = attempt.service
                trust = attempt.trust
            }
            if !manual { discovery.start() }
            #if os(macOS)
            focused = true
            #endif
        }
        .onDisappear { reset() }
        .onChange(of: discovery.hosts) { _, hosts in
            if let selected, !hosts.contains(selected), attempt == nil {
                code = ""
                issue = L("Choose a computer")
            }
        }
        #if os(iOS)
        .tint(accent)
        .frame(maxWidth: 440)
        .onChange(of: phase) { _, phase in
            if phase == .background, attempt?.trust != true { reset(); model.panel = nil }
        }
        #endif
        .task(id: attempt?.result) {
            if let request = attempt { await join(request) }
        }
        .controlSize(.large)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: typingCode ? 8 : 13) {
            #if os(macOS)
            Text(L("Add computer")).font(.system(.title, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(explanation)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            target
            digitInput
            #else
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(L("Computer")).font(.headline)
                    Spacer()
                    if manual {
                        Button {
                            editingAddress = false
                            address = ""
                            selected = nil
                            code = ""
                            issue = nil
                            manual = false
                            discovery.start()
                        } label: {
                            Label(L("Nearby"), systemImage: "dot.radiowaves.left.and.right")
                                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        }.buttonStyle(PressFeedback()).foregroundStyle(accent)
                        .accessibilityLabel(L("Find nearby computers"))
                    }
                }
                .frame(minHeight: 44)
                target
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: typingCode ? 48 : 56)
                    .background(Color.codeSurface(scheme), in: .rect(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(editingAddress ? accent : .primary.opacity(0.13), lineWidth: editingAddress ? 2 : 1)
                    }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Pairing code")).font(.headline)
                    Spacer()
                    paste
                }.frame(minHeight: 44)
                digitInput
            }
            .padding(.top, compact ? 0 : 6)
            #endif
            if let challenge = model.trustChallenge {
                VStack(alignment: .leading, spacing: 4) {
                    if let name = challenge.deviceName {
                        Label(L("Waiting for approval on the computer…"), systemImage: "clock")
                            .font(.callout.weight(.medium))
                        Text(verbatim: name).font(.body).foregroundStyle(.secondary)
                    } else {
                        Text(L("Compare both fingerprints and approve on the computer.")).font(.callout.bold())
                        Text(L("Host") + "  " + challenge.host.display)
                        Text(L("Controller") + "  " + challenge.controller.display)
                    }
                }
                .font(.footnote.monospaced()).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("code.approval")
            } else {
                Picker(L("Connection type"), selection: $trust) {
                    Text(L("This session only")).tag(false)
                    Text(L("Long-term trust")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("code.mode")
            }
            if let issue {
                Text(issue).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("code.issue")
            }
            #if os(macOS)
            HStack {
                paste
                Spacer()
                Button(L("Show a pairing code")) { model.panel = .controlCode }
                    .buttonStyle(.glass).accessibilityIdentifier("code.host")
            }
            #endif
        }.disabled(attempt != nil)
    }

    private var digitInput: some View {
        ZStack {
            TextField("", text: Binding(get: { code }, set: update))
                .accessibilityLabel(L("Pairing code"))
                .accessibilityIdentifier("code.digits")
                .textFieldStyle(.plain).font(.title.monospacedDigit())
                .disableAutocorrection(true).foregroundStyle(.clear).tint(.clear)
                .focused($focused)
                .privacySensitive()
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            #if os(iOS)
            DigitBoxes(value: code, focused: focused, grouped: true)
                .accessibilityHidden(true).allowsHitTesting(false)
            #else
            DigitBoxes(value: code, focused: focused)
                .accessibilityHidden(true).allowsHitTesting(false)
            #endif
        }
        .contentShape(.rect).onTapGesture { focused = true }
    }

    private var paste: some View {
        PasteButton(payloadType: String.self) { values in
            if let value = values.first { update(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        .actionStyle().controlSize(.small)
        #if os(iOS)
        .buttonBorderShape(.capsule)
        .clipShape(.capsule)
        #endif
        .accessibilityIdentifier("code.paste")
    }

    @ViewBuilder private var target: some View {
        if let name = attempt?.service?.codeName {
            Label(name, systemImage: "desktopcomputer")
        } else if !manual && !discovery.hosts.isEmpty {
            Menu {
                ForEach(discovery.hosts, id: \.self) { entry in
                    Button(entry.codeName ?? "") { selected = entry; code = ""; issue = nil }
                }
                Divider()
                Button(L("Enter an address")) { manual = true; selected = nil; code = ""; discovery.stop() }
            } label: {
                HStack {
                    Label(service?.codeName ?? L("Choose a computer"), systemImage: "desktopcomputer")
                    #if os(iOS)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.bold())
                    #endif
                }
            }.accessibilityIdentifier("code.nearby")
        } else {
            HStack {
                #if os(iOS)
                Image(systemName: "desktopcomputer").foregroundStyle(accent)
                    .padding(.trailing, 4).accessibilityHidden(true)
                #endif
                TextField(L("Host name or IP address"), text: $address)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("code.address")
                    #if os(iOS)
                    .keyboardType(.asciiCapable).textInputAutocapitalization(.never)
                    .textFieldStyle(.plain).focused($editingAddress)
                    .submitLabel(.next).onSubmit { focused = true }
                    #else
                    .textFieldStyle(.roundedBorder)
                    #endif
                    .onChange(of: address) { _, _ in
                        if !address.isEmpty { manual = true; discovery.stop() }
                    }
                #if os(iOS)
                if !address.isEmpty {
                    Button { address = ""; issue = nil; editingAddress = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 38, height: 44)
                    }.buttonStyle(PressFeedback()).accessibilityLabel(L("Clear address"))
                }
                #else
                Button { address = ""; selected = nil; code = ""; manual = false; discovery.start() } label: {
                    Image(systemName: "dot.radiowaves.left.and.right")
                }.actionStyle(circle: true).controlSize(.large).accessibilityLabel(L("Find nearby computers"))
                #endif
            }
        }
    }

    private var canConnect: Bool {
        PairDigits.valid(code) && (service != nil || destination != nil) && attempt == nil
    }

    private var submit: some View {
        Button {
            focused = false
            issue = nil
            #if os(iOS)
            editingAddress = false
            #endif
            model.submitCode(code, address: destination ?? "", nearby: service, trust: trust)
        } label: {
            Group {
                if attempt != nil { ProgressView().controlSize(.small) }
                else {
                    #if os(iOS)
                    Text(L("Connect")).font(.headline)
                    #else
                    Text(L("Continue"))
                    #endif
                }
            }
            #if os(iOS)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(canConnect ? Color.white : Color.primary.opacity(0.84))
            .background(canConnect ? theme.strong : theme.soft.opacity(0.18), in: .capsule)
            .contentShape(.capsule)
            #endif
        }
        #if os(iOS)
        .buttonStyle(PressFeedback())
        #else
        .buttonStyle(PrimaryButton())
        #endif
        .keyboardShortcut(.defaultAction).accessibilityIdentifier("code.continue")
        .disabled(!canConnect)
    }

    private var cancel: some View {
        Button { reset(); model.panel = nil } label: {
            #if os(iOS)
            Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                .background(.secondary.opacity(0.1), in: .circle)
            #else
            Text(L("Cancel"))
            #endif
        }
        .accessibilityLabel(L("Cancel")).accessibilityIdentifier("code.cancel")
        .keyboardShortcut(.cancelAction)
        #if os(iOS)
        .buttonStyle(PressFeedback())
        #endif
    }

    private var useAddress: some View {
        Button { reset(); back() } label: {
            #if os(iOS)
            Text(L("Add without a code")).font(.subheadline.weight(.medium)).frame(minHeight: 44)
            #else
            Text(L("Use an address instead"))
            #endif
        }
        .actionStyle().foregroundStyle(.tint).disabled(attempt != nil)
        .accessibilityIdentifier("code.back")
    }

    private func update(_ value: String) {
        guard let valid = PairDigits.normalized(value) else {
            code = ""
            issue = L("Enter six digits from 0 to 9.")
            return
        }
        issue = nil
        if code.isEmpty && !valid.isEmpty { selected = service }
        code = valid
    }

    private func reset() {
        code = ""
        discovery.stop()
    }

    private func join(_ request: CodeAttempt) async {
        do {
            try await request.result.value
        } catch {
            guard attempt?.result == request.result, !Task.isCancelled else { return }
            if request.trust, error as? Problem == .incompatible {
                issue = L("Update Fommi on the computer or choose This session only.")
            } else {
                issue = (error as? Problem ?? .invalidCode).message
            }
            code = ""
            model.codeAttempt = nil
            focused = true
        }
    }
}
