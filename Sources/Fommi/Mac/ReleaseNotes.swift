import SwiftUI

struct ReleaseNote: Decodable, Sendable {
    let tag_name: String
    let draft, prerelease: Bool
    let published_at: String?
    let body: String?

    var patch: UInt16? {
        guard tag_name.first == "v" else { return nil }
        return DesktopUpdates.patch(String(tag_name.dropFirst()))
    }

    var date: Date? { published_at.flatMap { try? Date($0, strategy: .iso8601) } }

    static func published(_ entries: [Self]) -> [Self] {
        var seen = Set<UInt16>()
        return entries.filter {
            guard !$0.draft, !$0.prerelease, let patch = $0.patch, $0.date != nil else { return false }
            return seen.insert(patch).inserted
        }.sorted { ($0.patch ?? 0) > ($1.patch ?? 0) }
    }

    // Early releases contain bilingual installer instructions and generated PR titles.
    // Give these versions localized summaries and keep the original one click away.
    var paragraphs: [String] {
        switch patch {
        case 55:
            return [L("Check your version, read release notes and check for updates in one place."),
                    L("Browse changes by date and see which version is installed on this Mac.")]
        case 54:
            return [L("Check for updates and download installers directly in Fommi without a GitHub account or command-line tools."),
                    L("Mac installers are now available from the public releases page.")]
        case 53:
            return [L("Fommi checks for updates every two hours and shows available versions in the sidebar."),
                    L("Turn on automatic downloads and choose when to install and restart.")]
        case 52:
            return [L("Full screen on iPhone and iPad now fits the entire desktop by default."),
                    L("Scroll with two fingers while zoomed in. Remote menus are easier to read.")]
        default:
            // Show plain text only. Never load images or follow links supplied in a release body.
            let text = (body ?? "").replacingOccurrences(of: "\r\n", with: "\n")
            var lines = [String]()
            for line in text.split(separator: "\n") {
                var item = line.trimmingCharacters(in: .whitespaces)
                if item.hasPrefix("**Full Changelog**") || (!lines.isEmpty && item == "## macOS") { break }
                if item.isEmpty || item == "## What's Changed" { continue }
                if item.hasPrefix("* ") || item.hasPrefix("- ") { item.removeFirst(2) }
                item = item.replacing(#/ by @[\w-]+ in https:\/\/github\.com\/terrytan95\/fommi\/pull\/\d+$/#, with: "")
                    .replacing(#/^[a-z]+(\([\w-]+\))?: /#, with: "")
                    .replacing(#/^#+ /#, with: "").replacingOccurrences(of: "**", with: "")
                if !item.isEmpty { lines.append(item) }
                if lines.count == 20 { lines.append(L("See the full release on GitHub.")); break }
            }
            return lines.isEmpty ? [L("See the full release on GitHub.")] : lines
        }
    }
}

struct ReleaseNotesSheet: View {
    static let releasesURL = URL(string: "https://github.com/terrytan95/fommi/releases")!
    let installed: UInt16?
    @Environment(\.dismiss) private var dismiss
    @State private var notes = [ReleaseNote]()
    @State private var page = 1
    @State private var more = false
    @State private var failed = false
    @State private var loading = true
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Release notes")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if !notes.isEmpty {
                        Text(notes.count == 1 ? L("1 release") : String(format: L("%d releases"), notes.count))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.medium)).foregroundStyle(.primary)
                        .frame(width: 28, height: 28).background(.primary.opacity(0.06), in: .circle)
                        .contentShape(.circle)
                }.buttonStyle(PressFeedback()).keyboardShortcut(.cancelAction)
                    .accessibilityLabel(L("Close")).accessibilityIdentifier("updates.notes.close")
            }.padding(.horizontal, 22).padding(.vertical, 18)
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(notes, id: \.tag_name) { note in
                        ReleaseEntry(note: note, current: note.patch == installed)
                    }
                    if loading {
                        ProgressView(L("Loading release notes…")).padding()
                    } else if failed {
                        Text(L("Couldn’t load release notes. Check your connection.")).foregroundStyle(.secondary)
                        Button(L("Try again")) { attempt += 1 }.actionStyle()
                    } else if more {
                        Button(L("Load more")) { attempt += 1 }.actionStyle()
                    } else if notes.isEmpty {
                        Text(L("No release notes yet.")).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 20).padding(.bottom, 12)
            }
            Divider()
            HStack(alignment: .top, spacing: 16) {
                DesktopUpdates(installed: installed)
                SwiftUI.Link(L("GitHub Releases"), destination: Self.releasesURL).fixedSize().frame(height: 48)
            }.padding(.horizontal, 22)
        }
        .frame(width: 620, height: 510)
        .background(.background)
        .task(id: attempt) {
            loading = true
            failed = false
            defer { loading = false }
            do {
                let entries = try await UpdatePackage.releaseNotes(page: page)
                try Task.checkCancellation()
                notes = ReleaseNote.published(notes + entries)
                more = entries.count == 30
                page += 1
            } catch { failed = !Task.isCancelled }
        }
    }
}

struct ReleaseEntry: View {
    let note: ReleaseNote
    let current: Bool
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: L("Version %@"), String(note.tag_name.dropFirst())))
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    if let date = note.date {
                        Text(date, format: .dateTime.year().month().day().locale(locale))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if current {
                    Text(L("Current version")).font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent(scheme))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(theme.soft.opacity(0.22), in: .capsule)
                }
                if let patch = note.patch {
                    SwiftUI.Link(destination: URL(string: "https://github.com/terrytan95/fommi/releases/tag/v0.0.\(patch)")!) {
                        Image(systemName: "arrow.up.right").frame(width: 22, height: 22)
                    }.foregroundStyle(.secondary).accessibilityLabel(L("View on GitHub"))
                }
            }
            ForEach(Array(note.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(verbatim: paragraph).lineSpacing(3).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(current ? theme.soft.opacity(0.13) : Color.primary.opacity(0.035),
                    in: .rect(cornerRadius: 14))
    }
}
