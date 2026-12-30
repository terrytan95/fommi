import XCTest

final class ControllerUITests: XCTestCase {
    @MainActor
    func testControllerFlow() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        device.orientation = .portrait
        defer {
            app.terminate()
            device.orientation = originalOrientation
        }
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        func button(_ id: String) -> XCUIElement {
            let control = app.buttons[id].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 10), "Missing \(id)")
            return control
        }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }

        if app.buttons["welcome.continue"].waitForExistence(timeout: 4) {
            XCTAssertFalse(app.buttons["featured.connect.mini"].exists)
            capture("01-Welcome")
            button("welcome.continue").tap()
        }
        _ = button("empty.add")
        _ = button("empty.scan")
        XCTAssertFalse(app.buttons["featured.connect.mini"].exists)
        capture("02-Empty")
        button("empty.pair").tap()
        _ = button("pairing.usb")
        _ = button("pairing.account")
        capture("02a-Mac-Pairing")
        #if targetEnvironment(simulator)
        for (choice, detail) in [
            ("pairing.account", "This build needs shared Keychain signing. Use a USB cable or QR code instead."),
            ("pairing.usb", "USB pairing needs a physical iPhone or iPad connected to the Mac.")
        ] {
            button(choice).tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", detail))
                .firstMatch.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["pairing.confirm"].exists)
            button("pairing.back").tap()
        }
        #endif
        button("pairing.done").tap()
        _ = button("empty.pair")
        button("empty.add").tap()
        XCTAssertFalse(button("computer.save").isEnabled)
        let name = app.textFields["computer.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Local test")
        let nickname = app.textFields["computer.nickname"]
        XCTAssertTrue(nickname.exists)
        nickname.tap()
        nickname.typeText("Studio")
        let address = app.descendants(matching: .any)["computer.addresses"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("https://example.invalid")
        XCTAssertFalse(button("computer.save").isEnabled)
        button("computer.cancel").tap()
        button("library.picture").tap()
        XCTAssertTrue(app.staticTexts["picture.rate.label"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["picture.resolution.label"].exists)
        button("picture.cancel").tap()
        button("empty.demo").tap()
        let connect = button("featured.connect.mini")
        XCTAssertFalse(app.buttons["library.scan"].exists)
        XCTAssertFalse(app.buttons["library.pair"].exists)
        XCTAssertTrue(app.staticTexts["demo.label"].firstMatch.waitForExistence(timeout: 5))
        capture("03-Recent")
        connect.tap()
        _ = button("session.disconnect")
        capture("04-Canvas")
        XCTAssertFalse(app.buttons["session.voice"].exists)
        button("session.controls").tap()
        _ = button("controls.direct")
        button("controls.trackpad").tap()
        XCTAssertTrue(button("controls.trackpad").isSelected)
        capture("04a-Touch-Controls")
        button("controls.done").tap()
        button("session.picture").tap()
        XCTAssertTrue(app.staticTexts["session.picture.heading"].waitForExistence(timeout: 5))
        for id in ["picture.resolution.label", "picture.rate.label"] {
            XCTAssertTrue(app.staticTexts[id].waitForExistence(timeout: 5))
        }
        capture("05-Picture")

        device.orientation = .landscapeLeft
        XCTAssertTrue(app.staticTexts["session.landscape"].waitForExistence(timeout: 8))
        _ = button("session.computers")
        XCTAssertTrue(app.staticTexts["session.picture.heading"].waitForExistence(timeout: 5))
        capture("06-Landscape")
        button("session.computers").tap()
        button("session.return").tap()
        XCTAssertTrue(app.staticTexts["session.picture.heading"].waitForExistence(timeout: 5))
        button("session.disconnect").tap()
        _ = button("library.add")
        XCTAssertFalse(app.buttons["session.return"].exists)

        if app.tabBars.firstMatch.exists { device.orientation = .portrait }
        button("Settings").tap()
        button("settings.appearance").tap()
        button("Dark").tap()
        button("settings.controls").tap()
        XCTAssertTrue(button("controls.trackpad").isSelected)
        capture("06a-Controls-Dark")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Pinch\n")
        button("controls.app").tap()
        XCTAssertTrue(button("controls.app").isSelected)
        XCTAssertFalse(app.buttons["controls.direct"].exists)
        capture("06b-Pinch")
        button("controls.done").tap()
        for (choice, expected, name) in [
            ("简体中文", "默认画质设置", "07-Settings-Hans"),
            ("繁體中文", "預設畫質設定", "08-Settings-Hant"),
            ("English", "Default picture settings", "09-Settings-English")
        ] {
            button("settings.language").tap()
            button(choice).tap()
            _ = button(expected)
            capture(name)
        }
        button("settings.demo").tap()
        _ = button("empty.add")
        XCTAssertFalse(app.buttons["featured.connect.mini"].exists)
        button("Settings").tap()
        button("settings.controls").tap()
        XCTAssertTrue(button("controls.direct").isSelected)
        button("controls.done").tap()
    }
}
