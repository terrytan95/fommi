import SwiftUI

struct DesktopUpdates: View {
    @State private var input = ""
    @State private var openFailed = false
    let installed: UInt16?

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
            SettingLabel(title: L("Compare device versions"), icon: "arrow.triangle.2.circlepath")
        }
        .disclosureGroupStyle(FullRowDisclosure())
    }

    private func open(_ page: String) {
        openFailed = URL(string: page).map { NSWorkspace.shared.open($0) } != true
    }
}

extension Workspace {
    var updateBlocker: String? {
        // Account-only listening resumes on launch. Explicit sharing needs the owner's attention.
        if needsQuitConfirmation { return L("End active sessions before installing.") }
        if host.accepting {
            let setting = accountBinding == nil ? L("Allow new connections") : L("Allow other connections")
            return String(format: L("In “This Mac”, turn off “%@” before installing."), setting)
        }
        if startingHost || hostConnectionBusy || incoming != nil || pairingByCode {
            return L("Wait for the connection request to finish before installing.")
        }
        if demo || storageError || accessLocked || appLock?.operation != nil || panel != nil ||
            setup != nil || deletingDevice != nil || pendingSwitch != nil {
            return L("Finish the current task before installing.")
        }
        return nil
    }
}

struct SoftwareUpdateRows: View {
    @Bindable var updates: SoftwareUpdates
    let model: Workspace
    let canRestart: @MainActor () -> Bool
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @State private var showingNotes = false

    var installBlocker: String? { updates.ready ? model.updateBlocker : nil }

    private var current: Bool {
        updates.checked != nil && updates.package == nil && updates.message == nil && updates.activity == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        heading.fixedSize()
                        Spacer(minLength: 0)
                        actions.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        heading
                        actions
                    }
                }
                status
                if let package = updates.package {
                    HStack {
                        Text("Fommi " + package.version).font(.headline).monospacedDigit()
                            .accessibilityIdentifier("updates.new.label")
                        Spacer()
                        Button(updates.ready ? L("Install and restart") : L("Download update")) {
                            updates.perform(canRestart: canRestart)
                        }
                        .buttonStyle(PrimaryButton())
                        .accessibilityIdentifier("updates.perform")
                        .disabled(updates.activity != nil || installBlocker != nil)
                    }
                    if let installBlocker {
                        Text(installBlocker)
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }.padding(.vertical, 16)
            Divider()
            Toggle(isOn: $updates.automatic) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Automatic updates"))
                    Text(L("Fommi checks every two hours. Turn this on to download updates and install them when you’re ready."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).settingsRow().padding(.vertical, 10)
                .accessibilityIdentifier("updates.automatic")
        }
        .padding(.horizontal, 3)
        .animateLayout(updates.package?.patch)
        .sheet(isPresented: $showingNotes) {
            ReleaseNotesSheet(installed: updates.installed)
        }
    }

    private var heading: some View {
        HStack(spacing: 11) {
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 19, weight: .medium)).foregroundStyle(theme.accent(scheme))
                .frame(width: 40, height: 40)
                .background(theme.soft.opacity(0.18), in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Software Update")).font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(updates.installed.map { "Fommi 0.0.\($0)" } ?? L("Version unavailable"))
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button { showingNotes = true } label: {
                actionLabel(L("Release notes"), icon: "doc.text")
            }.accessibilityIdentifier("updates.notes")
            Button { updates.check() } label: {
                actionLabel(L("Check for updates"), icon: current ? "checkmark" : "arrow.clockwise")
            }
            .disabled(updates.activity != nil || updates.installed == nil)
            .accessibilityIdentifier("updates.check")
        }
        .buttonStyle(PressFeedback())
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .labelStyle(.titleAndIcon).foregroundStyle(.primary)
            .padding(.horizontal, 12).frame(minHeight: 34)
            .background(.primary.opacity(0.065), in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
    }

    @ViewBuilder private var status: some View {
        if let activity = updates.activity {
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                Text(activity)
            }.foregroundStyle(.secondary)
        } else if let message = updates.message {
            HStack {
                Label(message, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                Spacer()
                SwiftUI.Link(L("GitHub Releases"), destination: ReleaseNotesSheet.releasesURL).fixedSize()
            }.font(.callout)
        } else if let checked = updates.checked {
            HStack(spacing: 8) {
                Label(current ? L("Up to date") : updates.ready ? L("Ready to install") : L("Update available"),
                      systemImage: current ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                    .fontWeight(.medium).foregroundStyle(theme.accent(scheme))
                Spacer()
                Text(L("Last checked")).foregroundStyle(.secondary)
                Text(checked, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
            }.font(.callout)
        }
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
