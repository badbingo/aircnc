import XCTest

final class AuthenticationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchAuth(language: String = "en", screen: String = "auth", signedIn: Bool = false, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", language == "zh-Hans" ? "zh_CN" : "en_US",
            "-uiScreen", screen,
            "-uiLanguage", language,
            "-uiTestAuth",
            "-uiResetContext"
        ]
        if signedIn { app.launchArguments.append("-uiInvitationSignedIn") }
        app.launchArguments.append(contentsOf: extraArguments)
        app.launch()
        return app
    }

    func testEmailValidationAndOTPHomeRoleSwitchProfileAndSignOut() throws {
        let app = launchAuth()
        let email = app.textFields["auth.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))

        app.buttons["auth.send-code"].tap()
        XCTAssertTrue(app.staticTexts["auth.error"].waitForExistence(timeout: 3))

        email.tap()
        email.typeText("uitest@example.com")
        app.buttons["auth.send-code"].tap()

        let code = app.textFields["auth.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText("123456")
        app.buttons["auth.verify"].tap()

        XCTAssertTrue(app.otherElements["home.screen"].waitForExistence(timeout: 8)
                      || app.scrollViews["home.screen"].waitForExistence(timeout: 2))
        expectSelectedUnit("Owner Unit A", in: app)

        let unitB = app.buttons["membership.landlord.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"]
        XCTAssertTrue(unitB.waitForExistence(timeout: 5))
        unitB.tap()
        expectSelectedUnit("Owner Unit B", in: app)

        app.selectTenantMembership()
        expectSelectedUnit("Tenant Unit A", in: app)

        app.buttons["gearshape"].tap()
        let nameField = app.textFields["home.display-name-field"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.selectAll()
        nameField.typeText("Updated UI User")
        app.buttons["home.save-profile"].tap()
        XCTAssertTrue(app.staticTexts["home.profile-saved"].waitForExistence(timeout: 5))

        let signOut = app.buttons["home.sign-out"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 5))
        signOut.tap()
        XCTAssertTrue(app.buttons["welcome.sign-in"].waitForExistence(timeout: 8))
    }

    func testFailedProfileSaveKeepsDraftAndWarnsBeforeChangingTabs() throws {
        let app = launchAuth(screen: "home", extraArguments: ["-uiFailProfileSave"])
        XCTAssertTrue(app.otherElements["home.screen"].waitForExistence(timeout: 10)
                      || app.scrollViews["home.screen"].waitForExistence(timeout: 3))
        app.tabBars.buttons["Settings"].tap()
        let nameField = app.textFields["home.display-name-field"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.selectAll()
        nameField.typeText("Unsaved Draft")
        app.buttons["home.save-profile"].tap()
        XCTAssertTrue(app.staticTexts["home.profile-error"].waitForExistence(timeout: 5))
        XCTAssertEqual(nameField.value as? String, "Unsaved Draft")
        if app.keyboards.firstMatch.exists {
            let returnKey = app.keyboards.keys["return"].exists ? app.keyboards.keys["return"] : app.keyboards.keys["Return"]
            if returnKey.exists { returnKey.tap() }
        }
        _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)

        let propertiesTab = app.tabBars.buttons["Properties"]
        XCTAssertTrue(propertiesTab.waitForExistence(timeout: 3))
        propertiesTab.tap()
        XCTAssertTrue(app.buttons["unsaved.keep-editing"].waitForExistence(timeout: 3))
        app.buttons["unsaved.keep-editing"].firstMatch.tap()
        XCTAssertTrue(nameField.exists)
        XCTAssertEqual(nameField.value as? String, "Unsaved Draft")
        XCTAssertFalse(app.staticTexts["home.profile-saved"].exists)
    }

    func testAppleProtocolPathEntersMockHome() throws {
        let app = launchAuth()
        let apple = app.buttons["auth.apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 10))
        apple.tap()
        if !app.staticTexts["home.selected-unit"].waitForExistence(timeout: 8) {
            XCTFail("Missing home after Apple mock. Hierarchy:\n\(app.debugDescription)")
        }
    }

    func testChineseAuthAndHomeHaveVisibleIdentifiers() throws {
        let app = launchAuth(language: "zh-Hans")
        XCTAssertTrue(app.staticTexts["auth.title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["auth.title"].label, "你的房屋事务，一处看清。")
        XCTAssertTrue(app.buttons["auth.send-code"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["auth.apple"].waitForExistence(timeout: 5))

        let email = app.textFields["auth.email"]
        email.tap()
        email.typeText("uitest@example.com")
        app.buttons["auth.send-code"].tap()
        let code = app.textFields["auth.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText("123456")
        app.buttons["auth.verify"].tap()
        XCTAssertTrue(app.staticTexts["home.selected-unit"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Owner Unit A"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Owner Residence"].firstMatch.exists)
    }

    func testLandlordSendsFormalOfferFromApplication() throws {
        let app = launchAuth(language: "zh-Hans", screen: "market", signedIn: true)
        let landlord = app.buttons["market.home.landlord"]
        XCTAssertTrue(landlord.waitForExistence(timeout: 8))
        landlord.tap()
        if app.buttons["market.landlord.sign-in"].waitForExistence(timeout: 3) {
            app.buttons["market.landlord.sign-in"].tap()
            let email = app.textFields["auth.email"]
            XCTAssertTrue(email.waitForExistence(timeout: 6))
            email.tap()
            email.typeText("uitest@example.com")
            app.buttons["auth.send-code"].tap()
            let code = app.textFields["auth.code"]
            XCTAssertTrue(code.waitForExistence(timeout: 5))
            code.tap()
            code.typeText("123456")
            app.buttons["auth.verify"].tap()
            if !app.buttons["market.home.landlord"].waitForExistence(timeout: 3) {
                app.tabBars.buttons["找房"].tap()
            }
            XCTAssertTrue(app.buttons["market.home.landlord"].waitForExistence(timeout: 8), "After OTP:\n\(app.debugDescription)")
            app.buttons["market.home.landlord"].tap()
        }
        let applications = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "market.landlord.applications.")).firstMatch
        XCTAssertTrue(applications.waitForExistence(timeout: 8), app.debugDescription)
        applications.tap()

        let applicationID = "22222222-2222-4222-8222-222222222222"
        let rent = app.textFields["market.offer.rent.\(applicationID)"]
        XCTAssertTrue(rent.waitForExistence(timeout: 8))
        rent.tap()
        rent.typeText("2600")
        let ruleTitle = app.textFields["market.offer.rule-title.\(applicationID)"]
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertTrue(ruleTitle.waitForExistence(timeout: 4))
        ruleTitle.tap()
        ruleTitle.typeText("居住规则")
        let ruleBody = app.textFields["market.offer.rule-body.\(applicationID)"]
        ruleBody.tap()
        ruleBody.typeText("晚上十点后保持安静")
        app.buttons["invitation.keyboard-done"].tap()
        let send = app.buttons["market.offer.send.\(applicationID)"]
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertTrue(send.waitForExistence(timeout: 4))
        send.tap()
        let created = app.staticTexts["market.offer.created.\(applicationID)"]
        XCTAssertTrue(created.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["market.offer.copy.\(applicationID)"].exists)
    }

    func testSignedInApplicantStartsAndReopensListingInquiry() throws {
        let app = launchAuth(language: "zh-Hans", screen: "market", signedIn: false)
        let listing = app.buttons["market.listing.11111111-1111-4111-8111-111111111111"]
        XCTAssertTrue(listing.waitForExistence(timeout: 8), app.debugDescription)
        listing.tap()
        let inquire = app.buttons["market.detail.inquiry"]
        XCTAssertTrue(inquire.waitForExistence(timeout: 6))
        inquire.tap()
        let signIn = app.buttons["market.detail.inquiry-sign-in"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 4))
        signIn.tap()
        let email = app.textFields["auth.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 6))
        email.tap()
        email.typeText("uitest@example.com")
        app.buttons["auth.send-code"].tap()
        let code = app.textFields["auth.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText("123456")
        app.buttons["auth.verify"].tap()
        XCTAssertTrue(inquire.waitForExistence(timeout: 10), app.debugDescription)
        inquire.tap()

        let input = app.textFields["market.inquiry.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 6), app.debugDescription)
        input.tap()
        input.typeText("请问一月可以入住吗？")
        app.buttons["market.inquiry.send"].tap()
        let sent = app.staticTexts["请问一月可以入住吗？"]
        XCTAssertTrue(sent.waitForExistence(timeout: 8), app.debugDescription)

        let close = app.buttons["market.inquiry.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        let reopen = app.buttons["market.inquiry.reopen-send"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 6), app.debugDescription)
        input.tap()
        input.typeText("还想确认租期")
        reopen.tap()
        XCTAssertTrue(app.staticTexts["还想确认租期"].waitForExistence(timeout: 8), app.debugDescription)
    }

    func testPublicMarketSignInReturnsToOriginalListing() throws {
        let app = launchAuth(screen: "welcome")
        app.buttons["welcome.market"].tap()
        let listing = app.buttons["market.listing.11111111-1111-4111-8111-111111111111"]
        XCTAssertTrue(listing.waitForExistence(timeout: 8))
        listing.tap()
        XCTAssertTrue(app.buttons["market.detail.apply"].waitForExistence(timeout: 6))
        app.buttons["market.detail.apply"].tap()
        XCTAssertTrue(app.buttons["market.detail.sign-in"].waitForExistence(timeout: 4))
        app.buttons["market.detail.sign-in"].firstMatch.tap()

        let email = app.textFields["auth.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 6))
        email.tap()
        email.typeText("uitest@example.com")
        app.buttons["auth.send-code"].tap()
        let code = app.textFields["auth.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText("123456")
        app.buttons["auth.verify"].tap()

        XCTAssertTrue(app.staticTexts["Fixture light-filled studio"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["market.detail.apply"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["market.detail.sign-in"].exists)
    }

    func testSignedInApplicationsAndLandlordWorkspace() throws {
        let app = launchAuth(screen: "home", signedIn: true)
        app.tabBars.buttons["Market"].tap()
        let applications = app.buttons["market.home.my-applications"]
        XCTAssertTrue(applications.waitForExistence(timeout: 8))
        applications.tap()
        let row = app.buttons["market.application-row.22222222-2222-4222-8222-222222222222"]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        XCTAssertTrue(app.buttons["market.application-detail.withdraw"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["My applications"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        let landlord = app.buttons["market.home.landlord"]
        XCTAssertTrue(landlord.waitForExistence(timeout: 5))
        landlord.tap()
        let manage = app.buttons["market.landlord.applications.11111111-1111-4111-8111-111111111111"]
        XCTAssertTrue(manage.waitForExistence(timeout: 6))
        manage.tap()
        let shortlist = app.buttons["market.review.22222222-2222-4222-8222-222222222222.shortlisted"]
        XCTAssertTrue(shortlist.waitForExistence(timeout: 6))
        shortlist.tap()
        XCTAssertTrue(app.buttons["market.review.22222222-2222-4222-8222-222222222222.rejected"].waitForExistence(timeout: 6))
    }
}

private func expectSelectedUnit(_ expected: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let selectedUnit = app.staticTexts["home.selected-unit"]
    XCTAssertTrue(selectedUnit.waitForExistence(timeout: 8), file: file, line: line)
    let deadline = Date().addingTimeInterval(3)
    while selectedUnit.label != expected && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    XCTAssertEqual(selectedUnit.label, expected, file: file, line: line)
}

private extension XCUIElement {
    func selectAll() {
        press(forDuration: 1.0)
        let menu = XCUIApplication().menuItems["Select All"]
        if menu.waitForExistence(timeout: 2) {
            menu.tap()
        }
    }
}
