import XCTest
@testable import Aircnc

final class PropertyV2ModelTests: XCTestCase {
    private let property = "33333333-3333-4333-8333-333333333333"
    private let unit = "11111111-1111-4111-8111-111111111111"
    private let photo = "22222222-2222-4222-8222-222222222222"

    func testAssetDecodesPrivateLedgerFieldsAndOptionalPrice() throws {
        let json = """
        {"id":"a","property_id":"p","unit_id":"\(unit)","category":"water_heater",
        "brand":"Bra nd","model":"M1","serial_number":"SERIAL","purchase_price":1299.50,
        "purchase_currency":"USD","supplier_name":"","supplier_phone":"",
        "supplier_website":"","warranty_starts_on":"2026-01-01","warranty_ends_on":"2028-01-01",
        "support_phone":"","support_website":"","notes":"","archived_at":null,
        "created_at":null,"updated_at":null,"installed_on":null,"purchased_on":null}
        """
        let asset = try JSONDecoder().decode(PropertyAssetRecord.self, from: Data(json.utf8))
        XCTAssertEqual(asset.categoryValue, .waterHeater)
        XCTAssertEqual(asset.serialNumber, "SERIAL")
        XCTAssertEqual(asset.purchasePrice, Decimal(string: "1299.50"))
        XCTAssertEqual(AssetFormatting.price(asset), "1299.5 USD")
    }

    func testAssetWriteYearOnlyClearsLegacyDatesAndNormalizesExactDates() throws {
        var draft = AssetDraft(unitID: unit)
        draft.installedOn = "2020"
        draft.purchasedOn = "2019/6/18"
        draft.warrantyStartsOn = "2020"
        draft.warrantyEndsOn = "2027-06-30"
        let write = AssetWrite(propertyID: "22222222-2222-4222-8222-222222222222", draft: draft)
        let data = try JSONEncoder().encode(write)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(body["installed_year"] as? Int, 2020)
        XCTAssertEqual(body["installed_on"] as? NSNull, NSNull())
        XCTAssertEqual(body["purchased_year"] as? Int, 2019)
        XCTAssertEqual(body["purchased_on"] as? String, "2019-06-18")
        XCTAssertEqual(body["warranty_starts_year"] as? Int, 2020)
        XCTAssertEqual(body["warranty_starts_on"] as? NSNull, NSNull())
        XCTAssertEqual(body["warranty_ends_year"] as? Int, 2027)
        XCTAssertEqual(body["warranty_ends_on"] as? String, "2027-06-30")
    }

    func testPhotoPathRejectsTraversalWrongScopeAndUnexpectedExtensions() {
        let path = "\(unit)/\(photo).jpg"
        XCTAssertTrue(UnitPhotoPath.isValid(path, unitID: unit))
        XCTAssertFalse(UnitPhotoPath.isValid("\(unit)/../\(photo).jpg", unitID: unit))
        XCTAssertFalse(UnitPhotoPath.isValid("\(unit)/\(photo).svg", unitID: unit))
        XCTAssertFalse(UnitPhotoPath.isValid("\(unit)/\(photo).jpg", unitID: UUID().uuidString))
        XCTAssertEqual(UnitPhotoPath.make(propertyID: property, unitID: unit, photoID: photo, format: .webp), "\(unit)/\(photo).webp")
        XCTAssertEqual(UnitPhotoPath.make(propertyID: property, unitID: nil, photoID: photo, format: .webp), "\(property)/\(photo).webp")
        XCTAssertFalse(UnitPhotoPath.isValid("\(property)/\(photo).jpg", propertyID: property, unitID: unit))
        XCTAssertTrue(UnitPhotoPath.isValid("\(property)/\(photo).jpg", propertyID: property, unitID: nil))
    }

    func testDatesUseCalendarValidityRatherThanLenientParsing() {
        XCTAssertTrue(PropertyDate.isValid("2024-02-29"))
        XCTAssertFalse(PropertyDate.isValid("2026-02-29"))
        XCTAssertFalse(PropertyDate.isValid("2026-13-01"))
        XCTAssertFalse(PropertyDate.isValid("2026-04-31"))
        XCTAssertFalse(PropertyDate.isValid("2026-1-01"))
        XCTAssertEqual(PropertyDate.dateParts("2019")?.year, 2019)
        XCTAssertNil(PropertyDate.dateParts("2019")?.date)
        XCTAssertEqual(PropertyDate.dateParts("2019/6/18")?.date, "2019-06-18")
        XCTAssertNil(PropertyDate.dateParts("2026-02-30"))
        XCTAssertNil(PropertyDate.dateParts("June 2019"))
    }

    func testMoneyAcceptsAtMostTwoDecimalsAndDatabaseScale() {
        XCTAssertNotNil(PropertyMoney.decimal("0"))
        XCTAssertNotNil(PropertyMoney.decimal("8675309.25"))
        XCTAssertNil(PropertyMoney.decimal("1.234"))
        XCTAssertNil(PropertyMoney.decimal("-1"))
        XCTAssertNil(PropertyMoney.decimal("10000000000000"))
    }

    func testPrivateDraftRejectsRenovationBeforeConstructionAndLongNotes() {
        var draft = PrivatePropertyDraft()
        draft.yearBuilt = "2010"
        draft.renovatedYear = "2009"
        XCTAssertEqual(draft.validationError, .renovatedYear)
        draft.renovatedYear = "2024"
        XCTAssertNil(draft.validationError)
        draft.privateNote = String(repeating: "x", count: 8001)
        XCTAssertEqual(draft.validationError, .notes)
        draft.privateNote = ""

        draft.yearBuilt = "1799"
        XCTAssertEqual(draft.validationError, .yearBuilt)
        draft.yearBuilt = "2010"
        draft.purchasePrice = "1.234"
        XCTAssertEqual(draft.validationError, .price)
        draft.purchasePrice = "100"
        draft.purchaseCurrency = "US"
        XCTAssertEqual(draft.validationError, .currency)
        draft.purchaseCurrency = "USD"
        draft.lotSquareFeet = "0"
        XCTAssertEqual(draft.validationError, .lot)
        draft.lotSquareFeet = "6200"
        draft.insuranceNote = String(repeating: "i", count: 4001)
        XCTAssertEqual(draft.validationError, .insurance)
        draft.insuranceNote = ""
        draft.taxNote = String(repeating: "t", count: 4001)
        XCTAssertEqual(draft.validationError, .tax)
        draft.taxNote = ""
        XCTAssertNil(draft.validationError)
    }

    func testPrivateDraftRequiresOneMeaningfulFieldAndValidatesNewLedgerAmounts() {
        var draft = PrivatePropertyDraft()
        XCTAssertEqual(draft.validationError, .empty)
        draft.purchaseCurrency = "USD"
        XCTAssertEqual(draft.validationError, .empty)
        draft.ownershipEntity = "   \n "
        XCTAssertEqual(draft.validationError, .empty)

        draft.insuranceProvider = "State Farm"
        XCTAssertNil(draft.validationError)
        draft.insuranceCoverageAmount = "-1"
        XCTAssertEqual(draft.validationError, .coverageAmount)
        draft.insuranceCoverageAmount = "100.123"
        XCTAssertEqual(draft.validationError, .coverageAmount)
        draft.insuranceCoverageAmount = "250000"
        draft.insuranceRenewsOn = "2027-02-30"
        XCTAssertEqual(draft.validationError, .insuranceRenewal)
        draft.insuranceRenewsOn = "2027-02-28"
        draft.annualPropertyTax = "12000.50"
        draft.hoaFrequency = .monthly
        draft.hoaAmount = "0"
        draft.mortgageLender = "Example Bank"
        draft.mortgageMonthlyAmount = "3200.25"
        XCTAssertNil(draft.validationError)
    }

