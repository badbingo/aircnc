import XCTest

final class MaintenanceUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testEmergencyCopyAndTenantSubmitKeepsInputAfterRetry() throws {
        let app = launch(extra: ["-uiMaintenanceFailFirstSubmit"])
        openMaintenance(app, role: .tenant)
        app.buttons["maintenance.new"].tap()

        XCTAssertTrue(app.staticTexts["Emergency? Don’t wait for the app."].waitForExistence(timeout: 6))
        attachScreenshot(app, name: "r6-maintenance-new-request-en")
        app.buttons["maintenance.category.water_leak"].tap()
        app.buttons["maintenance.urgency.emergency"].tap()
        let description = app.descendants(matching: .any)["maintenance.description"].firstMatch
        XCTAssertTrue(description.waitForExistence(timeout: 4), "Missing description:\n\(app.debugDescription)")
        description.tap()
        description.typeText("Water is spreading under the kitchen sink.")
        let access = app.textFields["maintenance.access-window"]
        access.tap()
        access.typeText("After 6 PM")
        app.buttons["maintenance.submit"].tap()

        let error = app.staticTexts["Connection problem. Your input is kept; try again."]
        XCTAssertTrue(error.waitForExistence(timeout: 6), "Missing retry error:\n\(app.debugDescription)")
        XCTAssertEqual(description.value as? String, "Water is spreading under the kitchen sink.")
        XCTAssertEqual(access.value as? String, "After 6 PM")
        XCTAssertTrue(app.buttons["maintenance.submit"].label.contains("Retry"))
        app.buttons["maintenance.submit"].tap()

