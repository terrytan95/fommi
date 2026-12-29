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
        XCTAssertFalse(app.buttons["featured.connect.mini"].exists)
        capture("02-Empty")
        button("empty.demo").tap()
        let connect = button("featured.connect.mini")
        XCTAssertTrue(app.staticTexts["demo.label"].firstMatch.waitForExistence(timeout: 5))
        capture("03-Recent")
        connect.tap()
        _ = button("session.disconnect")
        capture("04-Canvas")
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
    }
}
