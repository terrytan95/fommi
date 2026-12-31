import AppKit
import Foundation
import Testing
@testable import Fommi

@MainActor @Test func clipboardReadFiltersMarkedAndMultipleItems() {
    let item = NSPasteboardItem()
    #expect(item.setString("文本", forType: .string))
    #expect(MacDesktop.clipboardText([item]) == Data("文本".utf8))
    #expect(MacDesktop.clipboardText([item, item]) == nil)
    #expect(MacDesktop.clipboardText([NSPasteboardItem()]) == nil)
    for marker in [NSPasteboard.PasteboardType.fileURL, .init("org.nspasteboard.ConcealedType"),
                   .init("org.nspasteboard.TransientType")] {
        let marked = NSPasteboardItem()
        #expect(marked.setString("ignored", forType: .string))
        #expect(marked.setData(Data(), forType: marker))
        #expect(MacDesktop.clipboardText([marked]) == nil)
    }
}

@Test func localizationKeysAndFormatArguments() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/Fommi")
    func strings(_ language: String) throws -> [String: String] {
        let url = root.appending(path: "Shared/Resources/\(language).lproj/Localizable.strings")
        let list = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try #require(list as? [String: String])
    }
    let english = try strings("en"), chinese = try strings("zh-Hans")
    let traditional = try strings("zh-Hant")
    #expect(english.keys == chinese.keys && chinese.keys == traditional.keys)
    for strings in [chinese, traditional] {
        for (key, translated) in strings {
            let placeholders = /%(?:\.\d+)?[df@]/
            #expect(!translated.isEmpty)
            #expect(key.matches(of: placeholders).map(\.output) == translated.matches(of: placeholders).map(\.output))
        }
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

@Test func tailnetMarkFitsNativeTabBar() throws {
    let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Sources/Fommi/Shared/Resources/Brand.xcassets/TailscaleMark.imageset")
    for name in ["TailscaleLight", "TailscaleDark"] {
        let svg = try XMLDocument(contentsOf: folder.appending(path: name + ".svg"), options: .nodeLoadExternalEntitiesNever)
        let root = try #require(svg.rootElement())
        // UIKit uses the artwork's intrinsic size even when SwiftUI supplies a frame.
        for key in ["width", "height"] {
            let points = try #require(Int(root.attribute(forName: key)?.stringValue ?? ""))
            #expect((24...28).contains(points))
        }
        #expect(try root.nodes(forXPath: "./*[local-name()='path']").count == 9)
    }
}

@MainActor @Test func appIconAppearances() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let icons = root.appending(path: "Mobile/Assets.xcassets/AppIcon.appiconset")
    let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: icons.appending(path: "Contents.json")))
    let images = try #require((catalog as? [String: Any])?["images"] as? [[String: Any]])
    for dark in [false, true] {
        let entry = try #require(images.first { image in
            if !dark { return image["appearances"] == nil }
            return (image["appearances"] as? [[String: String]])?.contains(
                ["appearance": "luminosity", "value": "dark"]) == true
        })
        let name = try #require(entry["filename"] as? String)
        let data = try Data(contentsOf: icons.appending(path: name))
        let png = try #require(NSBitmapImageRep(data: data))
        #expect(png.pixelsWide == 1024 && png.pixelsHigh == 1024 && !png.hasAlpha)
        let icon = try #require(NSImage(contentsOf: root.appending(path: dark ? "macOS/Fommi-Dark.icns" : "macOS/Fommi.icns")))
        let large = try #require(icon.representations.first { $0.pixelsWide == 1024 } as? NSBitmapImageRep)
        // 01 has a bright mint field. 09 has a deep teal field.
        for rep in [png, large] {
            let field = try #require(rep.colorAt(x: 744, y: 760)?.usingColorSpace(.sRGB))
            #expect((field.greenComponent < 0.5) == dark)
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

@MainActor @Test func languageSelectionUsesRealResourcesAndKeepsDemoTemporary() throws {
    let suite = "dev.terrytan.Fommi.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: defaults)
    #expect(model.language == .system)
    #expect(AppLanguage.english.text("Settings") == "Settings")
    #expect(AppLanguage.simplified.text("Settings") == "设置")
    #expect(AppLanguage.traditional.text("Settings") == "設定")
    #expect(AppLanguage.traditional.text("Resolution") == "解析度")
    #expect(AppLanguage.traditional.text("Scan QR code") == "掃描 QR 碼")
    model.language = .traditional
    let demo = Workspace(demoAt: .now, language: model.language)
    demo.connect(demo.library.favorites[0])
    let key = try #require(demo.session.key)
    demo.language = .english
    #expect(demo.session.key == key && demo.session.established)
    #expect(Workspace(storage: defaults).language == .traditional)
    #expect(defaults.data(forKey: Workspace.storageKey) == nil)
    model.language = .system
    #expect(Workspace(storage: defaults).language == .system)
}

@MainActor @Test func unconfirmedPermissionRequestAlwaysShowsANextStep() throws {
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    let model = Workspace(storage: defaults)
    defer { defaults.removeObject(forKey: Workspace.storageKey) }
    model.library.roles.host = true
    var requested: [Capability] = []
    var opened: [Capability] = []
    var response = false
    var access = Access.unknown
    func ask(_ capability: Capability) -> MacPermissions.Feedback? {
        model.requestAccess(capability, prompt: { requested.append($0); return response },
                            check: { _ in access }, fallback: { opened.append($0); return .settings })
    }

    #expect(ask(.input) == .settings)
    #expect(requested == [.input] && opened == [.input])
    #expect(model.host.permissions[.input] == .unknown && !model.host.accepting)
    #expect(MacPermissions.settingsURL(.input)?.query == "Privacy_Accessibility")
    #expect(MacPermissions.settingsURL(.screen)?.query == "Privacy_ScreenCapture")
    #expect(MacPermissions.settingsURL(.monitor) == nil)
    #expect(MacPermissions.settingsURL(.localNetwork) == nil)

    response = true
    #expect(ask(.screen) == .verify)
    #expect(model.host.permissions[.screen] == .unknown && opened == [.input])
    access = .available
    #expect(ask(.screen) == nil)
    #expect(model.host.permissions[.screen] == .available)
    #expect(!model.host.accepting && opened == [.input])
    response = false
    #expect(ask(.input) == nil)
    #expect(model.host.permissions[.input] == .available && opened == [.input])
    let failed = model.requestAccess(.screen, prompt: { _ in false }, check: { _ in .unknown },
                                     fallback: { _ in .manual })
    #expect(failed == .manual && model.host.permissions[.screen] == .unknown)
    #expect(!model.host.accepting && model.host.guests.isEmpty)
}

@MainActor @Test func inputTrustAndEventPostingAreSeparate() {
    #expect(MacPermissions.inputAccess(canPost: false, trusted: false) == .unknown)
    #expect(MacPermissions.inputAccess(canPost: false, trusted: true) == .limited)
    for trusted in [true, false] {
        #expect(MacPermissions.inputAccess(canPost: true, trusted: trusted) == .available)
    }
}

@MainActor @Test func restartReturnsToTheCorrectCardOnlyWhenIdle() throws {
    let suite = "dev.terrytan.Fommi.restart." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: defaults)
    model.restoreInputReview()
    #expect(model.setup == .welcome && !model.canRestartForInput)
    model.library.roles.host = true
    model.host.permissions[.input] = .limited
    model.restoreInputReview()
    #expect(model.setup == .permission(.input) && model.canRestartForInput)
    #expect(model.permissionStatus(.input) == L("Mac access recognized · Input inactive"))
    model.panel = .computer(nil)
    #expect(!model.canRestartForInput)
    model.panel = nil
    model.host.accepting = true
    #expect(!model.canRestartForInput)
    model.host.accepting = false
    model.host.guests.append(.init(name: "Test", canControl: false))
    #expect(!model.canRestartForInput)
    model.host.guests = []
    let key = try #require(model.session.begin(UUID(), preferences: Picture()))
    #expect(!model.canRestartForInput)
    model.session.finish(key)
    model.endSetup()
    let restored = Workspace(storage: defaults)
    restored.restoreInputReview()
    #expect(restored.setup == nil && restored.section == .settings && restored.panel == .permission(.input))
    #expect(restored.canRestartForInput && !restored.host.accepting)
    restored.recheck(.input) { _ in .available }
    #expect(!restored.canRestartForInput)
    let demo = Workspace(demoAt: .now)
    demo.library.roles.host = true
    demo.restoreInputReview()
    #expect(!demo.canRestartForInput && demo.panel == nil && demo.setup == nil)
}

