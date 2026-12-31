import XCTest
import UIKit
import VisionKit

final class ControllerUITests: XCTestCase {
    #if targetEnvironment(simulator)
    @MainActor
    private func captureSheet(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testDeleteFromFavoritesAndAllDevices() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { app.terminate(); device.orientation = original }
        device.orientation = .portrait
        app.launchArguments = ["--demo", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        func visit(_ section: String, tab: Int) {
            let bar = app.tabBars.firstMatch
            let item = app.buttons["sidebar." + section].firstMatch
            if !item.exists && !bar.exists {
                let toggle = app.navigationBars.buttons.matching(
                    NSPredicate(format: "identifier == 'ToggleSidebar' OR label CONTAINS[c] 'sidebar'")
                ).firstMatch
                if toggle.exists { toggle.tap() }
            }
            let button = item.exists ? item : bar.buttons.element(boundBy: tab)
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
        }
        func menu(_ name: String) -> XCUIElement {
            app.buttons["Computer actions · " + name].firstMatch
        }
        func remove(_ name: String, cancel: Bool = false) {
            let actions = menu(name)
            XCTAssertTrue(actions.waitForExistence(timeout: 5))
            actions.tap()
            let delete = app.buttons["Delete device…"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 4))
            delete.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 4))
            XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.exists)
            alert.buttons[cancel ? "Cancel" : "Delete device"].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 4))
            if cancel { XCTAssertTrue(actions.exists) }
            else { XCTAssertTrue(actions.waitForNonExistence(timeout: 4)) }
        }
        XCTAssertTrue(menu("Mac mini").waitForExistence(timeout: 8))
        visit("favorites", tab: 2)
        remove("Mac mini", cancel: true)
        remove("Mac mini")
        visit("all", tab: 1)
        XCTAssertTrue(menu("Windows PC").waitForExistence(timeout: 4))
        XCTAssertFalse(menu("Mac mini").exists)
        remove("Windows PC")
        visit("recent", tab: 0)
        XCTAssertTrue(menu("MacBook Air").waitForExistence(timeout: 4))
        XCTAssertFalse(menu("Windows PC").exists || menu("Mac mini").exists)
        visit("favorites", tab: 2)
        XCTAssertTrue(app.staticTexts["Star a computer to pin it here."].waitForExistence(timeout: 4))
    }

    @MainActor
    func testComputerSheetActions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { app.terminate(); device.orientation = original }
        device.orientation = .portrait
        app.launchArguments = ["--demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let menu = app.buttons["电脑操作 · Mac mini"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["编辑电脑"].firstMatch.tap()
        let save = app.buttons["computer.save"].firstMatch
        let cancel = app.buttons["computer.cancel"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        XCTAssertTrue(save.isHittable && cancel.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        captureSheet("Edit")
        let addresses = app.descendants(matching: .any)["computer.addresses"].firstMatch
        addresses.tap()
        let initialHeight = addresses.frame.height
        addresses.typeText("studio.local, office.local, laptop.local, desktop.local, workstation.local")
        XCTAssertGreaterThan(addresses.frame.height, initialHeight)
        XCTAssertTrue(save.isEnabled && save.isHittable)
        captureSheet("Addresses")
        let nickname = app.textFields["computer.nickname"].firstMatch
        nickname.tap()
        nickname.typeText("Studio")
        XCTAssertEqual(nickname.value as? String, "Studio")
        XCTAssertTrue(save.isHittable && cancel.isHittable)
        if let keyboard = app.keyboards.allElementsBoundByIndex.first {
            XCTAssertLessThanOrEqual(save.frame.maxY, keyboard.frame.minY)
        }
        captureSheet("Keyboard")
        let landscapeWidth = app.frame.height
        device.orientation = .landscapeLeft
        XCTAssertTrue(app.wait(for: \.frame.size.width, toEqual: landscapeWidth, timeout: 4))
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(nickname.value as? String, "Studio")
        captureSheet("Wide")
        save.tap()
        XCTAssertTrue(app.buttons["电脑操作 · Studio"].firstMatch.waitForExistence(timeout: 4))
    }

    @MainActor
    func testPairingSheetFitsEachStep() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { app.terminate(); device.orientation = original }
        device.orientation = .portrait
        app.launchArguments = ["-Fommi.language", "zh-Hans", "-Fommi.appearance", "dark"]
        app.launch()
        let pair = app.buttons["empty.pair"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 6))
        pair.tap()
        let done = app.buttons["pairing.done"].firstMatch
        func checkActions() {
            XCTAssertTrue(done.waitForExistence(timeout: 4) && done.isHittable)
            if UIDevice.current.userInterfaceIdiom == .phone {
                XCTAssertLessThan(app.frame.maxY - done.frame.maxY, 100)
            }
            XCTAssertGreaterThanOrEqual(done.frame.height, 44)
        }
        checkActions()
        captureSheet("Pair")
        for method in ["pairing.account", "pairing.usb"] {
            app.buttons[method].tap()
            XCTAssertTrue(app.staticTexts["pairing.issue"].waitForExistence(timeout: 4))
            checkActions()
            captureSheet(method == "pairing.account" ? "Account" : "USB")
            app.buttons["pairing.back"].tap()
        }
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 4))
    }

    @MainActor
    func testFeaturedTileSizing() {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.orientation
        let app = XCUIApplication()
        defer { app.terminate(); device.orientation = original }
        device.orientation = .portrait
        app.launchArguments = ["--demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let first = app.buttons["featured.connect.mini"].firstMatch
        let next = app.buttons["featured.connect.pc"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8) && next.waitForExistence(timeout: 3))
        let buttonWidth = first.frame.width
        let width = buttonWidth + 2 * 17
        let step = next.frame.minX - first.frame.minX
        XCTAssertEqual(step, width + 14, accuracy: 1)
        XCTAssertEqual(next.frame.width, first.frame.width, accuracy: 1)
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertEqual((app.frame.width - 40 - 15) / width, 1.5, accuracy: 0.03)
        } else {
            XCTAssertEqual(width, 256, accuracy: 1)
        }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        capture("Featured")
        if UIDevice.current.userInterfaceIdiom == .phone {
            first.swipeLeft()
            XCTAssertTrue(next.isHittable)
            XCTAssertLessThanOrEqual(next.frame.maxX, app.frame.maxX - 20)
        }
        let menu = app.buttons.matching(NSPredicate(format: "label == %@", "电脑操作 · Windows PC")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        menu.tap()
        let remove = app.buttons["取消收藏"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        remove.tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 3))
        XCTAssertEqual(first.frame.width, buttonWidth, accuracy: 1)
        capture("Single")
    }

    @MainActor
    func testManualEntrySurvivesRotation() {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.orientation
        let app = XCUIApplication()
        defer { app.terminate(); device.orientation = original }
        device.orientation = .portrait
        app.launchArguments = ["-Fommi.language", "en"]
        app.launch()
        let manual = app.buttons["empty.add"].firstMatch
        XCTAssertTrue(manual.waitForExistence(timeout: 6))
        manual.tap()
        let address = app.textFields["computer.addresses"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 4))
        address.tap()
        address.typeText("studio.invalid")
        let code = app.buttons["computer.code"].firstMatch
        if !code.isHittable { app.swipeUp() }
        code.tap()
        let trust = app.segmentedControls["code.mode"].buttons.element(boundBy: 1)
        XCTAssertTrue(trust.waitForExistence(timeout: 5))
        trust.tap()
        let field = app.textFields["code.digits"].firstMatch
        field.tap()
        field.typeText("003456")
        let connect = app.buttons["code.continue"].firstMatch
        XCTAssertTrue(connect.isEnabled && connect.isHittable)
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            device.orientation = orientation
            XCTAssertTrue(field.waitForExistence(timeout: 4))
            XCTAssertEqual(app.textFields["code.address"].firstMatch.value as? String, "studio.invalid")
            XCTAssertTrue(trust.isSelected && connect.isEnabled)
        }
    }

    @MainActor
    func testLibraryWelcome() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { app.terminate(); device.orientation = original }
        device.orientation = .portrait
        func capture(_ title: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = title
            image.lifetime = .keepAlways
            add(image)
        }
        for (language, appearance) in [("en", "dark"), ("zh-Hans", "light"), ("zh-Hant", "light")] {
            app.launchArguments = ["-Fommi.language", language, "-Fommi.appearance", appearance]
            app.launch()
            let scan = app.buttons["empty.scan"].firstMatch
            XCTAssertTrue(scan.waitForExistence(timeout: 6))
            XCTAssertFalse(app.buttons["welcome.continue"].exists)
            XCTAssertTrue(scan.isHittable && scan.isEnabled)
            XCTAssertTrue(app.staticTexts["empty.guidance"].exists)
            XCTAssertLessThan(scan.frame.maxY, app.buttons["empty.pair"].firstMatch.frame.minY)
            if language == "en", !DataScannerViewController.isSupported {
                scan.tap()
                let fallback = app.buttons["scan.alternative"].firstMatch
                XCTAssertTrue(fallback.waitForExistence(timeout: 5))
                fallback.tap()
                XCTAssertTrue(app.textFields["computer.addresses"].waitForExistence(timeout: 5))
                XCTAssertFalse(app.buttons["computer.save"].isEnabled)
                app.buttons["computer.cancel"].tap()
                XCTAssertTrue(scan.waitForExistence(timeout: 4))
            }
            let all = app.buttons["sidebar.all"].firstMatch
            if !all.exists && !app.tabBars.firstMatch.exists {
                let toggle = app.navigationBars.buttons.matching(
                    NSPredicate(format: "identifier == 'ToggleSidebar' OR label CONTAINS[c] 'sidebar'")
                ).firstMatch
                if toggle.exists { toggle.tap() }
            }
            if all.exists {
                let recent = app.buttons["sidebar.recent"].firstMatch
                XCTAssertGreaterThanOrEqual(recent.frame.height, 44)
                XCTAssertGreaterThanOrEqual(all.frame.height, 44)
                XCTAssertLessThanOrEqual(recent.frame.maxY, all.frame.minY)
                let favorites = app.buttons["sidebar.favorites"].firstMatch
                let recentBounds = recent.frame
                favorites.tap()
                XCTAssertTrue(favorites.isSelected && !recent.isSelected)
                XCTAssertEqual(recent.frame, recentBounds)
                recent.tap()
                XCTAssertTrue(recent.isSelected && !all.isSelected && !favorites.isSelected)
                all.tap()
                XCTAssertTrue(all.isSelected)
                XCTAssertFalse(recent.isSelected)
            } else {
                let bar = app.tabBars.firstMatch
                XCTAssertTrue(bar.waitForExistence(timeout: 3))
                XCTAssertEqual(bar.buttons.count, 5)
                XCTAssertGreaterThan(bar.frame.midY, app.frame.midY)
                let favorites = bar.buttons.element(boundBy: 2)
                favorites.tap()
                XCTAssertTrue(favorites.isSelected)
                let computers = bar.buttons.element(boundBy: 1)
                XCTAssertTrue(computers.isHittable)
                computers.tap()
                XCTAssertTrue(computers.isSelected)
                XCTAssertFalse(favorites.isSelected)
            }
            for id in ["empty.scan", "empty.pair", "empty.add", "empty.demo"] {
                let item = app.buttons[id].firstMatch
                XCTAssertTrue(item.isHittable, id)
                XCTAssertGreaterThanOrEqual(item.frame.height, 44)
            }
            capture("Library-" + appearance)
            if all.exists {
                device.orientation = .landscapeLeft
                XCTAssertTrue(app.frame.width > app.frame.height)
                XCTAssertTrue(all.isSelected && scan.isHittable)
                XCTAssertTrue(app.frame.contains(scan.frame))
                capture("Library-wide-" + appearance)
                device.orientation = .portrait
            }
            app.buttons["empty.pair"].firstMatch.tap()
            XCTAssertTrue(app.buttons["pairing.account"].waitForExistence(timeout: 4))
            XCTAssertTrue(app.buttons["pairing.usb"].exists)
            app.buttons["pairing.done"].tap()
            app.buttons["empty.add"].firstMatch.tap()
            XCTAssertTrue(app.textFields["computer.addresses"].waitForExistence(timeout: 4))
            app.buttons["computer.cancel"].tap()
            app.terminate()
        }
    }

    @MainActor
    func testPinchTargetsInChinese() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        defer { app.terminate() }
        for id in ["featured.connect.mini", "session.controls"] {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 6), id)
            button.tap()
        }
        let screen = app.buttons["controls.picture"].firstMatch
        let remoteApp = app.buttons["controls.app"].firstMatch
        XCTAssertTrue(app.buttons["controls.direct"].waitForExistence(timeout: 5))
        for _ in 0..<4 {
            if screen.isHittable && screen.frame.maxY < app.frame.maxY - 100 { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(screen.isHittable && remoteApp.isHittable)
        XCTAssertTrue(app.frame.contains(screen.frame))
        let preview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        preview.name = "Pinch"
        preview.lifetime = .keepAlways
        add(preview)
        XCTAssertEqual(screen.label, "远程画面")
        XCTAssertEqual(remoteApp.label, "远程应用")
        remoteApp.tap()
        XCTAssertTrue(remoteApp.isSelected && !screen.isSelected)
        screen.tap()
        XCTAssertTrue(screen.isSelected && !remoteApp.isSelected)
    }

    @MainActor
    func testPastePermissionGuide() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        app.launchArguments = ["-Fommi.language", tablet ? "en" : "zh-Hans"]
        app.launch()
        defer { app.terminate() }
        let settings = app.buttons[tablet ? "Settings" : "设置"].firstMatch
        if tablet && !settings.waitForExistence(timeout: 3) { app.buttons["Show Sidebar"].firstMatch.tap() }
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        settings.tap()
        let link = app.buttons[tablet ? "Paste from other apps" : "从其他 App 粘贴"].firstMatch
        if !link.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(link.waitForExistence(timeout: 4) && link.isHittable)
        let sending = app.switches["settings.clipboard"].firstMatch
        let initial = sending.value as? String
        XCTAssertNotNil(initial)
        link.tap()
        let open = app.buttons[tablet ? "Open Settings" : "打开设置"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 4) && open.isHittable)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@",
            tablet ? "Apps → Fommi" : "App → Fommi")).firstMatch.exists)
        XCTAssertTrue(app.buttons[tablet ? "Test paste" : "测试粘贴"].firstMatch.isHittable)
        captureSheet("Paste-Guide")
        app.buttons[tablet ? "Cancel" : "取消"].firstMatch.tap()
        XCTAssertTrue(open.waitForNonExistence(timeout: 4))
        XCTAssertEqual(sending.value as? String, initial)
        link.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 4) && open.isHittable)
        open.tap()
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 5))
    }

    @MainActor
    func testSettingsHierarchy() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        app.launchArguments = ["-Fommi.language", tablet ? "zh-Hans" : "en",
                               "-Fommi.appearance", tablet ? "dark" : "light"]
        app.launch()
        defer { app.terminate() }
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        func select(_ id: String) {
            let element = app.buttons[id].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 6), id)
            if !element.isHittable { app.swipeUp() }
            XCTAssertTrue(element.isHittable, id)
            element.tap()
        }
        let settings = tablet ? "设置" : "Settings"
        if tablet && !app.buttons[settings].firstMatch.waitForExistence(timeout: 2) {
            select("Show Sidebar")
        }
        select(settings)
        XCTAssertTrue(app.buttons["settings.theme"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settings.icon"].exists)
        let rows = ["settings.theme", "settings.icon", "settings.controls", "settings.picture"].map {
            app.buttons[$0].firstMatch.frame
        }
        for row in rows {
            XCTAssertGreaterThanOrEqual(row.height, 44 - 0.01)
        }
        XCTAssertEqual(rows[1].midY - rows[0].midY, 56, accuracy: 1)
        XCTAssertEqual(rows[3].midY - rows[2].midY, 56, accuracy: 1)
        let frost = app.switches["settings.frost"].firstMatch
        XCTAssertTrue(frost.waitForExistence(timeout: 3) && frost.isHittable)
        let wasOn = frost.value as? String == "1"
        let knob = frost.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -24, dy: 0))
        knob.tap()
        XCTAssertEqual(frost.value as? String, wasOn ? "0" : "1")
        capture("Settings-Frost")
        knob.tap()
        XCTAssertEqual(frost.value as? String, wasOn ? "1" : "0")
        capture("22-Settings")
        select("settings.picture")
        XCTAssertTrue(app.staticTexts["picture.rate.label"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["picture.resolution.label"].exists)
        let initialRate = app.buttons["picture.rate"].value as? String
        let initialSize = app.buttons["picture.resolution"].value as? String
        XCTAssertNotNil(initialRate)
        XCTAssertNotNil(initialSize)
        capture("23-Defaults")
        select("picture.resolution")
        for preset in ["480p · 854 × 480", "720p · 1280 × 720", "1080p · 1920 × 1080", "4K · 3840 × 2160"] {
            XCTAssertTrue(app.buttons[preset].firstMatch.waitForExistence(timeout: 3), preset)
        }
        select("480p · 854 × 480")
        XCTAssertEqual(app.buttons["picture.resolution"].value as? String, "480p · 854 × 480")
        select("picture.rate")
        select(tablet ? "30 帧/秒" : "30 fps")
        capture("24-Selected")
        select("picture.cancel")
        select("settings.controls")
        XCTAssertTrue(app.buttons["controls.direct"].waitForExistence(timeout: 5))
        capture("25-Controls")
        select("controls.done")
        XCTAssertTrue(app.switches["settings.clipboard"].firstMatch.waitForExistence(timeout: 4))
        select("settings.picture")
        XCTAssertTrue(app.staticTexts["picture.rate.label"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["picture.rate"].value as? String, initialRate)
        XCTAssertEqual(app.buttons["picture.resolution"].value as? String, initialSize)
        select("picture.cancel")
        let snapshots = app.switches["settings.snapshots"].firstMatch
        if !snapshots.isHittable || snapshots.frame.maxY > app.frame.maxY - 170 {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(snapshots.waitForExistence(timeout: 5) && snapshots.isHittable)
        capture("Snapshot-Settings")
        let lock = app.switches["settings.appLock"].firstMatch
        if !lock.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(lock.waitForExistence(timeout: 4) && lock.isHittable)
        XCTAssertGreaterThanOrEqual(lock.frame.height, 44)
        capture("App-Lock-Settings")
    }

    @MainActor
    func testPictureWithLargeText() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW",
                               "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityMedium.rawValue]
        app.launch()
        defer { app.terminate() }
        for id in ["featured.connect.mini", "session.picture"] {
            let item = app.buttons[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 6))
            item.tap()
        }
        let title = app.staticTexts["session.picture.heading"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(title.frame.height, 30, "The accessibility size must actually take effect")
        let control = app.buttons["picture.rate"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 4))
        if !control.isHittable { app.swipeUp() }
        XCTAssertTrue(control.isHittable)
        XCTAssertLessThanOrEqual(control.frame.maxX, app.windows.firstMatch.frame.maxX)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "26-Large-Text"
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func testColorThemes() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        app.launchArguments = ["-Fommi.language", tablet ? "en" : "zh-Hans",
                               "-Fommi.appearance", tablet ? "dark" : "light"]
        func openThemes() {
            app.launch()
            let settings = app.buttons[tablet ? "Settings" : "设置"].firstMatch
            if !settings.waitForExistence(timeout: 3), tablet { app.buttons["Show Sidebar"].firstMatch.tap() }
            XCTAssertTrue(settings.waitForExistence(timeout: 4))
            settings.tap()
            XCTAssertTrue(app.buttons["settings.theme"].waitForExistence(timeout: 4))
            app.buttons["settings.theme"].tap()
            XCTAssertTrue(app.buttons["theme.mint"].waitForExistence(timeout: 4))
        }
        let names = ["mint", "mistBlue", "seaGlass", "sage", "oat", "clay", "rose", "lilac", "indigo", "graphite"]
        func choose(_ name: String) {
            let item = app.buttons["theme." + name]
            if !item.isHittable {
                if name == "mint" { app.swipeDown() } else { app.swipeUp() }
            }
            item.tap()
            XCTAssertTrue(item.wait(for: \.isSelected, toEqual: true, timeout: 3))
        }
        openThemes()
        let initial = try XCTUnwrap(names.first { app.buttons["theme." + $0].isSelected })
        for name in names.dropFirst() { choose(name) }
        let choice = tablet ? "indigo" : "rose"
        choose(choice)
        app.buttons["theme.done"].tap()
        XCTAssertTrue(app.buttons["settings.icon"].waitForExistence(timeout: 4))
        app.terminate()
        openThemes()
        XCTAssertTrue(app.buttons["theme." + choice].isSelected)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = tablet ? "iPad-Colors" : "iPhone-Colors"
        shot.lifetime = .keepAlways
        add(shot)
        choose("mint")
        if initial != "mint" { choose(initial) }
        app.buttons["theme.done"].tap()
    }

    @MainActor
    func testHomeScreenIconThemes() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        app.launchArguments = ["-AppleLanguages", "(en)", "-Fommi.language", tablet ? "en" : "zh-Hans",
                               "-Fommi.appearance", tablet ? "dark" : "light"]
        func openGallery() {
            app.launch()
            let settings = app.buttons[tablet ? "Settings" : "设置"].firstMatch
            if !settings.waitForExistence(timeout: 3), tablet { app.buttons["Show Sidebar"].firstMatch.tap() }
            XCTAssertTrue(settings.waitForExistence(timeout: 4))
            settings.tap()
            let row = app.buttons["settings.icon"]
            XCTAssertTrue(row.waitForExistence(timeout: 4))
            row.tap()
            XCTAssertTrue(app.buttons["icons.original"].waitForExistence(timeout: 4))
        }
        func select(_ key: String) {
            let button = app.buttons["icons." + key]
            if !button.isHittable {
                if key == "original" { app.swipeDown() } else { app.swipeUp() }
            }
            XCTAssertTrue(button.isHittable)
            button.tap()
            let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            if alert.waitForExistence(timeout: 2), alert.buttons.count == 1,
               alert.buttons["OK"].exists,
               ([alert.label] + alert.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
                .localizedCaseInsensitiveContains("icon") {
                alert.buttons["OK"].tap()
            }
            XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 5))
        }
        openGallery()
        let keys = ["original", "IconBloom", "IconOrbit", "IconSurf", "IconSolar", "IconPixel",
                    "IconAlpine", "IconJade", "IconPrism", "IconMidnight"]
        for key in keys { XCTAssertTrue(app.buttons["icons." + key].exists) }
        let initial = try XCTUnwrap(keys.first { app.buttons["icons." + $0].isSelected })
        let choice = initial == "IconOrbit" ? "IconSurf" : "IconOrbit"
        select(choice)
        app.terminate()
        openGallery()
        XCTAssertTrue(app.buttons["icons." + choice].isSelected)
        let gallery = app.scrollViews["icons.gallery"]
        XCTAssertTrue(gallery.exists)
        let last = app.buttons["icons.IconMidnight"]
        if gallery.frame.height >= 560 { XCTAssertLessThanOrEqual(last.frame.maxY, gallery.frame.maxY) }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = tablet ? "iPad-Themes" : "iPhone-Themes"
        shot.lifetime = .keepAlways
        add(shot)
        if !tablet {
            for key in keys.dropFirst() where key != choice { select(key) }
        }
        select("original")
        if initial != "original" { select(initial) }
        app.buttons["icons.done"].tap()
        XCTAssertTrue(app.buttons["settings.icon"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testPairingSheetWithoutAddress() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for language in ["en", "zh-Hans", "zh-Hant"] {
            app.launchArguments = ["-AppleLanguages", "(\(language))", "-Fommi.language", language,
                                   "-Fommi.appearance", "light"]
            app.launch()
            defer { app.terminate() }
            let add = app.buttons["library.add"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 5))
            add.tap()
            let code = app.buttons["computer.code"].firstMatch
            XCTAssertTrue(code.waitForExistence(timeout: 4))
            code.tap()
            let field = app.textFields["code.digits"]
            XCTAssertTrue(field.waitForExistence(timeout: 4))
            XCTAssertTrue(field.placeholderValue?.isEmpty ?? true)
            XCTAssertTrue(app.buttons["code.scan"].isHittable)
            XCTAssertFalse(app.buttons["code.continue"].isEnabled)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Empty-" + language
            screenshot.lifetime = .keepAlways
            self.add(screenshot)
            if !app.buttons["code.back"].isHittable { app.swipeUp() }
            app.buttons["code.back"].tap()
            XCTAssertTrue(app.buttons["computer.code"].waitForExistence(timeout: 4))
        }
    }
    #endif

    @MainActor
    func testQuickAddAndCodeEntry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-Fommi.language", "en", "-Fommi.appearance", "dark"]
        app.launch()
        defer { app.terminate() }
        func tap(_ identifier: String) {
            let button = app.buttons[identifier].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertTrue(button.isHittable)
            button.tap()
        }
        func capture(_ label: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = label
            image.lifetime = .keepAlways
            add(image)
        }
        tap("library.add")
        XCTAssertTrue(app.buttons["computer.save"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["computer.save"].isEnabled)
        let address = app.textFields["computer.addresses"]
        XCTAssertTrue(address.waitForExistence(timeout: 4))
        capture("Quick-Add")
        address.tap()
        address.typeText("studio-mac.local")
        let name = app.textFields["computer.name"]
        XCTAssertEqual(name.value as? String, "Studio Mac")
        XCTAssertTrue(app.buttons["computer.save"].isEnabled)
        XCTAssertFalse(app.textFields["computer.nickname"].exists)
        XCTAssertTrue(app.buttons["computer.scan"].exists && app.buttons["computer.tailnet"].exists)
        if !app.buttons["computer.code"].isHittable { app.swipeUp() }
        tap("computer.code")
        let field = app.textFields["code.digits"]
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["code.continue"].isEnabled)
        let modes = app.segmentedControls["code.mode"].buttons
        XCTAssertTrue(modes.element(boundBy: 0).isSelected)
        modes.element(boundBy: 1).tap()
        XCTAssertTrue(modes.element(boundBy: 1).isSelected)
        capture("Trust-Selected")
        modes.element(boundBy: 0).tap()
        capture("Six-Digits")
        XCTAssertTrue(field.placeholderValue?.isEmpty ?? true, "The field placeholder must not cover the six slots.")
        field.tap()
        field.typeText("00345")
        XCTAssertFalse(app.buttons["code.continue"].isEnabled)
        field.typeText("6")
        XCTAssertTrue(app.buttons["code.continue"].isEnabled)
        XCTAssertTrue(app.buttons["code.continue"].isHittable)
        capture("Six-Digits-Filled")
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertFalse(app.buttons["code.continue"].isEnabled)
        if !app.buttons["code.cancel"].isHittable { app.swipeDown() }
        if app.buttons["code.cancel"].exists { tap("code.cancel") }
        XCTAssertTrue(app.buttons["library.add"].firstMatch.waitForExistence(timeout: 5))
        tap("Tailscale")
        let login = app.buttons["tailnet.login"].firstMatch
        let refresh = app.buttons["tailnet.refresh"].firstMatch
        XCTAssertTrue(login.waitForExistence(timeout: 3) || refresh.waitForExistence(timeout: 3))
        tap("Settings")
        tap("Tailscale")
        XCTAssertTrue(login.waitForExistence(timeout: 3) || refresh.waitForExistence(timeout: 3))
        if login.exists && !refresh.exists && !app.secureTextFields["tailnet.secret"].exists {
            capture("Tailscale-Return")
        }
    }

    @MainActor
    func testSwitchComputerInSession() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        func tap(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 6) && button.isHittable, name)
            button.tap()
        }
        tap("featured.connect.mini")
        for action in ["Cancel", "End and switch"] {
            tap("session.switch")
            tap("Windows PC")
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 4))
            XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                                   "Mac mini", "Windows PC")).firstMatch.exists)
            alert.buttons[action].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 4))
            let expected = action == "Cancel" ? "Mac mini" : "Windows PC"
            let name = app.staticTexts.matching(NSPredicate(format: "label == %@", expected)).firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 4))
        }
    }

    @MainActor
    func testFullscreenAndRotation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { app.terminate(); device.orientation = original }
        device.orientation = .portrait
        app.launchArguments = ["--demo", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        func tap(_ id: String) {
            let target = app.buttons[id].firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(id)")
            XCTAssertTrue(target.isHittable, "Unreachable \(id)")
            target.tap()
        }
        func checkButtons(_ ids: [String]) {
            let bounds = app.windows.firstMatch.frame
            var previous: CGRect?
            for id in ids {
                let button = app.buttons["session." + id].firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 4) && button.isHittable, id)
                let frame = button.frame
                // XCTest can report a 44 pt edge as 43.999999999999986.
                let epsilon: CGFloat = 0.001
                XCTAssertGreaterThanOrEqual(frame.width, 44 - epsilon, id)
                XCTAssertGreaterThanOrEqual(frame.height, 44 - epsilon, id)
                XCTAssertTrue(bounds.insetBy(dx: -1, dy: -1).contains(frame), id)
                if let prior = previous {
                    if ids.first == "exitFullscreen" && bounds.width < bounds.height {
                        XCTAssertGreaterThanOrEqual(frame.minY - prior.maxY, 8 - epsilon, id)
                    } else {
                        XCTAssertGreaterThanOrEqual(frame.minX - prior.maxX, 8 - epsilon, id)
                    }
                }
                previous = frame
            }
        }
        let regular = ["fullscreen", "computers", "picture", "controls", "options", "disconnect"]
        func checkScreen(_ name: String, fill: Bool = false) {
            let canvas = app.descendants(matching: .any)["session.fullscreen.canvas"].firstMatch
            XCTAssertTrue(canvas.waitForExistence(timeout: 8))
            let screen = app.windows.firstMatch.frame
            XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(canvas.frame))
            if fill {
                XCTAssertGreaterThanOrEqual(canvas.frame.width, screen.width - 2)
                XCTAssertGreaterThanOrEqual(canvas.frame.height, screen.height - 2)
            } else {
                XCTAssertFalse(app.descendants(matching: .any)["session.overview"].firstMatch.exists)
                if UIDevice.current.userInterfaceIdiom == .phone && screen.width > 2 * screen.height {
                    XCTAssertGreaterThan(canvas.frame.minX, screen.minX)
                    XCTAssertLessThan(canvas.frame.maxX, screen.maxX)
                }
            }
            XCTAssertTrue(app.staticTexts["demo.label"].firstMatch.exists)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        tap("featured.connect.mini")
        tap("session.picture")
        XCTAssertTrue(app.staticTexts["session.picture.heading"].waitForExistence(timeout: 5))
        let preset = app.buttons["session.quality"].firstMatch
        XCTAssertTrue(preset.waitForExistence(timeout: 4))
        preset.tap()
        let detail = app.buttons["Fine detail"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 4))
        detail.tap()
        XCTAssertTrue(preset.waitForExistence(timeout: 4))
        checkButtons(regular)
        XCTAssertTrue(app.buttons["session.picture"].firstMatch.isSelected)
        let normal = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        normal.name = "10-Session-Tools"
        normal.lifetime = .keepAlways
        add(normal)
        tap("session.fullscreen")
        XCTAssertFalse(app.staticTexts["session.picture.heading"].exists)
        let overview = app.descendants(matching: .any)["session.overview"].firstMatch
        XCTAssertTrue(app.buttons["session.fill"].waitForExistence(timeout: 6))
        let window = app.windows.firstMatch
        if UIDevice.current.userInterfaceIdiom == .phone {
            let wide = expectation(for: NSPredicate { _, _ in window.frame.width > window.frame.height }, evaluatedWith: window)
            wait(for: [wide], timeout: 8)
        } else if window.frame.width < window.frame.height {
            // In a fixed portrait window, the landscape toolbar runs down the right edge.
            XCTAssertGreaterThan(app.buttons["session.exitFullscreen"].frame.midX, window.frame.width * 0.8)
        }
        checkButtons(["exitFullscreen", "fill", "fullscreen.more", "toolbar"])
        checkScreen("11-Automatic-Landscape")
        tap("session.fill")
        XCTAssertTrue(overview.waitForExistence(timeout: 6))
        let originalPosition = try XCTUnwrap(overview.value as? String)
        overview.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
        let moved = expectation(for: NSPredicate(format: "value != %@", originalPosition), evaluatedWith: overview)
        wait(for: [moved], timeout: 4)
        XCTAssertTrue(overview.isHittable)
        XCTAssertNotEqual(overview.value as? String, originalPosition)
        tap("session.fit")
        XCTAssertTrue(overview.waitForNonExistence(timeout: 3))
        let canvas = app.descendants(matching: .any)["session.fullscreen.canvas"].firstMatch
        canvas.pinch(withScale: 1.8, velocity: 1.5)
        tap("session.resetZoom")
        tap("session.fill")
        XCTAssertTrue(app.buttons["session.exitFullscreen"].waitForExistence(timeout: 8))
        checkButtons(["exitFullscreen", "fit", "fullscreen.more", "toolbar"])
        checkScreen("12-Fullscreen-Landscape", fill: true)
        tap("session.fit")
        checkScreen("13-Fullscreen-Fit")
        tap("session.toolbar")
        XCTAssertFalse(app.buttons["session.exitFullscreen"].exists)
        tap("session.toolbar")
        tap("session.fullscreen.more")
        XCTAssertTrue(app.buttons["session.fullscreen.picture"].waitForExistence(timeout: 4))
        let menu = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        menu.name = "13a-Fullscreen-Menu"
        menu.lifetime = .keepAlways
        add(menu)
        tap("session.fullscreen.picture")
        XCTAssertTrue(app.staticTexts["session.picture.heading"].waitForExistence(timeout: 5))
        tap("Close picture settings")
        tap("session.exitFullscreen")
        XCTAssertTrue(app.staticTexts["session.portrait"].waitForExistence(timeout: 8))
        checkButtons(regular)
        let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscape.name = "14-Session-Restored"
        landscape.lifetime = .keepAlways
        add(landscape)
        tap("session.disconnect")
        XCTAssertTrue(app.buttons["library.add"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor
    func testTailscaleEntry() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for appearance in ["light", "dark"] {
            app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-Fommi.appearance", appearance]
            app.launch()
            defer { app.terminate() }
            let tailscale = app.buttons["Tailscale"].firstMatch
            XCTAssertTrue(tailscale.waitForExistence(timeout: 5))
            tailscale.tap()
            let login = app.buttons["tailnet.login"].firstMatch
            XCTAssertTrue(login.waitForExistence(timeout: 5) && login.isEnabled)
            let secret = app.secureTextFields["tailnet.secret"].firstMatch
            XCTAssertFalse(app.textFields["tailnet.id"].exists || secret.exists)
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = "Tailscale-" + appearance
            image.lifetime = .keepAlways
            add(image)
            let advanced = app.buttons["Advanced directory access"].firstMatch
            XCTAssertGreaterThan(advanced.frame.width, app.windows.firstMatch.frame.width * 0.5)
            advanced.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
            XCTAssertTrue(secret.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["tailnet.bind"].firstMatch.isEnabled)
            app.buttons["Settings"].firstMatch.tap()
            tailscale.tap()
            XCTAssertTrue(login.waitForExistence(timeout: 5) && login.isEnabled)
            XCTAssertFalse(secret.exists)
        }
    }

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
        button("computer.more").tap()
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
        func search(_ term: String) {
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(term + "\n")
        }
        func toggle(_ id: String, to value: String) {
            let control = app.switches[id].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5), id)
            XCTAssertNotEqual(control.value as? String, value)
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            XCTAssertEqual(control.value as? String, value, id)
        }
        search("Pinch")
        button("controls.app").tap()
        XCTAssertTrue(button("controls.app").isSelected)
        XCTAssertFalse(app.buttons["controls.direct"].exists)
        capture("06b-Pinch")
        button("controls.done").tap()

        button("settings.controls").tap()
        search("Hold")
        button("controls.drag").tap()
        XCTAssertTrue(button("controls.drag").isSelected)
        XCTAssertEqual(app.switches["controls.hold"].firstMatch.value as? String, "0")
        capture("06c-Hold")
        button("controls.done").tap()

        button("settings.controls").tap()
        search("Speed")
        let tracking = app.sliders["controls.tracking"].firstMatch
        let scrolling = app.sliders["controls.scrolling"].firstMatch
        XCTAssertTrue(tracking.waitForExistence(timeout: 5) && scrolling.exists)
        let oldTracking = tracking.value as? String
        let oldScrolling = scrolling.value as? String
        tracking.adjust(toNormalizedSliderPosition: 0.7)
        XCTAssertNotEqual(tracking.value as? String, oldTracking)
        XCTAssertEqual(scrolling.value as? String, oldScrolling)
        scrolling.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertNotEqual(scrolling.value as? String, oldScrolling)
        toggle("controls.natural", to: "0")
        capture("06d-Speeds")
        button("controls.done").tap()

        button("settings.controls").tap()
        search("Keyboard")
        toggle("controls.autoKeyboard", to: "1")
        toggle("controls.escape", to: "0")
        capture("06e-Keyboard")
        button("controls.done").tap()

        button("settings.controls").tap()
        search("Shortcut")
        button("controls.voice").tap()
        button("Developer actions").tap()
        button("controls.voice").tap()
        button("Dictate here").tap()
        _ = button("controls.skydive")
        capture("06f-Voice")
        button("controls.done").tap()

        button("settings.controls").tap()
        search("Windows")
        toggle("controls.fill", to: "1")
        let display = app.descendants(matching: .any)["External display"].firstMatch
        XCTAssertTrue(display.waitForExistence(timeout: 5))
        display.tap()
        toggle("controls.external", to: "1")
        capture("06g-Display")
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
        func toggleDemoFromSettings() {
            let demo = app.buttons["settings.demo"].firstMatch
            for _ in 0..<3 {
                if demo.exists && demo.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(demo.waitForExistence(timeout: 5) && demo.isHittable)
            demo.tap()
        }
        toggleDemoFromSettings()
        _ = button("empty.add")
        XCTAssertFalse(app.buttons["featured.connect.mini"].exists)
        button("Settings").tap()
        button("settings.controls").tap()
        XCTAssertTrue(button("controls.direct").isSelected)
        XCTAssertEqual(app.switches["controls.fill"].firstMatch.value as? String, "0")
        button("controls.done").tap()
        button("Tailscale").tap()
        XCTAssertTrue(button("tailnet.login").isEnabled)
        XCTAssertFalse(app.textFields["tailnet.id"].exists || app.secureTextFields["tailnet.secret"].exists)
        XCTAssertFalse(app.buttons["tailnet.local"].exists || app.buttons["tailnet.unlink"].exists)
        capture("10-Tailscale")
        button("Settings").tap()
        toggleDemoFromSettings()
        _ = button("featured.connect.mini")
        XCTAssertFalse(app.buttons["Tailscale"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["tailnet.login"].firstMatch.exists)
    }
}
