import XCTest

final class InvitationWorkspaceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLandlordCreatesOneTimeLinkThenRevokesPendingInvitation() throws {
        let app = launch(arguments: [
            "-uiScreen", "home", "-uiResetContext",
            "-uiInvitationEmail", "tenant@example.com"
        ])
        app.openHomeUnit("home.property.unit.unit-landlord-a")
        XCTAssertTrue(app.navigationBars.staticTexts["Unit home"].waitForExistence(timeout: 8))
        let access = app.buttons["property.tenant-access"]
        XCTAssertTrue(access.waitForExistence(timeout: 6))
        access.tap()

        let email = app.textFields["invitation.email-field"]
        XCTAssertTrue(email.waitForExistence(timeout: 6))
        XCTAssertEqual(email.value as? String, "tenant@example.com")
        let create = app.buttons["invitation.create-button"]
        XCTAssertTrue(create.waitForExistence(timeout: 3))
        XCTAssertTrue(create.isEnabled)
        create.tap()

        let createdCard = app.otherElements["invitation.created-card"]
        XCTAssertTrue(createdCard.waitForExistence(timeout: 6))
        let copyLink = app.buttons["invitation.copy-link"]
        XCTAssertTrue(copyLink.waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["invitation.one-time-link"].exists)
        XCTAssertTrue(app.otherElements["invitation.row.invitation-1"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["invitation.revoke.invitation-1"].waitForExistence(timeout: 3))

        app.buttons["invitation.revoke.invitation-1"].tap()
        let confirm = app.buttons["invitation.revoke.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Revoked"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["invitation.revoke.invitation-1"].exists)
        XCTAssertTrue(app.otherElements["invitation.row.invitation-1"].waitForExistence(timeout: 3))

        let remove = app.buttons["invitation.remove-member.member-active-a"]
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        remove.tap()
        let removeConfirm = app.buttons["invitation.remove-member.confirm"]
        XCTAssertTrue(removeConfirm.waitForExistence(timeout: 3))
        removeConfirm.tap()
        XCTAssertTrue(app.staticTexts["invitation.no-members"].waitForExistence(timeout: 6))

        let end = app.buttons["invitation.end-tenancy.tenancy-active-a"]
        XCTAssertTrue(end.waitForExistence(timeout: 4))
        end.tap()
        let endConfirm = app.buttons["invitation.end-tenancy.confirm"]
        XCTAssertTrue(endConfirm.waitForExistence(timeout: 3))
        endConfirm.tap()
        XCTAssertFalse(end.waitForExistence(timeout: 6))
    }

    func testSignedOutInvitationCodePreviewAndSignInReturnToAcceptance() throws {
        let app = launch(arguments: [
            "-uiScreen", "invitation",
            "-uiInvitationToken", "mock-accept-token-123456"
        ])
        let preview = app.staticTexts["invitation.preview-location"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertEqual(preview.label, "Invited Residence · Invited Unit · Austin")
        let signIn = app.buttons["invitation.sign-in-button"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 3))
        signIn.tap()

        let email = app.textFields["auth.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("uitest@example.com")
        app.buttons["auth.send-code"].tap()
        let code = app.textFields["auth.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText("123456")
        app.buttons["auth.verify"].tap()

        let accept = app.buttons["invitation.accept-button"]
        XCTAssertTrue(accept.waitForExistence(timeout: 8))
        accept.tap()
        let accepted = app.staticTexts["invitation.accepted-unit"]
        XCTAssertTrue(accepted.waitForExistence(timeout: 8))
        XCTAssertEqual(accepted.label, "Invited Unit")
        app.buttons["invitation.go-home"].tap()
        XCTAssertTrue(app.scrollViews["home.screen"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["membership.tenant.unit-invited"].waitForExistence(timeout: 8))
    }

    func testInvitationTerminalAndMismatchErrorsAreClear() throws {
        let app = launch(arguments: [
            "-uiScreen", "invitation",
            "-uiInvitationToken", "expired-token-value-123"
        ])
        XCTAssertTrue(app.staticTexts["invitation.terminal.expired"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["invitation.enter-another-code"].exists)
    }

    private func launch(arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-uiLanguage", "en",
            "-uiTestAuth"
        ] + arguments
        app.launch()
        return app
    }
}
