import Foundation
import Testing
@testable import Fommi

@Test func localizationKeysAndFormatArguments() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/Fommi")
    func strings(_ language: String) throws -> [String: String] {
        let url = root.appending(path: "Shared/Resources/\(language).lproj/Localizable.strings")
        let list = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try #require(list as? [String: String])
    }
    let english = try strings("en"), chinese = try strings("zh-Hans")
    #expect(english.keys == chinese.keys)
    for (key, translated) in chinese {
        let placeholders = /%(?:\.\d+)?[df@]/
        #expect(!translated.isEmpty)
        #expect(key.matches(of: placeholders).map(\.output) == translated.matches(of: placeholders).map(\.output))
    }
    let mobile = root.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Mobile")
    for folder in [root, mobile] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
        for file in paths where file.hasSuffix(".swift") {
            let source = try String(contentsOf: folder.appending(path: file), encoding: .utf8)
            for key in source.matches(of: /\bL\("([^"]+)"\)/) {
                #expect(english[String(key.1)] != nil, "Missing translation for \(key.1)")
            }
        }
    }
}

@Test func inputGuidanceUsesTheRunningSystemGeneration() {
    let old = OperatingSystemVersion(majorVersion: 26, minorVersion: 5, patchVersion: 0)
    let early = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)
    let split = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 1)
    let paths = [old, early, split].map { MacPermissions.path(.input, version: $0) }
    #expect(Set(paths).count == 3)
    #expect(!paths.contains(MacPermissions.path(.monitor)))
    #expect(MacPermissions.preflight(.localNetwork) == .unchecked)
    #expect(MacPermissions.preflight(.monitor) == .unchecked)
}

@MainActor @Test func demoDoesNotQueryRealPermissions() {
    let model = Workspace(demoAt: .now)
    model.library.roles.host = true
    model.recheck()
    model.recheck(.input)
    #expect(model.host.permissions.isEmpty && !model.host.accepting)
    #expect(model.steps.count == 6)
    model.library.roles.host = false
    #expect(!model.steps.contains(.permission(.screen)))
    #expect(!model.steps.contains(.permission(.input)))
}
