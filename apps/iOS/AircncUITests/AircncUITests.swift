import XCTest

extension XCUIApplication {
    func openHomeUnit(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let scroll = scrollViews["home.screen"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 8), "Missing home scroll view", file: file, line: line)
        let button = buttons[identifier]
        for _ in 0..<8 {
            if button.exists {
                let midY = button.frame.midY
                if midY > 150 && midY < frame.maxY - 120 { break }
            }
            scroll.swipeUp()
        }
        XCTAssertTrue(button.waitForExistence(timeout: 4), "Missing \(identifier):\n\(debugDescription)", file: file, line: line)
        button.tap()
    }

    func selectTenantMembership(file: StaticString = #filePath, line: UInt = #line) {
        let button = buttons["membership.tenant.unit-tenant-a"]
        XCTAssertTrue(button.waitForExistence(timeout: 8), "Missing tenant membership:\n\(debugDescription)", file: file, line: line)
        guard !button.isSelected else { return }
        let selector = scrollViews["home.membership-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 4), "Missing membership selector", file: file, line: line)
        selector.swipeLeft()
        button.tap()
    }
}

final class AircncUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLanguageSwitchAndTenantPreview() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-uiScreen", "welcome", "-uiLanguage", "en"]
        app.launch()

        let signIn = app.buttons["welcome.sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10))
        XCTAssertTrue(signIn.isHittable, "Sign-in must be visible without scrolling on the designated iPhone")
        XCTAssertLessThanOrEqual(signIn.frame.maxY, app.frame.maxY - 20)
        #if DEBUG
        XCTAssertTrue(app.buttons["welcome.gallery"].exists)
        #else
        XCTAssertFalse(app.buttons["welcome.gallery"].exists)
        #endif

        let tenant = app.buttons["role.tenant"]
        XCTAssertTrue(tenant.waitForExistence(timeout: 10))
        tenant.tap()
        app.buttons["welcome.continue"].tap()

        let greeting = app.staticTexts["Welcome home, Jessica"]
        XCTAssertTrue(greeting.waitForExistence(timeout: 5))
        app.buttons["Back to role selection"].firstMatch.tap()

        let language = app.buttons["切换为中文"]
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        language.tap()
        XCTAssertTrue(app.staticTexts["你将如何使用 Aircnc？"].waitForExistence(timeout: 5))
    }

    func testDesignGalleryOpens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-uiScreen", "welcome", "-uiLanguage", "en"]
        app.launch()
        let gallery = app.buttons["welcome.gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        gallery.tap()
        XCTAssertTrue(app.staticTexts["A calm, clear foundation"].waitForExistence(timeout: 5))
        let unitField = app.textFields["gallery.unit-nickname"]
        let exists = unitField.waitForExistence(timeout: 5)
        XCTAssertTrue(exists)
        if !unitField.isHittable {
            app.swipeUp()
            app.swipeUp()
        }
        XCTAssertTrue(unitField.waitForExistence(timeout: 5))
    }
}
