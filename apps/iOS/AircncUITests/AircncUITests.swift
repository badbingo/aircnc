import XCTest

final class AircncUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLanguageSwitchAndTenantPreview() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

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
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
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
