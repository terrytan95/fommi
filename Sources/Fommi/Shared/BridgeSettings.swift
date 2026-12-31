import SwiftUI

struct BridgeRouteMenu: View {
    let model: Workspace
    let computer: Computer

    private var bridges: [Computer] {
        model.library.computers.filter { $0.id != computer.id && model.pins[$0.id] != nil && $0.kind != .pc }
    }

    var body: some View {
        Menu {
            Button { select(nil) } label: {
                Label(L("Direct only"), systemImage: computer.bridge == nil ? "checkmark" : "network")
            }
            if let destination = model.pins[computer.id], !bridges.isEmpty {
                ForEach(bridges) { bridge in
                    if let pin = model.pins[bridge.id] {
                        Section(bridge.displayName) {
                            ForEach([true, false], id: \.self) { automatic in
                                let route = BridgeRoute(computer: bridge.id, bridgePin: pin,
                                                        destination: destination, automatic: automatic)
                                Button { select(route) } label: {
                                    Label(automatic ? L("Direct, then relay") : L("Relay only"),
                                          systemImage: computer.bridge == route ? "checkmark" :
                                            (automatic ? "arrow.triangle.branch" : "point.3.connected.trianglepath.dotted"))
                                }
                            }
                        }
                    }
                }
            } else {
                Text(L("Pair this computer and a separate bridge Mac first."))
            }
        } label: {
            Label(L("Connection route"), systemImage: "point.3.connected.trianglepath.dotted")
        }
        .disabled(model.storageError || model.session.target != nil)
        .accessibilityIdentifier("computer.route")
    }

    private func select(_ route: BridgeRoute?) {
        guard !model.demo, !model.storageError, model.session.target == nil else { return }
        model.library.update(computer.id) { $0.bridge = route }
        model.paths[computer.id] = nil
    }
}

#if os(macOS)
struct BridgeSettings: View {
    @Bindable var model: Workspace

    private var destinations: [Computer] {
        model.library.computers.filter { model.pins[$0.id] != nil && $0.relayLANAddress != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let activity = model.relayActivity {
                HStack {
                    Label(activity, systemImage: "point.3.connected.trianglepath.dotted").privacySensitive()
                    Spacer()
                    Button(L("Stop relay"), role: .destructive) {
                        model.relayEnabled = false
                        model.acceptRelayed = false
                        model.service?.stopRelay()
                    }
                }
                Divider()
            }
            Toggle(isOn: $model.relayEnabled) {
                Label(L("Use this Mac as a bridge"), systemImage: "desktopcomputer")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(!model.host.accepting || !model.library.roles.controller || !model.host.guests.isEmpty)
                .accessibilityIdentifier("relay.enabled")
            if model.relayEnabled {
                Text(L("Trusted controllers may request these paired computers. Each computer checks the original controller."))
                    .font(.callout).foregroundStyle(.secondary)
                if destinations.isEmpty {
                    Text(L("Pair a computer with a private IPv4 address first.")).font(.callout)
                }
                ForEach(destinations) { device in
                    Toggle(isOn: Binding(get: { model.relayTargets[device.id] != nil }, set: { enabled in
                        model.relayTargets[device.id] = enabled ? model.pins[device.id] : nil
                    })) {
                        VStack(alignment: .leading) {
                            Text(device.displayName).fontWeight(.medium)
                            Text(device.relayLANAddress ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).privacySensitive()
                    }.disabled(!model.host.guests.isEmpty)
                }
            }
            Divider()
            Toggle(isOn: $model.acceptRelayed) {
                Label(L("Accept requests via trusted bridges"), systemImage: "lock.shield")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(!model.host.accepting || !model.host.guests.isEmpty)
                .accessibilityIdentifier("relay.receive")
            Text(L("Allow new connections first. Bridging also needs controller mode. Relay permissions reset when sharing stops."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.switch)
    }
}
#endif
