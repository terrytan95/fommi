import SwiftUI

struct PairingCard: View {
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
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 12) {
                    Mascot(size: 42)
                    Text(request.requestingTrust ? L("Trust this device?") : incoming ? L("Share the main display?") : L("Verify both devices"))
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                }
                Text(L("Compare both rows on the two devices. Cancel if any group differs."))
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 12) {
                    fingerprint(L("Host"), request.host)
                    Divider()
                    fingerprint(L("Controller"), request.controller)
                }
                .padding().background(Color.mintLeaf.opacity(0.12), in: .rect(cornerRadius: 16))
                if request.requestingTrust {
                    Text(L("This device can see and control the screen without asking again while sharing is on. Revoke access in Trusted devices."))
                        .fixedSize(horizontal: false, vertical: true)
                } else if incoming {
                    Text(L("The guest sees the main display. Control also permits typing, pointer input, text field focus detection and fitting windows to this display."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if let address = model.endpoint {
                    Label(address, systemImage: "network").font(.callout).lineLimit(2)
                }
                Toggle(L("Both fingerprints match"), isOn: Binding(
                    get: { matchedID == request.id },
                    set: { matchedID = $0 ? request.id : nil }
                ))
                #if os(macOS)
                if incoming {
                    HStack {
                        Button(L("Decline"), role: .cancel) { answer(request, nil) }
                        Spacer()
                        if !request.requestingTrust {
                            Button(L("View only")) { answer(request, false) }.disabled(matchedID != request.id)
                        }
                        Button(request.requestingTrust ? L("Trust and allow control") : L("Allow control")) { answer(request, true) }
                            .disabled(matchedID != request.id || model.host.permissions[.input] != .available)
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
            Button(L("Continue")) { model.viewer?.confirm(request.id) }
                .buttonStyle(PrimaryButton()).disabled(matchedID != request.id)
        }
    }

    #if os(macOS)
    private func answer(_ request: Comparison, _ control: Bool?) {
        model.service?.reply(request.id, allowControl: control, trust: request.requestingTrust && control == true)
        model.panel = nil
    }
    #endif
}

struct RemoteKeyboard: View {
    let model: Workspace
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.demo { DemoTag() }
            if model.canvas && model.session.canControl {
                Label(L("Send text"), systemImage: "keyboard").font(.title2.bold())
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
            } else {
                Label(L("View only"), systemImage: "keyboard").font(.title2.bold())
                Text(L("Keyboard and pointer input stay on this device. Remote input is unavailable."))
            }
            Button(L("Done")) { model.panel = nil }
        }
        .onAppear {
            model.session.blur()
            #if os(iOS)
            typing = true
            #endif
        }
        #if os(iOS)
        .onChange(of: model.session.editingText) { _, active in
            if !active && model.automaticKeyboard && text.isEmpty { model.panel = nil }
        }
        #endif
        .onDisappear { text = ""; model.session.blur() }
    }

    private func sendKey(_ code: Int, modifier: Int? = nil) {
        model.sendControlKeys(RemoteInput.chord(code, modifiers: modifier.map { [$0] } ?? []))
    }
}
