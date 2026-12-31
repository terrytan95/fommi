import SwiftUI

struct DesktopUpdates: View {
    @State private var input = ""
    @State private var openFailed = false
    private let installed = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        .flatMap(DesktopUpdates.patch)

    // Match scripts/version.sh. Build numbers and protocol identifiers are independent.
    nonisolated static func patch(_ version: String) -> UInt16? {
        guard version.utf8.count <= 9, let value = UInt16(version.dropFirst(4)),
              value > 0, version == "0.0.\(value)" else { return nil }
        return value
    }

    nonisolated static func result(installed: UInt16, input: String) -> String {
        let line = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return "" }
        let prefix = "MARKETING_VERSION = "
        let version = line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : line
        guard let other = patch(version) else { return L("Enter a version from 0.0.1 to 0.0.65535.") }
        let status = if other > installed {
            L("The entered version is newer.")
        } else if other < installed {
            L("Your version is newer. Avoid downgrading.")
        } else {
            L("The version numbers match.")
        }
        let hint = switch min(installed, other) {
        case ..<15: L("Long-term trust with a pairing code requires 0.0.15 or later on both devices.")
        case 15: L("When pairing for long-term trust with 0.0.15, compare both fingerprints.")
        default: L("Versions alone can’t confirm compatibility. Follow the prompts on both devices.")
        }
        return status + " " + hint
    }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                if let installed {
                    Text(L("Paste the version line from GitHub or enter the other device’s version to compare locally."))
                    TextField(L("Version to compare"), text: $input)
                        .textFieldStyle(.roundedBorder).foregroundStyle(.primary)
                        .accessibilityIdentifier("settings.updates.version")
                    let result = Self.result(installed: installed, input: input)
                    if !result.isEmpty { Text(result).foregroundStyle(.primary) }
                }
                Text(L("The private repository may require access. A newer version doesn’t guarantee a download. Use only approved builds."))
                HStack {
                    Button(L("Version on GitHub")) {
                        open("https://github.com/terrytan95/fommi/blob/main/Version.xcconfig")
                    }
                    Button(L("Update guide")) {
                        open("https://github.com/terrytan95/fommi/blob/main/docs/RELEASE.md#updates-and-rollback")
                    }
                }
                if openFailed { Text(L("Couldn’t open the project page.")) }
            }
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
        } label: {
            SettingLabel(title: L("Updates and compatibility"), icon: "arrow.triangle.2.circlepath")
            Text(installed.map { "0.0.\($0)" } ?? L("Version unavailable"))
                .monospacedDigit().foregroundStyle(.secondary)
        }
        .disclosureGroupStyle(FullRowDisclosure())
    }

    private func open(_ page: String) {
        openFailed = URL(string: page).map { NSWorkspace.shared.open($0) } != true
    }
}
