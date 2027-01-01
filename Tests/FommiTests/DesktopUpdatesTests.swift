import SwiftUI
import Foundation
import Testing
@testable import Fommi

@MainActor @Test func desktopVersionCheck() throws {
    #expect(DesktopUpdates.patch("0.0.1") == 1)
    #expect(DesktopUpdates.patch("0.0.65535") == 65535)
    for value in ["", "0.0.0", "0.0.01", "0.0.+1", "0.0.65536", "0.0.2.0", "0.1.1", "v0.0.1", "$(MARKETING_VERSION)"] {
        #expect(DesktopUpdates.patch(value) == nil)
    }
    let compare = DesktopUpdates.result(installed:input:)
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let metadata = try String(contentsOf: root.appending(path: "Version.xcconfig"), encoding: .utf8)
    let display = try #require(metadata.split(whereSeparator: \.isWhitespace).last)
    let current = try #require(DesktopUpdates.patch(String(display)))
    #expect(compare(current, metadata).hasPrefix(L("The version numbers match.")))
    #expect(compare(9, "  ").isEmpty)
    #expect(compare(9, "MARKETING_VERSION = 0.0.10\r\n").hasPrefix(L("The entered version is newer.")))
    #expect(compare(10, "0.0.9").hasPrefix(L("Your version is newer. Avoid downgrading.")))
    #expect(compare(16, "0.0.16").hasPrefix(L("The version numbers match.")))
    #expect(compare(16, "0.0.16").contains(L("Versions alone can’t confirm compatibility. Follow the prompts on both devices.")))
    #expect(compare(14, "0.0.16").contains("0.0.15"))
    #expect(compare(16, "0.0.15").contains(L("When pairing for long-term trust with 0.0.15, compare both fingerprints.")))
    for input in ["BUILD = 0.0.2", "0.0.10\nhttps://example.org", "MARKETING_VERSION = 0.0.1-beta"] {
        #expect(compare(9, input) == L("Enter a version from 0.0.1 to 0.0.65535."))
    }
}

private let releaseJSON = """
{"tag_name":"v0.0.53","draft":false,"prerelease":false,"assets":[{
"id":42,"size":3,"name":"Fommi-0.0.53-Installer.dmg","state":"uploaded",
"digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}]}
"""

@Test func desktopUpdateRequiresMatchingStableInstaller() throws {
    let release = Data(releaseJSON.utf8)
    let update = try #require(try UpdatePackage.parse(release, installed: 52))
    #expect(update.version == "0.0.53")
    #expect(try UpdatePackage.parse(release, installed: 53) == nil)
    #expect(try UpdatePackage.parse(release, installed: 54) == nil)
    try update.verify(Data("abc".utf8))
    for corrupt in ["ab", "abd"] {
        #expect(throws: UpdatePackage.Failure.invalid) { try update.verify(Data(corrupt.utf8)) }
    }
    for (key, bad) in [("v0.0.53", "v0.0.053"), ("draft\":false", "draft\":true"),
                       ("prerelease\":false", "prerelease\":true"), ("Fommi-", "../Fommi-"),
                       ("53-Installer", "54-Installer"), ("uploaded", "pending"), ("sha256:", ""),
                       ("size\":3", "size\":999999999"), ("id\":42", "id\":0")] {
        let invalid = Data(releaseJSON.replacingOccurrences(of: key, with: bad).utf8)
        #expect(throws: UpdatePackage.Failure.invalid) { try UpdatePackage.parse(invalid, installed: 52) }
    }
}

@MainActor @Test func desktopUpdateChecksAndDismissal() async throws {
    let suite = "Fommi.test.updates." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let updates = SoftwareUpdates(defaults: defaults, installed: 52, fetch: {
        try UpdatePackage.parse(Data(releaseJSON.utf8), installed: $0)
    })
    #expect(SoftwareUpdates.interval == .seconds(7200))
    #expect(!updates.automatic && !updates.showCard)
    let pending = try #require(updates.check())
    #expect(updates.check() == nil)
    await pending.value
    #expect(updates.showCard && !updates.ready && updates.checked != nil)
    updates.dismiss()
    #expect(!updates.showCard && updates.package != nil)
    let next = SoftwareUpdates(defaults: defaults, installed: 52, fetch: {
        try UpdatePackage.parse(Data(releaseJSON.replacingOccurrences(of: ".53", with: ".54").utf8), installed: $0)
    })
    await next.check()?.value
    #expect(next.showCard)
    let offline = SoftwareUpdates(defaults: defaults, installed: 52, fetch: { _ in throw UpdatePackage.Failure.unavailable })
    await offline.check()?.value
    #expect(offline.message != nil && offline.checked == nil && !offline.showCard)
}