    func testPrivateRecordDecodesRowIDAndDefaultsLegacyMissingText() throws {
        let record = try JSONDecoder().decode(PropertyPrivateDetailsRecord.self, from: Data("""
        {"id":"private-row","property_id":"p","purchase_price":12500.5,
        "purchased_on":null,"purchase_year":2019,"lot_square_feet":6200,
        "year_built":2008,"renovated_year":2021,"updated_at":"2026-12-12T00:00:00Z"}
        """.utf8))
        XCTAssertEqual(record.id, "private-row")
        XCTAssertEqual(record.purchaseCurrency, "USD")
        XCTAssertEqual(record.purchasePrice, Decimal(string: "12500.5"))
        XCTAssertEqual(record.insuranceNote, "")
        XCTAssertEqual(record.taxNote, "")
        XCTAssertEqual(record.privateNote, "")
        XCTAssertEqual(PrivatePropertyDraft(record: record).lotSquareFeet, "6200")

        let legacy = try JSONDecoder().decode(PropertyPrivateDetailsRecord.self, from: Data("""
        {"property_id":"p","purchase_currency":"CNY","insurance_note":"i",
        "tax_note":"t","private_note":"n"}
        """.utf8))
        XCTAssertNil(legacy.id)
        XCTAssertEqual(legacy.propertyId, "p")
    }

    @MainActor
    func testPrivateDetailsSaveDeleteFailureRetryAndBusyGuards() async throws {
        let service = PrivateDetailsService(record: Self.makePrivateRecord())
        let model = PrivateDetailsViewModel(propertyID: "property-1", service: service, tokenProvider: { "token" })
        await model.load()
        XCTAssertEqual(model.mode, .viewing)
        XCTAssertFalse(model.isDirty)

        model.startEditing()
        model.draft.privateNote = "Unsaved note"
        XCTAssertTrue(model.isDirty)
        XCTAssertNil(model.draft.validationError)
        model.cancelEditing()
        XCTAssertEqual(model.mode, .viewing)
        XCTAssertEqual(model.draft.privateNote, "Original private note")

        model.startEditing()
        model.draft.purchasePrice = "not-money"
        let invalidSave = await model.save()
        XCTAssertFalse(invalidSave)
        XCTAssertNil(model.failedOperation)
        XCTAssertEqual(model.error, .invalidPrivateDetails(.price))
        XCTAssertEqual(service.saveCalls, 0)
        model.draft.purchasePrice = "865000"

        service.saveError = AircncError(.server)
        let failedSave = await model.save()
        XCTAssertFalse(failedSave)
        XCTAssertEqual(model.draft.privateNote, "Original private note")
        XCTAssertEqual(model.mode, .editing)
        XCTAssertEqual(service.saveCalls, 1)
        service.saveError = nil
        let saved = await model.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(model.mode, .viewing)
        XCTAssertEqual(model.record?.privateNote, "Original private note")
        XCTAssertEqual(service.saveCalls, 2)

        service.deleteError = AircncError(.server)
        let failedDelete = await model.delete()
        XCTAssertFalse(failedDelete)
        XCTAssertEqual(model.record?.id, "private-row")
        XCTAssertEqual(model.failedOperation, .delete)
        XCTAssertEqual(service.deleteCalls, 1)
        XCTAssertEqual(service.concurrentDeleteObserved, false)

        service.deleteError = nil
        let firstDelete = Task { await model.delete() }
        await Task.yield()
        let secondResult = await model.delete()
        let firstResult = await firstDelete.value
        XCTAssertFalse(secondResult)
        XCTAssertTrue(firstResult)
        XCTAssertEqual(service.deleteCalls, 2)
        XCTAssertFalse(service.concurrentDeleteObserved)
        XCTAssertNil(model.record)
        XCTAssertEqual(model.mode, .viewing)
        XCTAssertTrue(model.didDelete)
        XCTAssertTrue(model.draft.isEmpty)
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(service.deletedRecords.map(\.propertyId), ["property-1"])
    }

    @MainActor
    func testPrivateDetailsLoadFailureDoesNotAllowOverwriteAndCanRetry() async {
        let service = PrivateDetailsService(record: Self.makePrivateRecord())
        service.loadError = AircncError(.server)
        let model = PrivateDetailsViewModel(propertyID: "property-1", service: service, tokenProvider: { "token" })
        await model.load()
        XCTAssertFalse(model.hasLoaded)
        XCTAssertEqual(model.failedOperation, .load)
        model.startEditing()
        XCTAssertEqual(model.mode, .viewing)

        service.loadError = nil
        await model.load(force: true)
        XCTAssertTrue(model.hasLoaded)
        XCTAssertEqual(model.record?.purchaseYear, 2019)
        XCTAssertNil(model.failedOperation)
    }

    func testPrivateDetailQuickStartGroupsUseAnyMeaningfulValue() {
        var draft = PrivatePropertyDraft()
        XCTAssertEqual(draft.missingQuickStartGroups, [.purchase, .ownership, .home, .insurance, .tax, .costs])
        XCTAssertEqual(draft.populatedFieldCount, 0)

        draft.purchaseCurrency = "USD"
        draft.purchasedOn = "   "
        draft.purchaseYear = "\n"
        draft.insuranceNote = "  "
        XCTAssertEqual(draft.missingQuickStartGroups.count, 6)
        XCTAssertEqual(draft.populatedFieldCount, 0, "A currency code without an amount or date is not purchase content")

        let values: [(group: PrivateDetailGroup, keyPath: WritableKeyPath<PrivatePropertyDraft, String>)] = [
            (.purchase, \.purchaseYear),
            (.ownership, \.ownershipEntity),
            (.home, \.yearBuilt),
            (.insurance, \.insuranceRenewsOn),
            (.tax, \.taxNote),
            (.costs, \.hoaName)
        ]
        for (index, item) in values.enumerated() {
            var partial = PrivatePropertyDraft()
            partial[keyPath: item.keyPath] = index == 3 ? "2027" : "Fixture"
            XCTAssertFalse(partial.missingQuickStartGroups.contains(item.group), "Missing \(item.group) after a meaningful value")
            XCTAssertEqual(partial.missingQuickStartGroups.count, 5)
        }

        draft = PrivatePropertyDraft()
        draft.purchasePrice = "0"
        draft.ownershipType = .individual
        draft.lotSquareFeet = "0"
        draft.insuranceRenewsOn = "2027"
        draft.annualPropertyTax = "0"
        draft.hoaAmount = "0"
        draft.hoaFrequency = .monthly
        XCTAssertTrue(draft.missingQuickStartGroups.isEmpty)
        XCTAssertEqual(draft.populatedFieldCount, 7)

        draft.privateNote = "Private"
        XCTAssertTrue(draft.hasContent(in: .notes))
    }

    func testPurchaseYearDoesNotRequireExactDate() throws {
        var draft = PrivatePropertyDraft()
        draft.purchaseYear = "2019"
        XCTAssertNil(draft.validationError)
        draft.purchaseYear = "2019/6/18"
        draft.purchasedOn = ""
        XCTAssertNil(draft.validationError)
        let fullDate = try XCTUnwrap(PropertyDate.dateParts(draft.purchaseYear))
        XCTAssertEqual(fullDate.year, 2019)
        XCTAssertEqual(fullDate.date, "2019-06-18")
        draft.purchaseYear = "2019-06-18"
        XCTAssertNil(draft.validationError)
        draft.purchaseYear = "1800"
        XCTAssertNil(draft.validationError)
        draft.purchaseYear = "2201"
        XCTAssertEqual(draft.validationError, .purchasedOn)
        draft.purchaseYear = ""
        draft.purchasedOn = "not-a-date"
        draft.purchasePrice = "1"
        XCTAssertNil(draft.validationError, "The hidden legacy date must not resurrect a cleared acquisition date")

        let record = try JSONDecoder().decode(PropertyPrivateDetailsRecord.self, from: Data("""
        {"property_id":"p","purchased_on":"2018-03-02","purchase_currency":"USD",
        "insurance_note":"","tax_note":"","private_note":""}
        """.utf8))
        XCTAssertEqual(PrivatePropertyDraft(record: record).purchaseYear, "2018-03-02")
        XCTAssertEqual(PropertyDate.iso(from: PropertyDate.date(from: "2024-02-29")!), "2024-02-29")
        XCTAssertNil(PropertyDate.date(from: ""))
    }

