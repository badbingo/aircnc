import XCTest
@testable import Aircnc

final class MarketplaceModelTests: XCTestCase {
    func testPublicListingDecodesOnlyAllowlistedLocationAndPhotoFields() throws {
        let listingID = "11111111-1111-4111-8111-111111111111"
        let photoID = "22222222-2222-4222-8222-222222222222"
        let folder = "33333333-3333-4333-8333-333333333333"
        let file = "44444444-4444-4444-8444-444444444444.jpg"
        let json = """
        {
          "id": "\(listingID)",
          "title": "Sunny unit",
          "description": "Bright home",
          "area_summary": "Austin, TX",
          "rent_amount": "2450.50",
          "rent_currency": "USD",
          "bedrooms": 2.5,
          "bathrooms": "1.5",
          "square_feet": 980,
          "available_from": "2027-01-15",
          "highlights": ["parking"],
          "pets_allowed": true,
          "published_version": 4,
          "published_at": "2026-12-09T01:02:03Z",
          "cover_photo": {
            "photo_id": "\(photoID)",
            "caption": "Living room",
            "public_path": "\(folder)/\(file)"
          },
          "photos": [],
          "address_line1": "123 Secret Street",
          "postal_code": "78701",
          "owner_phone": "+15550000000",
          "owner_email": "owner@example.com",
          "purchase_documents": ["secret.pdf"],
          "original_storage_path": "properties/private/original.jpg"
        }
        """
        let data = Data(json.utf8)
        let listing = try JSONDecoder().decode(MarketListing.self, from: data)

        XCTAssertEqual(listing.id, listingID)
        XCTAssertEqual(listing.areaSummary, "Austin, TX")
        XCTAssertEqual(listing.rentAmount, Decimal(string: "2450.50"))
        XCTAssertEqual(listing.bedrooms, 2.5)
        XCTAssertEqual(listing.bathrooms, 1.5)
        XCTAssertEqual(listing.squareFeet, 980)
        XCTAssertEqual(listing.publishedVersion, 4)
        XCTAssertEqual(listing.coverPhoto?.publicPath, "\(folder)/\(file)")

        // Unknown private keys are ignored by Decodable. Also verify the stored
        // public value surface has no address/contact/document properties.
        let labels = Mirror(reflecting: listing).children.compactMap(\.label)
        for forbidden in ["addressLine1", "address", "postalCode", "phone", "email", "purchaseDocuments", "originalStoragePath"] {
            XCTAssertFalse(labels.contains(forbidden), "Unexpected public listing property: \(forbidden)")
        }
        let photoLabels = Mirror(reflecting: listing.coverPhoto!).children.compactMap(\.label)
        XCTAssertFalse(photoLabels.contains("originalPath"))
        XCTAssertFalse(photoLabels.contains("storagePath"))
    }

    func testPhotoPathRejectsOriginalPathsURLsAndTraversal() {
        let folder = "33333333-3333-4333-8333-333333333333"
        let file = "44444444-4444-4444-8444-444444444444.webp"
        XCTAssertEqual(MarketPhoto.safePublicPath("\(folder)/\(file)"), "\(folder)/\(file)")
        XCTAssertNil(MarketPhoto.safePublicPath("properties/original/home.jpg"))
        XCTAssertNil(MarketPhoto.safePublicPath("https://example.com/\(folder)/\(file)"))
        XCTAssertNil(MarketPhoto.safePublicPath("/\(folder)/\(file)"))
        XCTAssertNil(MarketPhoto.safePublicPath("\(folder)/../\(file)"))
        XCTAssertNil(MarketPhoto.safePublicPath(nil))
    }

