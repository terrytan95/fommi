import SwiftUI

struct ComputerSwitcher: View {
    @Environment(\.fommiTheme) private var theme
    let model: Workspace
    let current: Computer

    var body: some View {
        let choices = model.library.switchChoices(excluding: current.id)
        let stream = model.session.key
        let name = model.library.switchName(current)
        Label(model.demo ? L("Demo") + " · " + name : name, systemImage: "checkmark")
            .lineLimit(1).help(name).accessibilityAddTraits(.isSelected)
            #if os(macOS)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(theme.soft.opacity(0.3), in: .capsule)
            #endif
        group(L("Favorites"), choices.favorites, stream)
        group(L("Recent"), choices.recent, stream)
        group(L("Other devices"), choices.others, stream)
    }

    @ViewBuilder private func group(_ title: String, _ computers: [Computer], _ stream: StreamKey?) -> some View {
        if !computers.isEmpty {
            Section {
                ForEach(computers) { computer in
                    let name = model.library.switchName(computer)
                    Button {
                        guard model.session.key == stream, model.session.target == current.id else { return }
                        model.connect(computer.id)
                    } label: {
                        Label(name, systemImage: computer.kind.symbol)
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .help(name)
                    .accessibilityLabel(name)
                }
            } header: {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, 6).accessibilityAddTraits(.isHeader)
            }
        }
    }
}

private extension Library {
    func switchName(_ computer: Computer) -> String {
        let name = computer.displayName
        guard computers.contains(where: { $0.id != computer.id && $0.displayName == name }),
              let address = computer.addresses.first else { return name }
        return name + " (" + address + ")"
    }
}

extension View {
    @MainActor func computerSwitchAlert(_ model: Workspace) -> some View {
        let request = model.pendingSwitch
        let title = (model.demo ? L("Demo") + " · " : "") + L("Switch computer?")
        let presented = Binding(get: { model.pendingSwitch != nil }, set: { visible in
            guard !visible, let request else { return }
            // Let the alert button consume its request before handling a system dismissal.
            Task { @MainActor in model.cancelSwitch(request) }
        })
        return alert(title, isPresented: presented, presenting: request) { request in
            Button(L("Cancel"), role: .cancel) { model.cancelSwitch(request) }
            if model.connectionProblem(request.target.id) == nil {
                Button(L("End and switch"), role: .destructive) { model.confirmSwitch(request) }
            }
        } message: { request in
            if let problem = model.connectionProblem(request.target.id) {
                Text(problem.message)
            } else if let current = model.library.computer(model.session.target) {
                Text(String(format: L("End the session with “%@” before connecting to “%@”?"),
                            model.library.switchName(current), model.library.switchName(request.target)))
            }
        }
    }
}
