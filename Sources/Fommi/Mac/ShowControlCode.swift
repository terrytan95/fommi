import SwiftUI

struct ShowControlCode: View {
    let model: Workspace
    @State private var now = ContinuousClock.now
    @State private var opened = false
    @State private var addresses: [String] = []

    var body: some View {
        VStack(spacing: 17) {
            PairTickets().frame(height: 106)
            Text(L("Pairing code")).font(.system(.title, design: .rounded, weight: .bold))
            if let display = model.sharedDisplay, model.host.accepting {
                Label(display.title, systemImage: "display").lineLimit(2)
            }
            if let code = model.controlCode {
                Text(PairingInvite.computerName).font(.headline).lineLimit(2)
                DigitBoxes(value: code.digits, focused: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L("Pairing code"))
                    .accessibilityValue(code.digits.map(String.init).joined(separator: " "))
                    .privacySensitive()
                Text(code.checking ? L("Verifying computer…") : String(format: L("New code in %d seconds"), max(0, Int(ceil((code.expires - now) / .seconds(1))))))
                    .monospacedDigit().foregroundStyle(.secondary)
                if !addresses.isEmpty {
                    Text(addresses.joined(separator: "  ·  ")).font(.callout).textSelection(.enabled)
                }
                Text(L("Only share this code with someone you trust. Close this window to revoke it."))
                    .font(.callout)
            } else {
                Text(model.sharedDisplay?.isMain == false
                     ? L("Anyone with this code can control this Mac once. Choose This session only on the controller.")
                     : L("Anyone with this code can control this Mac once. Long-term trust requires your separate approval."))
                if !model.library.roles.host || !model.host.accepting || !model.host.missing.isEmpty {
                    Text(L("Enable sharing, screen capture and remote input in Settings first."))
                        .foregroundStyle(.secondary)
                    Button(L("Settings")) { model.openSharingSettings() }.buttonStyle(PrimaryButton())
                } else {
                    if opened {
                        Text(model.codeExhausted ? L("All five attempts used. Generate a new code to try again.")
                             : L("Code closed or unavailable.")).foregroundStyle(.secondary)
                    }
                    Text(L("Changes every minute. Stops after five attempts or five minutes."))
                        .font(.callout).foregroundStyle(.secondary)
                    Button(opened && model.codeExhausted ? L("Generate new code") : L("Show code and allow control")) {
                        addresses = PairingInvite.addresses()
                        now = .now
                        opened = true
                        model.service?.openCode()
                    }.buttonStyle(PrimaryButton()).accessibilityIdentifier("code.show")
                }
            }
            Button(model.controlCode == nil ? L("Cancel") : L("Stop sharing code")) { model.panel = nil }
                .keyboardShortcut(.cancelAction).controlSize(.large).accessibilityIdentifier("code.stop")
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: model.controlCode != nil) {
            while model.controlCode != nil && !Task.isCancelled {
                now = .now
                model.service?.refreshCode(at: now)
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onDisappear { model.service?.closeCode() }
    }
}
