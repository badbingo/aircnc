import XCTest
@testable import Aircnc

final class PropertyModelsTests: XCTestCase {
    func testPropertyDraftTrimsNameAndValidatesLengths() {
        var draft = PropertyDraft()
        XCTAssertEqual(draft.validationError, .name)
        draft.name = "  Maple Duplex  "
        XCTAssertNil(draft.validationError)
        XCTAssertEqual(draft.json["name"] as? String, "Maple Duplex")
        draft.name = String(repeating: "a", count: 121)
        XCTAssertEqual(draft.validationError, .name)
        draft.name = "Maple"
        draft.city = String(repeating: "城", count: 101)
        XCTAssertEqual(draft.validationError, .address)
    }

    func testWholeHomeLayoutCompatibilityIsConservative() throws {
        let property = PropertyRecord(
            id: "p1", ownerId: "owner", name: "House", addressLine1: nil, addressLine2: nil,
            city: nil, state: nil, postalCode: nil, country: "US", propertyType: "single_family",
            layoutMode: nil, rentalIntent: nil, archivedAt: nil
        )
        func unit(_ id: String, _ name: String, archived: Bool = false, propertyID: String = "p1") -> UnitRecord {
            UnitRecord(id: id, propertyId: propertyID, name: name, bedrooms: nil, bathrooms: nil,
                       squareFeet: nil, status: "available", archivedAt: archived ? "2026-12-11" : nil)
        }
        XCTAssertFalse(property.isWholeHomeLayout(units: []), "Zero units must not infer a legacy whole home")
        XCTAssertTrue(property.isWholeHomeLayout(units: [unit("u1", " Whole home ")]))
        XCTAssertTrue(property.isWholeHomeLayout(units: [unit("u1", "整套住宅")]))
        XCTAssertFalse(property.isWholeHomeLayout(units: [unit("u1", "Main House")]))
        XCTAssertFalse(property.isWholeHomeLayout(units: [unit("u1", "Whole home"), unit("u2", "ADU")]))
        XCTAssertTrue(property.isWholeHomeLayout(units: [unit("u1", "Whole home"), unit("u2", "Whole home", archived: true)]),
                       "Archived units are ignored, so one active default unit may infer whole home")
        XCTAssertTrue(property.isWholeHomeLayout(units: [unit("u1", "Whole home"), unit("other", "Whole home", propertyID: "p2")]))

        var explicit = property
        explicit.layoutMode = .wholeHome
        XCTAssertTrue(explicit.isWholeHomeLayout(units: []))
        XCTAssertTrue(explicit.isWholeHomeLayout(units: [unit("u1", "Custom"), unit("u2", "ADU")]),
                      "Explicit mode takes precedence; multi-unit conversion is guarded separately")
        explicit.layoutMode = .multiUnit
        XCTAssertFalse(explicit.isWholeHomeLayout(units: [unit("u1", "Whole home")]))

        let encoded = try JSONEncoder().encode(explicit)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["layout_mode"] as? String, "multi_unit")
        let decoded = try JSONDecoder().decode(PropertyRecord.self, from: encoded)
        XCTAssertEqual(decoded.layoutMode, .multiUnit)
    }

    func testPropertyCoverAlwaysLoadsPropertyPublicScopeWithoutInventingUnit() {
        XCTAssertEqual(
            PropertyPortfolio.coverPhotoScopes(unitIDs: []),
            [.propertyPublic]
        )
        XCTAssertEqual(
            PropertyPortfolio.coverPhotoScopes(unitIDs: ["unit-a", "unit-b"]),
            [.propertyPublic, .unit("unit-a"), .unit("unit-b")]
        )
    }

    func testPropertyScopeWholeHomeHasNilUnitAndRequiresProperty() throws {
        let scope = try XCTUnwrap(PropertyScope.wholeHome(propertyID: " property-1 "))
        XCTAssertEqual(scope.propertyID, "property-1")
        XCTAssertNil(scope.unitID)
        XCTAssertTrue(scope.matches(propertyID: "property-1", unitID: nil))
        XCTAssertFalse(scope.matches(propertyID: "property-1", unitID: "unit-a"))
        XCTAssertNil(PropertyScope.wholeHome(propertyID: "  "))
    }

    func testPropertyScopeMultiUnitMatchesOnlySamePropertyAndUnit() throws {
        let scope = try XCTUnwrap(PropertyScope.multiUnit(propertyID: "property-1", unitID: "unit-a"))
        XCTAssertEqual(scope.unitID, "unit-a")
        XCTAssertTrue(scope.matches(propertyID: "property-1", unitID: "unit-a"))
        XCTAssertFalse(scope.matches(propertyID: "property-2", unitID: "unit-a"))
        XCTAssertFalse(scope.matches(propertyID: "property-1", unitID: "unit-b"))
        let unit = UnitRecord(id: "unit-a", propertyId: "property-1", name: "A", bedrooms: nil,
                              bathrooms: nil, squareFeet: nil, status: "available")
        XCTAssertTrue(scope.matches(unit: unit))
        XCTAssertFalse(PropertyScope(propertyID: "property-1")!.matches(unit: unit))
    }

    func testPropertyScopeNormalizesBlankStringsToNil() throws {
        let scope = try XCTUnwrap(PropertyScope(propertyID: " property-1 ", unitID: " \n "))
        XCTAssertEqual(scope.propertyID, "property-1")
        XCTAssertNil(scope.unitID)
        XCTAssertTrue(scope.matches(propertyID: "property-1", unitID: ""))
        XCTAssertNil(PropertyScope.multiUnit(propertyID: "property-1", unitID: "   "))
        XCTAssertNil(PropertyScope(propertyID: "", unitID: "unit-a"))
    }

    func testOverviewSumsRequireEveryActiveUnitValue() {
        let units = [
            UnitRecord(id: "u1", propertyId: "p1", name: "A", bedrooms: 2, bathrooms: 1.5, squareFeet: 900, status: "available"),
            UnitRecord(id: "u2", propertyId: "p1", name: "B", bedrooms: 1, bathrooms: 1, squareFeet: 620, status: "available")
        ]
        XCTAssertEqual(PropertyOverviewMetrics.completeSum(units.map(\.bedrooms)), 3)
        XCTAssertEqual(PropertyOverviewMetrics.completeSum(units.map(\.bathrooms)), 2.5)
        XCTAssertEqual(PropertyOverviewMetrics.areaTotal(for: units), 1520)
        XCTAssertNil(PropertyOverviewMetrics.completeSum([2, nil]))
        XCTAssertNil(PropertyOverviewMetrics.areaTotal(for: [
            units[0],
            UnitRecord(id: "u2", propertyId: "p1", name: "B", bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available")
        ]))
        XCTAssertNil(PropertyOverviewMetrics.completeSum([]))
        XCTAssertNil(PropertyOverviewMetrics.areaTotal(for: []))
    }

    func testOverviewUsageCountsResolveTenancyPriorityAndOnlyPresentStates() {
        let units = [
            UnitRecord(id: "u1", propertyId: "p1", name: "A", bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "occupied", usageMode: "owner_occupied"),
            UnitRecord(id: "u2", propertyId: "p1", name: "B", bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available", usageMode: "rental_ready"),
            UnitRecord(id: "u3", propertyId: "p1", name: "C", bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available", usageMode: "unexpected")
        ]
        let counts = PropertyOverviewMetrics.usageCounts(for: units) { unit in
            UnitUsageState.resolve(activeTenancyId: unit.id == "u1" ? "tenancy-1" : nil, usageMode: unit.usageMode)
        }
        XCTAssertEqual(counts[.rented], 1)
        XCTAssertNil(counts[.ownerOccupied], "An active tenancy takes precedence over manual status")
        XCTAssertEqual(counts[.rentalReady], 1)
        XCTAssertEqual(counts[.unknown], 1)
        XCTAssertEqual(counts[.unavailable], nil)
    }

    func testManualRentedUsageResolvesRentedAndKeepsLegacyStatusCoherent() {
        var draft = UnitDraft()
        draft.name = "Unit A"
        draft.setUsageMode("rented")
        XCTAssertEqual(draft.usageMode, "rented")
        XCTAssertEqual(draft.status, "occupied")
        XCTAssertNil(draft.validationError)
        let state = UnitUsageState.resolve(activeTenancyId: nil, usageMode: draft.usageMode)
        XCTAssertEqual(state, .rented)

        draft.setUsageMode("unavailable")
        XCTAssertEqual(draft.status, "unavailable")
        draft.setUsageMode("rental_ready")
        XCTAssertEqual(draft.status, "available")
        XCTAssertEqual(draft.usageMode, "rental_ready")
    }

    func testPropertyDraftEncodesSelectedLayoutMode() {
        var draft = PropertyDraft()
        XCTAssertEqual(draft.layoutMode, .wholeHome)
        draft.name = "Duplex"
        draft.layoutMode = .multiUnit
        let write = PropertyWrite(draft)
        let object = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(write)) as? [String: Any]
        XCTAssertEqual(object?["layout_mode"] as? String, "multi_unit")
    }

    func testPropertyRecordDecodesBeforeWholeHomeFactColumnsExist() throws {
        let json = """
        {"id":"p1","owner_id":"o1","name":"Legacy response","country":"US",
         "property_type":"single_family","layout_mode":"whole_home"}
        """
        let record = try JSONDecoder().decode(PropertyRecord.self, from: Data(json.utf8))
        XCTAssertNil(record.bedrooms)
        XCTAssertNil(record.bathrooms)
        XCTAssertNil(record.squareFeet)
    }

    func testWholeHomeFactsWriteToPropertyAndMultiUnitDoesNotClearThem() throws {
        var draft = PropertyDraft()
        draft.name = "Whole home"
        draft.bedrooms = "3.5"
        draft.bathrooms = "2"
        draft.squareFeet = "1800"
        XCTAssertNil(draft.validationError)
        let wholeHome = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(PropertyWrite(draft))
        ) as? [String: Any])
        XCTAssertEqual(wholeHome["bedrooms"] as? Double, 3.5)
        XCTAssertEqual(wholeHome["bathrooms"] as? Double, 2)
        XCTAssertEqual(wholeHome["square_feet"] as? Int, 1800)

        draft.layoutMode = .multiUnit
        let multiUnit = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(PropertyWrite(draft))
        ) as? [String: Any])
        XCTAssertEqual(multiUnit["bedrooms"] as? Double, 3.5)
        XCTAssertEqual(multiUnit["square_feet"] as? Int, 1800)

        draft.bedrooms = "51"
        XCTAssertEqual(draft.validationError, .bedrooms)
        draft.bedrooms = "3"
        draft.squareFeet = "0"
        XCTAssertEqual(draft.validationError, .squareFeet)
    }

    func testLegacyDraftOmitsLayoutUntilUserChangesSelection() throws {
        let property = PropertyRecord(
            id: "property-1", ownerId: "owner-1", name: "Legacy", addressLine1: nil,
            addressLine2: nil, city: nil, state: nil, postalCode: nil, country: "US",
            propertyType: "single_family", layoutMode: nil, rentalIntent: nil, archivedAt: nil
        )
        var draft = PropertyDraft(record: property)
        XCTAssertTrue(draft.preservesUnsetLayoutMode)
        XCTAssertEqual(draft.layoutMode, .multiUnit)
        let data = try JSONEncoder().encode(PropertyWrite(draft))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertFalse(object.keys.contains("layout_mode"))

        draft.layoutMode = .wholeHome
        draft.preservesUnsetLayoutMode = false
        let changedData = try JSONEncoder().encode(PropertyWrite(draft))
        let changed = try XCTUnwrap(JSONSerialization.jsonObject(with: changedData) as? [String: Any])
        XCTAssertEqual(changed["layout_mode"] as? String, "whole_home")
    }

    func testRentalIntentRoundTripAndExplicitWrites() throws {
        let allIntents: [PropertyRentalIntent] = [.undecided, .wholeHome, .multiUnit, .notRenting]
        for intent in allIntents {
            var draft = PropertyDraft()
            draft.name = "Asset only"
            draft.rentalIntent = intent
            let data = try JSONEncoder().encode(PropertyWrite(draft))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(object["rental_intent"] as? String, intent.rawValue)
            XCTAssertEqual(intent.impliedLayout, intent == .wholeHome ? .wholeHome : intent == .multiUnit ? .multiUnit : nil)
        }

        var draft = PropertyDraft()
        draft.name = "Asset only"
        draft.rentalIntent = .notRenting
        draft.layoutMode = .wholeHome
        let object = draft.json
        XCTAssertEqual(object["rental_intent"] as? String, "not_renting")
        XCTAssertEqual(object["layout_mode"] as? String, "whole_home")
        XCTAssertNil(draft.validationError, "An address and rental plan are not required")
    }

    @MainActor
    func testMultiUnitToNotRentingPreservesLayoutAndUnits() async throws {
        let service = StubPropertyService()
        service.propertyLayoutMode = .multiUnit
        service.additionalUnits = [
            UnitRecord(id: "unit-b", propertyId: "property-1", name: "ADU", bedrooms: nil,
                       bathrooms: nil, squareFeet: nil, status: "available", archivedAt: nil)
        ]
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: membership(unit: "unit-a", tenancy: nil), ownerId: "owner-1"
        )
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let originalIDs = model.activeUnits.map(\.id).sorted()
        var draft = PropertyDraft(record: try XCTUnwrap(model.selectedProperty))
        draft.rentalIntent = .notRenting
        draft.preservesUnsetRentalIntent = false

        let updated = await model.updateProperty(draft: draft)
        XCTAssertTrue(updated)
        XCTAssertEqual(model.selectedProperty?.rentalIntent, .notRenting)
        XCTAssertEqual(model.selectedProperty?.layoutMode, .multiUnit)
        XCTAssertEqual(model.activeUnits.map(\.id).sorted(), originalIDs)
        XCTAssertEqual(service.updatedPropertyDrafts.last?.rentalIntent, .notRenting)
        XCTAssertEqual(service.updatedPropertyDrafts.last?.layoutMode, .multiUnit)
        XCTAssertFalse(service.updatedPropertyDrafts.last?.preservesUnsetLayoutMode ?? true)
    }

    @MainActor
    func testLegacyOrdinarySaveDoesNotPersistOrGuardLayoutMode() async throws {
        let service = StubPropertyService()
        service.propertyLayoutMode = nil
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: membership(unit: "unit-a", tenancy: nil), ownerId: "owner-1"
        )
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        var draft = PropertyDraft(record: try XCTUnwrap(model.selectedProperty))
        draft.name = "Legacy renamed"
        let updated = await model.updateProperty(draft: draft)
        XCTAssertTrue(updated)
        XCTAssertEqual(service.updatePropertyCalls, 1)
        XCTAssertEqual(service.loadUnitsCalls, 1, "An unchanged legacy save must not force a conversion refresh")
        XCTAssertNil(model.selectedProperty?.layoutMode)
        XCTAssertEqual(model.selectedProperty?.name, "Legacy renamed")

        let archived = await model.updateProperty(draft: draft, archived: true)
        XCTAssertTrue(archived)
        XCTAssertEqual(service.updatePropertyCalls, 2)
        XCTAssertNil(model.selectedProperty?.layoutMode)
        XCTAssertEqual(service.loadUnitsCalls, 1)
    }

    @MainActor
    func testWholeHomeModeConversionGuardAndRoundTripPreserveUnits() async throws {
        let service = StubPropertyService()
        service.propertyLayoutMode = .multiUnit
        service.additionalUnits = [
            UnitRecord(id: "unit-b", propertyId: "property-1", name: "ADU", bedrooms: nil,
                       bathrooms: nil, squareFeet: nil, status: "available", archivedAt: nil)
        ]
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: membership(unit: "unit-a", tenancy: nil), ownerId: "owner-1"
        )
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let selectedProperty = try XCTUnwrap(model.selectedProperty)
        var draft = PropertyDraft(record: selectedProperty)
        draft.name = "Duplex"
        draft.layoutMode = .wholeHome
        var updated = await model.updateProperty(draft: draft)
        XCTAssertFalse(updated)
        XCTAssertEqual(model.error, .multipleUnitsPreventWholeHome)
        XCTAssertEqual(service.updatePropertyCalls, 0)
        XCTAssertEqual(model.units.count, 2)

        service.additionalUnits = []
        let reloaded = await model.load()
        XCTAssertTrue(reloaded)
        updated = await model.updateProperty(draft: draft)
        XCTAssertTrue(updated)
        XCTAssertEqual(model.selectedProperty?.layoutMode, .wholeHome)
        XCTAssertEqual(model.units.count, 1)

        draft.layoutMode = .multiUnit
        let switchedToMulti = await model.updateProperty(draft: draft)
        XCTAssertTrue(switchedToMulti)
        XCTAssertEqual(model.selectedProperty?.layoutMode, .multiUnit)
        XCTAssertEqual(model.units.count, 1)
        draft.layoutMode = .wholeHome
        let switchedToWhole = await model.updateProperty(draft: draft)
        XCTAssertTrue(switchedToWhole)
        XCTAssertEqual(model.selectedProperty?.layoutMode, .wholeHome)
        XCTAssertEqual(model.units.count, 1)
        XCTAssertEqual(service.updatePropertyCalls, 3)
    }

    @MainActor
    func testWholeHomeConversionRefreshesUnitsBeforeGuard() async throws {
        let service = StubPropertyService()
        service.propertyLayoutMode = .multiUnit
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: membership(unit: "unit-a", tenancy: nil), ownerId: "owner-1"
        )
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        var draft = PropertyDraft(record: try XCTUnwrap(model.selectedProperty))
        draft.layoutMode = .wholeHome
        service.additionalUnits = [
            UnitRecord(id: "unit-remote-new", propertyId: "property-1", name: "Added on another device",
                       bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available", archivedAt: nil)
        ]
        let updated = await model.updateProperty(draft: draft)
        XCTAssertFalse(updated)
        XCTAssertEqual(model.units.count, 2)
        XCTAssertEqual(service.loadUnitsCalls, 2)
        XCTAssertEqual(service.updatePropertyCalls, 0)
    }

    @MainActor
    func testWholeHomeConversionDoesNotTrustUnloadedUnits() async {
        let service = StubPropertyService()
        service.propertyLayoutMode = .multiUnit
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: membership(unit: "unit-a", tenancy: nil), ownerId: "owner-1"
        )
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        service.failUnitLoadsPersistently = true
        let failedReload = await model.load()
        XCTAssertFalse(failedReload)
        XCTAssertFalse(model.didLoadUnits)
        var draft = PropertyDraft(record: model.selectedProperty!)
        draft.layoutMode = .wholeHome
        let updated = await model.updateProperty(draft: draft)
        XCTAssertFalse(updated)
        XCTAssertEqual(service.updatePropertyCalls, 0)
    }

    func testUnitDraftAcceptsDecimalRoomsAndRejectsInvalidNumbers() {
        var draft = UnitDraft()
        draft.name = "ADU"
        XCTAssertNil(draft.validationError)
        draft.bedrooms = "1.5"
        draft.bathrooms = "1"
        draft.squareFeet = "620"
        XCTAssertNil(draft.validationError)
        XCTAssertEqual(draft.json["bedrooms"] as? Double, 1.5)
        XCTAssertEqual(draft.json["square_feet"] as? Int, 620)
        draft.bedrooms = "-1"
        XCTAssertEqual(draft.validationError, .bedrooms)
        draft.bedrooms = "2"
        draft.squareFeet = "0"
        XCTAssertEqual(draft.validationError, .squareFeet)
        draft.squareFeet = "620.5"
        XCTAssertEqual(draft.validationError, .squareFeet)
    }

    func testProfileItemValidationAndSensitiveCategories() {
        var draft = ProfileItemDraft()
        XCTAssertEqual(draft.validationError, .title)
        draft.title = "  Wi-Fi  "
        XCTAssertNil(draft.validationError)
        draft.body = String(repeating: "x", count: 50_001)
        XCTAssertEqual(draft.validationError, .body)
        XCTAssertTrue(ProfileCategory.financial.isSensitive)
        XCTAssertTrue(ProfileCategory.privateNote.isSensitive)
        XCTAssertFalse(ProfileCategory.instructions.isSensitive)
    }

    func testUnsavedFormCloseGuardKeepsDraftUntilDiscard() {
        var guardState = UnsavedFormCloseGuard()
        var dismissCount = 0
        let close = { dismissCount += 1 }

        guardState.requestClose(isDirty: false, close: close)
        XCTAssertEqual(dismissCount, 1)
        XCTAssertFalse(guardState.isConfirmingDiscard)

        guardState.requestClose(isDirty: true, close: close)
        XCTAssertTrue(guardState.isConfirmingDiscard)
        XCTAssertEqual(dismissCount, 1)
        guardState.cancel()
        XCTAssertFalse(guardState.isConfirmingDiscard)
        XCTAssertNil(guardState.pendingClose)
        XCTAssertEqual(dismissCount, 1)

        guardState.requestClose(isDirty: true, close: close)
        guardState.discard()
        XCTAssertFalse(guardState.isConfirmingDiscard)
        XCTAssertNil(guardState.pendingClose)
        XCTAssertEqual(dismissCount, 2)

        guardState.requestClose(isDirty: true, isSaving: true, close: close)
        XCTAssertFalse(guardState.isConfirmingDiscard)
        XCTAssertNil(guardState.pendingClose)
        XCTAssertEqual(dismissCount, 2)
    }

    func testAttachmentLimitsAndAllowedMIMETypes() {
        XCTAssertEqual(AttachmentFile.validate(data: Data(), mimeType: "image/png"), .empty)
        let png = Data([0x89, 0x50, 0x4e, 0x47])
        XCTAssertNil(AttachmentFile.validate(data: png, mimeType: "image/png"))
        XCTAssertEqual(AttachmentFile.validate(data: png, mimeType: "text/plain"), .unsupportedType)
        XCTAssertEqual(AttachmentFile.validate(data: Data(repeating: 1, count: 10_485_761), mimeType: "application/pdf"), .tooLarge)
        XCTAssertNil(AttachmentFile.validate(data: Data(repeating: 1, count: 10_485_760), mimeType: "application/pdf"))
    }

    func testCanonicalStoragePathIncludesUnitItemAndAttachment() {
        let file = AttachmentFile(data: Data([1]), originalName: "photo.png", mimeType: "image/png")
        let path = PropertyFilePath.make(propertyId: "property-1", unitId: "unit-a", itemId: "item-1", attachmentId: "attachment-9", file: file)
        XCTAssertEqual(path, "unit-a/item-1/attachment-9-content.png")
        XCTAssertEqual(path.split(separator: "/").count, 3)

        let propertyPath = PropertyFilePath.make(propertyId: "property-1", unitId: nil, itemId: "item-1", attachmentId: "attachment-9", file: file)
        XCTAssertEqual(propertyPath, "property-1/item-1/attachment-9-content.png")
    }

    func testProfileAndAttachmentDecodeServerFields() throws {
        let itemJSON = """
        {"id":"i1","property_id":"p1","unit_id":"u1","category":"private_note","title":"Note","body":"Secret","sort_order":10,"archived_at":null,"created_at":"2026-12-07T01:00:00Z","updated_at":null}
        """
        let item = try JSONDecoder().decode(ProfileItemRecord.self, from: Data(itemJSON.utf8))
        XCTAssertEqual(item.categoryValue, .privateNote)
        XCTAssertFalse(item.isArchived)
        XCTAssertEqual(item.sortOrder, 10)

        let attachmentJSON = """
        {"id":"a1","profile_item_id":"i1","property_id":"p1","unit_id":"u1","storage_path":"u1/i1/a1-file.pdf","original_name":"lease.pdf","mime_type":"application/pdf","size_bytes":123,"ready_at":"2026-12-07T01:00:00Z","archived_at":null,"created_at":null}
        """
        let attachment = try JSONDecoder().decode(AttachmentRecord.self, from: Data(attachmentJSON.utf8))
        XCTAssertTrue(attachment.isPDF)
        XCTAssertEqual(attachment.sizeBytes, 123)

        let propertyItemJSON = itemJSON.replacingOccurrences(of: "\"unit_id\":\"u1\"", with: "\"unit_id\":null")
        let propertyItem = try JSONDecoder().decode(ProfileItemRecord.self, from: Data(propertyItemJSON.utf8))
        XCTAssertNil(propertyItem.unitId)
        let propertyAttachmentJSON = attachmentJSON.replacingOccurrences(of: "\"unit_id\":\"u1\"", with: "\"unit_id\":null")
        let propertyAttachment = try JSONDecoder().decode(AttachmentRecord.self, from: Data(propertyAttachmentJSON.utf8))
        XCTAssertNil(propertyAttachment.unitId)
    }

    func testPropertyAndUnitWritesEncodeExplicitNullForClearedFields() throws {
        var property = PropertyDraft()
        property.name = "Maple"
        let propertyData = try JSONEncoder().encode(PropertyWrite(property))
        let propertyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: propertyData) as? [String: Any])
        XCTAssertTrue(propertyJSON.keys.contains("address_line1"))
        XCTAssertTrue(propertyJSON["address_line1"] is NSNull)

        var unit = UnitDraft()
        unit.name = "ADU"
        let unitData = try JSONEncoder().encode(UnitWrite(draft: unit))
        let unitJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: unitData) as? [String: Any])
        XCTAssertTrue(unitJSON["bedrooms"] is NSNull)
        XCTAssertTrue(unitJSON["bathrooms"] is NSNull)
        XCTAssertTrue(unitJSON["square_feet"] is NSNull)

        let restoreData = try JSONEncoder().encode(ArchiveWrite(archivedAt: nil))
        let restoreJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: restoreData) as? [String: Any])
        XCTAssertTrue(restoreJSON.keys.contains("archived_at"))
        XCTAssertTrue(restoreJSON["archived_at"] is NSNull)
    }

    func testSignedURLPreservesStorageAPIPrefixAndQueryToken() throws {
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:54321"))
        let relative = try XCTUnwrap(SupabaseAPIClient.signedURL(from: "/storage/v1/object/sign/property-files/u/i/a.png?token=abc", base: base))
        XCTAssertEqual(relative.absoluteString, "http://127.0.0.1:54321/storage/v1/object/sign/property-files/u/i/a.png?token=abc")
        let objectPath = try XCTUnwrap(SupabaseAPIClient.signedURL(from: "/object/sign/property-files/u/i/a.png?token=abc", base: base))
        XCTAssertEqual(objectPath.absoluteString, relative.absoluteString)
    }

    func testDuplicateLandlordMembershipIDsStillHaveDistinctContextKeys() {
        let a = membership(unit: "unit-a", tenancy: nil)
        let b = membership(unit: "unit-b", tenancy: nil)
        XCTAssertEqual(a.membershipId, b.membershipId)
        XCTAssertNotEqual(a.contextKey, b.contextKey)
        var context = SessionContext()
        context.replaceMemberships([a, b])
        context.select(b)
        XCTAssertEqual(context.selectedMembership?.unitId, "unit-b")
        XCTAssertEqual(context.resourceScope(for: context.selectedKey), "landlord:property-1:unit-b:-")
    }

    func testBlankMembershipUnitIsPropertyScopedNotAnEmptyUnit() {
        let property = membership(unit: "", tenancy: nil)
        XCTAssertNil(property.normalizedUnitId)
        XCTAssertNil(property.contextKey.unitId)
        XCTAssertEqual(property.scopeDisplayName, "Duplex")

        let unit = membership(unit: "unit-a", tenancy: nil)
        XCTAssertEqual(unit.normalizedUnitId, "unit-a")
        XCTAssertNotEqual(property.contextKey, unit.contextKey)
    }

    private func membership(unit: String, tenancy: String?) -> Membership {
        Membership(membershipId: "property-1", propertyId: "property-1", propertyName: "Duplex", unitId: unit, unitName: unit, tenancyId: tenancy, role: "landlord", status: "active", joinedAt: nil)
    }
}

