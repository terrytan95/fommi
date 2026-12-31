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