@MainActor @Test func recognizedTrustDoesNotRepeatTheSystemSettingsLoop() throws {
    let suite = "dev.terrytan.Fommi.grant." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: defaults)
    model.library.roles.host = true
    var opens = 0
    let feedback = model.requestAccess(.input, prompt: { _ in false }, check: { _ in .limited },
                                       fallback: { _ in opens += 1; return .settings })
    #expect(opens == 0 && feedback == nil)
    #expect(model.host.permissions[.input] == .limited && model.host.missing.contains(.input))
    model.recheck(.input) { _ in .available }
    #expect(!model.host.missing.contains(.input) && !model.host.accepting)
}

@MainActor @Test func demoAndControllerCannotTriggerPermissionUI() throws {
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    let model = Workspace(storage: defaults)
    let demo = Workspace(demoAt: .now)
    demo.library.roles.host = true
    var calls = 0
    for instance in [model, demo] {
        for capability in [Capability.screen, .input, .monitor, .localNetwork] {
            let result = instance.requestAccess(capability, prompt: { _ in calls += 1; return false },
                                                check: { _ in calls += 1; return .unknown },
                                                fallback: { _ in calls += 1; return .settings })
            #expect(result == nil)
        }
        #expect(instance.host.permissions.isEmpty)
    }
    #expect(calls == 0)
}

