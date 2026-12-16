import XCTest

final class ProfileVisibilityRentalUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLandlordSeesPrivateLocksAndChangesItemGrant() throws {
        let app = launch()
        app.openHomeUnit("home.property.unit.unit-landlord-a")
        XCTAssertTrue(app.navigationBars.staticTexts["Unit home"].waitForExistence(timeout: 8))
        let entry = app.buttons["property.profile-visibility"]
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        entry.tap()

        XCTAssertTrue(app.navigationBars.staticTexts["Tenant-visible home details"].waitForExistence(timeout: 6))
        let wifi = app.switches["visibility.item.visibility-wifi"]
        XCTAssertTrue(wifi.waitForExistence(timeout: 6))
        XCTAssertEqual(wifi.value as? String, "1")
        XCTAssertTrue(app.switches["visibility.item.visibility-checkin"].exists)
        XCTAssertFalse(app.switches["visibility.item.visibility-financial"].exists)
        XCTAssertFalse(app.switches["visibility.item.visibility-private"].exists)
        XCTAssertTrue(app.images["visibility.locked.visibility-financial"].exists)
        XCTAssertTrue(app.images["visibility.locked.visibility-private"].exists)
        XCTAssertTrue(app.staticTexts["Never shared"].firstMatch.exists)

        wifi.tap()
        XCTAssertTrue(app.staticTexts["Visibility updated. Access changes apply immediately."].waitForExistence(timeout: 5))
        XCTAssertEqual(wifi.value as? String, "0")

        app.buttons["visibility.bulk-recommended"].tap()
        XCTAssertTrue(app.staticTexts["Bulk visibility updated. Sensitive items stayed private."].waitForExistence(timeout: 5))
    }

    func testTenantRentalGuideSearchesAndHidesPrivateItems() throws {
        let app = launch()
        app.selectTenantMembership()

        let openGuide = app.buttons["home.open-rental"]
        XCTAssertTrue(openGuide.waitForExistence(timeout: 6))
        openGuide.tap()
        XCTAssertTrue(app.buttons["rental.done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["200 Oak Avenue, Apt 3 · Austin, TX 78702 · US"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Wi-Fi details"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Check-in instructions"].exists)
        XCTAssertFalse(app.staticTexts["Hidden landlord note"].exists)
        XCTAssertFalse(app.staticTexts["This must never render."].exists)

        let attachment = app.buttons["rental.attachment.rental-att-wifi"]
        XCTAssertTrue(attachment.waitForExistence(timeout: 6), "Missing attachment. Hierarchy:\n\(app.debugDescription)")

        let field = app.textFields["rental.search-field"]
        XCTAssertTrue(field.exists)
        field.tap()
        field.typeText("wifi")
        app.buttons["rental.search-button"].tap()
        XCTAssertTrue(app.staticTexts["Wi-Fi details"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Check-in instructions"].waitForExistence(timeout: 2))

        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(app.textFields["rental.search-field"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.textFields["rental.search-field"].value as? String, "wifi")
        XCTAssertTrue(app.staticTexts["Wi-Fi details"].exists)
        XCTAssertFalse(app.staticTexts["Check-in instructions"].exists)

        app.buttons["rental.clear-search"].tap()
        XCTAssertTrue(app.staticTexts["Check-in instructions"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["rental.separate-note"].exists)
    }

    func testEndedTenancyDoesNotPresentActiveHomeActions() throws {
        let app = launch(extraArguments: ["-uiTenantEnded"])
        app.selectTenantMembership()

        XCTAssertTrue(app.staticTexts["No current home"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["home.tenant-browse-market"].exists)
        XCTAssertFalse(app.buttons["home.open-rental"].exists)
        XCTAssertFalse(app.buttons["home.open-maintenance"].exists)
        XCTAssertFalse(app.staticTexts["Active tenancy"].exists)
    }

    func testTenantWithoutMembershipCanBrowseMarketAndEnterInvitation() throws {
        let app = launch(extraArguments: ["-uiNoMemberships"])
        app.tabBars.buttons["Settings"].tap()
        app.buttons["settings.role.tenant"].tap()
        app.tabBars.buttons["My home"].tap()

        XCTAssertTrue(app.staticTexts["No current home"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["home.tenant-browse-market"].exists)
        XCTAssertTrue(app.buttons["home.invitation-code"].exists)
        app.buttons["home.tenant-browse-market"].tap()
        XCTAssertTrue(app.buttons["market.home.my-applications"].waitForExistence(timeout: 6))
    }

    func testMainNavigationHasLabelsAndMinimumTouchTargets() throws {
        let app = launch()
        let language = app.buttons["home.language-toggle"]
        XCTAssertTrue(language.waitForExistence(timeout: 8))
        XCTAssertEqual(language.label, "Switch language")
        XCTAssertTrue(app.buttons["home.add-property"].exists)

        for identifier in [
            "home.language-toggle", "home.add-property",
            "membership.landlord.unit-landlord-a", "home.filter.all"
        ] {
            let element = app.buttons[identifier]
            XCTAssertTrue(element.waitForExistence(timeout: 4), "Missing \(identifier)")
            XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, "Height below 44pt: \(identifier)")
        }
        for title in ["Properties", "Market", "Messages", "Tasks", "Settings"] {
            let button = app.tabBars.buttons[title]
            XCTAssertTrue(button.exists, "Missing tab \(title)")
            XCTAssertGreaterThanOrEqual(button.frame.width, 43.5, "Tab width below 44pt: \(title)")
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, "Tab height below 44pt: \(title)")
        }
    }

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-uiScreen", "home",
            "-uiLanguage", "en",
            "-uiTestAuth",
            "-uiResetContext"
        ] + extraArguments
        app.launch()
        return app
    }
}
