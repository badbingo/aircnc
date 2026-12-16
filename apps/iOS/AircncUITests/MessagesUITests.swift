import XCTest

final class MessagesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testConversationLongTextImageFailureAndDraftSurviveLifecycle() throws {
        let app = launch()
        openMessages(app)

        let conversation = app.buttons["messages.conversation.tenancy-a"]
        XCTAssertTrue(conversation.waitForExistence(timeout: 8), "Missing conversation:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["messages.unread.tenancy-a"].waitForExistence(timeout: 4), "Missing unread badge:\n\(app.debugDescription)")
        conversation.tap()
        XCTAssertTrue(app.textFields["messages.composer"].waitForExistence(timeout: 6), "Conversation did not open:\n\(app.debugDescription)")

        let bubble = app.staticTexts["Maintenance update: please use the side entrance and keep the gate closed. 维修人员会在下午到达，请从侧门进入；如遇下雨，请把物品放在门廊并告诉我，谢谢。"]
        XCTAssertTrue(bubble.waitForExistence(timeout: 6), "Long bilingual message was truncated or absent:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["I will be there at six."].waitForExistence(timeout: 4), "Missing short reply:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Read by 1/1"].waitForExistence(timeout: 4), "Missing aggregate read receipt:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["messages.image.message-image-secret"].waitForExistence(timeout: 4), "Missing image button:\n\(app.debugDescription)")
        app.buttons["messages.image.message-image-secret"].tap()
        XCTAssertTrue(app.staticTexts["This photo is no longer available."].waitForExistence(timeout: 5))

        let composer = app.textFields["messages.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 4))
        composer.tap()
        composer.typeText("Draft kept 草稿保留")
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(composer.waitForExistence(timeout: 6))
        XCTAssertEqual(composer.value as? String, "Draft kept 草稿保留")
        XCTAssertTrue(bubble.exists)
    }

    func testSendFailureRetriesSamePendingBubbleAndShowsConfirmation() throws {
        let app = launch(extra: ["-uiMessagesFailFirstSend"])
        openMessages(app)
        app.buttons["messages.conversation.tenancy-a"].tap()

        let composer = app.textFields["messages.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 6))
        composer.tap()
        composer.typeText("See you at six.")
        app.buttons["messages.send"].tap()

        let failed = app.staticTexts["Not sent"]
        XCTAssertTrue(failed.waitForExistence(timeout: 6))
        let retry = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "messages.retry.")).firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 4), "Missing retry:\n\(app.debugDescription)")
        let pendingIdentifier = retry.identifier.replacingOccurrences(of: "messages.retry.", with: "")
        retry.tap()

        XCTAssertTrue(app.staticTexts["See you at six."].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Not sent"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.otherElements["messages.pending.\(pendingIdentifier)"].exists)
        let composerValue = app.textFields["messages.composer"].value as? String
        XCTAssertTrue(composerValue == nil || composerValue == "Write a message…" || composerValue?.isEmpty == true)
    }

    func testEndedTenancyDisablesComposerAndShowsHistory() throws {
        let app = launch(extra: ["-uiMessagesEnded"])
        openMessages(app)
        app.buttons["messages.conversation.tenancy-ended"].tap()

        XCTAssertTrue(app.staticTexts["This lease ended. The conversation is now read-only for the tenant."].waitForExistence(timeout: 6))
        let composer = app.textFields["messages.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 4), "Missing ended composer:\n\(app.debugDescription)")
        XCTAssertFalse(composer.isEnabled)
        XCTAssertFalse(app.buttons["messages.send"].isEnabled)
        XCTAssertFalse(app.buttons["messages.add-image"].isEnabled)
    }

    func testEmptyConversationListAndSystemEventCopyInChinese() throws {
        let empty = launch(language: "zh-Hans", extra: ["-uiMessagesEmpty"])
        openMessages(empty)
        XCTAssertTrue(empty.staticTexts["还没有会话"].waitForExistence(timeout: 6))
        XCTAssertTrue(empty.staticTexts["房客接受此房源邀请后，即可开始沟通。"].exists)
        empty.terminate()

        let app = launch(language: "zh-Hans")
        openMessages(app)
        app.buttons["messages.conversation.tenancy-ended"].tap()
        XCTAssertTrue(app.staticTexts["租约已结束。房东可保留历史记录，但不能继续发送。"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["该租约已结束，房客侧会话现已转为只读。"].waitForExistence(timeout: 6), "Missing Chinese system event:\n\(app.debugDescription)")
        XCTAssertTrue(app.textFields["messages.composer"].exists)
    }

    private func openMessages(_ app: XCUIApplication) {
        app.selectTenantMembership()
        let entry = app.buttons["home.open-messages"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "Missing Messages entry:\n\(app.debugDescription)")
        for _ in 0..<6 {
            guard entry.exists else { break }
            let clearOfBottomInset = entry.frame.maxY < app.frame.maxY - 120
            if entry.isHittable && clearOfBottomInset { break }
            app.scrollViews["home.screen"].swipeUp()
        }
        XCTAssertTrue(entry.isHittable && entry.frame.maxY < app.frame.maxY - 100, "Messages entry is obscured:\n\(app.debugDescription)")
        entry.tap()
        XCTAssertTrue(app.textFields["messages.search-field"].waitForExistence(timeout: 6), "Messages screen did not appear:\n\(app.debugDescription)")
    }

    private func launch(language: String = "en", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let appleLanguage = language == "zh-Hans" ? "(zh-Hans)" : "(en)"
        let locale = language == "zh-Hans" ? "zh_CN" : "en_US"
        app.launchArguments = [
            "-AppleLanguages", appleLanguage,
            "-AppleLocale", locale,
            "-uiScreen", "home",
            "-uiLanguage", language,
            "-uiTestAuth",
            "-uiResetContext"
        ] + extra
        app.launch()
        return app
    }
}