    func testMissingDatabaseSchemaIsNotReportedAsNetworkFailure() {
        let error = AircncError(.configuration, detail: "Could not find the table public.unit_photos")
        XCTAssertEqual(PropertyWorkbenchError(error), .configuration)
        XCTAssertEqual(PropertyWorkbenchError(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "test"))), .invalidResponse)
    }

    func testWebsiteTextIsNotFormatRestrictedButLinksAreHTTPOnly() {
        XCTAssertTrue(AssetDraft.validWebsiteText("Www.samsung.com"))
        XCTAssertTrue(AssetDraft.validWebsiteText("javascript:alert(1)"))
        var draft = AssetDraft(unitID: unit)
        draft.supplierWebsite = "Www.samsung.com"
        XCTAssertNil(draft.validationError)
        XCTAssertEqual(AssetDraft.openableWebsiteURL("Www.samsung.com")?.absoluteString, "https://Www.samsung.com")
        XCTAssertEqual(AssetDraft.openableWebsiteURL(" http://support.example/path ")?.scheme, "http")
        XCTAssertNil(AssetDraft.openableWebsiteURL("javascript:alert(1)"))
        XCTAssertNil(AssetDraft.openableWebsiteURL("file:///etc/passwd"))
        XCTAssertNil(AssetDraft.openableWebsiteURL("https://"))
        XCTAssertEqual(AssetFormatting.dialURL("+1 (555) 010-2000")?.absoluteString, "tel:+15550102000")
    }

    func testWarrantyStatesBoundaries() throws {
        var asset = try JSONDecoder().decode(PropertyAssetRecord.self, from: Data("""
        {"id":"a","property_id":"p","unit_id":"\(unit)","category":"appliance","brand":"","model":"",
        "serial_number":"","purchase_currency":"USD","supplier_name":"","supplier_phone":"",
        "supplier_website":"","support_phone":"","support_website":"","notes":""}
        """.utf8))
        let now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 UTC
        asset.warrantyStartsOn = "2026-01-01"
        asset.warrantyEndsOn = "2026-01-01"
        XCTAssertEqual(AssetFormatting.warrantyState(asset, now: now), .active)
        asset.warrantyEndsOn = "2025-12-31"
        XCTAssertEqual(AssetFormatting.warrantyState(asset, now: now), .expired)
        asset.warrantyStartsOn = "2026-02-01"
        asset.warrantyEndsOn = "2027-02-01"
        XCTAssertEqual(AssetFormatting.warrantyState(asset, now: now), .upcoming)

        asset.warrantyStartsOn = nil
        asset.warrantyStartsYear = nil
        asset.warrantyEndsOn = "2026"
        asset.warrantyEndsYear = 2026
        XCTAssertEqual(AssetFormatting.warrantyState(asset, now: now), .uncertain)
        asset.warrantyEndsOn = "2025"
        asset.warrantyEndsYear = 2025
        XCTAssertEqual(AssetFormatting.warrantyState(asset, now: now), .expired)
        asset.warrantyEndsOn = "2027"
        asset.warrantyEndsYear = 2027
        XCTAssertEqual(AssetFormatting.warrantyState(asset, now: now), .active)
    }

    func testPhotoCaptionAndSortBounds() {
        var draft = UnitPhotoEditDraft(caption: "", sortOrder: 0, sharedWithTenants: false)
        XCTAssertNil(draft.validationError)
        draft.caption = String(repeating: "照", count: 241)
        XCTAssertEqual(draft.validationError, .caption)
        draft.caption = "Kitchen"
        draft.sortOrder = -1
        XCTAssertEqual(draft.validationError, .sortOrder)
    }

    func testCoverSelectionPrefersActiveCoverThenFirstActivePhoto() {
        let first = makePhoto(id: "first", sortOrder: 0)
        let second = makePhoto(id: "second", sortOrder: 2, isCover: true)
        let archivedCover = makePhoto(id: "archived", sortOrder: -1, isCover: true, archivedAt: "2026-01-01")

        XCTAssertEqual(UnitPhotoCover.selection(from: [first, second, archivedCover])?.id, "second")
        XCTAssertEqual(UnitPhotoCover.selection(from: [first, archivedCover])?.id, "first")
        XCTAssertNil(UnitPhotoCover.selection(from: [archivedCover]))
    }

    @MainActor
    func testDeleteRemovesPhotoAndCleansPrivateObjectAfterDatabaseSuccess() async throws {
        let service = PhotoDeleteService(rows: [
            makePhoto(id: "first", sortOrder: 0),
            makePhoto(id: "cover", sortOrder: 1, isCover: true)
        ])
        let model = UnitPhotosModel(propertyID: "property", unitID: unit, unitPropertyID: "property", service: service, tokenProvider: { "token" })
        await model.load()
        let notification = XCTNSNotificationExpectation(name: .propertyPhotosDidChange)

        let didDelete = await model.delete(service.rows[1])

        XCTAssertTrue(didDelete)
        XCTAssertEqual(service.deletedPhotoIDs, ["cover"])
        XCTAssertEqual(service.deletedObjectIDs, ["cover"])
        XCTAssertEqual(model.photos.map(\.id), ["first"])
        XCTAssertEqual(model.coverPhoto?.id, "first")
        XCTAssertNil(model.error)
        wait(for: [notification], timeout: 1)
    }

    @MainActor
    func testDeleteFailureKeepsPhotoAndDoesNotDeleteStorage() async {
        let photo = makePhoto(id: "photo")
        let service = PhotoDeleteService(rows: [photo])
        service.deleteError = PhotoDeleteTestError.forbidden
        let model = UnitPhotosModel(propertyID: "property", unitID: unit, unitPropertyID: "property", service: service, tokenProvider: { "token" })
        await model.load()

        let didDelete = await model.delete(photo)

        XCTAssertFalse(didDelete)
        XCTAssertEqual(model.photos.map(\.id), ["photo"])
        XCTAssertNotNil(model.error)
        XCTAssertTrue(service.deletedPhotoIDs.isEmpty)
        XCTAssertTrue(service.deletedObjectIDs.isEmpty)
    }

    @MainActor
    func testArchivedPhotoCanBeDeleted() async {
        let archived = makePhoto(id: "archived", archivedAt: "2026-01-01")
        let service = PhotoDeleteService(rows: [archived])
        let model = UnitPhotosModel(propertyID: "property", unitID: unit, unitPropertyID: "property", service: service, tokenProvider: { "token" })
        await model.load()

        let didDelete = await model.delete(archived)

        XCTAssertTrue(didDelete)
        XCTAssertTrue(model.archivedPhotos.isEmpty)
        XCTAssertTrue(service.deletedPhotoIDs.contains("archived"))
    }

    @MainActor
    func testDeleteRejectsPhotoOutsideModelScope() async {
        let photo = makePhoto(id: "other", propertyID: "other-property")
        let service = PhotoDeleteService(rows: [photo])
        let model = UnitPhotosModel(propertyID: "property", unitID: unit, unitPropertyID: "property", service: service, tokenProvider: { "token" })

        let didDelete = await model.delete(photo)

        XCTAssertFalse(didDelete)
        XCTAssertTrue(service.deletedPhotoIDs.isEmpty)
        XCTAssertTrue(service.deletedObjectIDs.isEmpty)
    }

    @MainActor
    func testMismatchedUnitPropertyCannotLoadOrDeleteAnotherPropertysPhoto() async {
        let oldPhoto = makePhoto(id: "old-property-photo", propertyID: "old-property")
        let service = PhotoDeleteService(rows: [oldPhoto])
        let model = UnitPhotosModel(
            propertyID: "new-property",
            unitID: unit,
            unitPropertyID: "old-property",
            service: service,
            tokenProvider: { "token" }
        )

        await model.load()
        let didDelete = await model.delete(oldPhoto)

        XCTAssertFalse(didDelete)
        XCTAssertTrue(model.photos.isEmpty)
        XCTAssertEqual(model.error, .scope)
        XCTAssertTrue(service.deletedPhotoIDs.isEmpty)
        XCTAssertTrue(service.deletedObjectIDs.isEmpty)
    }

    @MainActor
    func testUnexpectedPhotoRowFromAnotherPropertyIsNotDisplayedOrDeletable() async {
        let foreignPhoto = makePhoto(id: "foreign-photo", propertyID: "other-property")
        let service = PhotoDeleteService(rows: [foreignPhoto])
        let model = UnitPhotosModel(
            propertyID: "property",
            unitID: unit,
            unitPropertyID: "property",
            service: service,
            tokenProvider: { "token" }
        )

        await model.load()
        let didDelete = await model.delete(foreignPhoto)

        XCTAssertFalse(didDelete)
        XCTAssertTrue(model.photos.isEmpty)
        XCTAssertEqual(model.error, .scope)
        XCTAssertTrue(service.deletedPhotoIDs.isEmpty)
        XCTAssertTrue(service.deletedObjectIDs.isEmpty)
    }

    @MainActor
    func testStorageCleanupFailureDoesNotUndoSuccessfulDatabaseDeletion() async {
        let photo = makePhoto(id: "photo")
        let service = PhotoDeleteService(rows: [photo])
        service.objectCleanupError = PhotoDeleteTestError.cleanupFailed
        let model = UnitPhotosModel(propertyID: "property", unitID: unit, unitPropertyID: "property", service: service, tokenProvider: { "token" })
        await model.load()

        let didDelete = await model.delete(photo)

        XCTAssertTrue(didDelete)
        XCTAssertTrue(model.photos.isEmpty)
        XCTAssertNil(model.error)
        XCTAssertEqual(service.deletedPhotoIDs, ["photo"])
        XCTAssertEqual(service.deletedObjectIDs, ["photo"])
    }

    // MARK: Permanent asset deletion

    @MainActor
    func testAssetCreateValidatesSelectedUnitInProperty() async {
        let service = PhotoDeleteService()
        let fixtureUnitID = unit
        let model = PropertyAssetsModel(
            propertyID: "property",
            units: [makeUnit(id: fixtureUnitID)],
            service: service,
            tokenProvider: { "token" }
        )

        let foreignUnitID = "33333333-3333-4333-8333-333333333333"
        for invalidUnitID in ["", foreignUnitID] {
            let draft = AssetDraft(unitID: invalidUnitID)
            let didCreate = await model.create(draft)
            XCTAssertFalse(didCreate)
            XCTAssertEqual(model.validationError, .scope)
        }
        XCTAssertEqual(service.createAssetCallCount, 0)

        let draft = AssetDraft(unitID: fixtureUnitID)
        let didAttemptCreate = await model.create(draft)
        XCTAssertFalse(didAttemptCreate, "The test service deliberately fails the network write")
        XCTAssertNil(model.validationError, "A valid unit belonging to the property must pass scope validation")
        XCTAssertEqual(service.createAssetCallCount, 1)
    }

    @MainActor
    func testAssetCreateAndUpdateUpsertReturnedRecords() async throws {
        let existing = try makeAsset(id: "asset-existing")
        let created = try makeAsset(id: "asset-created")
        var updated = try makeAsset(id: "asset-existing")
        updated.brand = "Updated brand"
        let service = PhotoDeleteService(assets: [existing])
        service.createdAsset = created
        service.updatedAsset = updated
        let model = PropertyAssetsModel(
            propertyID: "property",
            units: [makeUnit(id: unit)],
            service: service,
            tokenProvider: { "token" }
        )
        await model.load()
        let draft = AssetDraft(unitID: unit)

        let didCreate = await model.create(draft)
        XCTAssertTrue(didCreate)
        XCTAssertEqual(service.createAssetCallCount, 1)
        XCTAssertTrue(model.assets.contains(where: { $0.id == "asset-created" }))

        let didUpdate = await model.update(existing, draft: draft)
        XCTAssertTrue(didUpdate)
        XCTAssertEqual(service.updatedAssetCallIDs, ["asset-existing"])
        XCTAssertEqual(model.assets.first(where: { $0.id == "asset-existing" })?.brand, "Updated brand")
        XCTAssertEqual(model.assets.count, 2)
        XCTAssertNil(model.error)
        XCTAssertNil(model.validationError)
    }

    @MainActor
    func testDeleteAssetRemovesRowAfterSuccessAndCallsServiceOnce() async throws {
        let target = try makeAsset(id: "asset-delete")
        let kept = try makeAsset(id: "asset-kept")
        let service = PhotoDeleteService(assets: [target, kept])
        let model = PropertyAssetsModel(
            propertyID: "property",
            units: [makeUnit()],
            service: service,
            tokenProvider: { "token" }
        )
        await model.load()
        XCTAssertEqual(model.assets.map(\.id), ["asset-delete", "asset-kept"])

        let didDelete = await model.delete(target)

        XCTAssertTrue(didDelete)
        XCTAssertEqual(model.assets.map(\.id), ["asset-kept"])
        XCTAssertEqual(service.deleteAssetCallIDs, ["asset-delete"])
        XCTAssertNil(model.error)
        XCTAssertFalse(model.isSaving)
    }

    @MainActor
    func testDeleteAssetFailureKeepsRowAndSetsError() async throws {
        let target = try makeAsset(id: "asset-delete")
        let service = PhotoDeleteService(assets: [target])
        let model = PropertyAssetsModel(
            propertyID: "property",
            units: [makeUnit()],
            service: service,
            tokenProvider: { "token" }
        )
        await model.load()
        service.assetDeleteError = PhotoDeleteTestError.forbidden

        let didDelete = await model.delete(target)

        XCTAssertFalse(didDelete)
        XCTAssertEqual(model.assets.map(\.id), ["asset-delete"])
        XCTAssertEqual(service.deleteAssetCallIDs, ["asset-delete"])
        XCTAssertNotNil(model.error)
        XCTAssertFalse(model.isSaving)
    }

    @MainActor
    func testDeleteAssetIgnoresSecondSubmitWhileDeleting() async throws {
        let target = try makeAsset(id: "asset-delete")
        let gate = AssetDeleteGate()
        let service = PhotoDeleteService(assets: [target], assetDeleteGate: gate)
        let model = PropertyAssetsModel(
            propertyID: "property",
            units: [makeUnit()],
            service: service,
            tokenProvider: { "token" }
        )
        await model.load()

        async let first = model.delete(target)
        await gate.waitUntilStarted()
        let second = await model.delete(target)
        XCTAssertFalse(second)
        XCTAssertEqual(service.deleteAssetCallIDs, ["asset-delete"])
        await gate.release()
        let firstResult = await first

        XCTAssertTrue(firstResult)
        XCTAssertTrue(model.assets.isEmpty)
        XCTAssertFalse(model.isSaving)
    }

    @MainActor
    func testDeleteAssetFromAnotherPropertyDoesNotCallService() async throws {
        let foreign = try makeAsset(id: "asset-foreign", propertyID: "other-property")
        let service = PhotoDeleteService(assets: [foreign])
        let model = PropertyAssetsModel(
            propertyID: "property",
            units: [makeUnit()],
            service: service,
            tokenProvider: { "token" }
        )

        let didDelete = await model.delete(foreign)

        XCTAssertFalse(didDelete)
        XCTAssertTrue(model.assets.isEmpty)
        XCTAssertTrue(service.deleteAssetCallIDs.isEmpty)
        XCTAssertFalse(model.isSaving)
    }

    @MainActor
    func testAssetScopeFiltersSeparatePublicUnitsAndExplicitAll() async throws {
        let unitB = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        let publicAsset = try makeAsset(id: "asset-public", unitID: nil)
        let unitAAsset = try makeAsset(id: "asset-a", unitID: unit)
        let unitBAsset = try makeAsset(id: "asset-b", unitID: unitB)
        let service = PhotoDeleteService(assets: [publicAsset, unitAAsset, unitBAsset])
        let model = PropertyAssetsModel(
            propertyID: "property",
            units: [makeUnit(), makeUnit(id: unitB)],
            initialScope: .propertyAll,
            service: service,
            tokenProvider: { "token" }
        )

        await model.load()
        XCTAssertEqual(service.assetLoadScopes, [.propertyAll])
        XCTAssertEqual(Set(model.filteredAssets.map(\.id)), ["asset-public", "asset-a", "asset-b"])

        model.scopeFilter = .publicArea
        XCTAssertEqual(model.filteredAssets.map(\.id), ["asset-public"])
        XCTAssertEqual(model.newAssetUnitID, nil)

        model.scopeFilter = .unit(unit)
        XCTAssertEqual(model.filteredAssets.map(\.id), ["asset-a"])
        XCTAssertEqual(model.newAssetUnitID, unit)

        model.scopeFilter = .unit(unitB)
        XCTAssertEqual(model.filteredAssets.map(\.id), ["asset-b"])

        model.scopeFilter = .all
        XCTAssertEqual(model.newAssetUnitID, nil)
        XCTAssertEqual(model.filteredAssets.count, 3)
    }

    @MainActor
    func testWholeHomeAssetsNeverExposeUnitScopeAndRejectForeignUnitRows() async throws {
        let publicAsset = try makeAsset(id: "asset-public", unitID: nil)
        let service = PhotoDeleteService(assets: [publicAsset])
        let model = PropertyAssetsModel(
            propertyID: "property",
            units: [],
            service: service,
            tokenProvider: { "token" }
        )
        await model.load()
        XCTAssertEqual(model.scopeFilter, .publicArea)
        XCTAssertEqual(model.contentScope, .propertyPublic)
        XCTAssertEqual(model.filteredAssets.map(\.id), ["asset-public"])

        let foreignUnitAsset = try makeAsset(id: "asset-forged", unitID: unit)
        let foreignService = PhotoDeleteService(assets: [foreignUnitAsset])
        let rejectingModel = PropertyAssetsModel(
            propertyID: "property", units: [], service: foreignService, tokenProvider: { "token" }
        )
        await rejectingModel.load()
        XCTAssertNotNil(rejectingModel.error)
        XCTAssertTrue(rejectingModel.assets.isEmpty)
    }

    private func makeAsset(id: String, propertyID: String = "property", unitID: String? = "11111111-1111-4111-8111-111111111111") throws -> PropertyAssetRecord {
        let unitJSON = unitID.map { "\"\($0)\"" } ?? "null"
        let json = """
        {"id":"\(id)","property_id":"\(propertyID)","unit_id":\(unitJSON),
        "category":"hvac","brand":"","model":"","serial_number":"",
        "purchase_currency":"USD","supplier_name":"","supplier_phone":"",
        "supplier_website":"","support_phone":"","support_website":"","notes":""}
        """
        return try JSONDecoder().decode(PropertyAssetRecord.self, from: Data(json.utf8))
    }

    private static func makePrivateRecord(propertyID: String = "property-1") -> PropertyPrivateDetailsRecord {
        PropertyPrivateDetailsRecord(
            id: "private-row", propertyId: propertyID,
            yearBuilt: 2008, renovatedYear: 2021, purchasedOn: "2019-06-18",
            purchaseYear: 2019, purchasePrice: Decimal(string: "865000"),
            purchaseCurrency: "USD", lotSquareFeet: 6200,
            insuranceNote: "Insurance", taxNote: "Tax",
            privateNote: "Original private note", updatedAt: nil
        )
    }

    private func makeUnit(propertyID: String = "property", id: String? = nil) -> UnitRecord {
        UnitRecord(
            id: id ?? unit, propertyId: propertyID, name: "Main",
            bedrooms: nil, bathrooms: nil, squareFeet: nil,
            status: "available", archivedAt: nil
        )
    }

    private func makePhoto(
        id: String,
        propertyID: String = "property",
        sortOrder: Int = 0,
        isCover: Bool = false,
        archivedAt: String? = nil
    ) -> UnitPhotoRecord {
        UnitPhotoRecord(
            id: id, propertyId: propertyID, unitId: unit,
            storagePath: "\(unit)/\(id).jpg", caption: "", sortOrder: sortOrder,
            isCover: isCover, sharedWithTenants: false, width: 100, height: 100,
            sizeBytes: 100, archivedAt: archivedAt, createdAt: "2026-01-01", updatedAt: nil
        )
    }
}

