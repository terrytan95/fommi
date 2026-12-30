import SwiftUI
#if os(iOS)
import SafariServices
#endif

struct TailnetPage: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    private var directory: TailnetDirectory { model.tailnet }
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    @Environment(\.scenePhase) private var phase
    #endif

    var visible: Bool {
        guard !model.demo, model.section == .tailscale else { return false }
        #if os(macOS)
        // NSHostingView has no SwiftUI scene to drive scenePhase.
        return model.windowPresented
        #else
        return phase != .background
        #endif
    }
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var clientID = ""
    @State private var secret = ""
    @State private var query = ""
    @State private var advanced = false
    #if os(iOS)
    @State private var signInSheet: SignInSheet?
    #endif
    @State private var confirmUnlink = false
    @State private var clientMissing = false
    @State private var operation: Task<Void, Never>?
    private var accent: Color { theme.accent(scheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                HStack {
                    Label { Text(verbatim: "Tailscale") } icon: { TailscaleMark(size: 34) }
                        .font(.system(.title, design: .rounded, weight: .bold))
                    Spacer()
                    if directory.busy && (directory.snapshot != nil || directory.binding == nil) {
                        ProgressView().controlSize(.small)
                    }
                    if directory.binding != nil {
                        Button { run { await directory.refresh() } } label: {
                            Label(L("Refresh devices"), systemImage: "arrow.clockwise")
                                .labelStyle(.iconOnly).frame(minWidth: 36, minHeight: 36)
                        }.disabled(directory.busy).accessibilityIdentifier("tailnet.refresh")
                    }
                }
                if let issue = directory.error {
                    Label(issue.message, systemImage: "exclamationmark.triangle")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if directory.signingIn {
                    HStack {
                        Text(L("Waiting for Tailscale…"))
                        Spacer()
                        Button(L("Cancel"), role: .cancel) { operation?.cancel() }
                    }
                } else if directory.binding == nil {
                    signIn
                } else {
                    if let snapshot = directory.snapshot {
                        devices(snapshot)
                    } else if directory.busy {
                        ProgressView(L("Loading devices…")).accessibilityIdentifier("tailnet.loading")
                    } else {
                        #if os(iOS)
                        if directory.error == .reauthenticate {
                            loginButton
                        } else { retryButton }
                        #else
                        retryButton
                        #endif
                    }
                    if directory.embedded && model.session.target != nil {
                        Text(L("End the session before unlinking this device.")).font(.callout)
                    } else {
                        Button(L("Unlink Tailscale"), role: .destructive) { confirmUnlink = true }
                            .disabled(directory.busy).accessibilityIdentifier("tailnet.unlink")
                    }
                }
            }
            .frame(maxWidth: 900, alignment: .leading).padding(22)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Mist())
        .tint(accent)
        .task(id: visible) {
            guard visible else { leave(); return }
            await directory.refresh()
        }
        .onDisappear { leave() }
        #if os(iOS)
        .sheet(item: $signInSheet) { sheet in
            sheet.ignoresSafeArea()
        }
        #endif
        .alert(L("Unlink Tailscale?"), isPresented: $confirmUnlink) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Unlink Tailscale"), role: .destructive) {
                query = ""
                run { await directory.unlink() }
            }
        } message: {
            Text(directory.embedded
                 ? L("This removes Fommi’s local Tailscale identity. Remove its device entry in Tailscale separately. Paired computers stay saved.")
                 : L("Remove this binding and its saved credential from Fommi. Paired computers, Tailscale and active sessions stay as they are."))
        }
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        guard !directory.busy, !model.demo else { return }
        operation?.cancel()
        operation = Task { if !Task.isCancelled { await action() } }
    }

    private func leave() {
        operation?.cancel()
        #if os(iOS)
        signInSheet = nil
        #endif
        advanced = false
        clientID = ""
        secret = ""
        query = ""
        directory.clear()
    }

    private var retryButton: some View {
        Button(L("Try again")) { run { await directory.refresh() } }
            .accessibilityIdentifier("tailnet.retry")
    }

    #if os(iOS)
    private struct SignInSheet: Identifiable, UIViewControllerRepresentable {
        let id = UUID()
        let url: URL

        func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
        func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
    }

    private var loginButton: some View {
        Button(L("Sign in to Tailscale")) {
            run {
                await directory.signIn { signInSheet = SignInSheet(url: $0) }
                signInSheet = nil
            }
        }
        .buttonStyle(PrimaryButton(wide: true))
        .accessibilityIdentifier("tailnet.login")
    }
    #endif

    private var signIn: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L("Find computers on your private network. Trusted devices can reconnect without approval."))
                .foregroundStyle(.secondary)
            #if os(macOS)
            VStack(alignment: .leading, spacing: 12) {
                Label(L("Use this Mac’s Tailscale account"), systemImage: "laptopcomputer").font(.headline)
                Text(L("Show devices visible to the Tailscale app on this Mac. Your network policy can limit this list."))
                    .foregroundStyle(.secondary)
                HStack {
                    Button(L("Link current account")) { run { await directory.bind() } }
                        .buttonStyle(PrimaryButton()).accessibilityIdentifier("tailnet.local")
                    Button(L("Open Tailscale")) {
                        run {
                            do { try await TailnetClient.signIn(); clientMissing = false }
                            catch { clientMissing = true }
                        }
                    }
                }
                if clientMissing { Text(TailnetError.client.message).font(.callout) }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading).controlGlass(solid)
            #else
            VStack(alignment: .leading, spacing: 16) {
                Text(L("Sign in without a client ID or secret. Fommi appears as a separate device in your tailnet."))
                    .fixedSize(horizontal: false, vertical: true)
                loginButton
                Text(L("Your network policy determines which devices appear. Your system VPN stays unchanged."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(18).controlGlass(solid)
            #endif
            DisclosureGroup(isExpanded: $advanced) {
                advancedDirectory.padding(.top, 12)
            } label: {
                Label(L("Advanced directory access"), systemImage: "person.2")
            }
            .padding(18).controlGlass(solid)
            .onChange(of: advanced) { _, expanded in
                if !expanded { clientID = ""; secret = "" }
            }
        }
        .disabled(directory.busy || model.demo)
    }

    private var advancedDirectory: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("All devices in a tailnet")).font(.headline)
            Text(L("Sign in on Tailscale’s website. Create a dedicated OAuth client with only the read-only devices:core:read scope."))
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            SwiftUI.Link(destination: URL(string: "https://console.tailscale.com/admin/settings/trust-credentials")!) {
                Label(L("Open Tailscale admin console"), systemImage: "arrow.up.right.square")
            }.accessibilityIdentifier("tailnet.console")
            Group {
                TextField(L("OAuth client ID"), text: $clientID)
                    .accessibilityIdentifier("tailnet.id")
                SecureField(L("OAuth client secret"), text: $secret)
                    .accessibilityIdentifier("tailnet.secret")
            }
            .textFieldStyle(.roundedBorder).privacySensitive().autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            Button(L("Link device directory")) {
                let value = credentials
                secret = ""
                run { await directory.bind(value) }
            }
            .buttonStyle(PrimaryButton(wide: true)).disabled(!credentials.valid)
            .accessibilityIdentifier("tailnet.bind")
            Text(L("The credential is saved only in this device’s Keychain after verification. Never enter your password or a device auth key."))
                .font(.footnote).foregroundStyle(.secondary)
            Text(L("Connect the Tailscale app on both devices to reach a computer. Linking here doesn’t change VPN settings."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var credentials: TailnetCredential {
        TailnetCredential(clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines),
                          secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @ViewBuilder private func devices(_ snapshot: TailnetSnapshot) -> some View {
        let filtered = snapshot.devices.filter {
            query.isEmpty || [$0.name, $0.os, $0.owner, $0.addresses.joined(separator: " ")]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
        VStack(alignment: .leading, spacing: 9) {
            Text(snapshot.isEmbedded ? L("Visible to Fommi") :
                 snapshot.isLocal ? L("Visible on this Mac") : L("All devices in a tailnet")).font(.headline)
            Text(snapshot.account).foregroundStyle(.secondary).privacySensitive().textSelection(.enabled)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Search devices"), text: $query).textFieldStyle(.plain).autocorrectionDisabled()
                    .accessibilityIdentifier("tailnet.filter")
                Text("\(filtered.count) / \(snapshot.devices.count)").monospacedDigit().foregroundStyle(.secondary)
            }.padding(12).controlGlass(solid, radius: 14)
        }
        Text(L("Check Fommi contacts only the selected computer. No reply can mean sharing is off. It cannot prove the app is missing."))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !model.library.roles.controller { Text(Problem.chooseController.message) }
        if filtered.isEmpty {
            ContentUnavailableView(L("No matching devices"), systemImage: "network.slash")
        } else {
            LazyVStack(spacing: 11) {
                ForEach(filtered) { node in
                    if directory.fresh(node) != nil {
                        TimelineView(.periodic(from: .now, by: 2)) { _ in
                            row(node)
                        }
                    } else { row(node) }
                }
            }
        }
    }

    private func row(_ node: TailnetDevice) -> some View {
        let ready = directory.fresh(node)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: node.desktop?.symbol ?? (node.os.lowercased() == "ios" ? "iphone" : "network"))
                    .font(.title2).foregroundStyle(accent).frame(width: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.name).font(.headline).textSelection(.enabled)
                    Text([node.os, node.addresses.first, node.owner].compactMap { $0 }.filter { !$0.isEmpty }
                        .joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer(minLength: 4)
                Text(node.online.map { $0 ? L("Online") : L("Offline") } ?? L("Status unknown"))
                    .font(.caption.weight(.medium)).foregroundStyle(node.online == true ? accent : Color.secondary)
            }
            .privacySensitive()
            Label(status(node, ready), systemImage: node.isLocal || ready != nil ? "checkmark.circle" : "questionmark.circle")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if node.endpoint != nil {
                HStack {
                    if directory.checking == node.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(L("Check Fommi")) { run { await directory.act(on: node, in: model, connect: false) } }
                            .buttonStyle(.bordered)
                        if let ready {
                            Button(ready.control ? L("Request control") : L("Request view")) {
                                run { await directory.act(on: node, in: model, connect: true) }
                            }.buttonStyle(.borderedProminent)
                        }
                    }
                }.disabled(directory.busy || !model.canUseDirectory)
                if ready != nil {
                    Text(L("A request adds new computers to your list. Compare fingerprints and wait for approval."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.opacity(0.75), in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.secondary.opacity(0.12)))
    }

    private func status(_ node: TailnetDevice, _ ready: HostAvailability?) -> String {
        if node.isLocal { return L("This device · Fommi installed") }
        if node.desktop == nil { return L("Fommi unknown · Hosting unsupported") }
        if node.authorized == false { return L("Fommi unknown · Network approval required") }
        if node.online == false { return L("Fommi unknown · Device offline") }
        if node.endpoint == nil { return L("Fommi unknown · No usable Tailscale address") }
        if let ready {
            let known = model.pins.values.contains(ready.peer)
            let state = known ? L("Fommi verified") : L("Fommi responded · Verify identity")
            return state + " · " + (ready.control ? L("Control can be requested") : L("View only"))
        }
        switch directory.outcomes[node.id] {
        case .failed(.changedPeer): return Problem.changedPeer.message
        case .failed(.duplicatePeer): return Problem.duplicatePeer.message
        case .failed(.secureStore): return Problem.secureStore.message
        case .failed: return L("Fommi unconfirmed · Cannot request a session")
        case .available: return L("Status expired · Check again")
        case nil: return L("Fommi and remote control not checked")
        }
    }
}

extension TailnetError {
    var message: String {
        switch self {
        case .client: L("Install the signed Tailscale app in Applications and open it to sign in.")
        case .signedOut: L("Sign in and connect in Tailscale, then try again.")
        case .reauthenticate: L("Sign in to Tailscale again to see your devices.")
        case .awaitingApproval: L("Ask your network administrator to approve this Fommi device, then try again.")
        case .authorizationFailed: L("Couldn’t complete Tailscale sign-in. Try again.")
        case .changed: L("The account or device changed. Check the directory or unlink and sign in again.")
        case .credentials: L("Enter a dedicated read-only OAuth client ID and secret.")
        case .denied: L("Tailscale denied access. Check the client and the devices:core:read scope.")
        case .throttled: L("Tailscale is limiting requests. Try again later.")
        case .invalid: L("Tailscale returned an incomplete directory. Try again later.")
        case .network: L("Couldn’t load the device directory. Check your connection and try again.")
        case .keychain: L("Couldn’t access the saved credential. Check Keychain access and try again.")
        }
    }
}