@MainActor @Test func setupRechecksScreenAndAllowsViewOnlyWithoutGrantingInput() throws {
    let name = "Fommi.setup." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let model = Workspace(storage: defaults)
    model.setup = .roles
    model.advanceSetup { _ in Issue.record("Controller should skip permission checks"); return .unknown }
    #expect(model.setup == .check && model.host.permissions.isEmpty)
    model.library.roles.host = true
    model.setup = .roles
    let viewOnly: (Capability) -> Access = { $0 == .screen ? .available : .limited }
    model.advanceSetup(using: viewOnly)
    #expect(model.setup == .permission(.input))
    model.advanceSetup(using: viewOnly)
    #expect(model.setup == .check)
    model.advanceSetup(using: viewOnly)
    #expect(model.setup == .ready && model.host.missing == [.input])
    model.advanceSetup { _ in .unknown }
    #expect(model.setup == .permission(.screen) && !model.library.finishedSetup)
    model.setup = .check
    model.advanceSetup(using: viewOnly)
    model.advanceSetup(using: viewOnly)
    #expect(model.setup == nil && model.library.finishedSetup && model.section == .settings)
    #expect(model.revealSharing)
    #expect(model.host.permissions[.input] == .limited && !model.host.accepting)
    #expect(model.service == nil && model.library.computers.isEmpty && model.session.target == nil)
}

@MainActor @Test func setupResumesAtFirstMissingPermissionAfterRepeatedRelaunches() throws {
    let name = "Fommi.setup." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    func relaunch(screen: Access, input: Access, rechecking: Bool = false) -> Workspace {
        let model = Workspace(storage: defaults)
        model.resumeSetup(recheckingInput: rechecking) { $0 == .screen ? screen : input }
        return model
    }
    let initial = relaunch(screen: .unknown, input: .unknown)
    #expect(initial.setup == .welcome)
    initial.library.roles.host = true
    initial.setup = .permission(.screen)
    #expect(relaunch(screen: .unknown, input: .unknown).setup == .permission(.screen))
    #expect(relaunch(screen: .available, input: .limited).setup == .permission(.input))
    #expect(relaunch(screen: .unknown, input: .available).setup == .permission(.screen))
    #expect(relaunch(screen: .unknown, input: .limited, rechecking: true).setup == .permission(.input))
    #expect(relaunch(screen: .available, input: .available, rechecking: true).setup == .check)
    let completed = relaunch(screen: .available, input: .available)
    #expect(completed.setup == .check && !completed.host.accepting)
    completed.endSetup()
    #expect(relaunch(screen: .unknown, input: .unknown).setup == nil)
    let reopened = relaunch(screen: .unknown, input: .limited, rechecking: true)
    #expect(reopened.setup == nil && reopened.panel == .permission(.input))
    completed.library.finishedSetup = false
    completed.setup = .welcome
    #expect(relaunch(screen: .available, input: .available).setup == .welcome)
}
