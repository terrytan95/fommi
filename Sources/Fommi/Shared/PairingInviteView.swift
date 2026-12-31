import SwiftUI

struct PairingInviteView: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    private enum Method: Equatable {
        case account, usb
        #if os(macOS)
        case qr, requestUSB, confirmedUSB
        #endif
    }
    @State private var method: Method?
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    private var invite: PairingInvite { model.invitation }
    private var issue: Problem? { invite.issue }
    #else
    @Environment(\.scenePhase) private var phase
    @State private var receiver = CableReceiver()
    @State private var mobileIssue: Problem?
    private var issue: Problem? { mobileIssue ?? receiver.issue }
    #endif

    var body: some View {
        Group {
            #if os(macOS)
            VStack(spacing: 18) {
                Text(L("Pair a mobile device")).font(.title2.bold())
                if let method {
                    if let issue {
                        Image(systemName: "info.circle").font(.largeTitle).foregroundStyle(.secondary)
                        Text(message(issue)).accessibilityIdentifier("pairing.issue")
                    } else {
                        progress(method)
                    }
                } else {
                    options
                }
                HStack(spacing: 16) { actions }.controlSize(.large)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            #else
            FittedPanel {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L("Pair with a Mac")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let method {
                        SettingsCard(verticalInset: 16) {
                            VStack(alignment: .leading, spacing: 14) {
                                HStack {
                                    Label(method == .account ? L("Apple Account") : L("USB cable"),
                                          systemImage: method == .account ? "icloud" : "cable.connector")
                                        .font(.headline).foregroundStyle(theme.accent(scheme))
                                    Spacer()
                                    if issue != nil {
                                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                                    } else if receiver.pending == nil {
                                        ProgressView()
                                    }
                                }
                                Divider()
                                if let issue {
                                    Text(message(issue)).accessibilityIdentifier("pairing.issue")
                                } else {
                                    progress(method)
                                }
                            }
                        }
                    } else {
                        options
                    }
                }
            } actions: { actions }
            #endif
        }
        .pageArrival(method)
        .task(id: method) { if let method { await start(method) } }
        #if os(macOS)
        .onChange(of: model.incoming?.id) { _, id in if id != nil { model.panel = nil } }
        #else
        .onChange(of: phase) { _, state in
            if state == .background { reset(); model.panel = nil }
        }
        #endif
        .onDisappear { reset() }
    }

    @ViewBuilder private var actions: some View {
        if method != nil {
            Button(L("Back")) { reset() }.accessibilityIdentifier("pairing.back")
        }
        let done = Button(L("Done")) { reset(); model.panel = nil }
            .keyboardShortcut(.cancelAction).accessibilityIdentifier("pairing.done")
        #if os(iOS)
        if receiver.pending == nil {
            done.buttonStyle(PrimaryButton(wide: true))
        } else {
            done
        }
        #else
        done
        #endif
    }

    private var options: some View {
        VStack(spacing: 12) {
            #if os(macOS)
            Button { method = .qr } label: {
                Label(L("Show QR code"), systemImage: "qrcode")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(PrimaryButton(wide: true)).accessibilityIdentifier("pairing.qr")
            .accessibilityHint(L("In Fommi on iPhone or iPad, tap Scan QR code."))
            #endif
            option(.account, "icloud", L("Apple Account"),
                   L("Pair automatically with a two-minute invitation in iCloud Keychain. It includes the Mac’s name, addresses and fingerprint."), "pairing.account")
            option(.usb, "cable.connector", L("USB cable"),
                   L("Plug in one iPhone or iPad. Check the Mac’s fingerprint and confirm on the mobile device."), "pairing.usb")
            Text(L("Pairing saves the computer. It grants no screen or input access. Only trusted devices can reconnect without approval."))
                .font(.callout).foregroundStyle(.primary.opacity(0.76)).padding(.top, 4)
        }
    }

    private func option(_ choice: Method, _ icon: String, _ title: String, _ detail: String, _ id: String) -> some View {
        Button {
            #if os(macOS)
            if choice == .usb && !PairingInvite.automaticUSB(paired: model.library.pairedMobile, uptime: PairingInvite.uptime) {
                method = .requestUSB
                return
            }
            #endif
            method = choice
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(theme.accent(scheme))
                    .frame(width: 40, height: 40).background(theme.soft.opacity(0.14), in: .circle)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(title).font(.headline)
                        if choice == .account && !AccountPairing.shared.supported {
                            Text(L("Signing required")).font(.caption.weight(.medium))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.secondary.opacity(0.12), in: .capsule)
                        }
                    }
                    Text(detail).font(.callout).foregroundStyle(.primary.opacity(0.76)).fixedSize(horizontal: false, vertical: true)
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.padding(14).contentShape(.rect)
            #if os(iOS)
            .controlGlass(solid, radius: 16)
            #endif
        }
        #if os(macOS)
        .buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 16))
        #else
        .buttonStyle(PressFeedback())
        #endif
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private func progress(_ choice: Method) -> some View {
        #if os(macOS)
        if invite.redeemed {
            Label(choice == .qr ? L("Code used. Check the mobile device.") :
                    L("Request accepted. Check All devices on the mobile device."), systemImage: "checkmark.circle")
            Text(L("Pairing saves the computer. It grants no screen or input access. Only trusted devices can reconnect without approval."))
            if !model.host.accepting && !model.startingHost {
                Text(L("To receive requests, turn on Allow this Mac to be controlled, check screen access, then turn on Allow new connections."))
                    .font(.callout).foregroundStyle(.secondary)
                Button(L("Set up sharing")) {
                    if model.setup != nil {
                        model.panel = nil
                        model.setup = .roles
                    } else {
                        model.openSharingSettings()
                    }
                }.buttonStyle(PrimaryButton()).accessibilityIdentifier("pairing.sharing")
            }
        } else if choice == .qr {
            if let code = invite.code {
                if let image = try? PairingInvite.image(code) {
                    Text(L("In Fommi on iPhone or iPad, tap Scan QR code."))
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                        .frame(width: 280, height: 280).padding(20).background(.white, in: .rect(cornerRadius: 16))
                    Text(L("Single use • Expires in two minutes • No screen access"))
                        .font(.callout).foregroundStyle(.primary.opacity(0.76))
                } else { Text(L("Couldn’t display the pairing code. Close and try again.")) }
            } else { ProgressView() }
        } else if choice == .requestUSB {
            Text(L("Allow this USB pairing on your Mac. You can skip this step the first time you pair or within ten minutes of startup."))
            Button(L("Allow once")) { method = .confirmedUSB }.buttonStyle(PrimaryButton())
        } else if let fingerprint = invite.cableFingerprint {
            fingerprintView(fingerprint)
        } else if choice == .account {
            ProgressView()
            Text(L("On your iPhone or iPad, choose Pair with a Mac → Apple Account. Keep both apps open on the same network."))
        } else {
            ProgressView()
            Text(L("Waiting for one USB device. Choose Pair with a Mac → USB cable on it. Unlock it and review any system trust request."))
        }
        #else
        if let pending = receiver.pending {
            Text(pending.offer.name).font(.headline)
            fingerprintView(pending.peer)
            Button(L("Fingerprints match. Pair")) { receiver.confirm() }
                .buttonStyle(PrimaryButton(wide: true)).accessibilityIdentifier("pairing.confirm")
        } else {
            Text(choice == .account
                 ? L("Waiting for iCloud Keychain. On the Mac, choose Settings → Pair a mobile device → Apple Account. Use the same account and network.")
                 : L("On the connected Mac, choose Settings → Pair a mobile device → USB cable."))
        }
        #endif
    }

    @ViewBuilder private func fingerprintView(_ fingerprint: Fingerprint) -> some View {
        Text(L("Confirm on the mobile device only if both fingerprints match."))
        Text(verbatim: fingerprint.display).font(.body.monospaced().bold())
            .padding(14).background(theme.soft.opacity(0.12), in: .rect(cornerRadius: 12))
    }

    private func message(_ problem: Problem) -> String {
        if problem == .cannotListen {
            #if os(macOS)
            return L("Couldn’t open pairing on TCP port 49272. Check local network access.")
            #else
            return L("Couldn’t open the USB pairing port. Close other pairing apps and try again.")
            #endif
        }
        if method == .account && [.lost, .timeout, .portClosed, .unreachable, .invalidCode].contains(problem) {
            return L("The invitation ended or the Mac is unreachable. Start a new invitation on the same network.")
        }
        #if os(macOS)
        let cable = method == .usb || method == .confirmedUSB
        #else
        let cable = method == .usb
        #endif
        if cable && [.lost, .timeout, .refused, .unreachable].contains(problem) {
            return L("USB pairing ended. Check the cable, unlock the device and try again on both devices.")
        }
        return problem.message
    }

    private func start(_ choice: Method) async {
        guard !Task.isCancelled, !model.demo, model.panel == .pairingCode else { return }
        #if os(macOS)
        switch choice {
        case .qr, .account:
            await invite.start(model: model, addresses: PairingInvite.addresses(),
                               account: choice == .account ? AccountPairing.shared : nil)
        case .usb, .confirmedUSB:
            await invite.startCable(model: model, confirmed: choice == .confirmedUSB, addresses: PairingInvite.addresses())
        case .requestUSB: break
        }
        #else
        if choice == .usb {
            #if targetEnvironment(simulator)
            mobileIssue = .cableSimulator
            #else
            await receiver.start(model)
            #endif
            return
        }
        do { try await model.pairUsingAccount() }
        catch {
            if !Task.isCancelled { mobileIssue = error as? Problem ?? .secureStore }
        }
        #endif
    }

    private func reset() {
        #if os(macOS)
        invite.stop()
        #else
        receiver.stop()
        mobileIssue = nil
        #endif
        method = nil
    }
}