@MainActor
final class PropertyWorkspaceModelTests: XCTestCase {
    func testExplicitPropertyLevelMultiUnitContextLoadsOnlyNilUnitScope() async {
        let service = StubPropertyService()
        service.propertyLayoutMode = .multiUnit
        service.items = [
            ProfileItemRecord(id: "public", propertyId: "property-1", unitId: nil, category: "other", title: "Roof", body: "", sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
        ]
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1"
        )
        await model.load()
        XCTAssertEqual(model.selectedUnitId, "unit-a")

        await model.selectPropertyLevel()

        XCTAssertEqual(model.selectedUnitId, "")
        XCTAssertNil(model.selectedUnit)
        XCTAssertTrue(model.isWholeHomeLayout == false)
        XCTAssertEqual(model.visibleItems.map(\.id), ["public"])
        XCTAssertEqual(service.lastLoadedItemScope, "property-1/nil")
        XCTAssertEqual(service.lastLoadedAttachmentScope, "property-1/nil")
        XCTAssertEqual(service.lastLoadedAuditScope, "property-1/nil")
    }

    func testCrossScopeItemResponseIsRejectedDuringLoad() async {
        let service = StubPropertyService()
        service.items = [
            ProfileItemRecord(id: "wrong", propertyId: "property-1", unitId: "unit-other", category: "other", title: "Wrong unit", body: "", sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
        ]
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )
        await model.load()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.unitContentError, .scope)
        XCTAssertFalse(model.didLoadUnitContent)
        XCTAssertTrue(model.didLoadUnits)
        XCTAssertTrue(model.items.isEmpty)
    }

    func testCancelledUnitContentLoadDoesNotShowWorkspaceError() async {
        let service = StubPropertyService()
        service.nextLoadItemsError = AircncError(.cancelled)
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )

        let loaded = await model.load()

        XCTAssertTrue(loaded)
        XCTAssertNil(model.error)
        XCTAssertNil(model.unitContentError)
        XCTAssertTrue(model.didLoadProperties)
        XCTAssertTrue(model.didLoadUnits)
        XCTAssertFalse(model.didLoadUnitContent)
    }

    func testExplicitInitialUnitOpensMatchingUnit() async {
        let service = StubPropertyService()
        service.additionalUnits = [
            UnitRecord(id: "unit-b", propertyId: "property-1", name: "Casita", bedrooms: 1, bathrooms: 1, squareFeet: 420, status: "available", archivedAt: nil)
        ]
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1",
            initialPropertyID: "property-1",
            initialUnitID: "unit-b"
        )

        await model.load()

        XCTAssertNil(model.error)
        XCTAssertEqual(model.selectedUnitId, "unit-b")
        XCTAssertEqual(model.selectedUnit?.name, "Casita")
    }

    func testWholeHomeLegacyUnitDeepLinkFallsBackToPropertyScope() async throws {
        let service = StubPropertyService()
        service.propertyLayoutMode = .wholeHome
        let legacyMembership = Membership(
            membershipId: "property-1", propertyId: "property-1", propertyName: "Maple House",
            unitId: "legacy-default-unit", unitName: "Whole home", tenancyId: nil,
            role: "landlord", status: "active", joinedAt: nil
        )
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: legacyMembership,
            ownerId: "owner-1",
            initialPropertyID: "property-1",
            initialUnitID: "legacy-default-unit"
        )

        let loaded = await model.load()

        XCTAssertTrue(loaded)
        XCTAssertNil(model.error)
        XCTAssertTrue(model.didLoadProperties)
        XCTAssertTrue(model.didLoadUnits)
        XCTAssertEqual(service.loadUnitsCalls, 0)
        XCTAssertTrue(model.units.isEmpty)
        XCTAssertEqual(model.selectedPropertyId, "property-1")
        XCTAssertEqual(model.selectedUnitId, "")
        XCTAssertNil(model.selectedUnit)
        XCTAssertTrue(model.isWholeHomeLayout)
        XCTAssertTrue(model.isPropertyLevelScope)
        XCTAssertNil(model.selectedPropertyScope?.unitID)
    }

    func testNilUnitMembershipOpensPropertyLevelWithoutChoosingFirstUnit() async throws {
        let service = StubPropertyService()
        service.propertyLayoutMode = .multiUnit
        let propertyMembership = Membership(
            membershipId: "property-1", propertyId: "property-1", propertyName: "Duplex",
            unitId: "", unitName: "", tenancyId: nil,
            role: "landlord", status: "active", joinedAt: nil
        )
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: propertyMembership, ownerId: "owner-1"
        )

        let loaded = await model.load()

        XCTAssertTrue(loaded)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.units.map(\.id), ["unit-a"])
        XCTAssertEqual(model.selectedUnitId, "")
        XCTAssertNil(model.selectedUnit)
        XCTAssertFalse(model.isWholeHomeLayout)
        XCTAssertTrue(model.isPropertyLevelScope)
        XCTAssertEqual(service.lastLoadedItemScope, "property-1/nil")
    }

    func testExplicitPropertyLevelRouteDoesNotChooseFirstRealUnit() async throws {
        let service = StubPropertyService()
        service.propertyLayoutMode = .multiUnit
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: nil,
            ownerId: "owner-1",
            initialPropertyID: "property-1",
            initialUnitID: nil,
            initialPropertyLevel: true
        )

        let loaded = await model.load()

        XCTAssertTrue(loaded)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.units.map(\.id), ["unit-a"])
        XCTAssertEqual(model.selectedUnitId, "")
        XCTAssertNil(model.selectedUnit)
        XCTAssertTrue(model.isPropertyLevelScope)
        XCTAssertNil(model.selectedPropertyScope?.unitID)
        XCTAssertEqual(service.lastLoadedItemScope, "property-1/nil")
    }

    func testMultiUnitRouteWithRealSecondUnitStillOpensIt() async throws {
        let service = StubPropertyService()
        service.propertyLayoutMode = .multiUnit
        service.additionalUnits = [
            UnitRecord(id: "unit-b", propertyId: "property-1", name: "Casita", bedrooms: 1, bathrooms: 1, squareFeet: 420, status: "available", archivedAt: nil)
        ]
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: nil, ownerId: "owner-1",
            initialPropertyID: "property-1", initialUnitID: "unit-b"
        )

        let loaded = await model.load()

        XCTAssertTrue(loaded)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.units.map(\.id), ["unit-a", "unit-b"])
        XCTAssertEqual(model.selectedUnitId, "unit-b")
        XCTAssertEqual(model.selectedUnit?.name, "Casita")
        XCTAssertFalse(model.isPropertyLevelScope)
        XCTAssertEqual(model.selectedPropertyScope?.unitID, "unit-b")
    }

    func testExplicitUnitFromAnotherPropertyIsRejected() async {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1",
            initialPropertyID: "property-1",
            initialUnitID: "unit-from-property-2"
        )

        await model.load()

        XCTAssertEqual(model.error, .scope)
        XCTAssertNil(model.selectedUnit)
    }

    func testUnitLoadFailureIsNotAnEmptyPortfolioAndRetryRecovers() async {
        let service = StubPropertyService()
        service.failNextLoadUnits = true
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )

        await model.load()

        XCTAssertEqual(model.error, .server)
        XCTAssertFalse(model.didLoadUnits)
        XCTAssertNil(model.selectedUnit)

        await model.load()

        XCTAssertNil(model.error)
        XCTAssertTrue(model.didLoadUnits)
        XCTAssertEqual(model.selectedUnitId, "unit-a")
        XCTAssertNotNil(model.selectedUnit)
    }

    func testSuccessfulEmptyUnitLoadMarksRealEmptyState() async {
        let service = StubPropertyService()
        service.returnNoUnits = true
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )

        await model.load()

        XCTAssertNil(model.error)
        XCTAssertTrue(model.didLoadUnits)
        XCTAssertTrue(model.units.isEmpty)
        XCTAssertNil(model.selectedUnit)
    }

    func testPropertyListFailureIsNotAConfirmedEmptyPortfolioAndRetryRecovers() async {
        let service = StubPropertyService()
        service.failNextLoadProperties = true
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )

        await model.load()

        XCTAssertEqual(model.error, .server)
        XCTAssertFalse(model.didLoadProperties)
        XCTAssertTrue(model.properties.isEmpty)

        await model.load()

        XCTAssertNil(model.error)
        XCTAssertTrue(model.didLoadProperties)
        XCTAssertEqual(model.properties.map(\.id), ["property-1"])
    }

    func testSuccessfulEmptyPropertyListMarksRealEmptyPortfolio() async {
        let service = StubPropertyService()
        service.returnNoProperties = true
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: nil,
            ownerId: "owner-1"
        )

        await model.load()

        XCTAssertNil(model.error)
        XCTAssertTrue(model.didLoadProperties)
        XCTAssertTrue(model.properties.isEmpty)
        XCTAssertTrue(model.didLoadUnits)
    }

    func testRefreshFailureRevokesPreviouslyConfirmedUnitScope() async {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )
        let initialLoad = await model.load()
        XCTAssertTrue(initialLoad)
        XCTAssertTrue(model.didLoadProperties)
        XCTAssertTrue(model.didLoadUnits)

        service.failNextLoadUnits = true
        let loaded = await model.load()

        XCTAssertFalse(loaded)
        XCTAssertTrue(model.didLoadProperties)
        XCTAssertFalse(model.didLoadUnits)
        XCTAssertEqual(model.error, .server)
    }

    func testCancelledRefreshDoesNotShowAnError() async {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )
        let initialLoad = await model.load()
        XCTAssertTrue(initialLoad)

        service.nextLoadUnitsError = AircncError(.cancelled)
        let loaded = await model.load()

        XCTAssertFalse(loaded)
        XCTAssertNil(model.error)
    }

    func testPhotoCompletionRequiresSuccessfulScopedPhotoLoad() throws {
        let unit = try XCTUnwrap(UnitRecord(id: "unit-a", propertyId: "property-1", name: "Main", bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available", archivedAt: nil))
        XCTAssertFalse(PropertyOverviewMetrics.shouldShowAddPhotoAction(serviceAvailable: true, unit: unit, photos: nil))
        XCTAssertTrue(PropertyOverviewMetrics.shouldShowAddPhotoAction(serviceAvailable: true, unit: unit, photos: []))
        XCTAssertFalse(PropertyOverviewMetrics.shouldShowAddPhotoAction(serviceAvailable: false, unit: unit, photos: []))

        let archived = UnitPhotoRecord(id: "photo-old", propertyId: unit.propertyId, unitId: unit.id, storagePath: "private/old.jpg", caption: "", sortOrder: 0, isCover: true, sharedWithTenants: false, width: nil, height: nil, sizeBytes: nil, archivedAt: "2026-12-13", createdAt: nil, updatedAt: nil)
        XCTAssertTrue(PropertyOverviewMetrics.shouldShowAddPhotoAction(serviceAvailable: true, unit: unit, photos: [archived]))

        var active = archived
        active.archivedAt = nil
        XCTAssertFalse(PropertyOverviewMetrics.shouldShowAddPhotoAction(serviceAvailable: true, unit: unit, photos: [active]))

        let otherUnit = UnitPhotoRecord(id: "photo-other", propertyId: unit.propertyId, unitId: "unit-b", storagePath: "private/other.jpg", caption: "", sortOrder: 0, isCover: true, sharedWithTenants: false, width: nil, height: nil, sizeBytes: nil, archivedAt: nil, createdAt: nil, updatedAt: nil)
        XCTAssertTrue(PropertyOverviewMetrics.shouldShowAddPhotoAction(serviceAvailable: true, unit: unit, photos: [otherUnit]))
    }

    func testUnitContentFailureIsNotAnEmptyListAndRetryRecovers() async {
        let service = StubPropertyService()
        service.items = [
            ProfileItemRecord(id: "item-a", propertyId: "property-1", unitId: "unit-a", category: "internet", title: "Wi-Fi", body: "", sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
        ]
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )
        service.failNextLoadItems = true

        let loaded = await model.load()

        XCTAssertTrue(loaded)
        XCTAssertTrue(model.didLoadUnits)
        XCTAssertFalse(model.didLoadUnitContent)
        XCTAssertEqual(model.unitContentError, .server)
        XCTAssertTrue(model.visibleItems.isEmpty)

        let reloaded = await model.load()

        XCTAssertTrue(reloaded)
        XCTAssertTrue(model.didLoadUnitContent)
        XCTAssertNil(model.unitContentError)
        XCTAssertEqual(model.visibleItems.map(\.id), ["item-a"])
    }

    func testRefreshToZeroUnitsClearsPreviousUnitContent() async {
        let service = StubPropertyService()
        service.items = [
            ProfileItemRecord(id: "item-a", propertyId: "property-1", unitId: "unit-a", category: "internet", title: "Wi-Fi", body: "", sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
        ]
        service.audit = [AuditEventRecord(id: 1, action: "item.created", entityType: "item", createdAt: nil)]
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )
        let initialLoad = await model.load()
        XCTAssertTrue(initialLoad)
        XCTAssertEqual(model.items.map(\.id), ["item-a"])
        XCTAssertEqual(model.audit.map(\.id), [1])

        service.returnNoUnits = true
        let emptyLoad = await model.load()

        XCTAssertTrue(emptyLoad)
        XCTAssertTrue(model.didLoadUnits)
        XCTAssertEqual(model.selectedUnitId, "")
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertTrue(model.audit.isEmpty)
        XCTAssertTrue(model.didLoadUnitContent)
        XCTAssertNil(model.unitContentError)
    }

    func testCreatedUnitDoesNotKeepPreviousContentWhenRefreshTokenFails() async {
        let service = StubPropertyService()
        service.items = [
            ProfileItemRecord(id: "item-a", propertyId: "property-1", unitId: "unit-a", category: "internet", title: "Wi-Fi", body: "", sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
        ]
        service.audit = [AuditEventRecord(id: 1, action: "item.created", entityType: "item", createdAt: nil)]
        let tokens = TokenController()
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { try tokens.token() },
            membership: membership(),
            ownerId: "owner-1"
        )
        let initialLoad = await model.load()
        XCTAssertTrue(initialLoad)
        tokens.failCall = 3

        var draft = UnitDraft()
        draft.name = "New unit"
        let created = await model.createUnit(draft: draft)

        XCTAssertNotNil(created)
        XCTAssertEqual(model.selectedUnitId, created?.id)
        XCTAssertFalse(model.didLoadUnitContent)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(model.audit.isEmpty)

        tokens.failCall = nil
        service.items = []
        service.audit = []
        let reloaded = await model.load()
        XCTAssertTrue(reloaded)
        XCTAssertTrue(model.didLoadUnitContent)
        XCTAssertNil(model.unitContentError)
        XCTAssertTrue(model.items.isEmpty)
    }

    func testCreatedItemClosesAsSavedEvenIfContentRefreshTokenFails() async {
        let service = StubPropertyService()
        let tokens = TokenController()
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { try tokens.token() },
            membership: membership(),
            ownerId: "owner-1"
        )
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        tokens.failCall = 3
        var draft = ProfileItemDraft()
        draft.category = .internet
        draft.title = "Parking code"

        let saved = await model.createItem(draft: draft)

        XCTAssertTrue(saved)
        XCTAssertEqual(service.createdItemScope, "property-1/unit-a")
        XCTAssertFalse(model.didLoadUnitContent)
        XCTAssertEqual(model.unitContentError, .server)
        XCTAssertNil(model.error)

        tokens.failCall = nil
        let reloaded = await model.load()
        XCTAssertTrue(reloaded)
        XCTAssertTrue(model.didLoadUnitContent)
        XCTAssertEqual(model.visibleItems.filter { $0.title == "Parking code" }.count, 1)
    }

    func testSuccessfulItemUpdateClosesAsSavedEvenIfContentRefreshFails() async {
        let service = StubPropertyService()
        let item = ProfileItemRecord(
            id: "item-a", propertyId: "property-1", unitId: "unit-a",
            category: "internet", title: "Old title", body: "", sortOrder: 0,
            archivedAt: nil, createdAt: nil, updatedAt: nil
        )
        service.items = [item]
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" },
            membership: membership(), ownerId: "owner-1"
        )
        _ = await model.load()
        service.failNextLoadItems = true
        var draft = ProfileItemDraft(record: item)
        draft.title = "Updated title"

        let saved = await model.updateItem(item, draft: draft)

        XCTAssertTrue(saved)
        XCTAssertEqual(service.updatedItemTitles, ["Updated title"])
        XCTAssertNil(model.error)
        XCTAssertEqual(model.unitContentError, .server)
        XCTAssertFalse(model.didLoadUnitContent)
    }

    func testFailedItemUpdateStaysAFailureWithoutRefresh() async {
        let service = StubPropertyService()
        let item = ProfileItemRecord(
            id: "item-a", propertyId: "property-1", unitId: "unit-a",
            category: "internet", title: "Old title", body: "", sortOrder: 0,
            archivedAt: nil, createdAt: nil, updatedAt: nil
        )
        service.items = [item]
        service.failNextUpdateItem = true
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" },
            membership: membership(), ownerId: "owner-1"
        )
        _ = await model.load()
        var draft = ProfileItemDraft(record: item)
        draft.title = "Not saved"

        let saved = await model.updateItem(item, draft: draft)

        XCTAssertFalse(saved)
        XCTAssertEqual(service.updatedItemTitles, [])
        XCTAssertEqual(model.error, .server)
        XCTAssertNil(model.unitContentError)
        XCTAssertTrue(model.didLoadUnitContent)
    }

    func testFailedItemCreationStaysAFailureWithoutRefresh() async {
        let service = StubPropertyService()
        service.failNextCreateItem = true
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )
        _ = await model.load()
        var draft = ProfileItemDraft()
        draft.category = .internet
        draft.title = "Not saved"

        let saved = await model.createItem(draft: draft)

        XCTAssertFalse(saved)
        XCTAssertEqual(model.error, .server)
        XCTAssertNil(service.createdItemScope)
        XCTAssertTrue(model.items.isEmpty)
    }

    func testAuditFailureIsNotAConfirmedEmptyTimeline() async {
        let service = StubPropertyService()
        service.failNextLoadAudit = true
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )

        let loaded = await model.load()

        XCTAssertTrue(loaded)
        XCTAssertFalse(model.didLoadUnitContent)
        XCTAssertEqual(model.unitContentError, .server)
        XCTAssertTrue(model.audit.isEmpty)
    }

    func testSuccessfulEmptyUnitContentIsConfirmed() async {
        let service = StubPropertyService()
        service.items = []
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )

        let loaded = await model.load()

        XCTAssertTrue(loaded)
        XCTAssertTrue(model.didLoadUnitContent)
        XCTAssertNil(model.unitContentError)
        XCTAssertTrue(model.visibleItems.isEmpty)
        XCTAssertTrue(model.audit.isEmpty)
    }

    func testCreateItemUsesOnlySelectedPropertyAndUnit() async {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        await model.load()
        var draft = ProfileItemDraft()
        draft.title = "Parking"
        draft.body = "Use permit A"
        let created = await model.createItem(draft: draft)
        XCTAssertTrue(created)
        XCTAssertEqual(service.createdItemScope, "property-1/unit-a")
        XCTAssertEqual(model.visibleItems.count, 1)
    }

    func testWholeHomeCreationHasNoUnitAndBlocksDuplicateSubmit() async {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: nil, ownerId: "owner-1"
        )
        var draft = PropertyDraft()
        draft.name = "Maple House"

        let first = await model.createWholeHomeProperty(draft: draft, wholeHomeUnitName: "Whole home")
        let second = await model.createWholeHomeProperty(draft: draft, wholeHomeUnitName: "Whole home")

        XCTAssertTrue(first)
        XCTAssertTrue(second)
        XCTAssertEqual(service.createdProperties, 1)
        XCTAssertEqual(service.createdUnits, 0)
        XCTAssertEqual(service.loadUnitsCalls, 0)
        XCTAssertTrue(model.units.isEmpty)
        XCTAssertEqual(model.selectedUnitId, "")
        XCTAssertNil(model.selectedUnit)
        XCTAssertTrue(model.isWholeHomeLayout)
        XCTAssertNil(model.pendingWholeHomePropertyId)
        XCTAssertEqual(model.notice, .propertyWholeHomeReady)
        XCTAssertTrue(model.canManageTenantAccess)
        XCTAssertTrue(model.didLoadUnitContent)
        XCTAssertEqual(model.preferredMembershipContextKey, MembershipContextKey(
            appRole: .landlord, propertyId: "property-new-1", unitId: nil, tenancyId: nil
        ))

        var item = ProfileItemDraft()
        item.title = "Property Wi-Fi"
        let createdItem = await model.createItem(draft: item)
        XCTAssertTrue(createdItem)
        XCTAssertEqual(service.createdItemScope, "property-new-1/nil")
    }

    func testPreparingAnotherNewPropertyAllowsSavingAfterPreviousCreation() async {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: nil, ownerId: "owner-1"
        )
        var draft = PropertyDraft()
        draft.name = "First House"

        let first = await model.createWholeHomeProperty(draft: draft, wholeHomeUnitName: "Whole home")
        XCTAssertTrue(first)
        model.prepareForNewProperty()
        draft.name = "Second House"
        let second = await model.createWholeHomeProperty(draft: draft, wholeHomeUnitName: "Whole home")
        XCTAssertTrue(second)

        XCTAssertEqual(service.createdProperties, 2)
        XCTAssertEqual(service.createdUnits, 0)
        XCTAssertEqual(model.selectedPropertyId, "property-new-2")
        XCTAssertEqual(model.preferredMembershipContextKey?.propertyId, "property-new-2")
        XCTAssertNil(model.preferredMembershipContextKey?.unitId)
    }

    func testWholeHomeCreationDoesNotCallUnitCreationEvenWhenStubWouldFail() async {
        let service = StubPropertyService()
        service.failNextUnitCreation = true
        let model = PropertyWorkspaceModel(
            service: service, tokenProvider: { "token" }, membership: nil, ownerId: "owner-1"
        )
        var draft = PropertyDraft()
        draft.name = "Maple House"

        let created = await model.createWholeHomeProperty(draft: draft, wholeHomeUnitName: "Ignored name")
        XCTAssertTrue(created)
        XCTAssertNil(model.error)
        XCTAssertEqual(service.createdProperties, 1)
        XCTAssertEqual(service.createdUnits, 0)
        XCTAssertNil(model.pendingWholeHomePropertyId)
        XCTAssertNil(model.preferredMembershipContextKey?.unitId)
    }

    func testCreatedUnitIsReturnedEvenWhenFollowUpRefreshFails() async {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )
        await model.load()
        service.failNextLoadItems = true
        var draft = UnitDraft()
        draft.name = "Casita"

        let created = await model.createUnit(draft: draft)

        XCTAssertNotNil(created)
        XCTAssertEqual(created?.propertyId, "property-1")
        XCTAssertEqual(model.selectedUnitId, created?.id)
        XCTAssertEqual(model.units.count, 2)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.unitContentError, .server)
        XCTAssertFalse(model.didLoadUnitContent)
    }

    func testCreatingPropertyClearsStaleExplicitInitialUnitBeforeRefresh() async {
        let service = StubPropertyService()
        service.failNextLoadUnits = true
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1",
            initialPropertyID: "property-1",
            initialUnitID: "unit-a"
        )
        _ = await model.load()
        XCTAssertFalse(model.didLoadUnits)

        var draft = PropertyDraft()
        draft.name = "New Empty House"
        let created = await model.createProperty(draft: draft, setup: .multiUnit)
        XCTAssertTrue(created)
        XCTAssertEqual(model.selectedPropertyId, "property-new-1")
        XCTAssertTrue(model.didLoadUnits)

        let reloaded = await model.load()

        XCTAssertTrue(reloaded)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.selectedPropertyId, "property-new-1")
        XCTAssertTrue(model.units.isEmpty)
    }

    func testStaleInitialLoadCannotAuthorizeAutoOpenAfterManualPropertySwitch() async {
        let service = StubPropertyService()
        service.addSecondaryProperty = true
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1",
            initialPropertyID: "property-1",
            initialUnitID: "unit-a"
        )
        let oldRequestStarted = XCTestExpectation(description: "Initial A unit request started")
        service.oldUnitRequestExpectation = oldRequestStarted
        service.delayOldPropertyUnits = true

        let initialLoad = Task { await model.load() }
        await fulfillment(of: [oldRequestStarted], timeout: 2)

        let secondary = try? XCTUnwrap(service.availableProperties.first { $0.id == "property-2" })
        guard let secondary else { return XCTFail("Missing secondary property fixture") }
        await model.selectProperty(secondary)
        XCTAssertTrue(model.didLoadProperties)
        XCTAssertTrue(model.didLoadUnits)
        XCTAssertEqual(model.selectedPropertyId, "property-2")
        XCTAssertEqual(model.selectedUnitId, "unit-b")

        service.releaseOldPropertyUnits()
        let initialResult = await initialLoad.value

        XCTAssertFalse(initialResult)
        XCTAssertEqual(model.selectedPropertyId, "property-2")
        XCTAssertEqual(model.selectedUnitId, "unit-b")
        XCTAssertEqual(model.selectedUnit?.id, "unit-b")
    }

    func testDelayedOldPropertyResponseCannotPopulateNewPropertyWorkspace() async {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(
            service: service,
            tokenProvider: { "token" },
            membership: membership(),
            ownerId: "owner-1"
        )
        await model.load()
        let oldRequestStarted = XCTestExpectation(description: "Old property unit request started")
        service.oldUnitRequestExpectation = oldRequestStarted
        service.delayOldPropertyUnits = true

        let oldLoad = Task { await model.load() }
        await fulfillment(of: [oldRequestStarted], timeout: 2)

        var draft = PropertyDraft()
        draft.name = "Genter St."
        let created = await model.createProperty(draft: draft, setup: .multiUnit)
        XCTAssertTrue(created)

        service.releaseOldPropertyUnits()
        await oldLoad.value

        XCTAssertEqual(model.selectedPropertyId, "property-new-1")
        XCTAssertEqual(model.selectedUnitId, "")
        XCTAssertNil(model.selectedUnit)
        XCTAssertTrue(model.units.isEmpty)
        XCTAssertFalse(model.isLoading)
    }

    func testPropertyDeleteBlockKeepsSelectionAndShowsDependencies() async throws {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let property = try XCTUnwrap(model.selectedProperty)
        service.deletePropertyResult = PropertyDeletionResult(deleted: false, reason: "dependencies", dependencies: [PropertyDeletionDependency(table: "tenancies", count: 2)])

        let deleted = await model.deleteProperty(property)

        XCTAssertFalse(deleted)
        XCTAssertEqual(model.selectedPropertyId, property.id)
        XCTAssertEqual(model.properties.count, 1)
        XCTAssertEqual(model.deletionBlock?.dependencies.first?.table, "tenancies")
        XCTAssertFalse(model.didDeleteSelectedProperty)
    }

    func testPropertyDeleteSuccessClearsSelectionAndNotifiesPortfolio() async throws {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let property = try XCTUnwrap(model.selectedProperty)
        let expectation = expectation(forNotification: .propertyPortfolioDidChange, object: nil)

        let deleted = await model.deleteProperty(property)

        XCTAssertTrue(deleted)
        XCTAssertTrue(model.properties.isEmpty)
        XCTAssertTrue(model.selectedPropertyId.isEmpty)
        XCTAssertTrue(model.didDeleteSelectedProperty)
        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func testPropertyDeleteResponseAfterSwitchingPropertyDoesNotClearNewSelection() async throws {
        let service = StubPropertyService()
        service.addSecondaryProperty = true
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let original = try XCTUnwrap(model.selectedProperty)
        let deletionStarted = expectation(description: "property deletion started")
        service.deletePropertyStarted = deletionStarted

        let deletion = Task { await model.deleteProperty(original) }
        await fulfillment(of: [deletionStarted], timeout: 2)
        let second = try XCTUnwrap(model.properties.first { $0.id == "property-2" })
        await model.selectProperty(second)
        service.releasePendingPropertyDeletion()
        let deleted = await deletion.value

        XCTAssertTrue(deleted)
        XCTAssertEqual(model.selectedPropertyId, "property-2")
        XCTAssertEqual(model.selectedUnitId, "unit-b")
        XCTAssertEqual(model.units.map(\.id), ["unit-b"])
        XCTAssertFalse(model.didDeleteSelectedProperty)
        XCTAssertNil(model.error)
        XCTAssertFalse(model.properties.contains { $0.id == original.id })
    }

    @MainActor
    func testUnitDeleteResponseAfterSwitchingPropertyDoesNotRemoveNewRoster() async throws {
        let service = StubPropertyService()
        service.addSecondaryProperty = true
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let original = try XCTUnwrap(model.selectedUnit)
        let deletionStarted = expectation(description: "unit deletion started")
        service.deleteUnitStarted = deletionStarted

        let deletion = Task { await model.deleteUnit(original) }
        await fulfillment(of: [deletionStarted], timeout: 2)
        let second = try XCTUnwrap(model.properties.first { $0.id == "property-2" })
        await model.selectProperty(second)
        service.releasePendingUnitDeletion()
        let deleted = await deletion.value

        XCTAssertTrue(deleted)
        XCTAssertEqual(model.selectedPropertyId, "property-2")
        XCTAssertEqual(model.selectedUnitId, "unit-b")
        XCTAssertEqual(model.units.map(\.id), ["unit-b"])
        XCTAssertNil(model.error)
        XCTAssertNil(model.deletionBlock)
    }

    func testLastUnitDeleteIsBlockedAndKeepsRoster() async throws {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let unit = try XCTUnwrap(model.selectedUnit)
        service.deleteUnitResult = PropertyDeletionResult(deleted: false, reason: "last_unit")

        let deleted = await model.deleteUnit(unit)

        XCTAssertFalse(deleted)
        XCTAssertEqual(model.units.map(\.id), ["unit-a"])
        XCTAssertEqual(model.selectedUnitId, unit.id)
        XCTAssertTrue(model.deletionBlock?.isLastUnit == true)
    }

    func testUsageModeUpdateRefreshesRosterAndKeepsFailureValue() async throws {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let unit = try XCTUnwrap(model.selectedUnit)

        let changed = await model.setUsageMode(unit, mode: .ownerOccupied)
        XCTAssertTrue(changed)
        XCTAssertEqual(model.selectedUnit?.usageMode, UnitUsageState.ownerOccupied.rawValue)
        XCTAssertEqual(service.updatedUnitDrafts.last?.usageMode, "owner_occupied")

        let rented = await model.setUsageMode(unit, mode: .rented)
        XCTAssertTrue(rented)
        XCTAssertEqual(model.selectedUnit?.usageMode, "rented")
        XCTAssertEqual(model.selectedUnit?.status, "occupied")
        XCTAssertEqual(service.updatedUnitDrafts.last?.status, "occupied")

        service.failNextUnitUpdate = true
        let failed = await model.setUsageMode(unit, mode: .unavailable)
        XCTAssertFalse(failed)
        XCTAssertEqual(model.selectedUnit?.usageMode, "rented")
        XCTAssertNotNil(model.error)
    }

    func testDeleteUnitSuccessRemovesOnlyTargetAndSelectsRemainingUnit() async throws {
        let service = StubPropertyService()
        service.additionalUnits = [UnitRecord(id: "unit-b", propertyId: "property-1", name: "B", bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available", archivedAt: nil)]
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        let target = try XCTUnwrap(model.units.first { $0.id == "unit-b" })

        let deleted = await model.deleteUnit(target)

        XCTAssertTrue(deleted)
        XCTAssertEqual(model.units.map(\.id), ["unit-a"])
        XCTAssertEqual(model.selectedUnitId, "unit-a")
        XCTAssertEqual(service.deleteUnitCalls, 1)
        let repeated = await model.deleteUnit(target)
        XCTAssertFalse(repeated)
        XCTAssertEqual(service.deleteUnitCalls, 1)
        XCTAssertFalse(model.deletingScopeIDs.contains(target.id))
    }


    @MainActor
    func testProfileItemDeleteFailureKeepsRecordAndSuccessRemovesIt() async throws {
        let service = StubPropertyService()
        let model = PropertyWorkspaceModel(service: service, tokenProvider: { "token" }, membership: membership(), ownerId: "owner-1")
        let item = ProfileItemRecord(id: "item-delete", propertyId: "property-1", unitId: "unit-a", category: "other", title: "Utility", body: "", sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
        service.items = [item]
        let loaded = await model.load()
        XCTAssertTrue(loaded)
        XCTAssertEqual(model.items.map(\.id), [item.id])
        service.failNextDeleteItem = true

        let failed = await model.deleteItem(item)
        XCTAssertFalse(failed)
        XCTAssertTrue(model.items.contains { $0.id == item.id })
        XCTAssertNotNil(model.error)

        let deleted = await model.deleteItem(item)
        XCTAssertTrue(deleted)
        XCTAssertFalse(model.items.contains { $0.id == item.id })
    }

    private func membership() -> Membership {
        Membership(membershipId: "property-1", propertyId: "property-1", propertyName: "Duplex", unitId: "unit-a", unitName: "Main", tenancyId: nil, role: "landlord", status: "active", joinedAt: nil)
    }
}

private final class StubPropertyService: PropertyDataServicing {
    var items: [ProfileItemRecord] = []
    var audit: [AuditEventRecord] = []
    var additionalUnits: [UnitRecord] = []
    var createdItemScope: String?
    var lastLoadedItemScope: String?
    var lastLoadedAttachmentScope: String?
    var lastLoadedAuditScope: String?
    var createdProperties = 0
    var createdUnits = 0
    var failNextUnitCreation = false
    var failNextLoadProperties = false
    var returnNoProperties = false
    var addSecondaryProperty = false
    var createdPropertyRecords: [PropertyRecord] = []
    var availableProperties: [PropertyRecord] {
        var result = [PropertyRecord(id: "property-1", ownerId: "owner-1", name: "Duplex", addressLine1: nil, addressLine2: nil, city: nil, state: nil, postalCode: nil, country: "US", propertyType: "multi_family", layoutMode: propertyLayoutMode, rentalIntent: nil, archivedAt: nil)]
        if addSecondaryProperty {
            result.append(PropertyRecord(id: "property-2", ownerId: "owner-1", name: "Second", addressLine1: nil, addressLine2: nil, city: nil, state: nil, postalCode: nil, country: "US", propertyType: "house", archivedAt: nil))
        }
        result.append(contentsOf: createdPropertyRecords)
        return result
    }
    var failNextLoadItems = false
    var nextLoadItemsError: AircncError?
    var failNextCreateItem = false
    var failNextUpdateItem = false
    var failNextDeleteItem = false
    var updatedItemTitles: [String] = []
    var failNextLoadAudit = false
    var failNextLoadUnits = false
    var nextLoadUnitsError: AircncError?
    var failUnitLoadsPersistently = false
    var propertyLayoutMode: PropertyLayoutMode? = nil
    var updatePropertyCalls = 0
    var updatedPropertyDrafts: [PropertyDraft] = []
    var updateUnitCalls = 0
    var updatedUnitDrafts: [UnitDraft] = []
    var failNextUnitUpdate = false
    var deletePropertyResult: PropertyDeletionResult?
    var deleteUnitResult: PropertyDeletionResult?
    var deletePropertyCalls = 0
    var deleteUnitCalls = 0
    var deletePropertyStarted: XCTestExpectation?
    var deleteUnitStarted: XCTestExpectation?
    private let propertyDeletionGate = DispatchSemaphore(value: 0)
    private let unitDeletionGate = DispatchSemaphore(value: 0)
    private var pendingPropertyDeletion = false
    private var pendingUnitDeletion = false
    var deletedUnitIDs: Set<String> = []
    var deleteAttempts = 0
    var loadUnitsCalls = 0
    var returnNoUnits = false
    var delayOldPropertyUnits = false
    var oldUnitRequestExpectation: XCTestExpectation?
    private let oldUnitRequestGate = DispatchSemaphore(value: 0)
    private var properties: [PropertyRecord] = []
    private var unitsByProperty: [String: [UnitRecord]] = [:]

    func releaseOldPropertyUnits() {
        oldUnitRequestGate.signal()
    }

    func releasePendingPropertyDeletion() {
        if pendingPropertyDeletion { propertyDeletionGate.signal() }
    }

    func releasePendingUnitDeletion() {
        if pendingUnitDeletion { unitDeletionGate.signal() }
    }

    func loadProperties(ownerId: String, accessToken: String) async throws -> [PropertyRecord] {
        if failNextLoadProperties {
            failNextLoadProperties = false
            throw AircncError(.server)
        }
        if returnNoProperties { return [] }
        return availableProperties
    }
    func createProperty(_ draft: PropertyDraft, accessToken: String) async throws -> PropertyRecord {
        createdProperties += 1
        let property = PropertyRecord(
            id: "property-new-\(createdProperties)", ownerId: "owner-1", name: draft.trimmedName,
            addressLine1: nil, addressLine2: nil, city: nil, state: nil, postalCode: nil,
            country: "US", propertyType: "house", layoutMode: draft.preservesUnsetLayoutMode ? nil : draft.layoutMode,
            rentalIntent: draft.rentalIntent, archivedAt: nil
        )
        properties.append(property)
        createdPropertyRecords.append(property)
        return property
    }
    func loadProperty(id: String, accessToken: String) async throws -> PropertyRecord { fatalError() }
    func updateProperty(id: String, draft: PropertyDraft, archived: Bool?, accessToken: String) async throws -> PropertyRecord {
        updatePropertyCalls += 1
        updatedPropertyDrafts.append(draft)
        if !draft.preservesUnsetLayoutMode {
            propertyLayoutMode = draft.layoutMode
        }
        let current = availableProperties.first { $0.id == id }!
        return PropertyRecord(
            id: id, ownerId: current.ownerId, name: draft.trimmedName,
            addressLine1: draft.addressLine1, addressLine2: draft.addressLine2,
            city: draft.city, state: draft.state, postalCode: draft.postalCode,
            country: draft.country, propertyType: draft.propertyType,
            layoutMode: propertyLayoutMode, rentalIntent: draft.rentalIntent, archivedAt: archived == true ? "2026-12-11" : current.archivedAt
        )
    }
    func createUnit(propertyId: String, draft: UnitDraft, accessToken: String) async throws -> UnitRecord {
        if failNextUnitCreation {
            failNextUnitCreation = false
            throw AircncError(.server)
        }
        createdUnits += 1
        let unit = UnitRecord(
            id: "unit-new-\(createdUnits)", propertyId: propertyId, name: draft.name,
            bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available", archivedAt: nil
        )
        unitsByProperty[propertyId, default: []].append(unit)
        return unit
    }
    func loadUnits(propertyId: String, accessToken: String) async throws -> [UnitRecord] {
        loadUnitsCalls += 1
        if let nextLoadUnitsError {
            self.nextLoadUnitsError = nil
            throw nextLoadUnitsError
        }
        if failNextLoadUnits || failUnitLoadsPersistently {
            failNextLoadUnits = false
            throw AircncError(.server)
        }
        if returnNoUnits { return [] }
        if propertyId == "property-1" {
            if delayOldPropertyUnits {
                delayOldPropertyUnits = false
                oldUnitRequestExpectation?.fulfill()
                oldUnitRequestGate.wait()
            }
            return ([UnitRecord(id: "unit-a", propertyId: propertyId, name: "Main", bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available", archivedAt: nil)] + additionalUnits).filter { !deletedUnitIDs.contains($0.id) }
        }
        if propertyId == "property-2" {
            return [UnitRecord(id: "unit-b", propertyId: propertyId, name: "Second Unit", bedrooms: nil, bathrooms: nil, squareFeet: nil, status: "available", archivedAt: nil)]
        }
        return unitsByProperty[propertyId] ?? []
    }
    func updateUnit(id: String, propertyId: String, draft: UnitDraft, archived: Bool?, accessToken: String) async throws -> UnitRecord {
        updateUnitCalls += 1
        if failNextUnitUpdate {
            failNextUnitUpdate = false
            throw AircncError(.server)
        }
        updatedUnitDrafts.append(draft)
        return UnitRecord(id: id, propertyId: propertyId, name: draft.trimmedName, bedrooms: draft.bedrooms.isEmpty ? nil : Double(draft.bedrooms), bathrooms: draft.bathrooms.isEmpty ? nil : Double(draft.bathrooms), squareFeet: draft.squareFeet.isEmpty ? nil : Int(draft.squareFeet), status: draft.status, usageMode: draft.usageMode, archivedAt: archived == true ? "2026-12-12T00:00:00Z" : nil)
    }
    func deleteProperty(id: String, accessToken: String) async throws -> PropertyDeletionResult {
        deletePropertyCalls += 1
        deleteAttempts += 1
        if let started = deletePropertyStarted {
            deletePropertyStarted = nil
            pendingPropertyDeletion = true
            started.fulfill()
            propertyDeletionGate.wait()
            pendingPropertyDeletion = false
        }
        if let deletePropertyResult { return deletePropertyResult }
        return PropertyDeletionResult(deleted: true)
    }
    func deleteUnit(id: String, propertyId: String, accessToken: String) async throws -> PropertyDeletionResult {
        deleteUnitCalls += 1
        deleteAttempts += 1
        if let started = deleteUnitStarted {
            deleteUnitStarted = nil
            pendingUnitDeletion = true
            started.fulfill()
            unitDeletionGate.wait()
            pendingUnitDeletion = false
        }
        if let deleteUnitResult { return deleteUnitResult }
        deletedUnitIDs.insert(id)
        return PropertyDeletionResult(deleted: true)
    }
    func loadItems(propertyId: String, unitId: String?, accessToken: String) async throws -> [ProfileItemRecord] {
        lastLoadedItemScope = "\(propertyId)/\(unitId ?? "nil")"
        if let nextLoadItemsError {
            self.nextLoadItemsError = nil
            throw nextLoadItemsError
        }
        if failNextLoadItems {
            failNextLoadItems = false
            throw AircncError(.server)
        }
        return items
    }
    func createItem(propertyId: String, unitId: String?, draft: ProfileItemDraft, accessToken: String) async throws -> ProfileItemRecord {
        if failNextCreateItem {
            failNextCreateItem = false
            throw AircncError(.server)
        }
        createdItemScope = "\(propertyId)/\(unitId ?? "nil")"
        let item = ProfileItemRecord(id: "new", propertyId: propertyId, unitId: unitId, category: draft.category.rawValue, title: draft.trimmedTitle, body: draft.body, sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
        items.append(item)
        return item
    }
    func deleteItem(_ item: ProfileItemRecord, accessToken: String) async throws {
        if failNextDeleteItem {
            failNextDeleteItem = false
            throw AircncError(.server)
        }
        items.removeAll { $0.id == item.id }
    }
    func deleteAttachment(_ attachment: AttachmentRecord, accessToken: String) async throws {}
    func updateItem(_ item: ProfileItemRecord, draft: ProfileItemDraft, archived: Bool?, accessToken: String) async throws -> ProfileItemRecord {
        if failNextUpdateItem {
            failNextUpdateItem = false
            throw AircncError(.server)
        }
        updatedItemTitles.append(draft.trimmedTitle)
        let updated = ProfileItemRecord(
            id: item.id, propertyId: item.propertyId, unitId: item.unitId,
            category: draft.category.rawValue, title: draft.trimmedTitle,
            body: draft.body, sortOrder: item.sortOrder, archivedAt: archived == true ? "2026-12-10T12:00:00Z" : item.archivedAt,
            createdAt: item.createdAt, updatedAt: nil
        )
        items = items.map { $0.id == item.id ? updated : $0 }
        return updated
    }
    func loadAttachments(propertyId: String, unitId: String?, accessToken: String) async throws -> [AttachmentRecord] {
        lastLoadedAttachmentScope = "\(propertyId)/\(unitId ?? "nil")"
        return []
    }
    func addAttachment(to item: ProfileItemRecord, file: AttachmentFile, accessToken: String) async throws -> AttachmentRecord { fatalError() }
    func updateAttachment(_ attachment: AttachmentRecord, archived: Bool, accessToken: String) async throws -> AttachmentRecord { fatalError() }
    func signedAttachmentURL(_ attachment: AttachmentRecord, accessToken: String) async throws -> URL { fatalError() }
    func loadAudit(propertyId: String, unitId: String?, accessToken: String) async throws -> [AuditEventRecord] {
        lastLoadedAuditScope = "\(propertyId)/\(unitId ?? "nil")"
        if failNextLoadAudit {
            failNextLoadAudit = false
            throw AircncError(.server)
        }
        return audit
    }
}

private final class TokenController {
    var callCount = 0
    var failCall: Int?

    func token() throws -> String {
        callCount += 1
        if callCount == failCall { throw AircncError(.server) }
        return "token"
    }
}