@MainActor @Test func desktopUpdateFitsSidebarAndSettings() async throws {
    let suite = "Fommi.test.update.layout." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let updates = SoftwareUpdates(defaults: defaults, installed: 52, fetch: {
        try UpdatePackage.parse(Data(releaseJSON.utf8), installed: $0)
    })
    await updates.check()?.value
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    defer { window.contentView = nil }
    for scheme in [ColorScheme.light, .dark] {
        let card = NSHostingView(rootView: UpdateCard(updates: updates) {}.frame(width: 177).colorScheme(scheme))
        window.contentView = card
        #expect((76...115).contains(card.fittingSize.height))
        let settings = NSHostingView(rootView: SoftwareUpdateRows(updates: updates) { false }
            .frame(width: 530).colorScheme(scheme))
        window.contentView = settings
        #expect((150...250).contains(settings.fittingSize.height))
    }
}

@MainActor @Test func desktopUpdateAutomaticDownloadWaitsForConsent() async throws {
    let suite = "Fommi.test.update.download." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: "updates.automatic")
    let updates = SoftwareUpdates(defaults: defaults, installed: 52, retrieve: { _ in Data("abc".utf8) }, fetch: {
        try UpdatePackage.parse(Data(releaseJSON.utf8), installed: $0)
    })
    await updates.check()?.value
    #expect(updates.ready && updates.activity == nil && updates.message == nil)
    updates.automatic = false
    #expect(!defaults.bool(forKey: "updates.automatic"))
}

@MainActor @Test func desktopUpdateRollbackOnFailedLaunch() throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let app = folder.appending(path: "installed")
    let staged = folder.appending(path: "staged")
    try Data([1]).write(to: app)
    try Data([2]).write(to: staged)
    var preserve = false
    do {
        try SoftwareUpdates.replace(app, with: staged, preserve: &preserve) {
            #expect(try Data(contentsOf: app) == Data([2]))
            throw UpdatePackage.Failure.install
        }
        Issue.record("Failed launch accepted")
    } catch UpdatePackage.Failure.install {}
    #expect(try Data(contentsOf: app) == Data([1]))
    #expect(try Data(contentsOf: staged) == Data([2]))
    #expect(!preserve)
}

@Test func desktopUpdateCancelsSilentProcess() async throws {
    let start = ContinuousClock.now
    let task = Task.detached {
        try UpdatePackage.run("/bin/sleep", ["5"], cancellable: true)
    }
    try await Task.sleep(for: .milliseconds(150))
    task.cancel()
    do {
        _ = try await task.value
        Issue.record("Silent process ignored cancellation")
    } catch is CancellationError {}
    #expect(start.duration(to: .now) < .seconds(3))
}

@Test func desktopUpdateAnonymousRequestsAndRedirects() throws {
    let package = try #require(try UpdatePackage.parse(Data(releaseJSON.utf8), installed: 52))
    let latest = UpdatePackage.request(for: nil)
    let asset = UpdatePackage.request(for: package)
    #expect(latest.url?.absoluteString == "https://api.github.com/repos/terrytan95/fommi/releases/latest")
    #expect(asset.url?.absoluteString == "https://github.com/terrytan95/fommi/releases/download/v0.0.53/Fommi-0.0.53-Installer.dmg")
    for request in [latest, asset] {
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.value(forHTTPHeaderField: "User-Agent") != nil)
    }
    let cdn = URL(string: "https://release-assets.githubusercontent.com/example")
    #expect(UpdatePackage.allowsRedirect(from: asset.url, to: cdn))
    #expect(!UpdatePackage.allowsRedirect(from: latest.url, to: cdn))
    #expect(!UpdatePackage.allowsRedirect(from: cdn, to: cdn))
    for bad in ["http://release-assets.githubusercontent.com/file",
                "https://release-assets.githubusercontent.com.example.org/file",
                "https://example@release-assets.githubusercontent.com/file",
                "https://release-assets.githubusercontent.com:8443/file"] {
        #expect(!UpdatePackage.allowsRedirect(from: asset.url, to: URL(string: bad)))
    }
}

