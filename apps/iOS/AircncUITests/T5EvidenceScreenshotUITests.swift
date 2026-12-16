import XCTest

/// Deterministic, mock-only screenshots for T5 evidence. These tests do not
/// depend on a previous manual simulator session and always reset UI fixtures.
final class T5EvidenceScreenshotUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test09LandlordEnglishEvidence() throws {
        let app = launch(language: "en")
        app.openHomeUnit("home.property.unit.unit-landlord-a")
        XCTAssertTrue(app.navigationBars.staticTexts["Unit home"].waitForExistence(timeout: 8))
        let entry = app.buttons["property.profile-visibility"]
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        entry.tap()

        let wifi = app.switches["visibility.item.visibility-wifi"]
        XCTAssertTrue(wifi.waitForExistence(timeout: 6))
        XCTAssertEqual(wifi.value as? String, "1")
        assertFitsWindow(app.buttons["visibility.bulk-recommended"], in: app)
        assertFitsWindow(app.buttons["visibility.bulk-all"], in: app)
        assertFitsWindow(app.buttons["visibility.bulk-none"], in: app)
        XCTAssertTrue(app.staticTexts["visibility.status.visibility-financial"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["visibility.status.visibility-financial"].label, "Never shared")
        XCTAssertEqual(app.staticTexts["visibility.status.visibility-private"].label, "Never shared")

        scrollUntilHittable(app.images["visibility.locked.visibility-financial"], in: app)
        XCTAssertTrue(app.images["visibility.locked.visibility-financial"].isHittable)
        XCTAssertTrue(app.images["visibility.locked.visibility-private"].exists)
        XCTAssertTrue(app.switches["visibility.item.visibility-wifi"].exists)
        screenshot("09-ios-landlord-en")
    }

    func test10TenantEnglishEvidence() throws {
        let app = launch(language: "en")
        openRentalGuide(app)
        let address = app.staticTexts["rental.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Wi-Fi details"].waitForExistence(timeout: 6))
        assertFitsWindow(app.textFields["rental.search-field"], in: app)
        assertFitsWindow(app.buttons["rental.search-button"], in: app)
        assertFitsWindow(app.buttons["rental.refresh"], in: app)
        XCTAssertFalse(app.staticTexts["Hidden landlord note"].exists)

        // Address, count/search and the first guide item are in one composition.
        screenshot("10-ios-tenant-en")
    }

    func test11TenantChineseEvidence() throws {
        let app = launch(language: "zh-Hans")
        openRentalGuide(app)
        XCTAssertTrue(app.staticTexts["rental.address"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Wi-Fi details"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["rental.guide-header"].waitForExistence(timeout: 4))
        assertFitsWindow(app.textFields["rental.search-field"], in: app)
        assertFitsWindow(app.buttons["rental.search-button"], in: app)
        XCTAssertFalse(app.staticTexts["Hidden landlord note"].exists)
        screenshot("11-ios-tenant-zh")
    }

    private func openRentalGuide(_ app: XCUIApplication) {
        app.selectTenantMembership()
        let open = app.buttons["home.open-rental"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
    }

    private func launch(language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", language == "zh-Hans" ? "zh_CN" : "en_US",
            "-uiScreen", "home",
            "-uiLanguage", language,
            "-uiTestAuth",
            "-uiResetContext"
        ]
        app.launch()
        return app
    }

    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<14 {
            if element.isHittable { return }
            smallScrollUp(in: app)
            _ = element.waitForExistence(timeout: 0.3)
        }
        XCTAssertTrue(element.isHittable, "Element not reachable by scrolling: \(element.identifier)")
    }

    private func smallScrollUp(in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let frame = window.frame
        let origin = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        let from = origin.withOffset(CGVector(dx: frame.width * 0.5, dy: frame.height * 0.72))
        let to = origin.withOffset(CGVector(dx: frame.width * 0.5, dy: frame.height * 0.58))
        from.press(forDuration: 0.05, thenDragTo: to)
    }

    private func assertFitsWindow(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 4), "Missing \(element.identifier)", file: file, line: line)
        let window = app.windows.firstMatch
        guard window.exists else { return }
        let frame = element.frame
        let screen = window.frame
        XCTAssertGreaterThanOrEqual(frame.minX, screen.minX - 1, "Horizontal clipping: \(element.identifier)", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, screen.maxX + 1, "Horizontal clipping: \(element.identifier)", file: file, line: line)
        XCTAssertGreaterThan(frame.width, 0, "Zero width: \(element.identifier)", file: file, line: line)
    }

    private func screenshot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
