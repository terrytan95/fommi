import SwiftUI
#if os(iOS)
import SafariServices
#endif

struct TailnetPage: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    private var directory: TailnetDirectory { model.tailnet }
    @Environment(\.dynamicTypeSize) private var typeSize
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
    @State private var unlinking = false
    @State private var confirmUnlink = false
    @State private var clientMissing = false
    @State private var operation: Task<Void, Never>?
    private var accent: Color { theme.accent(scheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                header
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
                    } else if unlinking {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if directory.busy {
                        ZStack {
                            Color.clear.containerRelativeFrame(.vertical) { height, _ in height * 0.66 }
                            loading
                        }
                    } else {
                        #if os(iOS)
                        if directory.error == .reauthenticate {
                            loginButton
                        } else { retryButton }
                        #else
                        retryButton
                        #endif
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading).padding(20)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .pageArrival([directory.signingIn, directory.binding != nil, directory.snapshot != nil])
        #if os(iOS)
        .background(Mist())
        #endif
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
                run {
                    unlinking = true
                    defer { unlinking = false }
                    await directory.unlink()
                }
            }
        } message: {
            Text(directory.embedded
                 ? L("This removes Fommi’s local Tailscale identity. Remove its device entry in Tailscale separately. Paired computers stay saved.")
                 : L("Unlinking ends access through this account. Paired computers stay saved."))
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label { Text(verbatim: "Tailscale") } icon: { TailscaleMark(size: 30) }
                .font(.system(.title, design: .rounded, weight: .bold))
                .minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if directory.binding != nil && !directory.signingIn && (!directory.busy || directory.snapshot != nil) {
                Button { run { await directory.refresh() } } label: {
                    Label(L("Refresh devices"), systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                        #if os(iOS)
                        .frame(width: 44, height: 44).background(accent.opacity(0.1), in: .circle)
                        #else
                        .glassMenuIcon(32, enabled: !directory.busy)
                        #endif
                }
                .buttonStyle(PressFeedback()).foregroundStyle(accent)
                .disabled(directory.busy).accessibilityIdentifier("tailnet.refresh")
                Menu {
                    if let snapshot = directory.snapshot {
                        Text(snapshot.isEmbedded ? L("Visible to Fommi") :
                             snapshot.isLocal ? L("Visible on this Mac") : L("All devices in a tailnet"))
                        Divider()
                    }
                    if directory.embedded && model.session.target != nil {
                        Text(L("End the session before unlinking this device."))
                    } else {
                        Button(role: .destructive) { confirmUnlink = true } label: {
                            Label(L("Unlink Tailscale"), systemImage: "minus.circle")
                        }.accessibilityIdentifier("tailnet.unlink")
                    }
                } label: {
                    Label(L("More options"), systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                        #if os(macOS)
                        .glassMenuIcon(32, enabled: !directory.busy)
                        #else
                        .frame(width: 44, height: 44).background(.secondary.opacity(0.09), in: .circle)
                        #endif
                }
                #if os(macOS)
                .menuStyle(.button).buttonStyle(.plain)
                #else
                .menuStyle(.borderlessButton)
                #endif
                .menuIndicator(.hidden)
                .fixedSize().disabled(directory.busy).accessibilityIdentifier("tailnet.options")
            } else if directory.busy && (directory.binding == nil || directory.signingIn) {
                ProgressView().controlSize(.small)
            }
        }
    }

    private var loading: some View {
        VStack(spacing: 14) {
            Image(systemName: "laptopcomputer.and.iphone")
                .font(.system(size: 38, weight: .medium)).foregroundStyle(accent)
                .frame(width: 90, height: 90)
                .background(accent.opacity(0.11), in: .circle)
                .padding(10).background(accent.opacity(0.05), in: .circle)
                .accessibilityHidden(true)
            HStack(spacing: 9) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(L("Loading devices…")).font(.headline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tailnet.loading")
            Text(L("Your network policy determines which devices appear."))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center).padding(.horizontal)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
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
                if model.library.roles.host && model.allowAccountAccess {
                    Text(L("Devices signed in to your Tailscale account can access the main display without approval. Turn this off to end that access."))
                        .foregroundStyle(.secondary)
                }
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
            .disclosureGroupStyle(FullRowDisclosure())
            .padding(.horizontal, 18).padding(.vertical, 4).controlGlass(solid)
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
        let groups = snapshot.groups(matching: query)
        let owner = snapshot.devices.first(where: \.isLocal)?.owner
        VStack(alignment: .leading, spacing: 16) {
            if !snapshot.account.isEmpty {
                Label(snapshot.account, systemImage: "person.crop.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .textSelection(.enabled).privacySensitive()
            }
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Search devices"), text: $query)
                    .textFieldStyle(.plain).autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .accessibilityIdentifier("tailnet.filter")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        #if os(macOS)
                        let symbol = "xmark"
                        #else
                        let symbol = "xmark.circle.fill"
                        #endif
                        Label(L("Clear search"), systemImage: symbol)
                            .labelStyle(.iconOnly).foregroundStyle(.secondary)
                            #if os(iOS)
                            .frame(width: 44, height: 44).contentShape(.rect)
                            #endif
                    }.actionStyle(circle: true)
                }
            }
            .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: 44)
            .background(.primary.opacity(0.065), in: .rect(cornerRadius: 14))
        }
        if !model.library.roles.controller { Text(Problem.chooseController.message) }
        if groups.computers.isEmpty && groups.others.isEmpty {
            ContentUnavailableView(snapshot.devices.isEmpty ? L("No devices visible") : L("No matching devices"),
                                   systemImage: "magnifyingglass")
        }
        if !groups.computers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                heading(L("Remote computers"), count: groups.computers.count)
                LazyVStack(spacing: 10) {
                    ForEach(groups.computers) { node in
                        SettingsCard {
                            if directory.fresh(node) != nil {
                                TimelineView(.periodic(from: .now, by: 2)) { _ in
                                    computer(node, owner: owner)
                                }
                            } else { computer(node, owner: owner) }
                        }
                    }
                }
                Text(L("Connect checks Fommi and shares your device name. Your own Macs can allow access without a prompt."))
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 3)
            }
        }
        if !groups.others.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                heading(L("Other devices"), count: groups.others.count)
                SettingsCard {
                    LazyVStack(spacing: 0) {
                        ForEach(groups.others) { node in
                            if node.id != groups.others.first?.id { Divider() }
                            identity(node, owner: owner).padding(.vertical, 11)
                        }
                    }
                }
                Text(L("This device and devices that can’t host a session appear here."))
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 3)
            }
        }
    }

    private func heading(_ title: String, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.headline)
            Text(count, format: .number).font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 3)
                .background(.secondary.opacity(0.11), in: .capsule)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        .padding(.leading, 3)
    }

    private func identity(_ node: TailnetDevice, owner: String?) -> some View {
        let online = node.online == true
        let badge = HStack(spacing: 5) {
            Circle().fill(online ? accent : Color.secondary).frame(width: 6, height: 6)
            Text(node.online.map { $0 ? L("Online") : L("Offline") } ?? L("Status unknown"))
        }
        .font(.caption.weight(.medium)).foregroundStyle(online ? accent : Color.secondary)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background((online ? accent : Color.secondary).opacity(0.10), in: .capsule)
        return HStack(spacing: 11) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: node.desktop?.symbol ?? (node.os.lowercased() == "ios" ? "iphone" : "network"))
                    .font(.title3).foregroundStyle(accent).frame(width: 40, height: 40)
                    .background(accent.opacity(0.1), in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(node.name).font(.headline).textSelection(.enabled)
                Text([node.os, node.addresses.first].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                if !node.owner.isEmpty && node.owner != owner {
                    Text(node.owner).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if node.isLocal {
                    Label(L("This device · Fommi installed"), systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(accent)
                }
                if typeSize.isAccessibilitySize { badge }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize { badge.fixedSize() }
        }.privacySensitive()
    }

    private func computer(_ node: TailnetDevice, owner: String?) -> some View {
        let ready = directory.fresh(node)
        let checking = directory.checking == node.id
        let message = status(node, ready)
        return VStack(alignment: .leading, spacing: 10) {
            if node.endpoint != nil && !checking && message == nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        identity(node, owner: owner).frame(minWidth: 310)
                        checkButton(node).fixedSize()
                    }
                    VStack(spacing: 10) {
                        identity(node, owner: owner)
                        checkButton(node)
                    }
                }
            } else {
                identity(node, owner: owner)
                if checking {
                    HStack { ProgressView().controlSize(.small); Text(L("Checking…")) }
                } else if let message {
                    Label(message, systemImage: ready == nil ? "info.circle" : "checkmark.circle")
                        .font(.callout).foregroundStyle(ready == nil ? Color.secondary : accent)
                        .fixedSize(horizontal: false, vertical: true)
                    if node.endpoint != nil {
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                        layout {
                            checkButton(node)
                            if let ready {
                                Button(ready.control ? L("Request control") : L("Request view")) {
                                    run { await directory.act(on: node, in: model, connect: true) }
                                }.buttonStyle(PrimaryButton(wide: true))
                                    .disabled(directory.busy || !model.canUseDirectory)
                            }
                        }
                        if ready != nil {
                            Text(L("A request adds the computer to your list and shares this device’s name. Wait for approval."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 10)
    }

    private func checkButton(_ node: TailnetDevice) -> some View {
        let connect = node.sameAccount && directory.fresh(node) == nil
        return Button {
            run { await directory.act(on: node, in: model, connect: connect) }
        } label: {
            Label(connect ? L("Connect") : L("Check Fommi"), systemImage: connect ? "desktopcomputer" : "wave.3.right")
                .font(.subheadline.weight(.semibold))
                #if os(iOS)
                .foregroundStyle(scheme == .dark ? Color.white : theme.strong)
                .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44)
                .background(accent.opacity(0.14), in: .capsule)
                .contentShape(.capsule)
                #else
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 26)
                #endif
        }
        #if os(macOS)
        .buttonStyle(.glass).buttonBorderShape(.capsule).tint(nil)
        #else
        .buttonStyle(PressFeedback())
        .opacity(directory.busy || !model.canUseDirectory ? 0.55 : 1)
        #endif
        .disabled(directory.busy || !model.canUseDirectory)
    }

    private func status(_ node: TailnetDevice, _ ready: HostAvailability?) -> String? {
        if node.authorized == false { return L("Network approval required") }
        if node.online == false { return nil }
        if node.endpoint == nil { return L("No usable Tailscale address") }
        if let ready {
            let known = model.pins.values.contains(ready.peer)
            let state = known ? L("Fommi verified") : L("Fommi responded · Verify identity")
            return state + " · " + (ready.control ? L("Control can be requested") : L("View only"))
        }
        switch directory.outcomes[node.id] {
        case .failed(.lost), .failed(.timeout), .failed(.unreachable), .failed(.portClosed):
            return L("No reply from Fommi. Check sharing on the computer and Tailscale access.")
        case .failed(let problem): return problem.message
        case .available: return L("Status expired · Check again")
        case nil: return nil
        }
    }
}

extension TailnetSnapshot {
    func groups(matching query: String) -> (computers: [TailnetDevice], others: [TailnetDevice]) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = devices.filter { node in
            term.isEmpty || ([node.name, node.os, node.owner] + node.addresses)
                .contains { $0.localizedCaseInsensitiveContains(term) }
        }
        let computers = matches.filter { !$0.isLocal && $0.desktop != nil }
        return (computers.filter { $0.endpoint != nil } + computers.filter { $0.endpoint == nil },
                matches.filter { $0.isLocal || $0.desktop == nil })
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