private final class ReleaseResponse: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let mode = request.value(forHTTPHeaderField: "X-Test-Mode")
        if mode == "offline" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: mode == "limited" ? 429 : 200,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("abc".utf8))
        if mode == "oversize" { client?.urlProtocol(self, didLoad: Data([0])) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func desktopUpdateBoundedHTTP() async throws {
    let package = try #require(try UpdatePackage.parse(Data(releaseJSON.utf8), installed: 52))
    func retrieve(_ mode: String) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReleaseResponse.self]
        config.httpAdditionalHeaders = ["X-Test-Mode": mode]
        return try await UpdatePackage.fetch(package, configuration: config)
    }
    try package.verify(try await retrieve("ok"))
    await #expect(throws: UpdatePackage.Failure.invalid) { try await retrieve("oversize") }
    await #expect(throws: URLError.self) { try await retrieve("limited") }
    await #expect(throws: URLError.self) { try await retrieve("offline") }
}

@Test func desktopUpdatePublishedHistory() throws {
    let json = """
    [
      {"tag_name":"v0.0.54","published_at":"2026-12-30T12:00:00Z","draft":false,"prerelease":false},
      {"tag_name":"v0.0.55","published_at":"2026-12-31T12:00:00Z","draft":false,"prerelease":false},
      {"tag_name":"v0.0.55","published_at":"2026-12-31T12:00:00Z","draft":false,"prerelease":false},
      {"tag_name":"v0.0.56","published_at":"2026-12-31T12:00:00Z","draft":true,"prerelease":false},
      {"tag_name":"v0.0.57","published_at":"2026-12-31T12:00:00Z","draft":false,"prerelease":true},
      {"tag_name":"v0.0.58","published_at":null,"draft":false,"prerelease":false},
      {"tag_name":"v0.0.059","published_at":"2026-12-31T12:00:00Z","draft":false,"prerelease":false}
    ]
    """
    let entries = try JSONDecoder().decode([ReleaseNote].self, from: Data(json.utf8))
    let notes = ReleaseNote.published(entries)
    #expect(notes.map(\.tag_name) == ["v0.0.55", "v0.0.54"])
    #expect(notes.first?.paragraphs.count == 2)
    #expect(ReleaseNote.published(notes + entries).count == 2)
}

@Test func desktopUpdateGeneratedNotes() {
    let body = """
    ## What's Changed
    * feat(mac): Add a keyboard shortcut by @contributor in https://github.com/terrytan95/fommi/pull/1
    - **Fix scrolling**
    **Full Changelog**: https://github.com/terrytan95/fommi/compare/example
    ## macOS
    Installer directions
    """
    let note = ReleaseNote(tag_name: "v0.0.99", draft: false, prerelease: false, published_at: nil, body: body)
    #expect(note.paragraphs == ["Add a keyboard shortcut", "Fix scrolling"])
}

@MainActor @Test func desktopUpdateReleaseNotesFitNativeWindow() {
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    defer { window.contentView = nil }
    let sheet = NSHostingView(rootView: ReleaseNotesSheet(installed: 55))
    window.contentView = sheet
    #expect(sheet.fittingSize == CGSize(width: 620, height: 510))
    let note = ReleaseNote(tag_name: "v0.0.55", draft: false, prerelease: false,
                           published_at: "2026-12-31T12:00:00Z", body: nil)
    for scheme in [ColorScheme.light, .dark] {
        let entry = NSHostingView(rootView: ReleaseEntry(note: note, current: true)
            .frame(width: 580).colorScheme(scheme))
        window.contentView = entry
        #expect((100...210).contains(entry.fittingSize.height))
    }
}
