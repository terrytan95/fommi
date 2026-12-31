import SwiftUI

struct PairingCard: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    var incoming = false
    @State private var matchedID: UUID?

    private var request: Comparison? {
        #if os(macOS)
        if incoming { return model.incoming }
        #endif
        return model.pairing
    }

    var body: some View {
        if let request {
            let name = request.approvalName
            let canApprove = name != nil || matchedID == request.id
            #if os(macOS)
            let offerTrust = incoming && request.requestNumber != nil && model.sharedDisplay?.isMain == true
            #else
            let offerTrust = false
            #endif
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 12) {
                    Mascot(size: 42)
                    Text(request.requestingTrust ? L("Trust this device?") : incoming ? L("Share this display?") : L("Confirm connection"))
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                }
                #if os(macOS)
                if incoming, let display = model.sharedDisplay {
                    Label(display.title, systemImage: "display").lineLimit(2)
                }
                #endif
                if let name {
                    HStack(spacing: 12) {
                        Image(systemName: "laptopcomputer.and.iphone")
                            .font(.title2).foregroundStyle(.tint).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: name)
                                .font(.system(.title3, design: .rounded, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier(request.requestingTrust ? "trust.deviceName" : "approval.deviceName")
                            if let number = request.requestNumber {
                                HStack(spacing: 8) {
                                    Text(L("Request number")).foregroundStyle(.secondary)
                                    Text(verbatim: number).monospacedDigit().fontWeight(.semibold)
                                        .speechSpellsOutCharacters()
                                        .accessibilityIdentifier("approval.number")
                                }.font(.callout)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background(theme.soft.opacity(0.12), in: .rect(cornerRadius: 16))
                } else {
                    Text(L("Compare both rows on the two devices. Cancel if any group differs."))
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 12) {
                        fingerprint(L("Host"), request.host)
                        Divider()
                        fingerprint(L("Controller"), request.controller)
                    }
                    .padding().background(theme.soft.opacity(0.12), in: .rect(cornerRadius: 16))
                }
                if request.requestingTrust {
                    Text(L("This device can see and control the screen without asking again while sharing is on. Revoke access in Trusted devices."))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if request.requestNumber != nil {
                        Text(L("Only continue if both devices show the same request number."))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if incoming {
                        Text(offerTrust
                             ? L("Control includes the main display, keyboard, pointer, text field focus and window sizing. Trusted devices can reconnect while sharing is on. Revoke access in Trusted devices.")
                             : L("For this session only. Viewing shares the selected display. Control also allows typing, pointer input, text field focus detection and fitting windows."))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else if let address = model.endpoint {
                        Label(address, systemImage: "network").font(.callout).lineLimit(2)
                    }
                }
                if name == nil {
                    Toggle(L("Both fingerprints match"), isOn: Binding(
                        get: { matchedID == request.id },
                        set: { matchedID = $0 ? request.id : nil }
                    ))
                }
                #if os(macOS)
                if incoming {
                    let canControl = canApprove && model.host.permissions[.input] == .available
                    if offerTrust {
                        Button(L("Trust and allow control")) { answer(request, true, trust: true) }
                            .buttonStyle(PrimaryButton(wide: true))
                            .disabled(!canControl || model.storageError)
                            .accessibilityIdentifier("trust.allow")
                    }
                    HStack {
                        Button(L("Decline"), role: .cancel) { answer(request, nil) }
                        Spacer()
                        if !request.requestingTrust {
                            Button(L("View only")) { answer(request, false) }.disabled(!canApprove)
                        }
                        if offerTrust {
                            Button(L("Control once")) { answer(request, true) }
                                .disabled(!canControl)
                                .accessibilityIdentifier("approval.control")
                        } else {
                            Button(request.requestingTrust ? L("Trust and allow control") : L("Allow control")) {
                                answer(request, true, trust: request.requestingTrust)
                            }
                            .buttonStyle(PrimaryButton())
                            .disabled(!canControl)
                            .accessibilityIdentifier(request.requestingTrust ? "trust.allow" : "approval.control")
                        }
                    }
                } else { controllerButtons(request) }
                #else
                controllerButtons(request)
                #endif
            }
            .controlSize(.large)
            .interactiveDismissDisabled()
        } else {
            Button(L("Done")) { model.panel = nil }
        }
    }

    private func fingerprint(_ caption: String, _ value: Fingerprint) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(caption).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(value.display).font(.system(.body, design: .monospaced, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func controllerButtons(_ request: Comparison) -> some View {
        HStack {
            Button(L("Cancel"), role: .cancel) { model.disconnect(.cancelled) }
            Spacer()
            Button(request.requestNumber == nil ? L("Continue") : L("Numbers match")) {
                model.viewer?.confirm(request.id)
            }
            .buttonStyle(PrimaryButton()).disabled(request.approvalName == nil && matchedID != request.id)
        }
    }

    #if os(macOS)
    private func answer(_ request: Comparison, _ control: Bool?, trust: Bool = false) {
        model.service?.reply(request.id, allowControl: control, trust: trust)
        model.panel = nil
    }
    #endif
}

struct RemoteKeyboard: View {
    let model: Workspace
    #if os(iOS)
    @Environment(\.scenePhase) private var phase
    #else
    @State private var text = ""
    @FocusState private var typing: Bool
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.demo { DemoTag() }
            if model.canvas && model.session.canControl {
                Label(L("Send text"), systemImage: "keyboard").font(.title2.bold())
                #if os(iOS)
                MobileKeyboardInput(model: model)
                #else
                TextField(L("Type here, then send"), text: $text)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .focused($typing)
                HStack {
                    ForEach([(40, "↩", L("Return key")), (43, "⇥", L("Tab key")),
                             (42, "⌫", L("Backspace")), (41, "Esc", L("Escape key"))], id: \.0) { key in
                        Button(key.1) { sendKey(key.0) }.accessibilityLabel(key.2)
                    }
                    Spacer()
                    Button(L("Send")) {
                        if model.sendControlKeys([RemoteInput(kind: .text, text: text)]) { text = "" }
                    }.disabled(!RemoteInput(kind: .text, text: text).valid)
                }
                HStack {
                    Button("⌘ C") { sendKey(6, modifier: 227) }
                    Button("⌘ V") { sendKey(25, modifier: 227) }
                    Button("Ctrl C") { sendKey(6, modifier: 224) }
                    Button("Ctrl V") { sendKey(25, modifier: 224) }
                }
                #endif
                if !model.demo, model.session.acceptsClipboard, let viewer = model.viewer {
                    Divider()
                    HStack {
                        Label(L("Send to Mac clipboard"), systemImage: "doc.on.clipboard")
                        Spacer()
                        PasteButton(payloadType: String.self) { items in
                            guard model.viewer === viewer, model.panel == .keyboard,
                                  let text = items.first else { return }
                            viewer.sendClipboard(text)
                        }
                        .disabled(model.session.clipboardState == .sending || model.session.clipboardState == .disabled)
                    }
                    Group {
                        switch model.session.clipboardState {
                        case .idle: Text(L("Plain text only, up to 4 KB. Use ⌘ V to paste on the Mac."))
                        case .sending: ProgressView()
                        case .sent: Text(L("Copied to Mac clipboard"))
                        case .disabled: Text(L("Couldn’t update the Mac clipboard. Check the Mac settings."))
                        case .retry: Text(L("Clipboard busy. Try copying again."))
                        case .invalid: Text(L("Use nonempty plain text up to 4 KB."))
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                }
                if !model.demo, model.session.sharesClipboard, let viewer = model.viewer {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            copyFromMac(viewer)
                        } label: {
                            Label(L("Copy from Mac clipboard"), systemImage: "doc.on.doc")
                        }
                        .disabled(model.session.clipboardRead.id != nil)
                        .accessibilityIdentifier("session.clipboardRead")
                        Group {
                            switch model.session.clipboardRead {
                            case .idle: Text(L("Replaces the clipboard on this device with up to 4 KB of plain text."))
                            case .waiting: ProgressView()
                            case .copied: Text(L("Copied to this device"))
                            case .unavailable: Text(L("Couldn’t copy. Check the Mac’s clipboard and sharing setting."))
                            }
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    .task(id: model.session.clipboardRead.id) {
                        guard case let .waiting(id, deadline, _) = model.session.clipboardRead else { return }
                        do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                        if model.session.clipboardRead.id == id { model.session.clipboardRead = .unavailable }
                    }
                }
            } else {
                Label(L("View only"), systemImage: "keyboard").font(.title2.bold())
                Text(L("Keyboard and pointer input stay on this device. Remote input is unavailable."))
            }
            Button(L("Done")) { model.panel = nil }
        }
        .onAppear { model.session.blur() }
        .onDisappear {
            #if os(macOS)
            text = ""
            #endif
            model.session.clipboardRead = .idle
            model.session.blur()
        }
    }

    private func copyFromMac(_ viewer: Viewer) {
        guard model.viewer === viewer else { return }
        #if os(iOS)
        guard phase == .active, UIApplication.shared.applicationState == .active else { return }
        let board = UIPasteboard.general
        #else
        guard model.windowPresented, NSApp?.isActive == true else { return }
        let board = NSPasteboard.general
        #endif
        let count = board.changeCount
        let sent = viewer.requestClipboard { [weak model] text in
            guard let model, board.changeCount == count else { return false }
            #if os(iOS)
            guard UIApplication.shared.applicationState == .active else { return false }
            board.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
            // Consume our own change before the automatic sender handles the notification.
            _ = model.newCopy(board.changeCount, starting: true)
            return true
            #else
            guard model.windowPresented, NSApp?.isActive == true else { return false }
            board.prepareForNewContents(with: .currentHostOnly)
            return board.setString(text, forType: .string)
            #endif
        }
        if !sent { model.session.clipboardRead = .unavailable }
    }

    #if os(macOS)
    private func sendKey(_ code: Int, modifier: Int? = nil) {
        model.sendControlKeys(RemoteInput.chord(code, modifiers: modifier.map { [$0] } ?? []))
    }
    #endif
}