        let reference = app.staticTexts["maintenance.success.reference"]
        XCTAssertTrue(reference.waitForExistence(timeout: 8), "Missing success:\n\(app.debugDescription)")
        XCTAssertEqual(reference.label, "MR-000200")
        XCTAssertTrue(app.staticTexts["maintenance.success.emergency"].waitForExistence(timeout: 4))
        app.buttons["maintenance.success.view"].tap()
        XCTAssertTrue(app.scrollViews["maintenance.detail"].waitForExistence(timeout: 6))
        attachScreenshot(app, name: "iOS-tenant-submitted-detail-en")
        XCTAssertTrue(app.buttons["maintenance.action.reopen"].exists == false)
        XCTAssertTrue(app.buttons["maintenance.open-tenancy-messages"].exists)
        app.buttons["maintenance.open-tenancy-messages"].tap()
        XCTAssertTrue(app.otherElements["messages.chat.tenancy-a"].waitForExistence(timeout: 8), "Wrong tenancy conversation:\n\(app.debugDescription)")
    }

    func testLandlordResolveTenantReopenAndCloseScript() throws {
        let landlord = launch(extra: ["-uiMaintenanceInProgress"])
        openMaintenance(landlord, role: .landlord)
        landlord.buttons["maintenance.request.request-landlord"].tap()
        XCTAssertTrue(landlord.buttons["maintenance.action.resolve"].waitForExistence(timeout: 6), "Missing resolve:\n\(landlord.debugDescription)")
        let resolve = landlord.buttons["maintenance.action.resolve"].firstMatch
        let note = landlord.descendants(matching: .any)["maintenance.action-note"].firstMatch
        tapServiceEntryUntilOpen(resolve, target: note, in: landlord)
        XCTAssertTrue(note.exists, "Missing note:\n\(landlord.debugDescription)")
        landlord.buttons["maintenance.action-confirm"].tap()
        XCTAssertTrue(landlord.staticTexts["A resolution note is required."].waitForExistence(timeout: 4))
        note.tap()
        note.typeText("Replaced the leaking trap and tested the sink.")
        landlord.buttons["maintenance.action-confirm"].tap()
        XCTAssertTrue(landlord.staticTexts["Resolved"].waitForExistence(timeout: 8))
        attachScreenshot(landlord, name: "iOS-landlord-resolved-detail-en")
        XCTAssertTrue(landlord.buttons["maintenance.action.close"].waitForExistence(timeout: 5))
        landlord.buttons["maintenance.action.close"].tap()
        XCTAssertFalse(landlord.buttons["maintenance.action.close"].waitForExistence(timeout: 5))
        landlord.terminate()

        let tenant = launch()
        openMaintenance(tenant, role: .tenant)
        tenant.buttons["maintenance.request.request-tenant"].tap()
        XCTAssertTrue(tenant.buttons["maintenance.action.reopen"].waitForExistence(timeout: 6))
        tenant.buttons["maintenance.action.reopen"].tap()
        let reason = tenant.descendants(matching: .any)["maintenance.action-note"].firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 4))
        reason.tap()
        reason.typeText("bad")
        tenant.buttons["maintenance.action-confirm"].tap()
        XCTAssertTrue(tenant.staticTexts["Give a reopen reason of at least 5 characters."].waitForExistence(timeout: 4))
        reason.typeText(" — heater still stops overnight")
        tenant.buttons["maintenance.action-confirm"].tap()
        XCTAssertTrue(tenant.staticTexts["Reopened"].waitForExistence(timeout: 8))
        attachScreenshot(tenant, name: "iOS-tenant-reopened-detail-en")
        XCTAssertFalse(tenant.buttons["maintenance.action.resolve"].exists)
        XCTAssertFalse(tenant.buttons["maintenance.action.close"].exists)
    }

    func testChineseCopyAndAttachmentFailureRetry() throws {
        let app = launch(language: "zh-Hans", extra: ["-uiMaintenanceAttachmentFailure"])
        openMaintenance(app, role: .landlord)
        app.buttons["maintenance.request.request-landlord"].tap()
        let attachment = app.buttons["maintenance.attachment.attachment-secret"].firstMatch
        XCTAssertTrue(attachment.waitForExistence(timeout: 6), "Missing attachment:\n\(app.debugDescription)")
        waitForMaintenanceHittable(attachment, timeout: 6)
        attachment.tap()
        let attachmentError = app.staticTexts["无法访问此私密附件。"].firstMatch
        if !attachmentError.waitForExistence(timeout: 6) {
            app.activate()
            if !attachmentError.exists { attachment.tap() }
        }
        XCTAssertTrue(attachmentError.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["maintenance.attachment.retry.attachment-secret"].exists)
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["显示全部房产中你有权访问的工单。"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["维修工单"].firstMatch.exists)
        attachScreenshot(app, name: "r6-maintenance-list-zh")
    }

    func testHouseholdEmptyAndLoadErrorStatesRemainClear() throws {
        let empty = launch(extra: ["-uiHouseholdRoster", "-uiHouseholdEmptyRoster"])
        openHouseholdRoster(empty)
        let add = empty.buttons["household.empty-add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6), "Missing empty-state action:\n\(empty.debugDescription)")
        attachScreenshot(empty, name: "r6-household-empty-en")
        empty.terminate()

        let failing = launch(extra: ["-uiHouseholdRoster", "-uiHouseholdLoadFailure"])
        openPropertyServices(failing)
        failing.buttons["property.household-services-entry"].tap()
        let retry = failing.buttons["household.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 6), "Missing load error and retry:\n\(failing.debugDescription)")
        attachScreenshot(failing, name: "r6-household-load-error-en")
    }

    func testLandlordCreatesRequestFromOwnedUnit() throws {
        let app = launch(extra: ["-uiMaintenanceMultiProperty"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        app.buttons["property.section.units"].tap()
        app.buttons["property.unit.unit-landlord-a"].tap()
        let unitHome = app.descendants(matching: .any)["property.unit-home"].firstMatch
        XCTAssertTrue(unitHome.waitForExistence(timeout: 6))
        app.buttons["property.maintenance-entry"].tap()

        let newRequest = app.buttons["maintenance.new"]
        XCTAssertTrue(newRequest.waitForExistence(timeout: 6), "Missing landlord composer:\n\(app.debugDescription)")
        newRequest.tap()
        app.buttons["maintenance.category.plumbing"].tap()
        let description = app.descendants(matching: .any)["maintenance.description"].firstMatch
        XCTAssertTrue(description.waitForExistence(timeout: 4))
        description.tap()
        description.typeText("Landlord found a leak during inspection.")
        app.buttons["maintenance.submit"].tap()

        let reference = app.staticTexts["maintenance.success.reference"]
        XCTAssertTrue(reference.waitForExistence(timeout: 8), "Missing submission success:\n\(app.debugDescription)")
        let done = app.buttons["maintenance.success.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 4))
        done.tap()
        XCTAssertTrue(app.staticTexts["Landlord found a leak during inspection."].waitForExistence(timeout: 8),
                       "Created request missing from unit list:\n\(app.debugDescription)")
    }

    func testAllPropertyScopeShowsOnlyMatchingProperties() throws {
        let app = launch(extra: ["-uiMaintenanceMultiProperty"])
        openMaintenance(app, role: .landlord)
        XCTAssertTrue(app.buttons["maintenance.request.request-landlord"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["maintenance.request.request-landlord-b"].exists)
        XCTAssertTrue(app.buttons["maintenance.request.request-second-property"].exists)
        XCTAssertFalse(app.buttons["maintenance.submit"].exists)
    }

    func testUnitScopeShowsOnlyMatchingRequests() throws {
        let app = launch(extra: ["-uiMaintenanceMultiProperty"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        app.buttons["property.section.units"].tap()
        app.buttons["property.unit.unit-landlord-a"].tap()
        XCTAssertTrue(app.otherElements["property.unit-home"].waitForExistence(timeout: 5))
        app.buttons["property.maintenance-entry"].tap()
        XCTAssertTrue(app.buttons["maintenance.request.request-landlord"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["maintenance.request.request-landlord-b"].exists)
        XCTAssertFalse(app.buttons["maintenance.request.request-second-property"].exists)
        XCTAssertFalse(app.buttons["maintenance.submit"].exists)
    }

    func testMaintenanceNotificationOpensMessagesAndReturnsToRequest() throws {
        let app = launch(extra: ["-uiNotificationMaintenance"])
        let bell = app.buttons["home.notifications"]
        XCTAssertTrue(bell.waitForExistence(timeout: 8))
        bell.tap()
        let row = app.buttons["notification.row.notification-maintenance"]
        XCTAssertTrue(row.waitForExistence(timeout: 6), "Missing notification:\n\(app.debugDescription)")
        row.tap()

        let message = app.buttons["maintenance.open-tenancy-messages"]
        XCTAssertTrue(message.waitForExistence(timeout: 8), "Missing request detail:\n\(app.debugDescription)")
        message.tap()

        XCTAssertTrue(app.otherElements["messages.chat.tenancy-landlord"].waitForExistence(timeout: 8),
                      "Wrong tenancy conversation:\n\(app.debugDescription)")
        let backToConversations = app.navigationBars.buttons["Messages"]
        XCTAssertTrue(backToConversations.waitForExistence(timeout: 4))
        backToConversations.tap()
        if app.buttons["messages.done"].waitForExistence(timeout: 2) {
            app.buttons["messages.done"].tap()
        } else {
            let backToRequest = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(backToRequest.waitForExistence(timeout: 4), "Missing messages dismissal control")
            backToRequest.tap()
        }
        XCTAssertTrue(message.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["MR-000101"].firstMatch.exists)
    }

    func testNotificationRequestHidesMessageActionWhenMessagingUnavailable() throws {
        let app = launch(extra: ["-uiNotificationMaintenance", "-uiNoMessages"])
        let bell = app.buttons["home.notifications"]
        XCTAssertTrue(bell.waitForExistence(timeout: 8))
        bell.tap()
        let row = app.buttons["notification.row.notification-maintenance"]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()

        XCTAssertTrue(app.scrollViews["maintenance.detail"].waitForExistence(timeout: 8),
                      "Missing request detail:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["maintenance.open-tenancy-messages"].exists)
    }

    func testHouseholdRosterFrequencyScopesAndOrder() throws {
        let app = launch(language: "zh-Hans", extra: ["-uiHouseholdRoster"])
        openPropertyServices(app)

        let ids = [
            "property.assets-entry",
            "property.maintenance-plans-entry",
            "property.household-services-entry"
        ]
        let buttons = ids.map { app.buttons[$0] }
        for button in buttons {
            XCTAssertTrue(button.waitForExistence(timeout: 6), "Missing service entry:\n\(app.debugDescription)")
        }
        XCTAssertFalse(app.buttons["property.maintenance-entry"].waitForExistence(timeout: 2), "Repair requests belong to Home/Tasks and the unit-home shortcut, not the duplicate property Services list")
        attachScreenshot(app, name: "r6-property-services-hub-zh")
        for index in 0..<(buttons.count - 1) {
            XCTAssertLessThan(buttons[index].frame.minY, buttons[index + 1].frame.minY)
        }
        app.buttons["property.household-services-entry"].tap()
        XCTAssertTrue(app.staticTexts["Example Gardening Co."].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["每周三"].exists)
        XCTAssertTrue(app.staticTexts["每月 2 次"].exists)
        XCTAssertFalse(app.staticTexts["下次到期"].exists)
        XCTAssertFalse(app.staticTexts["提前提醒"].exists)
        attachScreenshot(app, name: "iOS-zh-household-roster")
        app.buttons["household.add"].tap()
        XCTAssertTrue(app.textFields["household.form.name"].waitForExistence(timeout: 4))
        attachScreenshot(app, name: "iOS-zh-household-form")
        app.navigationBars["新增服务人员"].buttons.firstMatch.tap()

        let back = app.navigationBars["家庭服务人员"].buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 4), "Missing service back button:\n\(app.debugDescription)")
        back.tap()
        let unitsSection = app.buttons["property.section.units"]
        XCTAssertTrue(unitsSection.waitForExistence(timeout: 6))
        unitsSection.tap()
        let unitButton = app.buttons["property.unit.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"]
        XCTAssertTrue(unitButton.waitForExistence(timeout: 6))
        unitButton.tap()
        XCTAssertTrue(app.otherElements["property.unit-home"].waitForExistence(timeout: 6))
        let unitServices = app.buttons["property.household-services-entry"]
        XCTAssertTrue(unitServices.waitForExistence(timeout: 6), "Missing unit services:\n\(app.debugDescription)")
        unitServices.tap()
        XCTAssertTrue(app.staticTexts["Sample Pool Care"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Example Gardening Co."].exists, "Property-wide providers belong to every unit scope")
    }

    func testHouseholdCreateFailureKeepsInputAndSuccessRefreshIsNotAFailure() throws {
        let failing = launch(extra: ["-uiHouseholdRoster", "-uiHouseholdCreateFailure"])
        openHouseholdRoster(failing)
        failing.buttons["household.add"].tap()
        fillHouseholdEditor(failing, name: "Fictional Tree Service", phone: "+1 555 010 3003")
        failing.buttons["household.form.save"].tap()
        let error = failing.staticTexts["household.form.save-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 6))
        let preservedName = failing.textFields["household.form.name"]
        for _ in 0..<4 where !preservedName.exists {
            failing.swipeDown()
        }
        XCTAssertTrue(preservedName.waitForExistence(timeout: 4))
        XCTAssertEqual(preservedName.value as? String, "Fictional Tree Service")
        XCTAssertEqual(failing.textFields["household.form.phone"].value as? String, "+1 555 010 3003")
        failing.navigationBars.buttons.firstMatch.tap()

        let saved = launch(extra: ["-uiHouseholdRoster", "-uiHouseholdRefreshFailureAfterWrite"])
        openHouseholdRoster(saved)
        saved.buttons["household.add"].tap()
        fillHouseholdEditor(saved, name: "Fictional Pool Helper", phone: nil)
        saved.buttons["household.form.save"].tap()
        XCTAssertFalse(saved.textFields["household.form.name"].waitForExistence(timeout: 6), "Editor did not close after successful POST")
        XCTAssertTrue(saved.staticTexts["household.refresh-warning"].waitForExistence(timeout: 6))
        XCTAssertTrue(saved.staticTexts["Fictional Pool Helper"].exists)
    }

    func testEditingPropertyWideProviderFromUnitKeepsEntirePropertyScope() throws {
        let app = launch(extra: ["-uiHouseholdRoster"])
        app.buttons["home.property.manage.property-owner"].tap()
        let homeSection = app.buttons["property.section.home"].firstMatch
        XCTAssertTrue(homeSection.waitForExistence(timeout: 8))
        homeSection.tap()
        let openUnits = app.buttons["property.home-open-units"]
        XCTAssertTrue(openUnits.waitForExistence(timeout: 5))
        openUnits.tap()
        let unitB = app.buttons["property.unit.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"].firstMatch
        XCTAssertTrue(unitB.waitForExistence(timeout: 5))
        unitB.tap()
        XCTAssertTrue(app.otherElements["property.unit-home"].waitForExistence(timeout: 5))
        let entry = app.buttons["property.household-services-entry"].firstMatch
        for _ in 0..<5 where !entry.exists {
            app.scrollViews["property.unit-home.scroll"].swipeUp()
        }
        XCTAssertTrue(entry.waitForExistence(timeout: 6), "Missing household entry in unit home:\n\(app.debugDescription)")
        entry.tap()
        let edit = app.buttons["household.edit.household-gardener"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 8), "Missing public-provider edit:\n\(app.debugDescription)")
        revealMaintenanceTarget(edit, in: app)
        edit.tap()
        let scope = app.buttons["household.form.unit"]
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertEqual(scope.value as? String, "Entire property")
        app.buttons["household.form.save"].tap()
        XCTAssertFalse(app.textFields["household.form.name"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Entire property"].firstMatch.waitForExistence(timeout: 5))
    }

    func testEditingUnitProviderKeepsExactUnitScopeInMultiUnitProperty() throws {
        let app = launch(extra: ["-uiHouseholdRoster"])
        openHouseholdRoster(app)
        let edit = app.buttons["household.edit.household-pool"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 8), "Missing Unit B edit button:\n\(app.debugDescription)")
        revealMaintenanceTarget(edit, in: app)
        edit.tap()
        let scope = app.buttons["household.form.unit"].firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 5), "Missing unit scope picker. Hierarchy:\n\(app.debugDescription)")
        XCTAssertEqual(scope.value as? String, "Owner Unit B")
        app.buttons["household.form.save"].tap()
        XCTAssertFalse(app.textFields["household.form.name"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Owner Unit B"].firstMatch.waitForExistence(timeout: 5))
        let reopenedEdit = app.buttons["household.edit.household-pool"].firstMatch
        XCTAssertTrue(reopenedEdit.waitForExistence(timeout: 5))
        revealMaintenanceTarget(reopenedEdit, in: app)
        reopenedEdit.tap()
        let reopenedScope = app.buttons["household.form.unit"].firstMatch
        XCTAssertTrue(reopenedScope.waitForExistence(timeout: 5))
        XCTAssertEqual(reopenedScope.value as? String, "Owner Unit B")
    }

    func testHouseholdEditorValidatesFrequencyAndConfirmsDiscard() throws {
        let app = launch(extra: ["-uiHouseholdRoster"])
        openHouseholdRoster(app)
        app.buttons["household.add"].tap()
        let name = app.textFields["household.form.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Fictional Weekly Helper")
        app.buttons["household.form.save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["household.form.validation"].firstMatch.waitForExistence(timeout: 5))

        app.buttons["household.form.cancel"].tap()
        let keepEditing = app.alerts.buttons["unsaved.keep-editing"].firstMatch
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 4))
        keepEditing.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        XCTAssertEqual(name.value as? String, "Fictional Weekly Helper")

        app.buttons["household.form.cancel"].tap()
        let discard = app.alerts.buttons["unsaved.discard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4))
        discard.tap()
        XCTAssertFalse(name.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["household.add"].waitForExistence(timeout: 5))
    }

    func testHouseholdLongTextWrapsWithoutClipping() throws {
        let app = launch(language: "en", extra: ["-uiHouseholdRoster", "-uiHouseholdLongText"])
        openHouseholdRoster(app)
        let longName = app.staticTexts["Alexander Maximilian Jonathan Rodriguez-Georgopoulos"].firstMatch
        XCTAssertTrue(longName.waitForExistence(timeout: 8))
        let details = app.staticTexts["Weekly garden maintenance including hedge trimming, irrigation inspection, seasonal planting and cleanup after storms"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        attachScreenshot(app, name: "r4-household-long-text-roster-en")
        let longTextEdit = app.buttons["household.edit.household-gardener"].firstMatch
        XCTAssertTrue(longTextEdit.waitForExistence(timeout: 4))
        longTextEdit.tap()
        let notes = app.descendants(matching: .any)["household.form.notes"].firstMatch
        for _ in 0..<5 where !notes.exists {
            app.swipeUp()
            _ = notes.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(notes.exists, "Missing notes field:\n\(app.debugDescription)")
        XCTAssertEqual(notes.value as? String, "Please use the side gate beside the garage and avoid the newly planted beds near the pool. Call before arriving if the large truck cannot fit in the driveway.")
        attachScreenshot(app, name: "r4-household-long-text-editor-en")
        app.buttons["household.form.cancel"].tap()
        let call = app.buttons["household.call.household-gardener"].firstMatch
        if !call.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(call.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["household.email.household-gardener"].firstMatch.waitForExistence(timeout: 3))
        attachScreenshot(app, name: "r4-household-long-text-contact-en")
    }

    func testHouseholdArchiveRestoreAndCreateUpdateWorkspaceCount() throws {
        let app = launch(language: "zh-Hans", extra: ["-uiServiceSummary"])
        openHouseholdRoster(app)
        let back = app.navigationBars.buttons.firstMatch
        back.tap()
        let entry = app.buttons["property.household-services-entry"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        assertHouseholdCount("已有 2 条记录", for: entry)

        entry.tap()
        var menu = app.buttons["household.provider-menu.household-gardener"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        app.buttons["归档"].tap()
        let gardener = app.staticTexts["Example Gardening Co."].firstMatch
        waitForHouseholdAbsence(gardener)
        back.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        assertHouseholdCount("已有 1 条记录", for: entry)

        entry.tap()
        XCTAssertTrue(app.buttons["household.toggle-archived"].waitForExistence(timeout: 6))
        app.buttons["household.toggle-archived"].tap()
        menu = app.buttons["household.provider-menu.household-gardener"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        app.buttons["恢复"].tap()
        XCTAssertTrue(app.staticTexts["Example Gardening Co."].firstMatch.waitForExistence(timeout: 8))
        back.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        assertHouseholdCount("已有 2 条记录", for: entry)

        entry.tap()
        app.buttons["household.add"].tap()
        fillHouseholdEditor(app, name: "Fictional Count Helper", phone: nil)
        app.buttons["household.form.save"].tap()
        XCTAssertFalse(app.textFields["household.form.name"].waitForExistence(timeout: 6))
        back.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        assertHouseholdCount("已有 3 条记录", for: entry)
    }

    func testHouseholdDeleteCancellationFailureRetryAndWorkspaceCount() throws {
        let app = launch(language: "zh-Hans", extra: ["-uiServiceSummary", "-uiHouseholdDeleteFailureOnce"])
        openHouseholdRoster(app)
        let back = app.navigationBars.buttons.firstMatch
        back.tap()
        let entry = app.buttons["property.household-services-entry"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        assertHouseholdCount("已有 2 条记录", for: entry)

        entry.tap()
        let gardener = app.staticTexts["Example Gardening Co."].firstMatch
        let menu = app.buttons["household.provider-menu.household-gardener"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let delete = app.buttons["household.delete.household-gardener"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        XCTAssertTrue(alert.staticTexts["删除家庭服务人员？"].exists)
        capture("r5-household-delete-confirmation-zh", app: app)
        app.buttons["household.delete-cancel"].firstMatch.tap()
        XCTAssertTrue(gardener.waitForExistence(timeout: 3))

        deleteHouseholdFromMenu(menu: menu, delete: delete, app: app)
        let error = app.descendants(matching: .any)["household.action-error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 8), "Missing delete error:\n\(app.debugDescription)")
        XCTAssertTrue(gardener.exists)

        deleteHouseholdFromMenu(menu: menu, delete: delete, app: app)
        waitForHouseholdAbsence(gardener)
        back.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        assertHouseholdCount("已有 1 条记录", for: entry)
    }

    func testDeleteArchivedHouseholdProvider() throws {
        let app = launch(language: "zh-Hans")
        openHouseholdRoster(app)
        let toggle = app.buttons["household.toggle-archived"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        revealMaintenanceTarget(toggle, in: app)
        toggle.tap()
        let archivedName = app.staticTexts["Archived Sample Cleaner"].firstMatch
        let menu = app.buttons["household.provider-menu.household-archived"].firstMatch
        revealMaintenanceTarget(menu, in: app)
        XCTAssertTrue(archivedName.waitForExistence(timeout: 4), "Missing archived provider:\n\(app.debugDescription)")
        XCTAssertTrue(menu.waitForExistence(timeout: 4))
        let delete = app.buttons["household.delete.household-archived"].firstMatch
        deleteHouseholdFromMenu(menu: menu, delete: delete, app: app)
        waitForHouseholdAbsence(archivedName)
        XCTAssertFalse(menu.exists)
    }

    private func waitForMaintenanceHittable(_ element: XCUIElement, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline && !element.isHittable {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(element.isHittable, "Element is not actionable: \(element.debugDescription)")
    }

    private func revealMaintenanceTarget(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews["household.roster.scroll"].firstMatch
        for _ in 0..<10 {
            if element.exists && element.isHittable { break }
            (scroll.exists ? scroll : app.scrollViews.firstMatch).swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        waitForMaintenanceHittable(element, timeout: 5)
    }

    private func deleteHouseholdFromMenu(menu: XCUIElement, delete: XCUIElement, app: XCUIApplication) {
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        app.buttons["household.delete-confirm"].firstMatch.tap()
    }

    private func capture(_ name: String, app: XCUIApplication) {
        attachScreenshot(app, name: name)
    }

    private func assertHouseholdCount(_ expected: String, for element: XCUIElement) {
        let predicate = NSPredicate(format: "value == %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed, "Unexpected household count \(element.value ?? "<nil>")")
    }

    private func waitForHouseholdAbsence(_ element: XCUIElement) {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed)
    }

    private func openPropertyServices(_ app: XCUIApplication) {
        let manage = app.buttons["home.property.manage.property-owner"]
        let services = app.buttons["property.section.maintenance"].firstMatch
        let household = app.buttons["property.household-services-entry"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 8) || services.waitForExistence(timeout: 2))
        for attempt in 0..<4 {
            app.activate()
            if !services.exists {
                waitForMaintenanceHittable(manage, timeout: 8)
                if attempt == 0 { manage.tap() } else {
                    manage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                }
            }
            guard services.waitForExistence(timeout: 6) else { continue }
            waitForMaintenanceHittable(services, timeout: 6)
            services.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if household.waitForExistence(timeout: 6) { return }
        }
        XCTFail("Property services did not open:\n\(app.debugDescription)")
    }

    private func openHouseholdRoster(_ app: XCUIApplication) {
        openPropertyServices(app)
        let entry = app.buttons["property.household-services-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        entry.tap()
        if !app.buttons["household.add"].waitForExistence(timeout: 5) {
            app.activate()
            if app.buttons["home.property.manage.property-owner"].waitForExistence(timeout: 3) {
                openPropertyServices(app)
                let retry = app.buttons["property.household-services-entry"].firstMatch
                XCTAssertTrue(retry.waitForExistence(timeout: 5))
                retry.tap()
            }
        }
        XCTAssertTrue(app.buttons["household.add"].waitForExistence(timeout: 8), "Missing household screen after entry tap:\n\(app.debugDescription)")
    }

    private func fillHouseholdEditor(_ app: XCUIApplication, name: String, phone: String?) {
        let nameField = app.textFields["household.form.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 4))
        nameField.tap()
        nameField.typeText(name)
        if let phone {
            let phoneField = app.textFields["household.form.phone"]
            XCTAssertTrue(phoneField.waitForExistence(timeout: 3))
            phoneField.tap()
            let focus = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hasKeyboardFocus == true"),
                object: phoneField
            )
            if XCTWaiter().wait(for: [focus], timeout: 4) != .completed {
                phoneField.tap()
            }
            phoneField.typeText(phone)
        }
        if app.keyboards.element.exists {
            app.swipeDown()
            _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 4)
        }
        let weekday = app.buttons["household.form.weekday.3"].firstMatch
        let formScroll = app.scrollViews["household.form.scroll"].firstMatch
        for _ in 0..<6 where !weekday.exists || !weekday.isHittable {
            (formScroll.exists ? formScroll : app.scrollViews.firstMatch).swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        XCTAssertTrue(weekday.waitForExistence(timeout: 3), "Missing weekday frequency control:\n\(app.debugDescription)")
        weekday.tap()
        let details = app.descendants(matching: .any)["household.form.details"].firstMatch
        if !details.waitForExistence(timeout: 2) || !details.isHittable {
            app.swipeUp()
            app.swipeUp()
        }
        XCTAssertTrue(details.waitForExistence(timeout: 3))
        details.tap()
        details.typeText("Fictional gardening and tree trimming")
    }

    func testXXXLTypePropertyAssetsAndPlansRemainReachable() throws {
        let app = launch(extra: [
            "-uiServiceSummary",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        openPropertyServices(app)

        let assets = app.buttons["property.assets-entry"].firstMatch
        XCTAssertTrue(assets.waitForExistence(timeout: 8))
        let addAsset = app.buttons["property.asset.add"]
        tapServiceEntryUntilOpen(assets, target: addAsset, in: app)
        XCTAssertTrue(addAsset.exists, "Missing assets:\n\(app.debugDescription)")
        assertAccessibleAction(addAsset, in: app)
        capture("r1-xxxl-assets-list", app: app)

        let back = app.buttons["property.assets.back"].firstMatch
        if back.exists { assertAccessibleAction(back, in: app) }
        let assetScroll = app.scrollViews["asset.form.scroll"].firstMatch
        tapServiceEntryUntilOpen(addAsset, target: assetScroll, in: app)
        XCTAssertTrue(assetScroll.exists, "Missing asset editor:\n\(app.debugDescription)")
        assertAccessibleAction(app.buttons["asset.form.cancel"], in: app, minimumHeight: false)
        assertAccessibleAction(app.buttons["asset.form.save"], in: app)
        XCTAssertTrue(app.textFields["asset.form.brand"].firstMatch.exists || app.textFields["asset.form.unit"].firstMatch.exists)
        capture("r1-xxxl-asset-editor", app: app)
        assetScroll.swipeUp()
        capture("r1-xxxl-asset-editor-scrolled", app: app)
        app.buttons["asset.form.cancel"].tap()
        let close = app.buttons["unsaved.discard"].firstMatch
        if close.waitForExistence(timeout: 2) { close.tap() }
        _ = addAsset.waitForExistence(timeout: 6)
        let plansEntry = app.buttons["property.maintenance-plans-entry"].firstMatch
        tapServiceEntryUntilOpen(back, target: plansEntry, in: app)
        XCTAssertTrue(plansEntry.exists)
        let newPlan = app.buttons["maintenance-plans.new"].firstMatch
        tapServiceEntryUntilOpen(plansEntry, target: newPlan, in: app)
        XCTAssertTrue(newPlan.exists, "Missing plans:\n\(app.debugDescription)")
        assertAccessibleAction(newPlan, in: app)
        capture("r1-xxxl-plans-list", app: app)
        let planScroll = app.scrollViews["maintenance-plans.editor.scroll"].firstMatch
        tapServiceEntryUntilOpen(newPlan, target: planScroll, in: app)
        XCTAssertTrue(planScroll.exists, "Missing plan editor:\n\(app.debugDescription)")
        assertAccessibleAction(app.buttons["maintenance-plans.editor.cancel"], in: app, minimumHeight: false)
        assertAccessibleAction(app.buttons["maintenance-plans.editor.save"], in: app)
        capture("r1-xxxl-plan-editor", app: app)
        planScroll.swipeUp()
        capture("r1-xxxl-plan-editor-scrolled", app: app)
        app.buttons["maintenance-plans.editor.cancel"].tap()
        waitForMaintenanceHittable(newPlan, timeout: 10)
        capture("r1-xxxl-plans-list", app: app)
        scrollThrough(app.scrollViews["maintenance-plans.list"].firstMatch, app: app)
    }

    func testXXXLTypeHouseholdAndRequestsRemainReachable() throws {
        let app = launch(extra: [
            "-uiHouseholdRoster",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        openHouseholdRoster(app)
        let addProvider = app.buttons["household.add"].firstMatch
        assertAccessibleAction(addProvider, in: app)
        let menu = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "household.provider-menu.")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8), "Missing provider roster:\n\(app.debugDescription)")
        assertAccessibleAction(menu, in: app)
        capture("r1-xxxl-household-list", app: app)
        let providerName = app.textFields["household.form.name"]
        tapServiceEntryUntilOpen(addProvider, target: providerName, in: app)
        XCTAssertTrue(providerName.exists)
        assertAccessibleAction(app.buttons["household.form.cancel"], in: app, minimumHeight: false)
        assertAccessibleAction(app.buttons["household.form.save"], in: app)
        capture("r1-xxxl-household-editor", app: app)
        app.buttons["household.form.cancel"].tap()
        _ = addProvider.waitForExistence(timeout: 6)
        scrollThrough(app.scrollViews["household.roster.scroll"].firstMatch, app: app)
    }

    func testXXXLTypeMaintenanceRequestsRemainReachable() throws {
        let app = launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openMaintenance(app, role: .tenant)
        let newRequest = app.buttons["maintenance.new"].firstMatch
        XCTAssertTrue(newRequest.waitForExistence(timeout: 8), "Missing requests:\n\(app.debugDescription)")
        let scopeLabel = app.staticTexts["maintenance.scope"].firstMatch
        XCTAssertTrue(scopeLabel.waitForExistence(timeout: 6))
        XCTAssertGreaterThan(scopeLabel.frame.height, 18, "XXXL content size was not applied: \(scopeLabel.frame)")
        assertAccessibleAction(newRequest, in: app)
        let filter = app.buttons["maintenance.filter.all"].firstMatch
        if filter.exists { assertAccessibleAction(filter, in: app, minimumHeight: false) }
        capture("r1-xxxl-request-list", app: app)
        let submit = app.buttons["maintenance.submit"].firstMatch
        let composer = app.scrollViews["maintenance.composer"].firstMatch
        tapServiceEntryUntilOpen(newRequest, target: composer, in: app)
        XCTAssertTrue(composer.exists || submit.waitForExistence(timeout: 8), "Missing request editor:\n\(app.debugDescription)")
        XCTAssertTrue(submit.waitForExistence(timeout: 8))
        XCTAssertFalse(submit.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let formScroll = app.scrollViews.allElementsBoundByIndex.filter(\.exists).max(by: {
            $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
        })
        for _ in 0..<12 where !submit.exists || submit.frame.minY > app.frame.maxY - 120 {
            formScroll?.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertTrue(submit.exists, "Submit is absent from form content")
        capture("r1-xxxl-request-editor-bottom", app: app)
    }

    private func assertAccessibleAction(_ element: XCUIElement, in app: XCUIApplication, minimumHeight: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), "Missing action \(element.identifier):\n\(app.debugDescription)", file: file, line: line)
        revealAction(element, in: app)
        XCTAssertTrue(element.isHittable, "Action not hittable: \(element.identifier)\n\(app.debugDescription)", file: file, line: line)
        let label = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(label.isEmpty, "Action has no spoken label: \(element.identifier)", file: file, line: line)
        if minimumHeight {
            XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, "Undersized action: \(element.identifier), frame=\(element.frame)", file: file, line: line)
        }
    }

    private func revealAction(_ target: XCUIElement, in app: XCUIApplication) {
        if target.isHittable { return }
        let preferredIDs = [
            "property.services.scroll", "property.assets.scroll", "asset.form.scroll",
            "maintenance-plans.scroll", "maintenance-plans.editor.scroll",
            "household.roster.scroll", "household.form.scroll", "maintenance.list"
        ]
        let scroll = preferredIDs.map { app.scrollViews[$0].firstMatch }.first(where: { $0.exists })
            ?? app.scrollViews.allElementsBoundByIndex.filter(\.isHittable).max(by: {
                $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
            })
        for _ in 0..<18 {
            if target.isHittable { return }
            guard let scroll, scroll.exists, scroll.isHittable else { continue }
            let targetY = target.frame.midY
            if !target.frame.isEmpty && targetY < 190 {
                scroll.swipeDown()
            } else {
                scroll.swipeUp()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }

    private func scrollThrough(_ scroll: XCUIElement, app: XCUIApplication) {
        XCTAssertTrue(scroll.waitForExistence(timeout: 6))
        for _ in 0..<3 where scroll.isHittable {
            scroll.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private enum Role { case tenant, landlord }

    private func openMaintenance(_ app: XCUIApplication, role: Role) {
        let identifier = role == .tenant ? "membership.tenant.unit-tenant-a" : "membership.landlord.unit-landlord-a"
        let membership = app.buttons[identifier]
        XCTAssertTrue(membership.waitForExistence(timeout: 8), "Missing membership:\n\(app.debugDescription)")
        if role == .tenant {
            if !membership.isHittable {
                let selector = app.scrollViews["home.membership-selector"]
                XCTAssertTrue(selector.waitForExistence(timeout: 4))
                for _ in 0..<6 where !membership.isHittable { selector.swipeLeft() }
                waitForMaintenanceHittable(membership, timeout: 5)
                membership.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            } else {
                app.selectTenantMembership()
            }
            let selectionDeadline = Date().addingTimeInterval(8)
            while Date() < selectionDeadline && !membership.isSelected {
                membership.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
            XCTAssertTrue(membership.isSelected, "Tenant membership was not selected")
        } else if !membership.isSelected {
            membership.tap()
        }
        let entry = app.buttons["home.open-maintenance"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "Missing maintenance entry:\n\(app.debugDescription)")
        for _ in 0..<8 {
            if entry.isHittable && entry.frame.maxY < app.frame.maxY - 100 { break }
            app.scrollViews["home.screen"].swipeUp()
        }
        XCTAssertTrue(entry.isHittable, "Maintenance entry obscured:\n\(app.debugDescription)")
        tapServiceEntryUntilOpen(entry, target: app.scrollViews["maintenance.list"], in: app)
        XCTAssertTrue(app.scrollViews["maintenance.list"].exists, "Missing list:\n\(app.debugDescription)")
    }

    private func tapServiceEntryUntilOpen(_ entry: XCUIElement, target: XCUIElement, in app: XCUIApplication) {
        for attempt in 0..<3 {
            app.activate()
            revealAction(entry, in: app)
            waitForMaintenanceHittable(entry, timeout: 8)
            if attempt == 0 {
                entry.tap()
            } else {
                entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            if target.waitForExistence(timeout: 6) { return }
            if !entry.exists {
                _ = target.waitForExistence(timeout: 4)
                if target.exists { return }
            }
        }
        XCTFail("Target did not open after actionable entry taps: \(entry.identifier) → \(target.identifier)")
    }

    private func launch(language: String = "en", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", language == "zh-Hans" ? "(zh-Hans)" : "(en)",
            "-AppleLocale", language == "zh-Hans" ? "zh_CN" : "en_US",
            "-uiScreen", "home", "-uiLanguage", language,
            "-uiTestAuth", "-uiResetContext"
        ] + extra
        app.launch()
        return app
    }
}
