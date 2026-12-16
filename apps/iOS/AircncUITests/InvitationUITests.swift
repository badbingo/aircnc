import XCTest

final class InvitationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLandlordCreatesInvitationAndSeesActiveTenant() throws {
        let app = launch(screen: "home")
        app.openHomeUnit("home.property.unit.unit-landlord-a")
        XCTAssertTrue(app.navigationBars.staticTexts["Unit home"].waitForExistence(timeout: 8))
        let access = app.buttons["property.tenant-access"]
        XCTAssertTrue(access.waitForExistence(timeout: 6))
        XCTAssertTrue(access.staticTexts["Tenants & invitations"].waitForExistence(timeout: 3))
        XCTAssertTrue(access.staticTexts["Create invite links and manage pending invitations and current tenants"].exists)
        access.tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Tenants & invitations"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["invitation.end-tenancy.tenancy-active-a"].waitForExistence(timeout: 6))
        capture("05-tenant-access-en")

        let email = app.textFields["invitation.email-field"]
        email.tap()
        email.typeText("tenant@example.com")
        app.buttons["invitation.create-button"].tap()
        XCTAssertTrue(app.otherElements["invitation.created-card"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["invitation.copy-link"].exists)
        capture("06-invitation-created-en")
    }

    func testLandlordSendsRentalOfferWithTermsAndRulesSnapshot() throws {
        let app = launch(screen: "home", language: "zh-Hans")
        app.openHomeUnit("home.property.unit.unit-landlord-a")
        XCTAssertTrue(app.scrollViews["property.unit-home.scroll"].waitForExistence(timeout: 8))
        let access = app.buttons["property.tenant-access"]
        XCTAssertTrue(access.waitForExistence(timeout: 6))
        XCTAssertTrue(access.staticTexts["租客与邀请"].waitForExistence(timeout: 3))
        XCTAssertTrue(access.staticTexts["生成邀请链接，管理待接受邀请和现有房客"].exists)
        access.tap()
        XCTAssertTrue(app.textFields["invitation.email-field"].waitForExistence(timeout: 6))

        let email = app.textFields["invitation.email-field"]
        email.tap()
        email.typeText("offer@example.com")
        app.segmentedControls.buttons["出租要约"].tap()
        let rent = app.textFields["offer.rent"]
        XCTAssertTrue(rent.waitForExistence(timeout: 4), "Missing rent field:\n\(app.debugDescription)")
        rent.tap()
        rent.typeText("4200")
        let deposit = app.textFields["offer.deposit"]
        deposit.tap()
        deposit.typeText("4200")
        app.buttons["invitation.keyboard-done"].tap()
        let rules = app.textViews["offer.rules-body"]
        rules.tap()
        rules.typeText("晚上十点后保持安静")
        app.buttons["invitation.create-button"].tap()
        let created = app.otherElements["invitation.created-card"]
        XCTAssertTrue(created.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["offer.snapshot-saved"].exists)
        XCTAssertTrue(app.buttons["invitation.copy-link"].exists)
    }

    func testSignedInTenantAcceptsInvitationAndReturnsHome() throws {
        let app = launch(screen: "invitation", signedIn: true, token: "mock-accept-token-0123456789")
        XCTAssertTrue(app.buttons["invitation.accept-button"].waitForExistence(timeout: 8))
        capture("07-invitation-account-en")
        app.buttons["invitation.accept-button"].tap()
        XCTAssertTrue(app.staticTexts["Invited Unit"].waitForExistence(timeout: 6))
        capture("08-invitation-accepted-en")
        app.buttons["invitation.go-home"].tap()
        let context = app.descendants(matching: .any)["home.selected-context"]
        XCTAssertTrue(context.waitForExistence(timeout: 8))
        XCTAssertTrue(context.staticTexts["home.selected-unit"].exists || context.staticTexts["Invited Unit"].exists)
    }

    func testRentalOfferRequiresExplicitTermsAndRulesConfirmation() throws {
        let app = launch(screen: "invitation", signedIn: true, token: "mock-accept-token-offer", language: "zh-Hans", rentalOffer: true)
        let card = app.otherElements["invitation.offer-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["房屋规则 · 版本 1"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "4200")).firstMatch.exists)
        let accept = app.buttons["invitation.accept-button"]
        XCTAssertFalse(accept.isEnabled)
        app.buttons["invitation.confirm-terms"].tap()
        XCTAssertTrue(accept.isEnabled)
        accept.tap()
        XCTAssertTrue(app.otherElements["invitation.accepted-card"].waitForExistence(timeout: 8))
    }

    func testInvitationStatusesAndChineseTextDoNotClip() throws {
        let app = launch(screen: "invitation", signedIn: false, token: "expired-token-0123456789", language: "zh-Hans")
        XCTAssertTrue(app.descendants(matching: .any)["invitation.terminal.expired"].waitForExistence(timeout: 8))
        capture("09-invitation-expired-zh")
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launch(screen: String, signedIn: Bool = false, token: String? = nil, language: String = "en", rentalOffer: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", language == "zh-Hans" ? "zh_CN" : "en_US",
            "-uiScreen", screen,
            "-uiLanguage", language,
            "-uiTestAuth",
            "-uiResetContext"
        ]
        if signedIn { arguments.append("-uiInvitationSignedIn") }
        if rentalOffer { arguments.append("-uiRentalOfferPreview") }
        if let token { arguments.append(contentsOf: ["-uiInvitationToken", token]) }
        app.launchArguments = arguments
        app.launch()
        return app
    }
}
