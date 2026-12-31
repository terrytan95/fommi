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

struct SoftwareUpdateRows: View {
    @Bindable var updates: SoftwareUpdates
    let canRestart: @MainActor () -> Bool

    var body: some View {
        HStack(spacing: 9) {
            SettingSymbol(name: "arrow.triangle.2.circlepath")
            VStack(alignment: .leading, spacing: 2) {
                Text(updates.installed.map { "Fommi 0.0.\($0)" } ?? L("Version unavailable")).fontWeight(.medium)
                if let activity = updates.activity {
                    Text(activity).font(.callout).foregroundStyle(.secondary)
                } else if let checked = updates.checked, updates.message == nil {
                    HStack(spacing: 4) {
                        Text(updates.package == nil ? L("Up to date") : L("Last checked"))
                        Text(checked, format: .dateTime.month().day().hour().minute())
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(L("Check for updates")) { updates.check() }
                .actionStyle().disabled(updates.activity != nil || updates.installed == nil)
                .accessibilityIdentifier("updates.check")
        }.settingsRow()
        if let package = updates.package {
            Divider()
            SettingLine(title: "Fommi " + package.version, icon: "arrow.down.circle", id: "updates.new") {
                Button(updates.ready ? L("Install and restart") : L("Download update")) {
                    updates.perform(canRestart: canRestart)
                }
                .buttonStyle(PrimaryButton())
                .disabled(updates.activity != nil || (updates.ready && !canRestart()))
            }
            if updates.ready && !canRestart() {
                Text(L("End sessions and stop sharing before installing."))
                    .font(.callout).foregroundStyle(.secondary).padding(.bottom, 8)
            }
        }
        if let message = updates.message {
            Text(message).font(.callout).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
        }
        Divider()
        Toggle(isOn: $updates.automatic) {
            SettingLabel(title: L("Automatic updates"), icon: "arrow.down.to.line")
                .frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).settingsRow().accessibilityIdentifier("updates.automatic")
        HStack(alignment: .top) {
            Text(L("Fommi checks every two hours while running. Turn this on to download updates automatically. You choose when to restart."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            SwiftUI.Link(L("GitHub Releases"), destination: URL(string: "https://github.com/terrytan95/fommi/releases/latest")!)
                .fixedSize()
        }.font(.callout).padding(.bottom, 12)
    }
}

struct UpdateCard: View {
    let updates: SoftwareUpdates
    let show: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        if let package = updates.package, updates.showCard {
            VStack(spacing: 9) {
                HStack(spacing: 6) {
                    SettingSymbol(name: "arrow.down.circle.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(updates.ready ? L("Ready to install") : L("Update available"))
                            .font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                        Text("Fommi " + package.version).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button(action: updates.dismiss) {
                        Image(systemName: "xmark").font(.caption.bold()).frame(width: 22, height: 22)
                            .contentShape(.circle)
                    }.buttonStyle(PressFeedback()).accessibilityLabel(L("Dismiss"))
                }
                Button(L("View update"), action: show).buttonStyle(PrimaryButton(wide: true))
                    .accessibilityIdentifier("sidebar.update")
            }
            .padding(10).controlGlass(solid, radius: 16)
        }
    }
}