private enum PhotoDeleteTestError: Error {
    case forbidden, cleanupFailed
}

@MainActor
private final class PrivateDetailsService: PropertyV2DataServicing {
    var record: PropertyPrivateDetailsRecord?
    var loadError: Error?
    var saveError: Error?
    var deleteError: Error?
    private(set) var saveCalls = 0
    private(set) var deleteCalls = 0
    private(set) var deletedRecords: [PropertyPrivateDetailsRecord] = []
    private(set) var concurrentDeleteObserved = false
    private var deleteInProgress = false

    init(record: PropertyPrivateDetailsRecord?) {
        self.record = record
    }

    func loadPrivateDetails(propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord? {
        if let loadError { throw loadError }
        return record
    }

    func savePrivateDetails(_ draft: PrivatePropertyDraft, propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord {
        saveCalls += 1
        if let saveError { throw saveError }
        let saved = PropertyPrivateDetailsRecord(
            id: record?.id ?? "private-row", propertyId: propertyID,
            yearBuilt: Int(draft.yearBuilt), renovatedYear: Int(draft.renovatedYear),
            purchasedOn: draft.purchasedOn.nilIfEmpty, purchaseYear: Int(draft.purchaseYear),
            purchasePrice: draft.purchasePrice.isEmpty ? nil : Decimal(string: draft.purchasePrice),
            purchaseCurrency: draft.purchaseCurrency, lotSquareFeet: Int(draft.lotSquareFeet),
            insuranceNote: draft.insuranceNote, taxNote: draft.taxNote,
            privateNote: draft.privateNote, updatedAt: nil
        )
        record = saved
        return saved
    }

    func loadPhotos(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [UnitPhotoRecord] { [] }
    func deletePhoto(_ photo: UnitPhotoRecord, propertyID: String, unitID: String?, accessToken: String) async throws {}
    func deletePhotoObject(propertyID: String, unitID: String?, photoID: String, format: UnitPhotoFormat, accessToken: String) async throws {}
    func loadAssets(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [PropertyAssetRecord] { [] }
    func deleteAsset(_ asset: PropertyAssetRecord, accessToken: String) async throws {}

    func deletePrivateDetails(_ record: PropertyPrivateDetailsRecord, accessToken: String) async throws {
        deleteCalls += 1
        if deleteInProgress { concurrentDeleteObserved = true }
        deleteInProgress = true
        try await Task.sleep(nanoseconds: 20_000_000)
        defer { deleteInProgress = false }
        if let deleteError { throw deleteError }
        deletedRecords.append(record)
        self.record = nil
    }
}

private final class PhotoDeleteService: PropertyV2DataServicing {
    var rows: [UnitPhotoRecord]
    var assets: [PropertyAssetRecord]
    var deleteError: Error?
    var assetDeleteError: Error?
    var objectCleanupError: Error?
    private(set) var deletedPhotoIDs: [String] = []
    private(set) var deletedObjectIDs: [String] = []
    private(set) var deleteAssetCallIDs: [String] = []
    private(set) var createAssetCallCount = 0
    private(set) var updatedAssetCallIDs: [String] = []
    private(set) var assetLoadScopes: [PropertyContentScope] = []
    var createdAsset: PropertyAssetRecord?
    var updatedAsset: PropertyAssetRecord?

    private let assetDeleteGate: AssetDeleteGate?

    init(rows: [UnitPhotoRecord] = [], assets: [PropertyAssetRecord] = [], assetDeleteGate: AssetDeleteGate? = nil) {
        self.rows = rows
        self.assets = assets
        self.assetDeleteGate = assetDeleteGate
    }

    func loadPhotos(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [UnitPhotoRecord] {
        rows.filter { $0.propertyId == propertyID && scope.matches(propertyID: propertyID, unitID: $0.unitId) }
    }

    func deletePhoto(_ photo: UnitPhotoRecord, propertyID: String, unitID: String?, accessToken: String) async throws {
        guard photo.propertyId == propertyID, photo.unitId == unitID else {
            throw PropertyWorkbenchError.scope
        }
        if let deleteError { throw deleteError }
        deletedPhotoIDs.append(photo.id)
        rows.removeAll { $0.id == photo.id }
    }

    func deletePhotoObject(propertyID: String, unitID: String?, photoID: String, format: UnitPhotoFormat, accessToken: String) async throws {
        deletedObjectIDs.append(photoID)
        if let objectCleanupError { throw objectCleanupError }
    }

    func loadAssets(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [PropertyAssetRecord] {
        assetLoadScopes.append(scope)
        return assets.filter { $0.propertyId == propertyID && scope.matches(propertyID: propertyID, unitID: $0.unitId) }
    }

    func deleteAsset(_ asset: PropertyAssetRecord, accessToken: String) async throws {
        deleteAssetCallIDs.append(asset.id)
        if let assetDeleteGate { await assetDeleteGate.waitForRelease() }
        if let assetDeleteError { throw assetDeleteError }
        assets.removeAll { $0.id == asset.id }
    }

    func createAsset(propertyID: String, draft: AssetDraft, accessToken: String) async throws -> PropertyAssetRecord {
        createAssetCallCount += 1
        guard let createdAsset else { throw PhotoDeleteTestError.forbidden }
        assets.append(createdAsset)
        return createdAsset
    }

    func updateAsset(_ asset: PropertyAssetRecord, draft: AssetDraft, archived: Bool?, accessToken: String) async throws -> PropertyAssetRecord {
        updatedAssetCallIDs.append(asset.id)
        guard let updatedAsset else { throw PhotoDeleteTestError.forbidden }
        if let index = assets.firstIndex(where: { $0.id == asset.id }) { assets[index] = updatedAsset }
        return updatedAsset
    }
}

private actor AssetDeleteGate {
    private var didStart = false
    private var started: CheckedContinuation<Void, Never>?
    private var released = false
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func waitUntilStarted() async {
        if didStart { return }
        await withCheckedContinuation { started = $0 }
    }

    func markStarted() {
        didStart = true
        started?.resume()
        started = nil
    }

    func waitForRelease() async {
        markStarted()
        guard !released else { return }
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func release() {
        released = true
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private extension PropertyV2DataServicing {
    func registerPhoto(_ photo: UnitPhotoRecord, accessToken: String) async throws -> UnitPhotoRecord {
        throw PhotoDeleteTestError.forbidden
    }

    func updatePhoto(_ photo: UnitPhotoRecord, caption: String, sortOrder: Int, sharedWithTenants: Bool?, isCover: Bool?, archived: Bool?, accessToken: String) async throws -> UnitPhotoRecord {
        throw PhotoDeleteTestError.forbidden
    }

    func uploadPhotoObject(propertyID: String, unitID: String?, photoID: String, data: Data, format: UnitPhotoFormat, retry: Bool, accessToken: String) async throws {
        throw PhotoDeleteTestError.forbidden
    }

    func downloadPhotoData(bucket: String, storagePath: String, namespaceID: String, accessToken: String) async throws -> Data {
        throw PhotoDeleteTestError.forbidden
    }

    func loadPrivateDetails(propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord? { nil }

    func savePrivateDetails(_ draft: PrivatePropertyDraft, propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord {
        throw PhotoDeleteTestError.forbidden
    }

    func deletePrivateDetails(_ record: PropertyPrivateDetailsRecord, accessToken: String) async throws {
        throw PhotoDeleteTestError.forbidden
    }

    func createAsset(propertyID: String, draft: AssetDraft, accessToken: String) async throws -> PropertyAssetRecord {
        throw PhotoDeleteTestError.forbidden
    }

    func updateAsset(_ asset: PropertyAssetRecord, draft: AssetDraft, archived: Bool?, accessToken: String) async throws -> PropertyAssetRecord {
        throw PhotoDeleteTestError.forbidden
    }
}

final class PropertyPhotoDeleteAPITests: XCTestCase {
    override func setUp() {
        super.setUp()
        PhotoDeleteHTTPStub.reset()
    }

    override func tearDown() {
        PhotoDeleteHTTPStub.reset()
        super.tearDown()
    }

    func testDeleteBuildsScopedPostgRESTRequestAndRequiresReturnedRow() async throws {
        let photo = makeAPIPhoto()
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = try JSONEncoder().encode([photo])
            return (response, data)
        }
        let client = try makeClient()

        try await client.deletePhoto(photo, propertyID: photo.propertyId, unitID: photo.unitId, accessToken: "token")

        let request = try XCTUnwrap(PhotoDeleteHTTPStub.requests.first)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/rest/v1/unit_photos")
        XCTAssertFalse(request.url?.absoluteString.contains("%3F") ?? true)
        let query = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) }), [
            "id": "eq.22222222-2222-4222-8222-222222222222",
            "property_id": "eq.33333333-3333-4333-8333-333333333333",
            "unit_id": "eq.11111111-1111-4111-8111-111111111111"
        ])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "return=representation")
    }

    func testDeletePublicPhotoUsesNullUnitAndPropertyNamespace() async throws {
        let photo = makeAPIPhoto(unitID: nil)
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, try JSONEncoder().encode([photo]))
        }
        let client = try makeClient()

        try await client.deletePhoto(photo, propertyID: photo.propertyId, unitID: nil, accessToken: "token")

        let request = try XCTUnwrap(PhotoDeleteHTTPStub.requests.first)
        let query = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first(where: { $0.name == "unit_id" })?.value, "is.null")
        XCTAssertTrue(photo.storagePath.hasPrefix("\(photo.propertyId)/"))
    }

    func testMaintenancePlanListDistinguishesPublicUnitAndAllPropertyScopes() async throws {
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("[]".utf8))
        }
        let client = try makeClient()
        let property = "33333333-3333-4333-8333-333333333333"
        let unit = "11111111-1111-4111-8111-111111111111"

        _ = try await client.listPlans(propertyId: property, unitId: nil, includeAllUnits: false, accessToken: "token")
        _ = try await client.listPlans(propertyId: property, unitId: unit, includeAllUnits: false, accessToken: "token")
        _ = try await client.listPlans(propertyId: property, unitId: nil, includeAllUnits: true, accessToken: "token")

        let requests = PhotoDeleteHTTPStub.requests
        XCTAssertEqual(requests.count, 3)
        let queries = try requests.map { request -> [String: String?] in
            let items = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
            return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
        }
        XCTAssertEqual(queries[0]["property_id"], "eq.\(property)")
        XCTAssertEqual(queries[0]["unit_id"], "is.null")
        XCTAssertEqual(queries[1]["unit_id"], "eq.\(unit)")
        XCTAssertNil(queries[2]["unit_id"] ?? nil)
    }