    func testApplicationAndListingStatusesDecodeForwardCompatibleValues() {
        XCTAssertEqual(try decodeStatus(#""new""#), .new)
        XCTAssertEqual(try decodeStatus(#""reviewing""#), .reviewing)
        XCTAssertEqual(try decodeStatus(#""shortlisted""#), .shortlisted)
        XCTAssertEqual(try decodeStatus(#""accepted""#), .accepted)
        XCTAssertEqual(try decodeStatus(#""rejected""#), .rejected)
        XCTAssertEqual(try decodeStatus(#""withdrawn""#), .withdrawn)
        XCTAssertEqual(try decodeStatus(#""future_status""#), .unknown("future_status"))

        XCTAssertTrue(MarketplaceApplicationStatus.new.canWithdraw)
        XCTAssertTrue(MarketplaceApplicationStatus.reviewing.canWithdraw)
        XCTAssertFalse(MarketplaceApplicationStatus.shortlisted.canWithdraw == false)
        XCTAssertFalse(MarketplaceApplicationStatus.rejected.canWithdraw)
        XCTAssertFalse(MarketplaceApplicationStatus.accepted.canWithdraw)
        XCTAssertTrue(MarketplaceApplicationStatus.accepted.canMessage)
        XCTAssertFalse(MarketplaceApplicationStatus.accepted.canSendRentalOffer)
        XCTAssertFalse(MarketplaceApplicationStatus.rejected.canSendRentalOffer)
        XCTAssertTrue(MarketplaceApplicationStatus.shortlisted.canSendRentalOffer)
        XCTAssertTrue(MarketplaceApplicationStatus.allowedTransitions(from: .accepted, actor: .landlord).isEmpty)
        XCTAssertTrue(MarketplaceApplicationStatus.allowedTransitions(from: .accepted, actor: .applicant).isEmpty)
        XCTAssertFalse(MarketplaceApplicationStatus.withdrawn.canMessage)
        XCTAssertEqual(
            MarketplaceApplicationStatus.allowedTransitions(from: .new, actor: .landlord),
            [.reviewing, .shortlisted, .rejected]
        )
        XCTAssertEqual(
            MarketplaceApplicationStatus.allowedTransitions(from: .new, actor: .applicant),
            [.withdrawn]
        )
        XCTAssertEqual(
            try JSONDecoder().decode(MarketplaceListingStatus.self, from: Data(#""published""#.utf8)),
            .published
        )
        XCTAssertEqual(
            try JSONDecoder().decode(MarketplaceListingStatus.self, from: Data(#""archived_v2""#.utf8)),
            .unknown("archived_v2")
        )
        XCTAssertEqual(MarketplaceListingStatus.paused.allowedTransitions, [.published, .rented, .closed])
    }

    func testMoneyAndTimestampDateOnlyDecoding() throws {
        let json = """
        {"id":"a","listing_id":"b","form_version_id":"c","answers":{},"status":"new",
         "submitted_at":"2026-12-09T01:02:03.456Z","last_status_at":null,"updated_at":null}
        """
        let application = try JSONDecoder().decode(MarketplaceApplication.self, from: Data(json.utf8))
        let submitted = try XCTUnwrap(application.submittedDate)
        XCTAssertEqual(submitted.timeIntervalSince1970, 1_796_778_123.456, accuracy: 0.001)
        XCTAssertNil(application.formSnapshot)

        let available = try XCTUnwrap(MarketplaceDates.dateOnly("2027-01-15"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = calendar.dateComponents([.year, .month, .day], from: available)
        XCTAssertEqual(components.year, 2027)
        XCTAssertEqual(components.month, 1)
        XCTAssertEqual(components.day, 15)
        XCTAssertNil(MarketplaceDates.dateOnly("2027-02-30"))
        XCTAssertNil(MarketplaceDates.dateOnly("15/01/2027"))
        XCTAssertTrue(MarketplaceDates.isValidDateOnly("2028-02-29"))

        let usd = MarketplaceFormat.money(Decimal(string: "2450")!, currency: "USD")
        XCTAssertTrue(usd.contains("2,450") || usd.contains("2450"), "Unexpected money format: \(usd)")
    }

    func testFormValidationRequiresFieldsAndBuildsTypedAnswers() throws {
        let fields = [
            MarketplaceApplicationField(key: "full_name", label: "Name", type: .text, required: true, options: [], order: 0),
            MarketplaceApplicationField(key: "move_in", label: "Move in", type: .date, required: true, options: [], order: 1),
            MarketplaceApplicationField(key: "income", label: "Income", type: .number, required: false, options: [], order: 2),
            MarketplaceApplicationField(key: "pets", label: "Pets", type: .multiselect, required: false, options: ["cat", "dog"], order: 3)
        ]
        let form = MarketplaceApplicationForm(formID: "f", versionID: "v", version: 2, fields: fields)
        var errors = form.validate(textValues: [:], selections: [:])
        XCTAssertEqual(errors["full_name"], "required")
        XCTAssertEqual(errors["move_in"], "required")

        errors = form.validate(
            textValues: ["full_name": "Alex", "move_in": "2027-02-30", "income": "not-number"],
            selections: ["pets": ["dragon"]]
        )
        XCTAssertEqual(errors["move_in"], "invalid")
        XCTAssertEqual(errors["income"], "invalid")
        XCTAssertEqual(errors["pets"], "invalid")

        errors = form.validate(
            textValues: ["full_name": "Alex", "move_in": "2027-01-15", "income": "8000"],
            selections: ["pets": ["cat", "dog"]]
        )
        XCTAssertTrue(errors.isEmpty)
        let answers = form.answers(
            textValues: ["full_name": "Alex", "move_in": "2027-01-15", "income": "8000"],
            selections: ["pets": ["cat", "dog"]]
        )
        XCTAssertEqual(answers["full_name"], .string("Alex"))
        XCTAssertEqual(answers["income"], .number(8_000))
        XCTAssertEqual(answers["pets"], .array([.string("cat"), .string("dog")]))
    }

    func testSearchFilterValidationRejectsInvalidRangeAndClampsLimit() throws {
        var filters = MarketplaceSearchFilters()
        filters.minRent = 3_000
        filters.maxRent = 2_000
        XCTAssertThrowsError(try filters.validated()) { error in
            XCTAssertEqual(error as? MarketplaceError, .invalidFilters)
        }

        filters.minRent = nil
        filters.maxRent = nil
        filters.limit = 500
        filters.offset = -10
        let valid = try filters.validated()
        XCTAssertEqual(valid.limit, 50)
        XCTAssertEqual(valid.offset, 0)
        XCTAssertTrue(valid.isEmpty)
    }

    func testSubmissionGuardBlocksConcurrentClicksAndKeepsRetryUUID() async {
        let submissionGuard = MarketplaceSubmissionGuard()
        let first = await submissionGuard.begin(key: "listing:version")
        XCTAssertNotNil(first)
        let secondClick = await submissionGuard.begin(key: "listing:version")
        XCTAssertNil(secondClick, "An in-flight click must not create another submission")

        await submissionGuard.end(key: "listing:version")
        let retry = await submissionGuard.begin(key: "listing:version")
        XCTAssertEqual(retry, first, "A failed attempt must reuse the same client submission UUID")
        await submissionGuard.end(key: "listing:version")

        await submissionGuard.reset(key: "listing:version")
        let fresh = await submissionGuard.begin(key: "listing:version")
        XCTAssertNotEqual(fresh, first)
        await submissionGuard.end(key: "listing:version")
    }

    func testPropertyScopeAcceptsWholeHomeNullAndRejectsCrossPropertyUnit() throws {
        let propertyA = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let propertyB = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        let unitA1 = "11111111-1111-4111-8111-111111111111"
        let unitA2 = "22222222-2222-4222-8222-222222222222"
        let unitB1 = "33333333-3333-4333-8333-333333333333"
        let wholeHome = MarketplacePropertyOption(
            id: propertyA, name: "Whole house", layoutMode: .wholeHome,
            units: []
        )
        XCTAssertNil(try wholeHome.validatedUnitID(nil))
        XCTAssertNil(try MarketplaceListingScope(property: wholeHome, unitID: nil).unitID)
        XCTAssertThrowsError(try wholeHome.validatedUnitID(unitA1)) { error in
            XCTAssertEqual(error as? MarketplaceError, .propertyScopeMismatch)
        }

        let multiUnit = MarketplacePropertyOption(
            id: propertyA, name: "Fourplex", layoutMode: .multiUnit,
            units: [
                MarketplaceUnitOption(id: unitA1, propertyID: propertyA, name: "A1"),
                MarketplaceUnitOption(id: unitA2, propertyID: propertyA, name: "A2")
            ]
        )
        XCTAssertThrowsError(try multiUnit.validatedUnitID(nil)) { error in
            XCTAssertEqual(error as? MarketplaceError, .unitRequired)
        }
        XCTAssertEqual(try multiUnit.validatedUnitID(unitA2), unitA2)
        XCTAssertThrowsError(try multiUnit.validatedUnitID(unitB1)) { error in
            XCTAssertEqual(error as? MarketplaceError, .propertyScopeMismatch)
        }

        let otherProperty = MarketplacePropertyOption(
            id: propertyB, name: "Other", layoutMode: .multiUnit,
            units: [MarketplaceUnitOption(id: unitB1, propertyID: propertyB, name: "B1")]
        )
        XCTAssertThrowsError(
            try MarketplaceListingScope(property: otherProperty, unitID: unitA1)
        ) { error in
            XCTAssertEqual(error as? MarketplaceError, .propertyScopeMismatch)
        }
    }

    func testManagedListingAndApplicationDecodeExplicitNullUnitWithoutFabrication() throws {
        let propertyID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let listingID = "11111111-1111-4111-8111-111111111111"
        let applicationID = "44444444-4444-4444-8444-444444444444"
        let formVersionID = "55555555-5555-4555-8555-555555555555"
        let listingJSON = """
        {"id":"\(listingID)","property_id":"\(propertyID)","unit_id":null,
         "status":"draft","title":"Whole home","description":"No unit",
         "rent_amount":"3200","rent_currency":"USD","revision":1}
        """
        let listing = try JSONDecoder().decode(ManagedMarketplaceListing.self, from: Data(listingJSON.utf8))
        XCTAssertEqual(listing.propertyID, propertyID)
        XCTAssertNil(listing.unitID)
        let scope = try MarketplaceListingScope(listing: listing)
        XCTAssertEqual(scope.propertyID, propertyID)
        XCTAssertNil(scope.unitID)

        let applicationJSON = """
        {"id":"\(applicationID)","listing_id":"\(listingID)",
         "property_id":"\(propertyID)","unit_id":null,
         "form_version_id":"\(formVersionID)","answers":{},"status":"new"}
        """
        let application = try JSONDecoder().decode(MarketplaceApplication.self, from: Data(applicationJSON.utf8))
        XCTAssertEqual(application.propertyID, propertyID)
        XCTAssertNil(application.unitID)
        XCTAssertTrue(application.exposesPropertyScope)
        XCTAssertTrue(application.exposesUnitScope)

        let inheritedOnlyJSON = """
        {"id":"\(applicationID)","listing_id":"\(listingID)",
         "form_version_id":"\(formVersionID)","answers":{},"status":"new"}
        """
        let inheritedOnly = try JSONDecoder().decode(
            MarketplaceApplication.self, from: Data(inheritedOnlyJSON.utf8)
        )
        XCTAssertNil(inheritedOnly.propertyID)
        XCTAssertNil(inheritedOnly.unitID)
        XCTAssertFalse(inheritedOnly.exposesPropertyScope)
        XCTAssertFalse(inheritedOnly.exposesUnitScope)

        let missingPropertyJSON = listingJSON.replacingOccurrences(
            of: "\"property_id\":\"\(propertyID)\",", with: ""
        )
        XCTAssertThrowsError(
            try JSONDecoder().decode(ManagedMarketplaceListing.self, from: Data(missingPropertyJSON.utf8))
        )
    }

    func testDatabaseScopeErrorsMapToReadableActions() {
        let mismatch = AircncError(.forbidden, detail: "property/unit mismatch or unit not in managed property")
        XCTAssertEqual(MarketplaceError(mismatch), .propertyScopeMismatch)
        let required = AircncError(.server, detail: "multi_unit listings/application forms require unit_id")
        XCTAssertEqual(MarketplaceError(required), .unitRequired)
        let active = AircncError(.server, detail: "active_listing_exists_for_scope")
        XCTAssertEqual(MarketplaceError(active), .conflict)
    }

    func testListingValuesRejectInvalidNumbersAndCurrency() throws {
        var values = MarketplaceListingValues(
            title: "Valid", description: nil, rentAmount: -1,
            rentCurrency: "usd", bedrooms: nil, bathrooms: nil, petsAllowed: nil
        )
        XCTAssertThrowsError(try values.validated()) {
            XCTAssertEqual($0 as? MarketplaceError, .invalidListingValues)
        }
        values.rentAmount = 2_500
        values.bedrooms = .infinity
        XCTAssertThrowsError(try values.validated())
        values.bedrooms = 2
        let valid = try values.validated()
        XCTAssertEqual(valid.rentCurrency, "USD")
    }

    @MainActor
    func testApplicationOfferComposerValidatesBeforeSendingAndRefreshesStatus() async throws {
        let service = ApplicationOfferRecordingService()
        let model = ListingApplicationsModel(listingID: "listing-a", service: service)
        let application = try XCTUnwrap(service.applications.first)
        await model.createRentalOffer(application)
        XCTAssertEqual(model.actionError, .invalidOfferTerms)
        XCTAssertTrue(service.offerInputs.isEmpty)

        model.offerRent[application.id] = "2600"
        model.offerStartsOn[application.id] = "01/01/2027"
        await model.createRentalOffer(application)
        XCTAssertEqual(model.actionError, .invalidOfferTerms)
        XCTAssertTrue(service.offerInputs.isEmpty)

        model.offerStartsOn[application.id] = "2027-01-01"
        model.offerEndsOn[application.id] = "2027-12-31"
        model.offerDeposit[application.id] = "2600"
        model.offerRuleTitle[application.id] = "Rules"
        await model.createRentalOffer(application)
        XCTAssertEqual(model.actionError, .rulesRequired)
        XCTAssertTrue(service.offerInputs.isEmpty)

        model.offerRuleBody[application.id] = "Quiet hours"
        await model.createRentalOffer(application)
        XCTAssertNil(model.actionError)
        let input = try XCTUnwrap(service.offerInputs.last)
        XCTAssertEqual(input.applicationID, application.id)
        XCTAssertEqual(input.monthlyRent, 2600)
        XCTAssertEqual(input.deposit, 2600)
        XCTAssertEqual(input.startsOn, "2027-01-01")
        XCTAssertEqual(input.endsOn, "2027-12-31")
        XCTAssertEqual(input.ruleTitle, "Rules")
        XCTAssertEqual(input.ruleBody, "Quiet hours")
        XCTAssertEqual(model.createdOffers[application.id]?.token, "offer-token")
        XCTAssertEqual(model.applications.first?.status, .shortlisted)
        XCTAssertEqual(service.listCalls, 1)
    }

    @MainActor
    func testRejectedApplicationClearsUnusedOfferAndRefreshesApplications() async throws {
        try await assertClosedApplicationClearsUnusedOffer(.rejected)
    }

    @MainActor
    func testWithdrawnApplicationClearsUnusedOfferAndRefreshesApplications() async throws {
        try await assertClosedApplicationClearsUnusedOffer(.withdrawn)
    }

    @MainActor
    func testApplicantWithdrawalUpdatesStatusAndExposesRevocationNoticeState() async throws {
        let service = ApplicationOfferRecordingService()
        let model = ApplicationDetailModel(applicationID: service.applications[0].id, service: service)
        await model.load()
        await model.withdraw()

        XCTAssertTrue(model.didWithdraw)
        XCTAssertNil(model.actionError)
        XCTAssertEqual(model.application?.status, .withdrawn)
    }

    @MainActor
    private func assertClosedApplicationClearsUnusedOffer(_ status: MarketplaceApplicationStatus) async throws {
        let service = ApplicationOfferRecordingService()
        let model = ListingApplicationsModel(listingID: "listing-a", service: service)
        await model.load()
        let application = try XCTUnwrap(model.applications.first)
        model.offerRent[application.id] = "2600"
        await model.createRentalOffer(application)
        XCTAssertNotNil(model.createdOffers[application.id])
        model.copiedOfferIDs.insert(application.id)
        let listCallsBeforeTransition = service.listCalls

        let shortlisted = try XCTUnwrap(model.applications.first)
        await model.transition(shortlisted, to: status)

        XCTAssertNil(model.actionError)
        XCTAssertNil(model.createdOffers[application.id])
        XCTAssertFalse(model.copiedOfferIDs.contains(application.id))
        XCTAssertEqual(model.applications.first?.status, status)
        XCTAssertEqual(service.listCalls, listCallsBeforeTransition + 1)
    }

    @MainActor
    func testClosedInquirySendReopensAndClearsDraftOnlyAfterSuccess() async throws {
        let service = InquiryRecordingService()
        let model = MarketInquiryConversationModel(inquiryID: "inquiry-a", service: service)
        await model.load()
        XCTAssertTrue(model.isClosed)
        model.draft = "  Please reopen  "
        await model.send(reopen: true)
        XCTAssertEqual(service.reopenFlags, [true])
        XCTAssertEqual(service.bodies, ["Please reopen"])
        XCTAssertEqual(model.draft, "")
        XCTAssertEqual(model.messages.count, 1)
        XCTAssertEqual(model.inquiry?.status, .waitingLandlord)
        XCTAssertEqual(service.readCalls, 2)

        service.failSend = true
        model.draft = "Keep this if offline"
        await model.send()
        XCTAssertEqual(model.actionError, .unavailable)
        XCTAssertEqual(model.draft, "Keep this if offline")
        XCTAssertEqual(model.messages.count, 1)
    }

    @MainActor
    func testStartInquiryLoadsMessagesAndMarksRead() async throws {
        let service = InquiryRecordingService()
        let model = MarketInquiryConversationModel(listingID: "listing-a", service: service)
        await model.load()
        XCTAssertNil(model.inquiry)
        model.draft = "Is parking included?"
        await model.send()
        XCTAssertEqual(service.startListingIDs, ["listing-a"])
        XCTAssertEqual(service.bodies, ["Is parking included?"])
        XCTAssertEqual(model.inquiry?.id, "inquiry-a")
        XCTAssertEqual(model.messages.count, 1)
        XCTAssertEqual(model.draft, "")
        XCTAssertEqual(service.readCalls, 1)
    }

    private func decodeStatus(_ json: String) throws -> MarketplaceApplicationStatus {
        try JSONDecoder().decode(MarketplaceApplicationStatus.self, from: Data(json.utf8))
    }
}

private final class InquiryRecordingService: MarketplaceAPIProviding {
    var bodies: [String] = []
    var reopenFlags: [Bool] = []
    var startListingIDs: [String] = []
    var readCalls = 0
    var failSend = false
    private var closed = true
    private var sentMessages: [MarketInquiryMessage] = []

    private var inquiry: MarketInquiry {
        try! JSONDecoder().decode(MarketInquiry.self, from: Data("""
        {"id":"inquiry-a","listing_id":"listing-a","listing_title":"Public home",
         "status":"\(closed ? "closed" : "waiting_landlord")","viewer_role":"applicant",
         "unread_count":1,"created_at":"2026-12-16T10:00:00Z"}
        """.utf8))
    }

    func getMarketInquiry(id: String) async throws -> MarketInquiry { inquiry }
    func listMarketInquiries(scope: MarketInquiryScope) async throws -> [MarketInquiry] { [] }
    func listMarketInquiryMessages(inquiryID: String) async throws -> [MarketInquiryMessage] { sentMessages }
    func markMarketInquiryRead(id: String) async throws { readCalls += 1 }

    func startMarketInquiry(listingID: String, body: String, clientMessageID: UUID) async throws -> MarketInquiry {
        startListingIDs.append(listingID)
        closed = false
        _ = try await sendMarketInquiryMessage(
            inquiryID: "inquiry-a", body: body, clientMessageID: clientMessageID, reopen: false
        )
        return inquiry
    }

    func sendMarketInquiryMessage(inquiryID: String, body: String, clientMessageID: UUID, reopen: Bool) async throws -> MarketInquiryMessage {
        if failSend { throw MarketplaceError.unavailable }
        bodies.append(body)
        reopenFlags.append(reopen)
        closed = false
        let message = try! JSONDecoder().decode(MarketInquiryMessage.self, from: Data("""
        {"id":"message-\(sentMessages.count + 1)","inquiry_id":"inquiry-a","mine":true,
         "body":"\(body)","created_at":"2026-12-16T10:00:00Z","inquiry_status":"waiting_landlord"}
        """.utf8))
        sentMessages.append(message)
        return message
    }

    func closeMarketInquiry(id: String) async throws -> MarketInquiry {
        closed = true
        return inquiry
    }

    func searchListings(_ filters: MarketplaceSearchFilters) async throws -> [MarketListing] { [] }
    func getListing(id: String) async throws -> MarketListing? { nil }
    func getApplicationForm(listingID: String) async throws -> MarketplaceApplicationForm? { nil }
    func listMyApplications() async throws -> [MarketplaceApplication] { [] }
    func getApplication(id: String) async throws -> MarketplaceApplication? { nil }
    func listListingApplications(listingID: String) async throws -> [MarketplaceApplication] { [] }
    func listMessages(applicationID: String) async throws -> [MarketplaceApplicationMessage] { [] }
    func submitApplication(listingID: String, formVersionID: String, answers: [String: MarketplaceAnswerValue], clientSubmissionID: UUID) async throws -> MarketplaceApplication { throw MarketplaceError.unavailable }
    func transitionApplication(id: String, to status: MarketplaceApplicationStatus) async throws -> MarketplaceApplication { throw MarketplaceError.unavailable }
    func createRentalOfferForApplication(_ input: ApplicationRentalOfferInput) async throws -> CreatedApplicationRentalOffer { throw MarketplaceError.unavailable }
    func sendMessage(applicationID: String, body: String, clientMessageID: UUID) async throws -> MarketplaceApplicationMessage { throw MarketplaceError.unavailable }
    func listManagedListings() async throws -> [ManagedMarketplaceListing] { [] }
    func listManagedListings(propertyID: String?, unitID: String?) async throws -> [ManagedMarketplaceListing] { [] }
    func listManagedProperties() async throws -> [MarketplacePropertyOption] { [] }
    func createListing(scope: MarketplaceListingScope, values: MarketplaceListingValues) async throws -> ManagedMarketplaceListing { throw MarketplaceError.unavailable }
    func updateListing(id: String, expectedRevision: Int, values: MarketplaceListingValues) async throws -> ManagedMarketplaceListing { throw MarketplaceError.unavailable }
    func transitionListing(id: String, to status: MarketplaceListingStatus) async throws -> ManagedMarketplaceListing { throw MarketplaceError.unavailable }
    func upsertReview(applicationID: String, note: String, rating: Int?) async throws {}
    func loadPhotoData(publicPath: String) async throws -> Data { Data() }
}

private final class ApplicationOfferRecordingService: MarketplaceAPIProviding {
    var applications: [MarketplaceApplication]
    var offerInputs: [ApplicationRentalOfferInput] = []
    var listCalls = 0

    init() {
        let id = "44444444-4444-4444-8444-444444444444"
        let listingID = "33333333-3333-4333-8333-333333333333"
        let formID = "55555555-5555-4555-8555-555555555555"
        let data = Data("""
        [{"id":"\(id)","listing_id":"\(listingID)","form_version_id":"\(formID)",
          "answers":{},"status":"reviewing","submitted_at":null}]
        """.utf8)
        applications = try! JSONDecoder().decode([MarketplaceApplication].self, from: data)
    }

    func listListingApplications(listingID: String) async throws -> [MarketplaceApplication] {
        listCalls += 1
        return applications
    }

    func createRentalOfferForApplication(_ input: ApplicationRentalOfferInput) async throws -> CreatedApplicationRentalOffer {
        offerInputs.append(input)
        let updated = Data("""
        [{"id":"\(applications[0].id)","listing_id":"\(applications[0].listingID)",
          "form_version_id":"\(applications[0].formVersionID)","answers":{},
          "status":"shortlisted","submitted_at":null}]
        """.utf8)
        applications = try! JSONDecoder().decode([MarketplaceApplication].self, from: updated)
        return CreatedApplicationRentalOffer(
            invitationID: UUID().uuidString, offerID: UUID().uuidString,
            applicationID: input.applicationID, listingID: applications[0].listingID,
            propertyID: "property-a", unitID: nil, tenancyID: nil,
            email: "tenant@example.com", status: "sent", token: "offer-token",
            termsHash: "a", rulesHash: "b"
        )
    }

    func searchListings(_ filters: MarketplaceSearchFilters) async throws -> [MarketListing] { [] }
    func getListing(id: String) async throws -> MarketListing? { nil }
    func getApplicationForm(listingID: String) async throws -> MarketplaceApplicationForm? { nil }
    func listMyApplications() async throws -> [MarketplaceApplication] { applications }
    func getApplication(id: String) async throws -> MarketplaceApplication? { applications.first }
    func listMessages(applicationID: String) async throws -> [MarketplaceApplicationMessage] { [] }
    func submitApplication(listingID: String, formVersionID: String, answers: [String: MarketplaceAnswerValue], clientSubmissionID: UUID) async throws -> MarketplaceApplication { applications[0] }
    func transitionApplication(id: String, to status: MarketplaceApplicationStatus) async throws -> MarketplaceApplication {
        let updated = Data("""
        [{"id":"\(applications[0].id)","listing_id":"\(applications[0].listingID)",
          "form_version_id":"\(applications[0].formVersionID)","answers":{},
          "status":"\(status.rawValue)","submitted_at":null}]
        """.utf8)
        applications = try! JSONDecoder().decode([MarketplaceApplication].self, from: updated)
        return applications[0]
    }
    func sendMessage(applicationID: String, body: String, clientMessageID: UUID) async throws -> MarketplaceApplicationMessage { throw MarketplaceError.unavailable }
    func listMarketInquiries(scope: MarketInquiryScope) async throws -> [MarketInquiry] { [] }
    func getMarketInquiry(id: String) async throws -> MarketInquiry { throw MarketplaceError.notFound }
    func listMarketInquiryMessages(inquiryID: String) async throws -> [MarketInquiryMessage] { [] }
    func startMarketInquiry(listingID: String, body: String, clientMessageID: UUID) async throws -> MarketInquiry { throw MarketplaceError.unavailable }
    func sendMarketInquiryMessage(inquiryID: String, body: String, clientMessageID: UUID, reopen: Bool) async throws -> MarketInquiryMessage { throw MarketplaceError.unavailable }
    func closeMarketInquiry(id: String) async throws -> MarketInquiry { throw MarketplaceError.unavailable }
    func markMarketInquiryRead(id: String) async throws {}
    func listManagedListings() async throws -> [ManagedMarketplaceListing] { [] }
    func listManagedListings(propertyID: String?, unitID: String?) async throws -> [ManagedMarketplaceListing] { [] }
    func listManagedProperties() async throws -> [MarketplacePropertyOption] { [] }
    func createListing(scope: MarketplaceListingScope, values: MarketplaceListingValues) async throws -> ManagedMarketplaceListing { throw MarketplaceError.unavailable }
    func updateListing(id: String, expectedRevision: Int, values: MarketplaceListingValues) async throws -> ManagedMarketplaceListing { throw MarketplaceError.unavailable }
    func transitionListing(id: String, to status: MarketplaceListingStatus) async throws -> ManagedMarketplaceListing { throw MarketplaceError.unavailable }
    func upsertReview(applicationID: String, note: String, rating: Int?) async throws {}
    func loadPhotoData(publicPath: String) async throws -> Data { Data() }
}

// Kept in this explicitly referenced test file because the Xcode project uses
// a source-file allowlist for AircncTests rather than synchronized folders.
final class MarketplaceScopeAPITests: XCTestCase {
    private let propertyID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let otherPropertyID = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    private let unitID = "11111111-1111-4111-8111-111111111111"
    private let otherUnitID = "22222222-2222-4222-8222-222222222222"
    private let listingID = "33333333-3333-4333-8333-333333333333"
    private let applicationID = "44444444-4444-4444-8444-444444444444"
    private let formVersionID = "55555555-5555-4555-8555-555555555555"
    private let submissionID = "66666666-6666-4666-8666-666666666666"
    private let inquiryID = "77777777-7777-4777-8777-777777777777"

    override func setUp() {
        super.setUp()
        MarketplaceScopeHTTPStub.reset()
    }

    override func tearDown() {
        MarketplaceScopeHTTPStub.reset()
        super.tearDown()
    }

    func testStartInquiryUsesListingRPCAndDropsPrivateIdentityFields() async throws {
        let api = try makeAPI()
        let clientID = UUID()
        MarketplaceScopeHTTPStub.handler = { [self] request in
            XCTAssertEqual(request.url?.lastPathComponent, "start_market_inquiry")
            let body = try self.requestBody(request)
            XCTAssertEqual(body["p_listing_id"] as? String, self.listingID)
            XCTAssertEqual(body["p_body"] as? String, "Is it available?")
            XCTAssertEqual(body["p_client_message_id"] as? String, clientID.uuidString.lowercased())
            XCTAssertNil(body["p_property_id"])
            XCTAssertNil(body["p_applicant_id"])
            return (200, Data("""
            {"id":"\(self.inquiryID)","listing_id":"\(self.listingID)",
             "listing_title":"Public home","area_summary":"Austin, TX",
             "status":"waiting_landlord","viewer_role":"applicant","unread_count":0,
             "created_at":"2026-12-16T10:00:00Z","applicant_id":"private-user",
             "property_id":"\(self.propertyID)","unit_id":"\(self.unitID)",
             "address_line1":"1 Secret Street","answers":{"private":"value"}}
            """.utf8))
        }
        let inquiry = try await api.startMarketInquiry(
            listingID: listingID, body: " Is it available? ", clientMessageID: clientID
        )
        XCTAssertEqual(inquiry.id, inquiryID)
        XCTAssertEqual(inquiry.listingID, listingID)
        XCTAssertEqual(inquiry.status, .waitingLandlord)
        XCTAssertFalse(inquiry.isLandlord)
        let labels = Mirror(reflecting: inquiry).children.compactMap(\.label)
        XCTAssertFalse(labels.contains("applicantID"))
        XCTAssertFalse(labels.contains("propertyID"))
        XCTAssertFalse(labels.contains("answers"))
    }

    func testInquiryMessagesAndReopenEncodeExplicitFlag() async throws {
        let api = try makeAPI()
        let clientID = UUID()
        MarketplaceScopeHTTPStub.handler = { [self] request in
            let name = request.url?.lastPathComponent
            let body = try self.requestBody(request)
            if name == "send_market_inquiry_message" {
                XCTAssertEqual(body["p_inquiry_id"] as? String, self.inquiryID)
                XCTAssertEqual(body["p_reopen"] as? Bool, true)
                XCTAssertEqual(body["p_body"] as? String, "Please reopen")
                return (200, Data("""
                {"id":"\(UUID().uuidString)","inquiry_id":"\(self.inquiryID)",
                 "sender_id":"me","sender_role":"applicant","mine":true,
                 "body":"Please reopen","created_at":"2026-12-16T10:00:00Z",
                 "inquiry_status":"waiting_landlord"}
                """.utf8))
            }
            if name == "mark_market_inquiry_read" {
                XCTAssertEqual(body["p_inquiry_id"] as? String, self.inquiryID)
                return (200, Data("null".utf8))
            }
            XCTFail("Unexpected RPC \(name ?? "")")
            return (500, Data())
        }
        let message = try await api.sendMarketInquiryMessage(
            inquiryID: inquiryID, body: "Please reopen", clientMessageID: clientID, reopen: true
        )
        XCTAssertEqual(message.inquiryStatus, .waitingLandlord)
        try await api.markMarketInquiryRead(id: inquiryID)
    }

    func testApplicationRentalOfferRPCDerivesScopeAndSendsCompleteTerms() async throws {
        let api = try makeAPI()
        var input = ApplicationRentalOfferInput(applicationID: applicationID, monthlyRent: 2600)
        input.currency = "USD"
        input.deposit = 2600
        input.startsOn = "2027-01-01"
        input.endsOn = "2027-12-31"
        input.paymentNote = "First day"
        input.additionalTerms = "No smoking"
        input.ruleTitle = "Rules"
        input.ruleBody = "Quiet hours"
        MarketplaceScopeHTTPStub.handler = { [self] request in
            XCTAssertEqual(request.url?.lastPathComponent, "create_rental_offer_for_application")
            let body = try self.requestBody(request)
            XCTAssertEqual(body["p_application_id"] as? String, self.applicationID)
            XCTAssertNil(body["p_property_id"])
            XCTAssertNil(body["p_unit_id"])
            XCTAssertNil(body["p_email"])
            XCTAssertEqual(body["p_role"] as? String, "tenant")
            XCTAssertEqual(body["p_expires_in_seconds"] as? Int, 604800)
            let terms = try XCTUnwrap(body["p_terms"] as? [String: Any])
            XCTAssertEqual(terms["monthly_rent"] as? Double, 2600)
            XCTAssertEqual(terms["deposit"] as? Double, 2600)
            XCTAssertEqual(terms["starts_on"] as? String, "2027-01-01")
            XCTAssertEqual(terms["ends_on"] as? String, "2027-12-31")
            XCTAssertEqual(terms["payment_note"] as? String, "First day")
            XCTAssertEqual(terms["additional_terms"] as? String, "No smoking")
            XCTAssertEqual(body["p_rule_title"] as? String, "Rules")
            XCTAssertEqual(body["p_rule_body"] as? String, "Quiet hours")
            return (200, Data("""
            [{"invitation_id":"\(UUID().uuidString)","offer_id":"\(UUID().uuidString)",
              "application_id":"\(self.applicationID)","listing_id":"\(self.listingID)",
              "property_id":"\(self.propertyID)","unit_id":"\(self.unitID)",
              "tenancy_id":null,"email":"tenant@example.com","role":"tenant","status":"sent",
              "expires_at":null,"created_at":null,"token":"offer-token",
              "terms_hash":"\(String(repeating: "a", count: 64))",
              "rules_hash":"\(String(repeating: "b", count: 64))"}]
            """.utf8))
        }
        let created = try await api.createRentalOfferForApplication(input)
        XCTAssertEqual(created.applicationID, applicationID)
        XCTAssertEqual(created.listingID, listingID)
        XCTAssertEqual(created.token, "offer-token")
        XCTAssertEqual(MarketplaceScopeHTTPStub.requests.count, 1)
    }

    func testApplicationRentalOfferRejectsMismatchedApplicationBeforeReturning() async throws {
        let api = try makeAPI()
        let input = ApplicationRentalOfferInput(applicationID: applicationID, monthlyRent: 2600)
        MarketplaceScopeHTTPStub.handler = { [self] _ in
            (200, Data("""
            [{"invitation_id":"\(UUID().uuidString)","offer_id":"\(UUID().uuidString)",
              "application_id":"\(UUID().uuidString)","listing_id":"\(self.listingID)",
              "property_id":"\(self.propertyID)","unit_id":null,"tenancy_id":null,
              "email":"tenant@example.com","role":"tenant","status":"sent","expires_at":null,
              "created_at":null,"token":"offer-token","terms_hash":"a","rules_hash":null}]
            """.utf8))
        }
        do {
            _ = try await api.createRentalOfferForApplication(input)
            XCTFail("Expected application mismatch")
        } catch let error as MarketplaceError {
            XCTAssertEqual(error, .invalidResponse)
        }
    }

    func testCreateWholeHomeEncodesPropertyAndExplicitNullUnit() async throws {
        let api = try makeAPI()
        let property = MarketplacePropertyOption(
            id: propertyID, name: "Whole house", layoutMode: .wholeHome
        )
        let scope = try MarketplaceListingScope(property: property, unitID: nil)
        let values = MarketplaceListingValues(
            title: "Garden home", description: "Entire property",
            rentAmount: 3_200, rentCurrency: "USD",
            bedrooms: 3, bathrooms: 2, petsAllowed: true
        )
        MarketplaceScopeHTTPStub.handler = { [self] request in
            XCTAssertEqual(request.url?.lastPathComponent, "create_listing")
            let body = try self.requestBody(request)
            XCTAssertEqual(body["p_property_id"] as? String, self.propertyID)
            XCTAssertTrue(body.keys.contains("p_unit_id"))
            XCTAssertEqual(body["p_unit_id"] as? NSNull, NSNull())
            let nested = try XCTUnwrap(body["p_values"] as? [String: Any])
            XCTAssertEqual(nested["title"] as? String, "Garden home")
            XCTAssertEqual(nested["rent_amount"] as? Double, 3_200)
            return (200, self.managedListingJSON(propertyID: self.propertyID, unitID: nil))
        }

        let created = try await api.createListing(scope: scope, values: values)
        XCTAssertNil(created.unitID)
        XCTAssertEqual(created.propertyID, propertyID)
        XCTAssertEqual(MarketplaceScopeHTTPStub.requests.count, 1)
    }

    func testCreateMultiUnitRejectsCrossPropertyBeforeNetwork() async throws {
        let api = try makeAPI()
        let property = MarketplacePropertyOption(
            id: propertyID, name: "Fourplex", layoutMode: .multiUnit,
            units: [MarketplaceUnitOption(id: unitID, propertyID: propertyID, name: "A")]
        )
        XCTAssertThrowsError(
            try MarketplaceListingScope(property: property, unitID: otherUnitID)
        ) { error in
            XCTAssertEqual(error as? MarketplaceError, .propertyScopeMismatch)
        }
        let validScope = try MarketplaceListingScope(property: property, unitID: unitID)
        MarketplaceScopeHTTPStub.handler = { [self] request in
            let body = try self.requestBody(request)
            XCTAssertEqual(body["p_property_id"] as? String, self.propertyID)
            XCTAssertEqual(body["p_unit_id"] as? String, self.unitID)
            return (200, self.managedListingJSON(propertyID: self.propertyID, unitID: self.unitID))
        }
        let created = try await api.createListing(
            scope: validScope,
            values: MarketplaceListingValues(title: "Unit A", rentAmount: 1_800)
        )
        XCTAssertEqual(created.unitID, unitID)
        XCTAssertEqual(MarketplaceScopeHTTPStub.requests.count, 1)
    }

    func testManagedListingQueryUsesPropertyAndExactOptionalUnitFilters() async throws {
        let api = try makeAPI()
        var requestCount = 0
        MarketplaceScopeHTTPStub.handler = { [self] request in
            requestCount += 1
            let items = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            let filters = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
            XCTAssertEqual(filters["property_id"], "eq.\(self.propertyID)")
            if requestCount == 1 {
                XCTAssertNil(filters["unit_id"] ?? nil, "Property-only listing aggregation must not force a unit")
                return (200, Data("[]".utf8))
            }
            XCTAssertEqual(filters["unit_id"], "eq.\(self.unitID)")
            return (200, Data("[]".utf8))
        }

        _ = try await api.listManagedListings(propertyID: propertyID, unitID: nil)
        _ = try await api.listManagedListings(propertyID: propertyID, unitID: unitID)
        XCTAssertEqual(requestCount, 2)
    }

    func testExactUnitFilterRejectsRowsFromAnotherUnit() async throws {
        let api = try makeAPI()
        MarketplaceScopeHTTPStub.handler = { [self] _ in
            (200, Data("""
            [{"id":"\(self.listingID)","property_id":"\(self.propertyID)",
              "unit_id":"\(self.otherUnitID)","status":"draft","title":"Wrong row",
              "revision":1}]
            """.utf8))
        }
        do {
            _ = try await api.listManagedListings(propertyID: propertyID, unitID: unitID)
            XCTFail("Expected exact-unit response validation to reject mixed data")
        } catch let error as MarketplaceError {
            XCTAssertEqual(error, .propertyScopeMismatch)
        }
    }

    func testListManagedPropertiesQueriesUnitsByPropertyWithoutSyntheticFallback() async throws {
        let api = try makeAPI()
        MarketplaceScopeHTTPStub.handler = { [self] request in
            let path = request.url?.path ?? ""
            let items = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            let filters = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
            if path.hasSuffix("/properties") {
                XCTAssertNil(filters["owner_id"] ?? nil, "RLS/scope grants, not owner-only filtering, define manageable properties")
                return (200, Data("""
                [{"id":"\(self.propertyID)","name":"Whole","layout_mode":"whole_home"},
                 {"id":"\(self.otherPropertyID)","name":"Multi","layout_mode":"multi_unit"}]
                """.utf8))
            }
            XCTAssertTrue(path.hasSuffix("/units"))
            let propertyFilter = try XCTUnwrap(filters["property_id"] ?? nil)
            XCTAssertTrue(propertyFilter.contains(self.propertyID))
            XCTAssertTrue(propertyFilter.contains(self.otherPropertyID))
            return (200, Data("""
            [{"id":"\(self.unitID)","property_id":"\(self.otherPropertyID)","name":"A"}]
            """.utf8))
        }

        let properties = try await api.listManagedProperties()
        XCTAssertEqual(properties.count, 2)
        XCTAssertTrue(properties[0].units.isEmpty, "whole_home zero-unit result is valid")
        XCTAssertEqual(properties[1].activeUnits.map(\.id), [unitID])
    }

    func testSubmitApplicationPayloadInheritsListingScopeAndVerifiesNullUnit() async throws {
        let api = try makeAPI()
        let answers: [String: MarketplaceAnswerValue] = [
            "full_name": .string("Alex"),
            "income": .number(8_000)
        ]
        MarketplaceScopeHTTPStub.handler = { [self] request in
            XCTAssertEqual(request.url?.lastPathComponent, "submit_application")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
            let body = try self.requestBody(request)
            XCTAssertEqual(body["p_listing_id"] as? String, self.listingID)
            XCTAssertEqual(body["p_form_version_id"] as? String, self.formVersionID)
            XCTAssertEqual(body["p_client_submission_id"] as? String, self.submissionID)
            XCTAssertNil(body["p_property_id"], "Scope must be inherited from listing")
            XCTAssertNil(body["p_unit_id"], "Scope must be inherited from listing")
            XCTAssertEqual((body["p_answers"] as? [String: Any])?["full_name"] as? String, "Alex")
            return (200, self.applicationJSON(propertyID: self.propertyID, unitID: nil))
        }

        let application = try await api.submitApplication(
            listingID: listingID,
            expectedPropertyID: propertyID,
            expectedUnitID: nil,
            formVersionID: formVersionID,
            answers: answers,
            clientSubmissionID: UUID(uuidString: submissionID)!
        )
        XCTAssertNil(application.unitID)
        XCTAssertEqual(application.propertyID, propertyID)

        // Baseline submit_application returns applications.* without joined
        // scope columns. listing_id is the authoritative inherited scope.
        MarketplaceScopeHTTPStub.handler = { [self] _ in
            (200, self.inheritedApplicationJSON())
        }
        let inherited = try await api.submitApplication(
            listingID: listingID,
            expectedPropertyID: propertyID,
            expectedUnitID: nil,
            formVersionID: formVersionID,
            answers: answers,
            clientSubmissionID: UUID(uuidString: submissionID)!
        )
        XCTAssertFalse(inherited.exposesPropertyScope)
        XCTAssertFalse(inherited.exposesUnitScope)

        // A response claiming a unit despite a nil-unit listing expectation is
        // rejected rather than silently treated as the same application scope.
        MarketplaceScopeHTTPStub.handler = { [self] _ in
            (200, self.applicationJSON(propertyID: self.propertyID, unitID: self.unitID))
        }
        do {
            _ = try await api.submitApplication(
                listingID: listingID,
                expectedPropertyID: propertyID,
                expectedUnitID: nil,
                formVersionID: formVersionID,
                answers: answers,
                clientSubmissionID: UUID(uuidString: submissionID)!
            )
            XCTFail("Expected response scope mismatch")
        } catch let error as MarketplaceError {
            XCTAssertEqual(error, .propertyScopeMismatch)
        }
    }

    func testDatabaseCrossPropertyErrorIsMapped() async throws {
        let api = try makeAPI()
        MarketplaceScopeHTTPStub.handler = { _ in
            (403, Data("{\"message\":\"property/unit mismatch or unit not in managed property\"}".utf8))
        }
        do {
            _ = try await api.listManagedListings(propertyID: self.propertyID, unitID: self.unitID)
            XCTFail("Expected mapped scope failure")
        } catch let error as MarketplaceError {
            XCTAssertEqual(error, .propertyScopeMismatch)
            XCTAssertFalse(error.message(isChinese: true).isEmpty)
        }
    }

    private func makeAPI() throws -> MarketplaceAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MarketplaceScopeHTTPStub.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(
            environment: [
                "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
                "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
            ],
            infoDictionary: nil,
            loadBundleResource: false
        )
        return MarketplaceAPI(config: config, session: session) { "jwt" }
    }

    private func requestBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func managedListingJSON(propertyID: String, unitID: String?) -> Data {
        let unit = unitID.map { "\"\($0)\"" } ?? "null"
        return Data("""
        {"id":"\(listingID)","property_id":"\(propertyID)","unit_id":\(unit),
         "status":"draft","title":"Listing","description":"",
         "rent_amount":"1800","rent_currency":"USD","revision":1}
        """.utf8)
    }

    private func applicationJSON(propertyID: String, unitID: String?) -> Data {
        let unit = unitID.map { "\"\($0)\"" } ?? "null"
        return Data("""
        {"id":"\(applicationID)","listing_id":"\(listingID)",
         "property_id":"\(propertyID)","unit_id":\(unit),
         "form_version_id":"\(formVersionID)","answers":{},"status":"new"}
        """.utf8)
    }

    private func inheritedApplicationJSON() -> Data {
        Data("""
        {"id":"\(applicationID)","listing_id":"\(listingID)",
         "form_version_id":"\(formVersionID)","answers":{},"status":"new"}
        """.utf8)
    }
}

private final class MarketplaceScopeHTTPStub: URLProtocol {
    static var requests: [URLRequest] = []
    static var handler: ((URLRequest) throws -> (Int, Data))?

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
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 8192)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: 8192)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            captured.httpBody = data
        }
        Self.requests.append(captured)
        do {
            let (status, data) = try Self.handler?(captured) ?? (500, Data())
            let response = HTTPURLResponse(
                url: captured.url!, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
