import Network
import SwiftUI

struct PairTickets: View {
    private static let illustration = Mascot.artwork("PairingTickets")
    var body: some View {
        Self.illustration.resizable().interpolation(.high).scaledToFit().accessibilityHidden(true)
    }
}

struct DigitBoxes: View {
    let value: String
    let focused: Bool

    var body: some View {
        let characters = Array(value)
        HStack(spacing: 7) {
            ForEach(0..<6, id: \.self) { index in
                let active = focused && index == min(5, characters.count)
                Text(index < characters.count ? String(characters[index]) : " ")
                    .font(.system(size: 29, weight: .bold, design: .rounded)).monospacedDigit()
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Color.mintLeaf.opacity(0.13), in: .rect(cornerRadius: 13))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13)
                            .stroke(Color.mintLeaf.opacity(active ? 1 : 0.35), lineWidth: active ? 2 : 1)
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
    let model: Workspace
    let initial: String
    let back: () -> Void
    @State private var discovery = NearbyCodeHosts()
    @State private var selected: NWEndpoint?
    @State private var manual = false
    @State private var address = ""
    @State private var code = ""
    @State private var issue: String?
    private struct Attempt: Equatable {
        let address: String
        let service: NWEndpoint?
    }
    @State private var attempt: Attempt?
    @FocusState private var focused: Bool
    #if os(iOS)
    @State private var scanning = false
    @Environment(\.scenePhase) private var phase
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

    var body: some View {
        VStack(spacing: 18) {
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
                Text(L("Pairing code")).font(.headline)
                Spacer()
                Button { scanning = true } label: {
                    Label(L("Scan QR code"), systemImage: "qrcode.viewfinder")
                        .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }.disabled(attempt != nil)
            }
            .fullScreenCover(isPresented: $scanning) { PairingScanner(model: model) }
            PairTickets().frame(height: focused ? 96 : 158)
            fields
            submit
            useAddress
            #endif
        }
        .onAppear {
            address = initial
            manual = !initial.isEmpty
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
        .onChange(of: phase) { _, phase in
            if phase == .background { reset(); model.panel = nil }
        }
        #endif
        .task(id: attempt) {
            if let request = attempt { await join(request) }
        }
        .controlSize(.large)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L("Add computer")).font(.system(.title, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(L("Enter the six digits on the host to start remote control."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            target
            ZStack {
                TextField(L("Pairing code"), text: Binding(get: { code }, set: update))
                    .accessibilityIdentifier("code.digits")
                    .textFieldStyle(.plain).font(.title.monospacedDigit())
                    .disableAutocorrection(true).foregroundStyle(.clear).tint(.clear)
                    .focused($focused)
                    .privacySensitive()
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                DigitBoxes(value: code, focused: focused)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
            .contentShape(.rect).onTapGesture { focused = true }
            if let issue {
                Text(issue).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("code.issue")
            }
            HStack {
                PasteButton(payloadType: String.self) { values in
                    if let value = values.first { update(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
                }.buttonStyle(.plain).controlSize(.small)
                Spacer()
                #if os(macOS)
                Button(L("Show a pairing code")) { model.panel = .controlCode }
                    .buttonStyle(.link).accessibilityIdentifier("code.host")
                #endif
            }
        }.disabled(attempt != nil)
    }

    @ViewBuilder private var target: some View {
        if !manual && !discovery.hosts.isEmpty {
            Menu {
                ForEach(discovery.hosts, id: \.self) { entry in
                    Button(entry.codeName ?? "") { selected = entry; code = ""; issue = nil }
                }
                Divider()
                Button(L("Enter an address")) { manual = true; selected = nil; code = ""; discovery.stop() }
            } label: {
                Label(service?.codeName ?? L("Choose a computer"), systemImage: "desktopcomputer")
            }.accessibilityIdentifier("code.nearby")
        } else {
            HStack {
                TextField(L("Host name or IP address"), text: $address)
                    .autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("code.address")
                    #if os(iOS)
                    .keyboardType(.asciiCapable).textInputAutocapitalization(.never)
                    #endif
                    .onChange(of: address) { _, _ in
                        if !address.isEmpty { manual = true; discovery.stop() }
                    }
                Button { address = ""; selected = nil; code = ""; manual = false; discovery.start() } label: {
                    Image(systemName: "dot.radiowaves.left.and.right").frame(width: 32, height: 36)
                }.buttonStyle(.plain).accessibilityLabel(L("Find nearby computers"))
            }
        }
    }

    private var submit: some View {
        Button {
            focused = false
            issue = nil
            attempt = Attempt(address: destination ?? "", service: service)
        } label: {
            if attempt != nil { ProgressView().controlSize(.small) }
            else { Text(L("Continue")) }
        }
        #if os(iOS)
        .buttonStyle(PrimaryButton(wide: true))
        #else
        .buttonStyle(PrimaryButton())
        #endif
        .keyboardShortcut(.defaultAction).accessibilityIdentifier("code.continue")
        .disabled(!PairDigits.valid(code) || (service == nil && destination == nil) || attempt != nil)
    }

    private var cancel: some View {
        Button { reset(); model.panel = nil } label: {
            #if os(iOS)
            Image(systemName: "xmark").frame(width: 36, height: 36).background(.secondary.opacity(0.13), in: .circle)
            #else
            Text(L("Cancel"))
            #endif
        }
        .accessibilityLabel(L("Cancel")).accessibilityIdentifier("code.cancel")
        .keyboardShortcut(.cancelAction)
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
    }

    private var useAddress: some View {
        Button(L("Use an address instead")) { reset(); back() }
            .buttonStyle(.plain).foregroundStyle(.tint).disabled(attempt != nil)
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
        attempt = nil
        code = ""
        discovery.stop()
    }

    private func join(_ request: Attempt) async {
        do {
            try await model.joinWithCode(code, address: request.address, nearby: request.service)
        } catch {
            guard attempt == request, !Task.isCancelled else { return }
            issue = (error as? Problem ?? .invalidCode).message
            code = ""
            attempt = nil
            focused = true
        }
    }
}