    func testMaintenancePlanRejectsBlankScopeWithoutHTTPRequest() async throws {
        let client = try makeClient()
        do {
            _ = try await client.listPlans(propertyId: "33333333-3333-4333-8333-333333333333", unitId: " ", includeAllUnits: false, accessToken: "token")
            XCTFail("Expected invalid scope")
        } catch let error as MaintenancePlanError {
            XCTAssertEqual(error, .invalidScope)
        }
        XCTAssertTrue(PhotoDeleteHTTPStub.requests.isEmpty)
    }

    func testEmptyDeleteRepresentationIsNotSuccess() async throws {
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("[]".utf8))
        }
        let client = try makeClient()

        do {
            let photo = makeAPIPhoto()
            try await client.deletePhoto(photo, propertyID: photo.propertyId, unitID: photo.unitId, accessToken: "token")
            XCTFail("An empty DELETE result must not be reported as success")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
    }

    func testDeleteRejectsCallerScopeThatDiffersFromPhotoBeforeSendingRequest() async throws {
        let photo = makeAPIPhoto()
        let client = try makeClient()

        do {
            try await client.deletePhoto(
                photo,
                propertyID: "another-property",
                unitID: photo.unitId,
                accessToken: "token"
            )
            XCTFail("Cross-property delete must be rejected locally")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
        XCTAssertTrue(PhotoDeleteHTTPStub.requests.isEmpty)
    }

    func testDeletePermissionErrorIsForbiddenNotMissingConfiguration() async throws {
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"code":"42501","message":"permission denied for table unit_photos"}"#.utf8))
        }
        let client = try makeClient()

        do {
            let photo = makeAPIPhoto()
            try await client.deletePhoto(photo, propertyID: photo.propertyId, unitID: photo.unitId, accessToken: "token")
            XCTFail("Expected permission error")
        } catch let error as AircncError {
            XCTAssertEqual(error.kind, .forbidden)
        }
    }

    func testDeletePrivateDetailsBuildsScopedRequestAndRequiresExactlyOneRow() async throws {
        let record = makeAPIPrivateRecord()
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, try JSONEncoder().encode([record]))
        }
        let client = try makeClient()

        try await client.deletePrivateDetails(record, accessToken: "token")

        let request = try XCTUnwrap(PhotoDeleteHTTPStub.requests.first)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/rest/v1/property_private_details")
        let query = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) }), [
            "id": "eq.private-row",
            "property_id": "eq.property-1"
        ])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "return=representation")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
    }

    func testDeletePrivateDetailsRejectsEmptyMultipleAndMismatchedRepresentations() async throws {
        let record = makeAPIPrivateRecord()
        let otherID = makeAPIPrivateRecord(id: "private-other")
        let otherProperty = makeAPIPrivateRecord(propertyID: "property-other")
        let encoder = JSONEncoder()
        let cases: [(String, Data)] = [
            ("empty", Data("[]".utf8)),
            ("multiple", try encoder.encode([record, record])),
            ("wrong ID", try encoder.encode([otherID])),
            ("wrong property", try encoder.encode([otherProperty]))
        ]
        let client = try makeClient()

        for (name, representation) in cases {
            PhotoDeleteHTTPStub.handler = { request in
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, representation)
            }
            do {
                try await client.deletePrivateDetails(record, accessToken: "token")
                XCTFail("Expected \(name) representation to be rejected")
            } catch let error as PropertyWorkbenchError {
                XCTAssertEqual(error, .scope, name)
            } catch {
                XCTFail("Unexpected error for \(name): \(error)")
            }
        }
    }

    func testDeletePrivateDetailsWithoutRowIDIsRejectedBeforeRequest() async throws {
        let record = makeAPIPrivateRecord(id: nil)
        let client = try makeClient()
        do {
            try await client.deletePrivateDetails(record, accessToken: "token")
            XCTFail("Expected missing row ID to be rejected")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
        XCTAssertTrue(PhotoDeleteHTTPStub.requests.isEmpty)
    }

    func testDeletePrivateDetailsNon2xxAndInvalidIdentifierAreRejected() async throws {
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"code":"42501","message":"permission denied for table property_private_details"}"#.utf8))
        }
        let client = try makeClient()
        do {
            try await client.deletePrivateDetails(makeAPIPrivateRecord(), accessToken: "token")
            XCTFail("Expected permission error")
        } catch let error as AircncError {
            XCTAssertEqual(error.kind, .forbidden)
        }

        let invalid = makeAPIPrivateRecord(propertyID: "../other")
        do {
            try await client.deletePrivateDetails(invalid, accessToken: "token")
            XCTFail("Expected invalid scope to be rejected")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
        XCTAssertEqual(PhotoDeleteHTTPStub.requests.count, 1)
    }

    func testDeleteAssetBuildsScopedRequestAndChecksReturnedRow() async throws {
        let asset = try makeAPIAsset()
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, try JSONEncoder().encode([asset]))
        }
        let client = try makeClient()

        try await client.deleteAsset(asset, accessToken: "token")

        let request = try XCTUnwrap(PhotoDeleteHTTPStub.requests.first)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/rest/v1/property_assets")
        let query = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) }), [
            "id": "eq.asset-1",
            "property_id": "eq.property-1",
            "unit_id": "eq.11111111-1111-4111-8111-111111111111"
        ])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "return=representation")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
    }

    func testDeleteAssetRejectsEmptyMultipleAndMismatchedRepresentations() async throws {
        let asset = try makeAPIAsset()
        let otherID = try makeAPIAsset(id: "asset-other")
        let otherProperty = try makeAPIAsset(propertyID: "property-other")
        let otherUnit = try makeAPIAsset(unitID: "22222222-2222-4222-8222-222222222222")
        let encoder = JSONEncoder()
        let cases: [(String, Data)] = [
            ("empty", Data("[]".utf8)),
            ("multiple", try encoder.encode([asset, asset])),
            ("wrong ID", try encoder.encode([otherID])),
            ("wrong property", try encoder.encode([otherProperty])),
            ("wrong unit", try encoder.encode([otherUnit]))
        ]
        let client = try makeClient()

        for (name, representation) in cases {
            PhotoDeleteHTTPStub.handler = { request in
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, representation)
            }
            do {
                try await client.deleteAsset(asset, accessToken: "token")
                XCTFail("Expected \(name) representation to be rejected")
            } catch let error as PropertyWorkbenchError {
                XCTAssertEqual(error, .scope, name)
            } catch {
                XCTFail("Unexpected error for \(name): \(error)")
            }
        }
    }

    func testDeleteAssetNon2xxIsRejected() async throws {
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"code":"42501","message":"permission denied for table property_assets"}"#.utf8))
        }
        let client = try makeClient()

        do {
            try await client.deleteAsset(try makeAPIAsset(), accessToken: "token")
            XCTFail("Expected permission error")
        } catch let error as AircncError {
            XCTAssertEqual(error.kind, .forbidden)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testAssetListDistinguishesPublicUnitAndExplicitAll() async throws {
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("[]".utf8))
        }
        let client = try makeClient()
        let property = "property-1"
        let unit = "11111111-1111-4111-8111-111111111111"

        _ = try await client.loadAssets(propertyID: property, scope: .propertyPublic, accessToken: "token")
        _ = try await client.loadAssets(propertyID: property, scope: .unit(unit), accessToken: "token")
        _ = try await client.loadAssets(propertyID: property, scope: .propertyAll, accessToken: "token")

        let requests = PhotoDeleteHTTPStub.requests
        XCTAssertEqual(requests.count, 3)
        let queries = try requests.map { request -> [String: String?] in
            let items = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
            return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
        }
        XCTAssertEqual(queries[0]["property_id"], "eq.property-1")
        XCTAssertEqual(queries[0]["unit_id"], "is.null")
        XCTAssertEqual(queries[1]["unit_id"], "eq.\(unit)")
        XCTAssertNil(queries[2]["unit_id"] ?? nil)
    }

    func testAssetListRejectsRowOutsideRequestedScope() async throws {
        let publicAsset = try makeAPIAsset(unitID: nil)
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, try JSONEncoder().encode([publicAsset]))
        }
        let client = try makeClient()

        do {
            _ = try await client.loadAssets(
                propertyID: publicAsset.propertyId,
                scope: .unit("11111111-1111-4111-8111-111111111111"),
                accessToken: "token"
            )
            XCTFail("A public row cannot satisfy a unit-scoped response")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
    }

    func testCreateAssetEncodesPublicAndUnitScopeAndChecksResponse() async throws {
        let publicAsset = try makeAPIAsset(unitID: nil)
        let unitAsset = try makeAPIAsset()
        PhotoDeleteHTTPStub.handler = { request in
            let body = try XCTUnwrap(request.httpBody)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let isPublic = object["unit_id"] is NSNull
            let response = HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!
            return (response, try JSONEncoder().encode([isPublic ? publicAsset : unitAsset]))
        }
        let client = try makeClient()

        _ = try await client.createAsset(propertyID: "property-1", draft: AssetDraft(unitID: nil), accessToken: "token")
        _ = try await client.createAsset(
            propertyID: "property-1",
            draft: AssetDraft(unitID: unitAsset.unitId),
            accessToken: "token"
        )

        let requests = PhotoDeleteHTTPStub.requests
        XCTAssertEqual(requests.count, 2)
        let bodies = try requests.map { request -> [String: Any] in
            let data = try XCTUnwrap(request.httpBody)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        XCTAssertEqual(bodies[0]["property_id"] as? String, "property-1")
        XCTAssertTrue(bodies[0]["unit_id"] is NSNull)
        XCTAssertEqual(bodies[1]["unit_id"] as? String, unitAsset.unitId)
    }

    func testCreateAssetRejectsMismatchedReturnedUnit() async throws {
        let mismatched = try makeAPIAsset()
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!
            return (response, try JSONEncoder().encode([mismatched]))
        }
        let client = try makeClient()

        do {
            _ = try await client.createAsset(propertyID: "property-1", draft: AssetDraft(unitID: nil), accessToken: "token")
            XCTFail("Expected mismatched create representation to be rejected")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
    }

    func testUpdateAndDeletePublicAssetUseNullUnitPredicate() async throws {
        let asset = try makeAPIAsset(unitID: nil)
        PhotoDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, try JSONEncoder().encode([asset]))
        }
        let client = try makeClient()

        _ = try await client.updateAsset(asset, draft: AssetDraft(unitID: nil), archived: nil, accessToken: "token")
        try await client.deleteAsset(asset, accessToken: "token")

        let requests = PhotoDeleteHTTPStub.requests
        XCTAssertEqual(requests.count, 2)
        for request in requests {
            XCTAssertEqual(request.url?.path, "/rest/v1/property_assets")
            let query = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(query.first(where: { $0.name == "unit_id" })?.value, "is.null")
            XCTAssertEqual(query.first(where: { $0.name == "property_id" })?.value, "eq.property-1")
        }
        let updateBody = try XCTUnwrap(requests[0].httpBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: updateBody) as? [String: Any])
        XCTAssertTrue(object["unit_id"] is NSNull)
    }

    private func makeClient() throws -> SupabaseAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PhotoDeleteHTTPStub.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(
            environment: [
                "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
                "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
            ],
            infoDictionary: nil, loadBundleResource: false
        )
        return SupabaseAPIClient(config: config, session: session)
    }

    private func makeAPIPrivateRecord(
        id: String? = "private-row",
        propertyID: String = "property-1"
    ) -> PropertyPrivateDetailsRecord {
        PropertyPrivateDetailsRecord(
            id: id, propertyId: propertyID,
            yearBuilt: 2008, renovatedYear: 2021, purchasedOn: "2019-06-18",
            purchaseYear: 2019, purchasePrice: Decimal(string: "865000"),
            purchaseCurrency: "USD", lotSquareFeet: 6200,
            insuranceNote: "Insurance", taxNote: "Tax",
            privateNote: "Private", updatedAt: nil
        )
    }

    private func makeAPIAsset(
        id: String = "asset-1",
        propertyID: String = "property-1",
        unitID: String? = "11111111-1111-4111-8111-111111111111"
    ) throws -> PropertyAssetRecord {
        let unitJSON = unitID.map { "\"\($0)\"" } ?? "null"
        let json = """
        {"id":"\(id)","property_id":"\(propertyID)","unit_id":\(unitJSON),
        "category":"hvac","brand":"","model":"","serial_number":"",
        "installed_on":null,"purchased_on":null,"purchase_price":null,"purchase_currency":"USD",
        "supplier_name":"","supplier_phone":"","supplier_website":"",
        "warranty_starts_on":null,"warranty_ends_on":null,
        "support_phone":"","support_website":"","notes":"","archived_at":null,
        "created_at":"2026-12-01T00:00:00Z","updated_at":"2026-12-01T00:00:00Z"}
        """
        return try JSONDecoder().decode(PropertyAssetRecord.self, from: Data(json.utf8))
    }

    private func makeAPIPhoto(unitID: String? = "11111111-1111-4111-8111-111111111111") -> UnitPhotoRecord {
        let propertyID = "33333333-3333-4333-8333-333333333333"
        let namespace = unitID ?? propertyID
        let photoID = "22222222-2222-4222-8222-222222222222"
        return UnitPhotoRecord(
            id: photoID, propertyId: propertyID, unitId: unitID,
            storagePath: "\(namespace)/\(photoID).jpg", caption: "", sortOrder: 0,
            isCover: true, sharedWithTenants: false, width: 100, height: 100,
            sizeBytes: 100, archivedAt: nil, createdAt: nil, updatedAt: nil
        )
    }
}

private final class PhotoDeleteHTTPStub: URLProtocol {
    static var requests: [URLRequest] = []
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func reset() {
        requests = []
        handler = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var captured = request
        if captured.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var body = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 8192)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: 8192)
                if count <= 0 { break }
                body.append(buffer, count: count)
            }
            captured.httpBody = body
        }
        Self.requests.append(captured)
        do {
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            let (response, data) = try handler(captured)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private extension UnitPhotoEditDraft {
    init(caption: String, sortOrder: Int, sharedWithTenants: Bool) {
        self.init(photo: UnitPhotoRecord(
            id: "p", propertyId: "property", unitId: "unit", storagePath: "",
            caption: caption, sortOrder: sortOrder, isCover: false,
            sharedWithTenants: sharedWithTenants, width: nil, height: nil,
            sizeBytes: nil, archivedAt: nil, createdAt: nil, updatedAt: nil
        ))
    }
}
