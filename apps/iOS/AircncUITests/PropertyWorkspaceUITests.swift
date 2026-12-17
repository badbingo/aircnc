import XCTest

final class PropertyWorkspaceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPortfolioFailureWithoutMembershipsDoesNotShowFalseFirstPropertyEmptyState() throws {
        let app = launchHome(extra: ["-uiNoMemberships", "-uiFailFirstOwnedPropertyLoad"])
        let error = app.descendants(matching: .any)["home.property-scope-unavailable"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 8), "Missing portfolio error:\n\(app.debugDescription)")
        XCTAssertFalse(app.descendants(matching: .any)["home.empty-title"].firstMatch.exists)

        let retry = app.buttons["home.retry-property-details"]
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        retry.tap()
        let empty = app.descendants(matching: .any)["home.empty-title"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 8), "Retry did not reach confirmed empty state:\n\(app.debugDescription)")
    }

    func testConfirmedEmptyPortfolioStillShowsCreateFirstProperty() throws {
        let app = launchHome(extra: ["-uiNoMemberships", "-uiNoProperties"])
        let empty = app.descendants(matching: .any)["home.empty-title"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["home.create-first-property"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["home.open-maintenance"].exists)
        XCTAssertFalse(app.buttons["home.invitation-code"].exists)
        XCTAssertTrue(app.staticTexts["home.firstFeatureProfile"].exists || app.staticTexts["Home facts, photos and documents"].exists)
    }

    func testPropertyScopeSummariesShowExistingUnitsOnHomeCard() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiPropertyScopeSummaries", "-uiResetContext"])
        let firstUnit = app.buttons["home.property.unit.unit-landlord-a"].firstMatch
        XCTAssertTrue(firstUnit.waitForExistence(timeout: 10),
                      "Summary-derived Unit missing from home:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["home.property.unit.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"].exists)
        let count = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "2 个单元")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 3), "Missing localized two-Unit summary")
        XCTAssertFalse(app.staticTexts["尚未添加单元 · 点击开始设置"].exists)
        XCTAssertFalse(app.staticTexts["待设置"].exists)
        firstUnit.tap()
        XCTAssertTrue(app.otherElements["property.unit-home"].waitForExistence(timeout: 8))
    }

    func testTwoUnitsStayIsolatedWhileCreatingAndArchivingDetail() throws {
        let app = launchHome()
        app.buttons["home.property.manage.property-owner"].tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Property workspace"].waitForExistence(timeout: 8))
        app.buttons["property.section.home"].tap()
        app.buttons["property.details-disclosure"].tap()
        XCTAssertTrue(app.staticTexts["Unit A Wi-Fi"].waitForExistence(timeout: 5))
        capture("01-workspace-en")

        app.buttons["property.section.units"].tap()
        app.buttons["property.unit.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"].tap()
        XCTAssertTrue(app.otherElements["property.unit-home"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Unit A Wi-Fi"].waitForExistence(timeout: 1))
        app.buttons["property.details-disclosure"].tap()
        XCTAssertTrue(app.staticTexts["No home details yet. Add check-in, parking, utilities or appliance information."].waitForExistence(timeout: 5))

        app.buttons["property.add-item"].tap()
        let title = app.textFields["item.form.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        capture("02-item-form-empty-en")
        title.tap()
        title.typeText("ADU Parking")
        let body = app.textViews["item.form.body"]
        XCTAssertTrue(body.waitForExistence(timeout: 3))
        body.tap()
        body.typeText("One permit behind the gate.")
        XCTAssertEqual(body.value as? String, "One permit behind the gate.")
        app.buttons["item.form.save"].tap()
        XCTAssertFalse(app.buttons["item.form.save"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["ADU Parking"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["One permit behind the gate."].waitForExistence(timeout: 4))
        capture("03-item-created-en")

        app.navigationBars.buttons["Property workspace"].tap()
        let unitsSection = app.buttons["property.section.units"].firstMatch
        XCTAssertTrue(unitsSection.waitForExistence(timeout: 8), "Did not return to property workspace")
        unitsSection.tap()
        let unitA = app.buttons["property.unit.unit-landlord-a"].firstMatch
        XCTAssertTrue(unitA.waitForExistence(timeout: 6))
        unitA.tap()
        if !app.staticTexts["Unit A Wi-Fi"].exists {
            app.buttons["property.details-disclosure"].tap()
        }
        XCTAssertTrue(app.staticTexts["Unit A Wi-Fi"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["ADU Parking"].exists)
    }

    func testWholeHomePropertyCardDisplaysPropertyScopedCoverWithoutUnits() throws {
        let app = launchHome(extra: ["-uiHouseholdRoster", "-uiWholeHomeCover"])
        let cover = app.images["home.property.cover.property-owner"]
        XCTAssertTrue(cover.waitForExistence(timeout: 10), "Whole-home card did not load a property-scoped cover:\n\(app.debugDescription)")
        assertServiceValue("loaded", for: cover)
        XCTAssertFalse(app.buttons["home.property.unit.unit-landlord-a"].exists)
        capture("property-whole-home-card-cover")
    }

    func testUnitPhotoAppearsOnlyWhenCoverExists() throws {
        let app = launchHome(extra: ["-uiHouseholdRoster", "-uiUnitPhotos"])
        app.buttons["home.property.manage.property-owner"].tap()
        XCTAssertTrue(app.buttons["property.section.units"].waitForExistence(timeout: 8))
        app.buttons["property.section.units"].tap()

        let photoA = app.images["property.unit-photo.unit-landlord-a"]
        XCTAssertTrue(photoA.waitForExistence(timeout: 8), "Missing unit A cover:\n\(app.debugDescription)")
        let unitB = app.buttons["property.unit.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"]
        XCTAssertTrue(unitB.waitForExistence(timeout: 6))
        XCTAssertFalse(app.images["property.unit-photo.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"].exists)
        XCTAssertTrue(unitB.isHittable)
        capture("04-unit-cover-and-no-empty-photo")
    }

    func testOverviewPhotoCompletionHidesAddPhotoStepOnlyAfterPhotosExist() throws {
        let emptyApp = launchHome(extra: ["-uiHouseholdRoster"])
        emptyApp.buttons["home.property.manage.property-owner"].tap()
        let addPhoto = emptyApp.buttons["Add a unit photo"].firstMatch
        XCTAssertTrue(addPhoto.waitForExistence(timeout: 10), "Missing add-photo step for a unit without photos:\n\(emptyApp.debugDescription)")

        let appWithPhoto = launchHome(extra: ["-uiHouseholdRoster", "-uiUnitPhotos"])
        appWithPhoto.buttons["home.property.manage.property-owner"].tap()
        XCTAssertTrue(appWithPhoto.buttons["property.section.units"].waitForExistence(timeout: 10))
        XCTAssertFalse(appWithPhoto.buttons["Add a unit photo"].firstMatch.waitForExistence(timeout: 8), "Add-photo step must disappear after a valid photo loads:\n\(appWithPhoto.debugDescription)")
    }

    func testHomeUnitChipOpensScopedUnitHomeAndPropertyTabs() throws {
        let app = launchHome(extra: ["-uiServiceSummary"])
        let homeScroll = app.scrollViews["home.screen"]
        XCTAssertTrue(homeScroll.waitForExistence(timeout: 8))
        capture("00-final-home-en")
        homeScroll.swipeUp()
        let chip = app.buttons["home.property.unit.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"]
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(chip.frame.height, 43.5)
        chip.tap()

        XCTAssertTrue(app.navigationBars.staticTexts["Unit home"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.otherElements["property.unit-home"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Owner Unit B"].firstMatch.exists)
        XCTAssertTrue(app.buttons["property.unit-messages-entry"].exists)
        XCTAssertTrue(app.buttons["property.maintenance-entry"].waitForExistence(timeout: 5))

        app.navigationBars.buttons["Property workspace"].tap()
        XCTAssertTrue(app.buttons["property.section.overview"].waitForExistence(timeout: 5), "Missing property sections after back. Hierarchy:\n\(app.debugDescription)")
        app.buttons["property.section.maintenance"].tap()
        XCTAssertTrue(app.buttons["property.assets-entry"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["property.maintenance-plans-entry"].exists)
        XCTAssertTrue(app.buttons["property.household-services-entry"].exists)
        XCTAssertFalse(app.buttons["property.maintenance-entry"].exists)
        app.buttons["property.section.home"].tap()
        XCTAssertTrue(app.buttons["property.details-disclosure"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["property.home-open-units"].exists)
        XCTAssertFalse(app.buttons["property.maintenance-plans-entry"].exists)
    }

    func testAccessibilityTextKeepsPrimaryActionsReachable() throws {
        let app = launchHome()
        let chip = app.buttons["home.property.unit.unit-landlord-a"]
        for _ in 0..<5 {
            if chip.waitForExistence(timeout: 1) && chip.isHittable { break }
            app.scrollViews["home.screen"].swipeUp()
        }
        XCTAssertTrue(chip.exists, "Missing large-type unit chip:\n\(app.debugDescription)")
        XCTAssertTrue(chip.isHittable)
        XCTAssertGreaterThanOrEqual(chip.frame.height, 43.5)
        let allWorkOrders = app.buttons["home.open-maintenance"]
        for _ in 0..<4 where !allWorkOrders.isHittable {
            app.scrollViews["home.screen"].swipeUp()
        }
        XCTAssertTrue(allWorkOrders.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(allWorkOrders.frame.height, 43.5)

        let manage = app.buttons["home.property.manage.property-owner"]
        for _ in 0..<6 where !manage.isHittable {
            app.scrollViews["home.screen"].swipeDown()
        }
        XCTAssertTrue(manage.isHittable)
        manage.tap()
        let units = app.buttons["property.section.units"]
        XCTAssertTrue(units.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(units.frame.height, 43.5)
        units.tap()
        let add = app.buttons["property.add-unit"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.textFields["unit.form.name"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["unit.form.save"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["unit.form.cancel"].exists)
    }

    func testUnitLoadFailureShowsRetryNotFalseEmptyState() throws {
        let app = launchHome(extra: ["-uiFailFirstUnitLoad"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        XCTAssertTrue(app.buttons["property.section.units"].waitForExistence(timeout: 8))
        app.buttons["property.section.units"].tap()

        let unavailable = app.descendants(matching: .any)["property.units-unavailable"].firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 8), "Missing unavailable state:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["property.empty-add-unit"].exists)
        XCTAssertFalse(app.buttons["property.add-unit"].isEnabled)
        XCTAssertFalse(app.otherElements["property.unit-home"].exists)

        let retry = app.buttons["property.retry-units"]
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["property.unit.unit-landlord-a"].exists)
        retry.tap()
        XCTAssertTrue(app.buttons["property.unit.unit-landlord-a"].waitForExistence(timeout: 8),
                      "Retry did not restore units:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["property.add-unit"].isEnabled)
        XCTAssertFalse(unavailable.exists)
    }

    func testUnitContentFailureDoesNotShowEmptyDetailsAndRetryRestoresItems() throws {
        let app = launchHome(extra: ["-uiFailFirstItemLoad"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        XCTAssertTrue(app.buttons["property.section.home"].waitForExistence(timeout: 8))
        app.buttons["property.section.home"].tap()
        let details = app.buttons["property.details-disclosure"]
        XCTAssertTrue(details.waitForExistence(timeout: 8))
        details.tap()

        let error = app.descendants(matching: .any)["property.unit-content-error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 8), "Missing content error:\n\(app.debugDescription)")
        XCTAssertFalse(app.staticTexts["No home details yet. Add check-in, parking, utilities or appliance information."].exists)
        let retry = app.buttons["property.retry-unit-content"]
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        retry.tap()
        XCTAssertTrue(app.staticTexts["Unit A Wi-Fi"].waitForExistence(timeout: 10))
        XCTAssertFalse(error.exists)
    }

    func testFailedInitialDeepLinkOpensTargetAfterUnitRetry() throws {
        let app = launchHome(extra: ["-uiFailFirstUnitLoad"])
        let homeScroll = app.scrollViews["home.screen"]
        XCTAssertTrue(homeScroll.waitForExistence(timeout: 8))
        homeScroll.swipeUp()
        let unit = app.buttons["home.property.unit.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"]
        XCTAssertTrue(unit.waitForExistence(timeout: 8), "Missing home unit B:\n\(app.debugDescription)")
        unit.tap()

        let retry = app.buttons["property.retry-units"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        retry.tap()

        let unitHome = app.descendants(matching: .any)["property.unit-home"].firstMatch
        XCTAssertTrue(unitHome.waitForExistence(timeout: 10),
                      "Recovered initial deep link did not open the target:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Owner Unit B"].firstMatch.exists)
    }

    func testManualUnitSelectionIsNotReopenedByRetry() throws {
        let app = launchHome(extra: ["-uiReviewInvalidDeepLink", "-uiFailUnitLoadOnCall", "2"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        XCTAssertTrue(app.buttons["property.section.home"].waitForExistence(timeout: 8))
        app.buttons["property.section.home"].tap()

        let openUnits = app.buttons["property.home-open-units"]
        XCTAssertTrue(openUnits.waitForExistence(timeout: 8))
        openUnits.tap()
        let unitA = app.buttons["property.unit.unit-landlord-a"].firstMatch
        XCTAssertTrue(unitA.waitForExistence(timeout: 5))
        unitA.tap()
        let retry = app.buttons["property.retry-units"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), "Expected manual unit load failure:\n\(app.debugDescription)")

        XCTAssertTrue(app.buttons["property.section.units"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["property.unit-home"].firstMatch.waitForExistence(timeout: 1))
        retry.tap()

        let unitHome = app.descendants(matching: .any)["property.unit-home"].firstMatch
        XCTAssertFalse(unitHome.waitForExistence(timeout: 5),
                       "Manual unit selection was auto-opened by stale initial-deep-link state:\n\(app.debugDescription)")
    }

    func testUnitReloadDoesNotReopenStaleInitialUnit() throws {
        let app = launchHome(extra: ["-uiFailFirstUnitLoad"])
        app.openHomeUnit("home.property.unit.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")

        let unitsSection = app.buttons["property.section.units"]
        XCTAssertTrue(unitsSection.waitForExistence(timeout: 8))
        unitsSection.tap()
        let retryUnits = app.buttons["property.retry-units"]
        XCTAssertTrue(retryUnits.waitForExistence(timeout: 8), "Missing unit scope error:\n\(app.debugDescription)")
        retryUnits.tap()

        let unitA = app.buttons["property.unit.unit-landlord-a"]
        XCTAssertTrue(unitA.waitForExistence(timeout: 10), "Units did not recover:\n\(app.debugDescription)")
        unitA.tap()
        let unitHome = app.descendants(matching: .any)["property.unit-home"].firstMatch
        XCTAssertTrue(unitHome.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Owner Unit A"].firstMatch.exists)
        let entry = app.buttons["property.maintenance-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        XCTAssertTrue(app.scrollViews["maintenance.list"].waitForExistence(timeout: 10),
                      "Unit maintenance did not load:\n\(app.debugDescription)")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(unitHome.waitForExistence(timeout: 8))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["property.sections"].firstMatch.waitForExistence(timeout: 8))
        app.scrollViews.firstMatch.swipeDown()
        app.scrollViews.firstMatch.swipeDown()

        XCTAssertFalse(unitHome.waitForExistence(timeout: 5),
                       "Stale initial deep link reopened after unit maintenance:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["property.section.maintenance"].exists)
    }

    func testCreatedItemClosesWhenPostSucceedsButContentRefreshFails() throws {
        let app = launchHome(extra: ["-uiFailItemRefreshAfterCreate"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        XCTAssertTrue(app.buttons["property.section.home"].waitForExistence(timeout: 8))
        app.buttons["property.section.home"].tap()
        let details = app.buttons["property.details-disclosure"]
        XCTAssertTrue(details.waitForExistence(timeout: 8))
        details.tap()

        app.buttons["property.add-item"].tap()
        let title = app.textFields["item.form.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        title.tap()
        title.typeText("Saved but refreshing")
        app.buttons["item.form.save"].tap()

        XCTAssertFalse(app.buttons["item.form.save"].waitForExistence(timeout: 8),
                       "Successful POST should close the editor:\n\(app.debugDescription)")
        let error = app.descendants(matching: .any)["property.unit-content-error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 8))
        let retry = app.buttons["property.retry-unit-content"]
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        retry.tap()
        let savedTitle = app.staticTexts["Saved but refreshing"]
        XCTAssertTrue(savedTitle.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts.matching(identifier: "Saved but refreshing").count, 1)
    }

    func testPropertyListFailureDoesNotShowFirstPropertyEmptyStateAndRetryRecovers() throws {
        let app = launchHome(extra: ["-uiFailFirstPropertyLoad"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()

        let unavailable = app.descendants(matching: .any)["property.properties-unavailable"].firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 8), "Missing property-list failure:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["property.create-first"].exists)
        let retry = app.buttons["property.retry-properties"]
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        retry.tap()
        XCTAssertTrue(app.buttons["property.section.units"].waitForExistence(timeout: 8))
        XCTAssertFalse(unavailable.exists)
    }

    func testPropertyServicesStayAvailableWhenInitialUnitsFail() throws {
        let app = launchHome(extra: ["-uiServiceSummary", "-uiFailFirstUnitLoad"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        let services = app.buttons["property.section.maintenance"]
        XCTAssertTrue(services.waitForExistence(timeout: 8))
        services.tap()

        for identifier in [
            "property.assets-entry",
            "property.maintenance-plans-entry",
            "property.household-services-entry"
        ] {
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 8), "Missing \(identifier):\n\(app.debugDescription)")
        }
        XCTAssertFalse(app.buttons["property.maintenance-entry"].waitForExistence(timeout: 2))
    }

    func testPropertyServicesStayAvailableWithNoUnits() throws {
        let app = launchHome(extra: ["-uiServiceSummary", "-uiNoUnits"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        let services = app.buttons["property.section.maintenance"]
        XCTAssertTrue(services.waitForExistence(timeout: 8))
        services.tap()

        for identifier in [
            "property.assets-entry",
            "property.maintenance-plans-entry",
            "property.household-services-entry"
        ] {
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 8), "Missing \(identifier):\n\(app.debugDescription)")
        }
        XCTAssertFalse(app.buttons["property.maintenance-entry"].waitForExistence(timeout: 2))
    }

    func testCreateUnitClosesFormAndSelectsNewUnit() throws {
        let app = launchHome()
        app.buttons["home.property.manage.property-owner"].tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Property workspace"].waitForExistence(timeout: 8))
        app.buttons["property.section.units"].tap()

        let add = app.buttons["property.add-unit"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let name = app.textFields["unit.form.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText("Casita")
        app.buttons["unit.form.save"].tap()

        XCTAssertFalse(app.buttons["unit.form.save"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["property.unit.unit-2"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Casita"].firstMatch.waitForExistence(timeout: 4))
    }

    func testAddSecondPropertyFromPortfolioCreatesNewContext() throws {
        let app = launchHome()
        let add = app.buttons["home.create-property"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()

        let name = app.textFields["property.form.name"]
        if !name.waitForExistence(timeout: 6) {
            capture("add-property-form-missing")
            XCTFail("Missing create form. Hierarchy:\n\(app.debugDescription)")
        }
        name.tap()
        name.typeText("Second Home")
        app.buttons["property.form.save"].tap()

        XCTAssertTrue(app.buttons["home.property.manage.property-2"].waitForExistence(timeout: 10), "Missing new property. Hierarchy:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Second Home"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons.matching(identifier: "home.property.manage.property-2").count, 1)
    }

    func testCreatePropertyWarnsBeforeDiscardingAndKeepsInputWhenEditing() throws {
        let app = launchHome()
        let add = app.buttons["home.create-property"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let name = app.textFields["property.form.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("Draft Home")
        app.buttons["property.form.cancel"].tap()

        let keepEditing = app.alerts.buttons["unsaved.keep-editing"].firstMatch
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 4))
        keepEditing.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        XCTAssertEqual(name.value as? String, "Draft Home")

        app.buttons["property.form.cancel"].tap()
        let discard = app.alerts.buttons["unsaved.discard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4))
        discard.tap()
        XCTAssertFalse(name.waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["home.create-property"].waitForExistence(timeout: 5))
    }

    func testLegacyInferredWholeHomeEditDoesNotBecomeMultiUnit() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiLegacyInferredWholeHome"])
        app.buttons["home.property.manage.property-owner"].tap()
        XCTAssertTrue(app.buttons["property.section.overview"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["property.section.units"].exists)
        app.buttons["property.edit"].tap()
        let wholeHomeIntent = app.buttons["property.rental-intent.whole_home"]
        XCTAssertTrue(wholeHomeIntent.waitForExistence(timeout: 5))
        XCTAssertFalse(wholeHomeIntent.isSelected, "Legacy NULL rental intent must remain unset until the owner chooses")
        XCTAssertFalse(app.buttons["property.rental-intent.not_renting"].isSelected)
        XCTAssertFalse(app.buttons["property.rental-intent.undecided"].isSelected)
        XCTAssertFalse(app.buttons["property.rental-intent.multi_unit"].isSelected)
        capture("r8-compact-property-editor-zh")
        app.buttons["property.form.save"].tap()
        XCTAssertFalse(app.textFields["property.form.name"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["property.section.units"].exists)
        XCTAssertTrue(app.buttons["property.section.maintenance"].waitForExistence(timeout: 5))
    }

    func testHomeAtmosphereStaysFixedWhenSwitchingBetweenUnitsWithDifferentCovers() throws {
        let app = launchHome(extra: ["-uiHouseholdRoster", "-uiUnitPhotos"])
        let atmosphere = app.images["home.atmosphere-image"].firstMatch
        XCTAssertTrue(atmosphere.waitForExistence(timeout: 8))
        capture("r3-home-atmosphere-with-unit-a-cover")

        let unitB = app.buttons["membership.landlord.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"].firstMatch
        XCTAssertTrue(unitB.waitForExistence(timeout: 5))
        unitB.tap()
        XCTAssertTrue(unitB.isSelected)
        XCTAssertTrue(atmosphere.waitForExistence(timeout: 5))
        capture("r3-home-atmosphere-without-unit-b-cover")
    }

    func testCreatedWholeHomeHidesUnitManagementButKeepsHomeServices() throws {
        let app = launchHome(language: "zh-Hans")
        let addProperty = app.buttons["home.create-property"]
        XCTAssertTrue(addProperty.waitForExistence(timeout: 8))
        addProperty.tap()
        let name = app.textFields["property.form.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("Courtyard House")
        app.buttons["property.form.save"].tap()

        let manage = app.buttons["home.property.manage.property-2"]
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        manage.tap()
        XCTAssertTrue(app.buttons["property.section.overview"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["property.section.units"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["property.empty-add-unit"].firstMatch.exists)
        XCTAssertFalse(app.buttons["property.add-unit"].exists)
        XCTAssertTrue(app.buttons["property.overview-maintenance"].waitForExistence(timeout: 5))
        capture("r3-whole-home-overview")

        let homeSection = app.buttons["property.section.home"].firstMatch
        XCTAssertTrue(homeSection.waitForExistence(timeout: 5))
        homeSection.tap()
        XCTAssertTrue(app.buttons["property.details-disclosure"].waitForExistence(timeout: 8), "Home content did not appear. Hierarchy:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["整套住宅档案"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["房产公共 / 全部档案"].exists)
        XCTAssertFalse(app.staticTexts["选择一个单元，查看照片、租客可见资料和私有房屋记录。"].exists)

        let tenantAccess = app.buttons["property.tenant-access"].firstMatch
        reveal(tenantAccess, in: app)
        XCTAssertTrue(tenantAccess.waitForExistence(timeout: 5), "Whole-home landlords must see tenant invitations without creating a unit")
        tenantAccess.tap()
        XCTAssertTrue(app.textFields["invitation.email-field"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Courtyard House"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["invitation.back"].tap()
        let discard = app.buttons["unsaved.discard"].firstMatch
        if discard.waitForExistence(timeout: 2) { discard.tap() }
        XCTAssertTrue(tenantAccess.waitForExistence(timeout: 8), "Back should return to the whole-home workspace")
        capture("r3-whole-home-details")

        let maintenanceSection = app.buttons["property.section.maintenance"].firstMatch
        XCTAssertTrue(maintenanceSection.waitForExistence(timeout: 5))
        // This button is visible and hittable; XCTest's automatic scroll-to-visible
        // can incorrectly derive (-1, -1) after changing sections in this card.
        maintenanceSection.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let household = app.buttons["property.household-services-entry"]
        XCTAssertTrue(household.waitForExistence(timeout: 5))
        household.tap()
        XCTAssertTrue(app.buttons["household.add"].waitForExistence(timeout: 8))
        app.buttons["household.add"].tap()
        XCTAssertTrue(app.textFields["household.form.name"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["household.form.unit"].exists)
        capture("r3-household-whole-home-form")
    }

    func testEditingMultiUnitPropertyKeepsMultiUnitMode() throws {
        let app = launchHome()
        let manage = app.buttons["home.property.manage.property-owner"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        waitForHittable(manage, timeout: 8)
        manage.tap()
        let edit = app.buttons["property.edit"].firstMatch
        if !edit.waitForExistence(timeout: 5), manage.isHittable {
            manage.tap()
        }
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        waitForHittable(edit, timeout: 8)
        edit.tap()
        if !app.textFields["property.form.name"].waitForExistence(timeout: 3), edit.isHittable {
            // A toolbar tap can be dropped during the initial workspace refresh.
            edit.tap()
        }
        let multiUnit = app.buttons["property.rental-intent.multi_unit"]
        XCTAssertTrue(multiUnit.waitForExistence(timeout: 8), "Property editor did not open. Hierarchy:\n\(app.debugDescription)")
        // Legacy records default to “undecided” in the editor while their
        // existing multi-unit layout remains untouched until a choice implies otherwise.
        XCTAssertFalse(multiUnit.isSelected)
        XCTAssertTrue(app.buttons["property.rental-intent.undecided"].isSelected)
        XCTAssertTrue(app.segmentedControls.buttons["Multi-unit"].isSelected)
        let name = app.textFields["property.form.name"]
        name.tap()
        name.typeText(" Updated")
        app.buttons["property.form.save"].tap()
        XCTAssertFalse(app.textFields["property.form.name"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["property.section.units"].waitForExistence(timeout: 5))
    }

    func testWholeHomeConversionBlocksMultipleActiveUnitsWithoutDeletingThem() throws {
        let app = launchHome()
        app.buttons["home.property.manage.property-owner"].tap()
        let edit = app.buttons["property.edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        waitForHittable(edit, timeout: 8)
        edit.tap()
        let wholeHome = app.buttons["property.rental-intent.whole_home"].firstMatch
        reveal(wholeHome, in: app)
        wholeHome.tap()
        app.buttons["property.form.save"].tap()
        let error = app.descendants(matching: .any)["property.form.error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 8), "Expected conversion guard. Hierarchy:\n\(app.debugDescription)")
        XCTAssertTrue(app.textFields["property.form.name"].exists)
    }

    func testWholeHomeConversionWithNoActiveUnitsImmediatelyHidesUnitSection() throws {
        let app = launchHome(extra: ["-uiNoUnits"])
        app.buttons["home.property.manage.property-owner"].tap()
        let edit = app.buttons["property.edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        let editReady = NSPredicate(format: "exists == true AND enabled == true AND hittable == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: editReady, object: edit)], timeout: 8), .completed)
        edit.tap()
        let wholeHome = app.buttons["property.rental-intent.whole_home"].firstMatch
        reveal(wholeHome, in: app)
        wholeHome.tap()
        app.buttons["property.form.save"].tap()
        XCTAssertFalse(app.textFields["property.form.name"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["property.section.units"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["property.empty-add-unit"].firstMatch.exists)
        XCTAssertTrue(app.buttons["property.section.overview"].waitForExistence(timeout: 5))
        app.buttons["property.section.home"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["property.property-level-scope"].firstMatch.waitForExistence(timeout: 5), "Missing property-wide scope:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["property.add-unit"].exists)
        XCTAssertFalse(app.buttons["property.section.units"].exists)
        app.buttons["property.section.overview"].tap()
        XCTAssertFalse(app.buttons["property.overview-add-unit"].exists)
        XCTAssertFalse(app.buttons["property.overview-retry-residence"].exists)
        capture("property-whole-home-converted-overview-en")
    }

    func testWholeHomeBedroomFactOpensPropertyEditorAndSavesPropertyScope() throws {
        let app = launchHome(extra: ["-uiWholeHomeCover"])
        app.buttons["home.property.manage.property-owner"].tap()
        let bedrooms = app.descendants(matching: .any)["property.overview-fact.bedrooms"].firstMatch
        XCTAssertTrue(bedrooms.waitForExistence(timeout: 8))
        bedrooms.tap()

        let name = app.textFields["property.form.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), "Bedroom fact must open the property form:\n\(app.debugDescription)")
        XCTAssertFalse(app.textFields["unit.form.name"].exists)
        let bedroomField = app.textFields["property.form.bedrooms"]
        XCTAssertTrue(bedroomField.waitForExistence(timeout: 4))
        XCTAssertTrue(bedroomField.value as? String == "Not set", "Whole-home property facts must not be fabricated from Unit fixtures: \(String(describing: bedroomField.value))")
        replaceText(bedroomField, with: "3.5")
        let bathroomField = app.textFields["property.form.bathrooms"]
        replaceText(bathroomField, with: "2")
        let areaField = app.textFields["property.form.square-feet"]
        replaceText(areaField, with: "1800")
        app.buttons["property.form.keyboard-done"].tap()
        app.buttons["property.form.save"].tap()

        XCTAssertFalse(name.waitForExistence(timeout: 8))
        let updated = app.descendants(matching: .any)["property.overview-fact.bedrooms"].firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 8))
        XCTAssertEqual(updated.label, "Bedrooms, 3.5, edit")
        XCTAssertEqual(app.descendants(matching: .any)["property.overview-fact.area"].firstMatch.label, "Floor area, 1,800 sq ft, edit")
        XCTAssertFalse(app.buttons["property.add-unit"].exists)
    }

    func testMultiUnitWithoutUnitsShowsAddUnitInsteadOfPropertyFactEditors() throws {
        let app = launchHome(extra: ["-uiNoUnits"])
        app.buttons["home.property.manage.property-owner"].tap()
        let addUnit = app.buttons["property.overview-add-unit"].firstMatch
        XCTAssertTrue(addUnit.waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["property.overview-fact.bedrooms"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["property.overview-fact.bathrooms"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["property.overview-fact.area"].firstMatch.exists)
        addUnit.tap()
        XCTAssertTrue(app.textFields["unit.form.name"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["unit.form.name-error"].exists)
        app.buttons["unit.form.save"].tap()
        XCTAssertTrue(app.staticTexts["unit.form.name-error"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["How is this unit being used?"].firstMatch.waitForExistence(timeout: 3))
        let usagePicker = app.buttons["unit.form.usage-mode"].firstMatch
        XCTAssertTrue(usagePicker.waitForExistence(timeout: 3))
        usagePicker.tap()
        XCTAssertTrue(app.buttons["Rented / tenant in place"].firstMatch.waitForExistence(timeout: 3)
                      || app.staticTexts["Rented / tenant in place"].firstMatch.exists)
    }

    func testChineseUnitUsageQuestionAndRentedChoiceAreLocalized() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiNoUnits"])
        app.buttons["home.property.manage.property-owner"].tap()
        let addUnit = app.buttons["property.overview-add-unit"].firstMatch
        XCTAssertTrue(addUnit.waitForExistence(timeout: 8))
        addUnit.tap()
        XCTAssertTrue(app.staticTexts["这个单元目前如何使用？"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["How is this unit being used?"].exists)
        let usagePicker = app.buttons["unit.form.usage-mode"].firstMatch
        XCTAssertTrue(usagePicker.waitForExistence(timeout: 3))
        usagePicker.tap()
        XCTAssertTrue(app.buttons["已出租 / 有租客"].firstMatch.waitForExistence(timeout: 3)
                      || app.staticTexts["已出租 / 有租客"].firstMatch.exists)
    }

    func testR7SingleAndThreeUnitOverviewCountsAndIncompleteFacts() throws {
        let single = launchHome(extra: ["-uiSingleUnitMultiUnit", "-uiPrivateDetails"])
        single.buttons["home.property.manage.property-owner"].tap()
        XCTAssertTrue(single.buttons["property.section.units"].waitForExistence(timeout: 8))
        XCTAssertTrue(single.staticTexts["Single-unit property"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(single.staticTexts["All 1"].exists)
        XCTAssertEqual(single.descendants(matching: .any)["property.overview-fact.bedrooms"].firstMatch.label, "Bedrooms, 2, edit")
        XCTAssertEqual(single.descendants(matching: .any)["property.overview-fact.area"].firstMatch.label, "Floor area, 900 sq ft, edit")
        capture("r7-single-unit-overview-en")
        single.terminate()

        let three = launchHome(extra: ["-uiThreeUnits", "-uiServiceSummary", "-uiPrivateDetails"])
        three.buttons["home.property.manage.property-owner"].tap()
        XCTAssertTrue(three.buttons["property.overview-status-menu"].waitForExistence(timeout: 8))
        XCTAssertTrue(three.staticTexts["Multi-unit"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(three.staticTexts["3 units"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(three.staticTexts["For rent 1"].waitForExistence(timeout: 4))
        XCTAssertTrue(three.staticTexts["Owner occupied 1"].waitForExistence(timeout: 4))
        XCTAssertTrue(three.staticTexts["Unavailable 1"].waitForExistence(timeout: 4))
        let bedrooms = three.descendants(matching: .any)["property.overview-fact.bedrooms"].firstMatch
        XCTAssertEqual(bedrooms.label, "Bedrooms, Not set, edit", "A missing value must not be treated as zero or a partial sum")
        let area = three.descendants(matching: .any)["property.overview-fact.area"].firstMatch
        XCTAssertEqual(area.label, "Floor area, Not set, edit")
        capture("r7-three-unit-overview-en")
        let servicesEntry = three.buttons["property.overview-maintenance"].firstMatch
        XCTAssertTrue(servicesEntry.waitForExistence(timeout: 5))
        three.scrollViews.firstMatch.swipeUp()
        let assets = three.descendants(matching: .any)["property.overview-count.assets"].firstMatch
        XCTAssertTrue(assets.waitForExistence(timeout: 8))
        XCTAssertEqual(assets.label, "Assets, 2")
        capture("r7-three-unit-services-en")
    }

    func testR7PrivateSummaryFailureDoesNotHideOtherOverviewCards() throws {
        let app = launchHome(extra: ["-uiFailPrivateOverviewLoad", "-uiServiceSummary"])
        app.buttons["home.property.manage.property-owner"].tap()
        let failure = app.staticTexts["Private summary unavailable; this does not mean the record is empty."].firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["property.overview-fact.bedrooms"].firstMatch.exists)
        XCTAssertTrue(app.buttons["property.overview-maintenance"].exists)
        XCTAssertTrue(app.buttons["property.section.units"].exists)
        XCTAssertFalse(app.staticTexts["Add private purchase details"].exists)
        capture("r7-overview-private-load-failure-en")
    }

    func testChinesePropertyFormsShowValidationAndPrivateTenantNote() throws {
        let app = launchHome(language: "zh-Hans")
        XCTAssertTrue(app.buttons["home.property.manage.property-owner"].waitForExistence(timeout: 8))
        capture("00-final-home-zh")
        app.buttons["home.property.manage.property-owner"].tap()
        XCTAssertTrue(app.navigationBars.staticTexts["房产工作台"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["property.section.overview"].waitForExistence(timeout: 5))
        capture("r3-multi-unit-overview-zh")
        app.buttons["property.section.home"].tap()
        app.buttons["property.details-disclosure"].tap()
        XCTAssertTrue(app.staticTexts["仅房东可见。默认不向房客共享，逐项授权将在后续步骤开放。"].waitForExistence(timeout: 5))
        capture("04-workspace-zh")
        app.buttons["property.add-item"].tap()
        let save = app.buttons["item.form.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        XCTAssertFalse(save.isEnabled)
    }

    func testServiceSummaryCountsAndAssetDeletionUpdatesCount() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiServiceSummary"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        let services = app.buttons["property.section.maintenance"].firstMatch
        XCTAssertTrue(services.waitForExistence(timeout: 8))
        services.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let assets = app.buttons["property.assets-entry"].firstMatch
        let plans = app.buttons["property.maintenance-plans-entry"].firstMatch
        let household = app.buttons["property.household-services-entry"].firstMatch
        for entry in [assets, plans, household] {
            XCTAssertTrue(entry.waitForExistence(timeout: 8), "Missing service entry:\n\(app.debugDescription)")
        }
        assertServiceValue("已有 2 条记录", for: assets)
        assertServiceValue("已有 2 条记录", for: plans)
        assertServiceValue("已有 2 条记录", for: household)
        XCTAssertEqual(app.staticTexts.matching(identifier: "property.service-count").count, 3)
        XCTAssertFalse(app.buttons["property.maintenance-entry"].waitForExistence(timeout: 2))
        capture("r4-service-summary-counts-zh")

        assets.tap()
        let menu = app.buttons["property.asset.menu.r4-asset-1"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let delete = app.buttons["property.asset.delete.r4-asset-1"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        capture("r4-asset-delete-confirmation-zh")
        app.buttons["取消"].tap()
        let samsung = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Samsung TV")).firstMatch
        XCTAssertTrue(samsung.waitForExistence(timeout: 2))

        menu.tap()
        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        alert.buttons["删除"].tap()
        waitForAbsence(of: samsung)
        app.buttons["property.assets.back"].firstMatch.tap()
        XCTAssertTrue(assets.waitForExistence(timeout: 8))
        assertServiceValue("已有 1 条记录", for: assets)
        capture("r4-service-summary-after-delete-zh")

        plans.tap()
        let planMenu = app.buttons["maintenance-plans.menu.r4-plan-1"].firstMatch
        XCTAssertTrue(planMenu.waitForExistence(timeout: 8))
        planMenu.tap()
        let planDelete = app.buttons["maintenance-plans.delete.r4-plan-1"].firstMatch
        XCTAssertTrue(planDelete.waitForExistence(timeout: 4))
        planDelete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        alert.buttons["取消"].tap()
        let planTitle = app.staticTexts["Quarterly AC service"].firstMatch
        XCTAssertTrue(planTitle.waitForExistence(timeout: 3))

        planMenu.tap()
        planDelete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        capture("r4-plan-delete-confirmation-zh")
        alert.buttons["删除"].tap()
        waitForAbsence(of: planTitle)
        app.buttons["maintenance-plans.back"].firstMatch.tap()
        XCTAssertTrue(plans.waitForExistence(timeout: 8))
        assertServiceValue("已有 1 条记录", for: plans)
    }

    func testRequestSummaryFailureDoesNotBlockServicesOrHomeMaintenance() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiServiceSummary", "-uiMaintenanceListFailure"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        let services = app.buttons["property.section.maintenance"]
        XCTAssertTrue(services.waitForExistence(timeout: 8))
        services.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let assets = app.buttons["property.assets-entry"].firstMatch
        let plans = app.buttons["property.maintenance-plans-entry"].firstMatch
        let household = app.buttons["property.household-services-entry"].firstMatch
        XCTAssertTrue(assets.waitForExistence(timeout: 8))
        XCTAssertTrue(plans.exists)
        XCTAssertTrue(household.exists)
        assertServiceValue("已有 2 条记录", for: assets)
        XCTAssertEqual(app.staticTexts.matching(identifier: "property.service-count").count, 3)
        XCTAssertFalse(app.buttons["property.maintenance-entry"].waitForExistence(timeout: 2))

        app.navigationBars.buttons.firstMatch.tap()
        let allRequests = app.buttons["home.open-maintenance"]
        XCTAssertTrue(allRequests.waitForExistence(timeout: 8))
        for _ in 0..<8 where !allRequests.isHittable {
            app.scrollViews["home.screen"].swipeUp()
        }
        XCTAssertTrue(allRequests.isHittable, "Home maintenance entry obscured:\n\(app.debugDescription)")
        allRequests.tap()
        XCTAssertTrue(app.staticTexts["maintenance.list-error"].firstMatch.waitForExistence(timeout: 8))
    }

    func testDeleteFailureKeepsAssetAndPlanThenRetrySucceeds() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiServiceSummary", "-uiDeleteFailureOnce"])
        let manage = app.buttons["home.property.manage.property-owner"]
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        let services = app.buttons["property.section.maintenance"]
        XCTAssertTrue(services.waitForExistence(timeout: 8))
        services.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let assets = app.buttons["property.assets-entry"].firstMatch
        XCTAssertTrue(assets.waitForExistence(timeout: 8))
        assets.tap()
        let assetMenu = app.buttons["property.asset.menu.r4-asset-1"].firstMatch
        XCTAssertTrue(assetMenu.waitForExistence(timeout: 8))
        deleteFromMenu(menu: assetMenu, identifier: "property.asset.delete.r4-asset-1", app: app)
        let assetError = app.staticTexts["property.assets.error"].firstMatch
        XCTAssertTrue(assetError.waitForExistence(timeout: 8), "Missing asset deletion error:\n\(app.debugDescription)")
        let samsung = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Samsung TV")).firstMatch
        XCTAssertTrue(samsung.exists)
        deleteFromMenu(menu: assetMenu, identifier: "property.asset.delete.r4-asset-1", app: app)
        waitForAbsence(of: samsung)

        app.buttons["property.assets.back"].firstMatch.tap()
        let plans = app.buttons["property.maintenance-plans-entry"].firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 8))
        plans.tap()
        let planMenu = app.buttons["maintenance-plans.menu.r4-plan-1"].firstMatch
        XCTAssertTrue(planMenu.waitForExistence(timeout: 8))
        deleteFromMenu(menu: planMenu, identifier: "maintenance-plans.delete.r4-plan-1", app: app)
        let planError = app.descendants(matching: .any)["maintenance-plans.error"].firstMatch
        XCTAssertTrue(planError.waitForExistence(timeout: 8), "Missing plan deletion error:\n\(app.debugDescription)")
        let planTitle = app.staticTexts["Quarterly AC service"].firstMatch
        XCTAssertTrue(planTitle.exists)
        deleteFromMenu(menu: planMenu, identifier: "maintenance-plans.delete.r4-plan-1", app: app)
        waitForAbsence(of: planTitle)
    }

    func testServiceEditorsExposeAllSectionsAndCaptureVisuals() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiServiceSummary"])
        let manage = app.buttons["home.property.manage.property-owner"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        manage.tap()
        let services = app.buttons["property.section.maintenance"].firstMatch
        XCTAssertTrue(services.waitForExistence(timeout: 8))
        services.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let assets = app.buttons["property.assets-entry"].firstMatch
        XCTAssertTrue(assets.waitForExistence(timeout: 8))
        assets.tap()
        let addAsset = app.buttons["property.asset.add"].firstMatch
        XCTAssertTrue(addAsset.waitForExistence(timeout: 8))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        capture("r4-assets-list-zh")
        addAsset.tap()
        let brand = app.textFields["asset.form.brand"].firstMatch
        XCTAssertTrue(brand.waitForExistence(timeout: 6), "Missing asset brand field:\n\(app.debugDescription)")
        XCTAssertFalse(app.descendants(matching: .any)["asset.form.validation"].exists, "A pristine form must not show validation errors")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        for identifier in ["asset.form.model", "asset.form.serial", "asset.form.unit", "asset.form.category"] {
            XCTAssertTrue(app.descendants(matching: .any)[identifier].firstMatch.exists, "Missing \(identifier)")
        }
        capture("r4-asset-editor-basics-zh")
        for identifier in ["asset.form.installed", "asset.form.purchased", "asset.form.price", "asset.form.currency", "asset.form.supplier", "asset.form.supplier-phone", "asset.form.supplier-website", "asset.form.warranty-start", "asset.form.warranty-end", "asset.form.support-phone", "asset.form.support-website", "asset.form.notes"] {
            let field = app.descendants(matching: .any)[identifier].firstMatch
            reveal(field, in: app, requireHittable: false)
            XCTAssertTrue(field.exists, "Missing \(identifier)")
        }
        capture("r4-asset-editor-warranty-zh")
        app.buttons["asset.form.cancel"].firstMatch.tap()
        let assetsBack = app.buttons["property.assets.back"].firstMatch
        XCTAssertTrue(assetsBack.waitForExistence(timeout: 5))
        assetsBack.tap()
        let plans = app.buttons["property.maintenance-plans-entry"].firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 8))
        plans.tap()
        let newPlan = app.buttons["maintenance-plans.new"].firstMatch
        XCTAssertTrue(newPlan.waitForExistence(timeout: 8), "Missing maintenance plan list or create action:\n\(app.debugDescription)")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        capture("r4-plans-list-zh")
        newPlan.tap()
        let planTitle = app.textFields["maintenance-plans.editor.title"].firstMatch
        XCTAssertTrue(planTitle.waitForExistence(timeout: 6), "Missing plan title:\n\(app.debugDescription)")
        for identifier in ["maintenance-plans.editor.category", "maintenance-plans.editor.unit", "maintenance-plans.editor.asset", "maintenance-plans.editor.due", "maintenance-plans.editor.interval-value", "maintenance-plans.editor.reminder", "maintenance-plans.editor.active"] {
            XCTAssertTrue(app.descendants(matching: .any)[identifier].firstMatch.exists, "Missing \(identifier)")
        }
        for identifier in ["maintenance-plans.editor.notes", "maintenance-plans.editor.save"] {
            let field = app.descendants(matching: .any)[identifier].firstMatch
            reveal(field, in: app, requireHittable: false)
            XCTAssertTrue(field.exists, "Missing \(identifier)")
        }
        capture("r4-plan-editor-zh")
        app.buttons["maintenance-plans.editor.cancel"].firstMatch.tap()

        let complete = app.buttons["maintenance-plans.complete.r4-plan-1"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        complete.tap()
        XCTAssertTrue(app.buttons["maintenance-plans.completion.save"].waitForExistence(timeout: 5))
        capture("r4-plan-completion-zh")
        app.buttons["maintenance-plans.completion.cancel"].tap()

        let history = app.buttons["maintenance-plans.history.r4-plan-1"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        history.tap()
        XCTAssertTrue(app.descendants(matching: .any)["maintenance-plans.history-empty"].firstMatch.waitForExistence(timeout: 6))
        capture("r4-plan-history-empty-zh")
        app.buttons["maintenance-plans.history.close"].tap()
    }

    func testPrivateDetailsPopulatedGroupsAreNotMissing() throws {
        let app = launchHome(extra: ["-uiPrivateDetails"])
        openPrivateDetails(in: app)
        let allRecorded = app.descendants(matching: .any)["property.private-details.all-groups-recorded"].firstMatch
        XCTAssertTrue(allRecorded.waitForExistence(timeout: 6), "All six populated groups must leave the missing list:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["property.private-details.toggle-missing"].exists)
        for group in ["purchase", "ownership", "home", "insurance", "tax", "costs"] {
            XCTAssertFalse(app.buttons["property.private-details.missing-group.\(group)"].exists)
        }
        let insuranceGroup = app.buttons["property.private-details.group.insurance"].firstMatch
        reveal(insuranceGroup, in: app)
        let renewal = app.descendants(matching: .any)["property.private-details.view.insurance-renews"].firstMatch
        if !renewal.exists && insuranceGroup.exists { insuranceGroup.tap() }
        if !renewal.waitForExistence(timeout: 3), insuranceGroup.exists {
            insuranceGroup.tap()
        }
        reveal(renewal, in: app)
        XCTAssertTrue(renewal.waitForExistence(timeout: 4), "Saved insurance renewal date should remain readable:\n\(app.debugDescription)")
        capture("r7-private-all-recorded-en")
    }

    func testPrivateDetailsPartialRecordOnlyOmitsPopulatedHomeGroup() throws {
        let app = launchHome(extra: ["-uiPrivatePartialDetails"])
        openPrivateDetails(in: app)
        let toggle = app.buttons["property.private-details.toggle-missing"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 6), "Missing-groups disclosure should remain when five groups are empty")
        if toggle.value as? String == "0" || (toggle.value as? String)?.lowercased() == "collapsed" {
            toggle.tap()
        } else if !app.buttons["property.private-details.missing-group.purchase"].exists {
            toggle.tap()
        }
        XCTAssertFalse(app.buttons["property.private-details.missing-group.home"].exists)
        for group in ["purchase", "ownership", "insurance", "tax", "costs"] {
            XCTAssertTrue(app.buttons["property.private-details.missing-group.\(group)"].waitForExistence(timeout: 3), "Missing empty group \(group)")
        }
        capture("r7-private-partial-missing-en")
    }

    func testPrivateDetailsViewEditValidationUnsavedDiscardAndSaveRetry() throws {
        let app = launchHome(extra: ["-uiPrivateDetails", "-uiPrivateSaveFailureOnce"])
        openPrivateDetails(in: app)
        let year = app.descendants(matching: .any)["property.private-details.view.purchase-year"].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 6), "Missing purchase summary:\n\(app.debugDescription)")
        XCTAssertTrue(app.descendants(matching: .any)["property.private-details.view.insurance-note"].exists)
        capture("r7-private-view-en")

        let edit = app.buttons["property.private-details.edit"].firstMatch
        waitForHittable(edit, timeout: 6)
        edit.tap()
        let purchaseYear = app.textFields["property.private-details.field.purchase-year"].firstMatch
        reveal(purchaseYear, in: app)
        let clearPurchaseDate = app.buttons["property.private-details.clear-date"].firstMatch
        reveal(clearPurchaseDate, in: app, anchor: purchaseYear)
        clearPurchaseDate.tap()
        XCTAssertFalse(clearPurchaseDate.waitForExistence(timeout: 3))
        capture("r7-private-edit-en")
        replaceText(purchaseYear, with: "2201")
        app.buttons["property.private-details.save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["property.private-details.validation-error"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["property.private-details.saved"].exists)

        app.buttons["property.private-details.cancel"].tap()
        let keepEditing = app.alerts.firstMatch.buttons["unsaved.keep-editing"].firstMatch
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 4))
        keepEditing.tap()
        XCTAssertTrue(app.buttons["property.private-details.save"].exists)
        app.buttons["property.private-details.cancel"].firstMatch.tap()
        let discard = app.alerts.firstMatch.buttons["unsaved.discard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4))
        discard.tap()
        XCTAssertTrue(app.buttons["property.private-details.edit"].waitForExistence(timeout: 4))

        app.buttons["property.private-details.edit"].tap()
        let privateNote = app.descendants(matching: .any)["property.private-details.field.private-note"].firstMatch
        XCTAssertTrue(privateNote.waitForExistence(timeout: 4))
        for _ in 0..<5 where !privateNote.isHittable { app.swipeUp() }
        privateNote.tap()
        privateNote.typeText(" Saved")
        app.buttons["property.private-details.save"].tap()
        let saveError = app.descendants(matching: .any)["property.private-details.save-error"].firstMatch
        XCTAssertTrue(saveError.waitForExistence(timeout: 6), "Missing save failure:\n\(app.debugDescription)")
        XCTAssertTrue(app.descendants(matching: .any)["property.private-details.field.private-note"].exists)
        app.buttons["property.private-details.save"].tap()
        XCTAssertTrue(app.buttons["property.private-details-entry"].waitForExistence(timeout: 8))

        openPrivateDetails(in: app)
        let savedNote = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Saved")).firstMatch
        XCTAssertTrue(savedNote.waitForExistence(timeout: 6), "Saved note missing after reopen:\n\(app.debugDescription)")
    }

    func testPrivateDetailsDeleteConfirmationFailureRetryAndSuccessClearsRecord() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiPrivateDetails", "-uiPrivateDeleteFailureOnce"])
        openPrivateDetails(in: app)
        let delete = app.buttons["property.private-details.delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 6))
        capture("r7-private-view-zh")

        delete.tap()
        let confirm = app.buttons["property.private-details.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        app.buttons["property.private-details.cancel"].firstMatch.tap()
        XCTAssertFalse(confirm.waitForExistence(timeout: 1))
        XCTAssertTrue(delete.exists)

        delete.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        let deleteError = app.descendants(matching: .any)["property.private-details.delete-error"].firstMatch
        XCTAssertTrue(deleteError.waitForExistence(timeout: 6), "Missing delete failure:\n\(app.debugDescription)")
        // The ledger can remain scrolled to the bottom after the confirmation
        // card closes. Edit/delete are chrome-level evidence that the same
        // record is retained; the offscreen purchase-year fact is not reliable.
        let retainedEdit = app.buttons["property.private-details.edit"].firstMatch
        let retainedDelete = app.buttons["property.private-details.delete"].firstMatch
        XCTAssertTrue(retainedEdit.waitForExistence(timeout: 5) || retainedDelete.waitForExistence(timeout: 2), "Private record disappeared after a failed delete")

        let retry = app.buttons["property.private-details.delete-retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        retry.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        let empty = app.descendants(matching: .any)["property.private-details.empty-title"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 6), "Delete did not reach empty state:\n\(app.debugDescription)")
        XCTAssertFalse(delete.exists)
        let add = app.buttons["property.private-details.add"]
        XCTAssertTrue(add.exists)
        add.tap()
        XCTAssertTrue(app.buttons["property.private-details.save"].waitForExistence(timeout: 4))
        capture("r7-private-empty-edit-zh")
    }

    func testR7OverviewStatusAndSafePropertyDeletionFeedback() throws {
        let app = launchHome(extra: ["-uiR7BlockedPropertyDelete"])
        app.buttons["home.property.manage.property-owner"].tap()
        let status = app.descendants(matching: .any)["property.overview-status-menu"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        status.tap()
        let unitA = app.buttons["Owner Unit A"].firstMatch
        XCTAssertTrue(unitA.waitForExistence(timeout: 4), "Missing unit submenu:\n\(app.debugDescription)")
        unitA.tap()
        let ownerOccupied = app.buttons["Owner occupied"].firstMatch
        XCTAssertTrue(ownerOccupied.waitForExistence(timeout: 4))
        ownerOccupied.tap()
        XCTAssertTrue(app.staticTexts["自住 1"].waitForExistence(timeout: 6)
            || app.staticTexts["Owner occupied 1"].waitForExistence(timeout: 2)
            || app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Owner occup")).firstMatch.exists)

        let propertyMenu = app.buttons["property.property-menu"].firstMatch
        XCTAssertTrue(propertyMenu.waitForExistence(timeout: 4))
        propertyMenu.tap()
        let delete = app.descendants(matching: .any)["property.delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        app.alerts.firstMatch.buttons["property.delete-cancel"].firstMatch.tap()
        XCTAssertTrue(propertyMenu.exists)
        propertyMenu.tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        app.alerts.firstMatch.buttons["property.delete-confirm"].firstMatch.tap()
        let blocked = app.buttons["property.delete-blocked-ok"].firstMatch
        XCTAssertTrue(blocked.waitForExistence(timeout: 6))
        blocked.tap()
        XCTAssertTrue(propertyMenu.exists)
        XCTAssertTrue(app.staticTexts["Owner Residence"].firstMatch.exists)
    }

    func testR7DeleteUnitConfirmationAndPermanentItemDeletion() throws {
        let app = launchHome()
        app.buttons["home.property.manage.property-owner"].tap()
        let units = app.buttons["property.section.units"]
        XCTAssertTrue(units.waitForExistence(timeout: 8))
        units.tap()
        let menu = app.buttons["property.unit-menu.bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        app.descendants(matching: .any)["property.r7.deleteUnit"].firstMatch.tap()
        app.alerts.firstMatch.buttons["property.delete-cancel"].firstMatch.tap()
        XCTAssertTrue(menu.exists)

        app.buttons["property.section.home"].tap()
        let details = app.buttons["property.details-disclosure"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        details.tap()
        let itemMenu = app.buttons["property.item-menu.item-a"].firstMatch
        XCTAssertTrue(itemMenu.waitForExistence(timeout: 5))
        itemMenu.tap()
        app.descendants(matching: .any)["property.r7.deleteItem"].firstMatch.tap()
        app.alerts.firstMatch.buttons["property.delete-confirm"].firstMatch.tap()
        waitForAbsence(of: app.descendants(matching: .any)["property.item.item-a"].firstMatch)
    }

    func testR8ComplexMultiUnitWorkspaceContentStableAcrossAllTabs() throws {
        // Mirrors the real property configuration that crashed Release body
        // metadata instantiation: multiple units, private ledger, photos and
        // tenant visibility providers present in the same workspace.
        let app = launchHome(extra: ["-uiThreeUnits", "-uiR8DeepLinks", "-uiUnitPhotos"])
        let manage = app.buttons["home.property.manage.property-owner"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        manage.tap()
        let overview = app.buttons["property.section.overview"].firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["property.overview-status-menu"].firstMatch.waitForExistence(timeout: 8))
        for section in ["home", "units", "maintenance", "overview"] {
            let button = app.buttons["property.section.\(section)"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing \(section) tab")
            button.tap()
            XCTAssertTrue(button.waitForExistence(timeout: 3), "Workspace disappeared on \(section)")
        }
        app.buttons["property.section.home"].firstMatch.tap()
        XCTAssertTrue(app.buttons["property.home-private-details-entry"].firstMatch.waitForExistence(timeout: 5))
    }

    func testR8OverviewMissingFactsDeepLinkToCorrectEditableFields() throws {
        let app = launchHome(language: "en", extra: ["-uiThreeUnits", "-uiR8DeepLinks"])
        app.buttons["home.property.manage.property-owner"].tap()
        let overview = app.buttons["property.section.overview"].firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 8))
        if !overview.isSelected { overview.tap() }
        let firstFact = app.descendants(matching: .any)["property.overview-fact.bedrooms"].firstMatch
        XCTAssertTrue(firstFact.waitForExistence(timeout: 8))
        reveal(firstFact, in: app)

        let unitCases: [(fact: String, field: String)] = [
            ("bedrooms", "unit.form.bedrooms"),
            ("bathrooms", "unit.form.bathrooms"),
            ("area", "unit.form.square-feet")
        ]
        for item in unitCases {
            let fact = app.descendants(matching: .any)["property.overview-fact.\(item.fact)"].firstMatch
            XCTAssertTrue(fact.waitForExistence(timeout: 5))
            reveal(fact, in: app)
            fact.tap()
            let unitChoice = app.buttons["Owner Unit A"].firstMatch
            if unitChoice.waitForExistence(timeout: 2) {
                activateIfNeeded(app)
                waitForHittable(unitChoice, timeout: 3)
                unitChoice.tap()
            }
            let input = app.textFields[item.field].firstMatch
            XCTAssertTrue(input.waitForExistence(timeout: 5), "Missing \(item.field):\n\(app.debugDescription)")
            capture("r8-deep-link-\(item.fact)")
            app.buttons["unit.form.cancel"].firstMatch.tap()
            if app.alerts.firstMatch.waitForExistence(timeout: 1) {
                app.alerts.firstMatch.buttons["unsaved.discard"].firstMatch.tap()
            }
            waitForAbsence(of: input)
            XCTAssertTrue(app.buttons["property.section.overview"].waitForExistence(timeout: 5))
        }

        let privateCases: [(fact: String, field: String)] = [
            ("year-built", "property.private-details.field.year-built"),
            ("year-renovated", "property.private-details.field.renovated-year"),
            ("lot-size", "property.private-details.field.lot-area")
        ]
        for item in privateCases {
            let fact = app.descendants(matching: .any)["property.overview-fact.\(item.fact)"].firstMatch
            XCTAssertTrue(fact.waitForExistence(timeout: 5))
            reveal(fact, in: app)
            fact.tap()
            let input = app.textFields[item.field].firstMatch
            XCTAssertTrue(input.waitForExistence(timeout: 6), "Missing \(item.field):\n\(app.debugDescription)")
            capture("r8-private-deep-link-\(item.fact)")
            app.buttons["property.private.back"].firstMatch.tap()
            if app.alerts.firstMatch.waitForExistence(timeout: 1) {
                app.alerts.firstMatch.buttons["unsaved.discard"].firstMatch.tap()
            }
            XCTAssertTrue(app.buttons["property.section.overview"].waitForExistence(timeout: 6), "Private deep link did not return to overview")
        }
    }

    func testR8EmptyPortfolioCreatesNonRentingHomeWithoutAddress() throws {
        let app = launchHome(language: "en", extra: ["-uiNoMemberships", "-uiNoProperties"])
        let firstProperty = app.buttons["home.create-first-property"]
        XCTAssertTrue(firstProperty.waitForExistence(timeout: 8))
        capture("r8-confirmed-empty-portfolio-en")
        firstProperty.tap()

        let name = app.textFields["property.form.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        let undecided = app.buttons["property.rental-intent.undecided"]
        XCTAssertTrue(undecided.waitForExistence(timeout: 4))
        XCTAssertTrue(undecided.isSelected)
        let save = app.buttons["property.form.save"]
        XCTAssertTrue(save.isEnabled)
        XCTAssertFalse(app.staticTexts["property.form.name-error"].exists)
        save.tap()
        XCTAssertTrue(app.staticTexts["property.form.name-error"].waitForExistence(timeout: 4), "Empty property name must explain why save did not proceed")

        for attempt in 0..<2 {
            activateIfNeeded(app)
            name.tap()
            let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: name)
            if XCTWaiter.wait(for: [focus], timeout: 3) == .completed { break }
            XCTAssertLessThan(attempt, 1, "Name field did not receive keyboard focus")
        }
        name.typeText("Private Residence")
        let keyboardDone = app.buttons["property.form.keyboard-done"].firstMatch
        if keyboardDone.waitForExistence(timeout: 2) { keyboardDone.tap() }
        _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 4)
        let notRenting = app.buttons["property.rental-intent.not_renting"]
        reveal(notRenting, in: app)
        notRenting.tap()
        XCTAssertTrue(notRenting.isSelected)
        capture("r8-compact-create-not-renting-en")
        if save.isHittable {
            save.tap()
        } else {
            let keyboardSave = app.buttons["property.form.keyboard-save"].firstMatch
            XCTAssertTrue(keyboardSave.waitForExistence(timeout: 3), "Save is obscured and no keyboard Save is available")
            keyboardSave.tap()
        }

        let manage = app.buttons["home.property.manage.property-2"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 10), "Created non-renting property did not return to portfolio:\n\(app.debugDescription)")
        manage.tap()
        XCTAssertTrue(app.buttons["property.section.overview"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["property.section.units"].exists, "A non-renting whole-home residence should not expose unit management")
    }

    func testR8HomeTabHasOnlyMenuPropertyDeleteEntry() throws {
        let app = launchHome(language: "zh-Hans", extra: ["-uiR7BlockedPropertyDelete"])
        app.buttons["home.property.manage.property-owner"].tap()
        let home = app.buttons["property.section.home"].firstMatch
        if home.waitForExistence(timeout: 5) { home.tap() }
        XCTAssertTrue(app.buttons["property.property-menu"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["property.delete"].exists)
        XCTAssertFalse(app.buttons["propertyR7DeleteProperty"].exists)
        capture("r8-home-without-bottom-property-delete-zh")
    }

    private func openPrivateDetails(in app: XCUIApplication) {
        activateIfNeeded(app)
        let homeSection = app.buttons["property.section.home"].firstMatch
        if homeSection.waitForExistence(timeout: 2) {
            homeSection.tap()
        } else {
            let manage = app.buttons["home.property.manage.property-owner"].firstMatch
            XCTAssertTrue(manage.waitForExistence(timeout: 8), "Missing owner property management entry:\n\(app.debugDescription)")
            waitForHittable(manage, timeout: 6)
            manage.tap()
        }
        var entry = app.buttons["property.private-details-entry"].firstMatch
        if !entry.waitForExistence(timeout: 3) {
            let home = app.buttons["property.section.home"].firstMatch
            XCTAssertTrue(home.waitForExistence(timeout: 6))
            home.tap()
            entry = app.buttons["property.home-private-details-entry"].firstMatch
        }
        XCTAssertTrue(entry.waitForExistence(timeout: 8), "Missing private entry:\n\(app.debugDescription)")
        for attempt in 0..<2 {
            activateIfNeeded(app)
            reveal(entry, in: app)
            waitForHittable(entry, timeout: 6)
            entry.tap()
            let summary = app.descendants(matching: .any)["property.private-details.view.purchase-year"].firstMatch
            let editor = app.textFields["property.private-details.field.purchase-year"].firstMatch
            if summary.waitForExistence(timeout: 4) || editor.exists { return }
            XCTAssertLessThan(attempt, 1, "Private details did not open:\n\(app.debugDescription)")
        }
    }

    private func replaceText(_ element: XCUIElement, with value: String) {
        element.tap()
        element.press(forDuration: 1)
        let selectAll = XCUIApplication().menuItems["Select All"]
        if selectAll.waitForExistence(timeout: 2) {
            selectAll.tap()
        } else {
            element.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        }
        element.typeText(value)
    }

    private func deleteFromMenu(menu: XCUIElement, identifier: String, app: XCUIApplication) {
        menu.tap()
        let delete = app.buttons[identifier].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        alert.buttons["删除"].tap()
    }

    private func assertServiceValue(_ expected: String, for element: XCUIElement) {
        let predicate = NSPredicate(format: "value == %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter.wait(for: [expectation], timeout: 8)
        XCTAssertEqual(result, .completed, "Expected service value \(expected), got \(element.value ?? "<nil>")")
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication, anchor: XCUIElement? = nil, maxSwipes: Int = 10, requireHittable: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let scroll = ["property.private-details.scroll", "asset.form.scroll", "maintenance-plans.editor.scroll"]
            .map { app.scrollViews[$0].firstMatch }
            .first(where: \.exists) ?? app.scrollViews.firstMatch
        for _ in 0..<maxSwipes {
            activateIfNeeded(app)
            if element.exists && element.isHittable { return }
            if !requireHittable, element.exists, !element.frame.isEmpty,
               scroll.exists, scroll.frame.intersects(element.frame) { return }
            if app.keyboards.firstMatch.exists {
                let keyboardDone = app.buttons["property.form.keyboard-done"].firstMatch
                if keyboardDone.exists {
                    keyboardDone.tap()
                } else {
                    app.swipeDown()
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                continue
            }
            let positioningElement = (anchor?.exists == true) ? anchor! : element
            let frame = positioningElement.exists ? positioningElement.frame : .zero
            let scrollFrame = scroll.exists ? scroll.frame : app.frame
            let swipeUp: Bool
            if positioningElement.exists && !frame.isEmpty {
                if frame.midY < scrollFrame.minY + 100 {
                    swipeUp = false
                } else if frame.midY > scrollFrame.maxY - 100 {
                    swipeUp = true
                } else if frame.height < 20 {
                    swipeUp = true
                } else {
                    XCTFail("Element is visible but not hittable: frame=\(frame), scroll=\(scrollFrame)\n\(app.debugDescription)", file: file, line: line)
                    return
                }
            } else {
                swipeUp = true
            }
            if scroll.exists && scroll.isHittable {
                let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: swipeUp ? 0.72 : 0.32))
                let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: swipeUp ? 0.42 : 0.62))
                start.press(forDuration: 0.05, thenDragTo: end)
            } else if swipeUp {
                app.swipeUp()
            } else {
                app.swipeDown()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        XCTFail("Element not hittable after scrolling: \(element), exists=\(element.exists), frame=\(element.frame)\n\(app.debugDescription)", file: file, line: line)
    }

    private func activateIfNeeded(_ app: XCUIApplication) {
        if app.state != .runningForeground { app.activate() }
    }

    private func waitForHittable(_ element: XCUIElement, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && element.isEnabled && element.isHittable { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(element.exists && element.isEnabled && element.isHittable, "Element is not actionable: \(element)")
    }

    private func waitForAbsence(of element: XCUIElement) {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter.wait(for: [expectation], timeout: 8)
        XCTAssertEqual(result, .completed, "Expected element to disappear: \(element)")
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launchHome(language: String = "en", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", language == "zh-Hans" ? "zh_CN" : "en_US",
            "-uiScreen", "home",
            "-uiLanguage", language,
            "-uiTestAuth",
            "-uiResetContext"
        ] + extra
        app.launch()
        app.activate()
        return app
    }
}
