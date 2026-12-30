import SwiftUI
import SystemConfiguration

enum HostName {
    static var local: String? {
        guard let host = SCDynamicStoreCopyLocalHostName(nil) as String? else { return nil }
        return host + ".local"
    }
}

struct SharingControls: View {
    let model: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("Allow new connections"), isOn: Binding(
                get: { model.host.accepting || model.startingHost },
                set: { model.allowConnections($0) }
            )).toggleStyle(.switch)
                .disabled(!model.demo && !model.library.roles.host)
            if model.demo {
                Text(L("Turning this off keeps existing demo sessions open."))
            } else if !model.library.roles.host {
                Text(L("Enable the host role in Settings to accept requests."))
            } else if model.host.permissions[.screen] != .available {
                Text(L("Check screen permission before accepting requests. Input is optional."))
            } else {
                Text(L("Other Fommi devices can check whether requests are enabled. You approve each session. Turning this off keeps current guests connected."))
            }
            if let issue = model.hostIssue {
                Label(issue.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
