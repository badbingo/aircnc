import Foundation

/// Token provider returns a current user token. Public browsing never calls it.
typealias MarketplaceTokenProvider = () async throws -> String

protocol MarketplaceAPIProviding {
    func searchListings(_ filters: MarketplaceSearchFilters) async throws -> [MarketListing]
    func getListing(id: String) async throws -> MarketListing?
    func getApplicationForm(listingID: String) async throws -> MarketplaceApplicationForm?
    func listMyApplications() async throws -> [MarketplaceApplication]
    func getApplication(id: String) async throws -> MarketplaceApplication?
    func listListingApplications(listingID: String) async throws -> [MarketplaceApplication]
    func listMessages(applicationID: String) async throws -> [MarketplaceApplicationMessage]
    func submitApplication(
        listingID: String,
        formVersionID: String,
        answers: [String: MarketplaceAnswerValue],
        clientSubmissionID: UUID
    ) async throws -> MarketplaceApplication
    /// `expectedPropertyID`/`expectedUnitID` are response consistency checks,
    /// not extra RPC arguments: submit_application inherits scope from the
    /// listing and must never be allowed to move an application elsewhere.
    func submitApplication(
        listingID: String,
        expectedPropertyID: String?,
        expectedUnitID: String?,
        formVersionID: String,
        answers: [String: MarketplaceAnswerValue],
        clientSubmissionID: UUID
    ) async throws -> MarketplaceApplication
    func transitionApplication(id: String, to status: MarketplaceApplicationStatus) async throws -> MarketplaceApplication
    func createRentalOfferForApplication(_ input: ApplicationRentalOfferInput) async throws -> CreatedApplicationRentalOffer
    func sendMessage(applicationID: String, body: String, clientMessageID: UUID) async throws -> MarketplaceApplicationMessage
    func listMarketInquiries(scope: MarketInquiryScope) async throws -> [MarketInquiry]
    func getMarketInquiry(id: String) async throws -> MarketInquiry
    func listMarketInquiryMessages(inquiryID: String) async throws -> [MarketInquiryMessage]
    func startMarketInquiry(listingID: String, body: String, clientMessageID: UUID) async throws -> MarketInquiry
    func sendMarketInquiryMessage(inquiryID: String, body: String, clientMessageID: UUID, reopen: Bool) async throws -> MarketInquiryMessage
    func closeMarketInquiry(id: String) async throws -> MarketInquiry
    func markMarketInquiryRead(id: String) async throws
    func listManagedProperties() async throws -> [MarketplacePropertyOption]
    func listManagedListings() async throws -> [ManagedMarketplaceListing]
    /// A nil `unitID` with a property filter means "all units in that property"
    /// for landlord aggregation. It is never encoded as `unit_id=is.null`.
    func listManagedListings(propertyID: String?, unitID: String?) async throws -> [ManagedMarketplaceListing]
    func createListing(scope: MarketplaceListingScope, values: MarketplaceListingValues) async throws -> ManagedMarketplaceListing
    func updateListing(id: String, expectedRevision: Int, values: MarketplaceListingValues) async throws -> ManagedMarketplaceListing
    func transitionListing(id: String, to status: MarketplaceListingStatus) async throws -> ManagedMarketplaceListing
    func upsertReview(applicationID: String, note: String, rating: Int?) async throws
    func loadPhotoData(publicPath: String) async throws -> Data
}

extension MarketplaceAPIProviding {
    func submitApplication(
        listingID: String,
        expectedPropertyID: String?,
        expectedUnitID: String?,
        formVersionID: String,
        answers: [String: MarketplaceAnswerValue],
        clientSubmissionID: UUID
    ) async throws -> MarketplaceApplication {
        // Existing lightweight test doubles implement the original method.
        try await submitApplication(
            listingID: listingID,
            formVersionID: formVersionID,
            answers: answers,
            clientSubmissionID: clientSubmissionID
        )
    }

    func listManagedProperties() async throws -> [MarketplacePropertyOption] {
        throw MarketplaceError.unavailable
    }

    func listManagedListings(propertyID: String?, unitID: String?) async throws -> [ManagedMarketplaceListing] {
        try await listManagedListings()
    }

    func createListing(
        scope: MarketplaceListingScope,
        values: MarketplaceListingValues
    ) async throws -> ManagedMarketplaceListing {
        throw MarketplaceError.unavailable
    }

    func updateListing(
        id: String,
        expectedRevision: Int,
        values: MarketplaceListingValues
    ) async throws -> ManagedMarketplaceListing {
        throw MarketplaceError.unavailable
    }
}

final class MarketplaceAPI: MarketplaceAPIProviding {
    private let client: SupabaseAPIClient
    private let tokenProvider: MarketplaceTokenProvider
    private let decoder = JSONDecoder()

    init(
        config: PublicSupabaseConfig,
        session: URLSession = .shared,
        tokenProvider: @escaping MarketplaceTokenProvider
    ) {
        client = SupabaseAPIClient(config: config, session: session)
        self.tokenProvider = tokenProvider
    }

    /// Convenience for root injection: read the same public configuration as
    /// AppModel and obtain refreshed tokens through AppSessionModel.
    convenience init(tokenProvider: @escaping MarketplaceTokenProvider) throws {
        self.init(config: try PublicSupabaseConfig.read(), tokenProvider: tokenProvider)
    }

    // MARK: Public reads

    func searchListings(_ filters: MarketplaceSearchFilters) async throws -> [MarketListing] {
        let values: [String: AnyEncodable] = [
            "p_query": AnyEncodable(optional: filters.query.nilIfEmpty),
            "p_city": AnyEncodable(optional: filters.city.nilIfEmpty),
            "p_state": AnyEncodable(optional: filters.state.nilIfEmpty),
            "p_min_rent": AnyEncodable(optional: filters.minRent),
            "p_max_rent": AnyEncodable(optional: filters.maxRent),
            "p_bedrooms": AnyEncodable(optional: filters.bedrooms),
            "p_bathrooms": AnyEncodable(optional: filters.bathrooms),
            "p_property_type": AnyEncodable(optional: filters.propertyType?.nilIfEmpty),
            "p_pets_only": AnyEncodable(filters.petsOnly),
            "p_limit": AnyEncodable(filters.limit),
            "p_offset": AnyEncodable(filters.offset)
        ]
        let data = try await rpc("search_marketplace", body: values, accessToken: nil)
        return try decodeRows([MarketListing].self, from: data)
    }

    func getListing(id: String) async throws -> MarketListing? {
        try requireUUID(id)
        let data = try await rpc(
            "get_marketplace_listing",
            body: ["p_listing_id": AnyEncodable(id)],
            accessToken: nil
        )
        return try decodeOptionalObject(MarketListing.self, from: data)
    }

    func getApplicationForm(listingID: String) async throws -> MarketplaceApplicationForm? {
        try requireUUID(listingID)
        let data = try await rpc(
            "get_application_form_for_listing",
            body: ["p_listing_id": AnyEncodable(listingID)],
            accessToken: nil
        )
        return try decodeOptionalObject(MarketplaceApplicationForm.self, from: data)
    }

    func loadPhotoData(publicPath: String) async throws -> Data {
        guard let path = MarketPhoto.safePublicPath(publicPath) else {
            throw MarketplaceError.invalidResponse
        }
        let encoded = path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        }.joined(separator: "/")
        let url = try SupabaseEndpoint.url(
            base: client.config.url,
            path: "storage/v1/object/market-photos/\(encoded)"
        )
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(client.config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadRevalidatingCacheData
        do {
            let (data, response) = try await client.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw MarketplaceError.server }
            guard (200...299).contains(http.statusCode) else {
                throw MarketplaceError(http.statusCode == 404 ? MarketplaceError.notFound : .unavailable)
            }
            guard MarketplacePhotoPayload.isImage(data) else { throw MarketplaceError.invalidResponse }
            return data
        } catch let error as MarketplaceError {
            throw error
        } catch {
            throw MarketplaceError(error)
        }
    }

    // MARK: Applicant reads and commands

    func listMyApplications() async throws -> [MarketplaceApplication] {
        let token = try await userToken()
        let query = [
            URLQueryItem(name: "select", value: ApplicationColumns.applicant),
            URLQueryItem(name: "order", value: "submitted_at.desc")
        ]
        let data = try await send(
            path: "rest/v1/applications",
            query: query,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: token
        )
        return try decodeRows([MarketplaceApplication].self, from: data)
    }

    func getApplication(id: String) async throws -> MarketplaceApplication? {
        try requireUUID(id)
        let token = try await userToken()
        let query = [
            URLQueryItem(name: "select", value: ApplicationColumns.applicant),
            URLQueryItem(name: "id", value: "eq.\(id)"),
            URLQueryItem(name: "limit", value: "1")
        ]
        let data = try await send(
            path: "rest/v1/applications",
            query: query,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: token
        )
        return try decodeOptionalObject(MarketplaceApplication.self, from: data)
    }

    func listListingApplications(listingID: String) async throws -> [MarketplaceApplication] {
        try requireUUID(listingID)
        let token = try await userToken()
        let query = [
            URLQueryItem(name: "select", value: ApplicationColumns.applicant),
            URLQueryItem(name: "listing_id", value: "eq.\(listingID)"),
            URLQueryItem(name: "order", value: "submitted_at.desc")
        ]
        let data = try await send(
            path: "rest/v1/applications",
            query: query,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: token
        )
        let rows = try decodeRows([MarketplaceApplication].self, from: data)
        // Applications inherit scope through listing_id. The baseline table
        // does not expose property_id/unit_id, so only compare those fields
        // when a deployment actually returns them. Never query those columns.
        for row in rows where row.listingID.lowercased() != listingID.lowercased() {
            throw MarketplaceError.propertyScopeMismatch
        }
        return rows
    }

    func listMessages(applicationID: String) async throws -> [MarketplaceApplicationMessage] {
        try requireUUID(applicationID)
        let token = try await userToken()
        let query = [
            URLQueryItem(name: "select", value: "id,application_id,sender_id,body,created_at"),
            URLQueryItem(name: "application_id", value: "eq.\(applicationID)"),
            URLQueryItem(name: "order", value: "created_at.asc,id.asc")
        ]
        let data = try await send(
            path: "rest/v1/application_messages",
            query: query,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: token
        )
        return try decodeRows([MarketplaceApplicationMessage].self, from: data)
    }

    func submitApplication(
        listingID: String,
        formVersionID: String,
        answers: [String: MarketplaceAnswerValue],
        clientSubmissionID: UUID
    ) async throws -> MarketplaceApplication {
        try await submitApplication(
            listingID: listingID,
            expectedPropertyID: nil,
            expectedUnitID: nil,
            formVersionID: formVersionID,
            answers: answers,
            clientSubmissionID: clientSubmissionID
        )
    }

    func submitApplication(
        listingID: String,
        expectedPropertyID: String?,
        expectedUnitID: String?,
        formVersionID: String,
        answers: [String: MarketplaceAnswerValue],
        clientSubmissionID: UUID
    ) async throws -> MarketplaceApplication {
        try requireUUID(listingID)
        try requireUUID(formVersionID)
        if let expectedPropertyID { try requireUUID(expectedPropertyID) }
        if let expectedUnitID {
            try requireUUID(expectedUnitID)
            guard expectedPropertyID != nil else { throw MarketplaceError.propertyScopeMismatch }
        }
        let token = try await userToken()
        // Deliberately no p_property_id/p_unit_id fields: the RPC derives both
        // from listing_id, so a client cannot submit into another scope.
        let body = SubmitApplicationRequest(
            listingID: listingID,
            answers: answers,
            clientSubmissionID: clientSubmissionID.uuidString.lowercased(),
            formVersionID: formVersionID
        )
        let data = try await rpc("submit_application", body: body, accessToken: token)
        let application = try decodeRequiredObject(MarketplaceApplication.self, from: data)
        guard application.listingID.lowercased() == listingID.lowercased() else {
            throw MarketplaceError.propertyScopeMismatch
        }
        if let expectedPropertyID, application.exposesPropertyScope {
            guard application.propertyID?.lowercased() == expectedPropertyID.lowercased() else {
                throw MarketplaceError.propertyScopeMismatch
            }
        }
        if application.exposesUnitScope {
            if let expectedUnitID {
                guard application.unitID?.lowercased() == expectedUnitID.lowercased() else {
                    throw MarketplaceError.propertyScopeMismatch
                }
            } else {
                // A property-scoped expectation (nil unit) must not silently
                // accept an application for a real unit in the same property.
                guard application.unitID == nil else {
                    throw MarketplaceError.propertyScopeMismatch
                }
            }
        }
        return application
    }

    func transitionApplication(id: String, to status: MarketplaceApplicationStatus) async throws -> MarketplaceApplication {
        try requireUUID(id)
        let token = try await userToken()
        let body = TransitionApplicationRequest(applicationID: id, status: status.rawValue)
        let data = try await rpc("transition_application", body: body, accessToken: token)
        return try decodeRequiredObject(MarketplaceApplication.self, from: data)
    }

    func createRentalOfferForApplication(_ input: ApplicationRentalOfferInput) async throws -> CreatedApplicationRentalOffer {
        try requireUUID(input.applicationID)
        let token = try await userToken()
        let terms = RentalOfferTermsInput(
            monthlyRent: input.monthlyRent,
            currency: input.currency,
            deposit: input.deposit,
            startsOn: input.startsOn,
            endsOn: input.endsOn,
            paymentNote: input.paymentNote,
            additionalTerms: input.additionalTerms
        )
        let body = ApplicationRentalOfferRPCRequest(
            applicationID: input.applicationID,
            terms: terms,
            ruleTitle: input.ruleTitle.nilIfEmpty,
            ruleBody: input.ruleBody.nilIfEmpty,
            ruleChangeSummary: input.ruleChangeSummary,
            expiresInSeconds: input.expiresInSeconds,
            role: "tenant"
        )
        let data = try await rpc("create_rental_offer_for_application", body: body, accessToken: token)
        let rows = try decoder.decode([CreatedApplicationRentalOffer].self, from: data)
        guard let created = rows.first,
              created.applicationID.lowercased() == input.applicationID.lowercased(),
              !created.token.isEmpty else {
            throw MarketplaceError.invalidResponse
        }
        return created
    }

    func sendMessage(
        applicationID: String,
        body: String,
        clientMessageID: UUID
    ) async throws -> MarketplaceApplicationMessage {
        try requireUUID(applicationID)
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4_000).contains(trimmed.count) else { throw MarketplaceError.invalidMessage }
        let token = try await userToken()
        let request = SendApplicationMessageRequest(
            applicationID: applicationID,
            body: trimmed,
            clientMessageID: clientMessageID.uuidString.lowercased()
        )
        let data = try await rpc("send_application_message", body: request, accessToken: token)
        return try decodeRequiredObject(MarketplaceApplicationMessage.self, from: data)
    }

    // MARK: Listing inquiries (separate from application/tenancy messages)

    func listMarketInquiries(scope: MarketInquiryScope) async throws -> [MarketInquiry] {
        let token = try await userToken()
        let data = try await rpc(
            "list_market_inquiries",
            body: MarketInquiryListRequest(scope: scope.rawValue),
            accessToken: token
        )
        return try decodeRows([MarketInquiry].self, from: data)
    }

    func getMarketInquiry(id: String) async throws -> MarketInquiry {
        try requireUUID(id)
        let token = try await userToken()
        let data = try await rpc(
            "get_market_inquiry",
            body: MarketInquiryIDRequest(inquiryID: id),
            accessToken: token
        )
        let inquiry = try decodeRequiredObject(MarketInquiry.self, from: data)
        guard inquiry.id.lowercased() == id.lowercased() else {
            throw MarketplaceError.invalidResponse
        }
        return inquiry
    }

    func listMarketInquiryMessages(inquiryID: String) async throws -> [MarketInquiryMessage] {
        try requireUUID(inquiryID)
        let token = try await userToken()
        let data = try await rpc(
            "list_market_inquiry_messages",
            body: MarketInquiryMessagesRequest(inquiryID: inquiryID, limit: 200),
            accessToken: token
        )
        let messages = try decodeRows([MarketInquiryMessage].self, from: data)
        guard messages.allSatisfy({ $0.inquiryID.lowercased() == inquiryID.lowercased() }) else {
            throw MarketplaceError.invalidResponse
        }
        return messages
    }

    func startMarketInquiry(listingID: String, body: String, clientMessageID: UUID) async throws -> MarketInquiry {
        try requireUUID(listingID)
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4_000).contains(trimmed.count) else { throw MarketplaceError.invalidMessage }
        let token = try await userToken()
        let request = StartMarketInquiryRequest(
            listingID: listingID,
            body: trimmed,
            clientMessageID: clientMessageID.uuidString.lowercased()
        )
        let data = try await rpc("start_market_inquiry", body: request, accessToken: token)
        let inquiry = try decodeRequiredObject(MarketInquiry.self, from: data)
        guard inquiry.listingID.lowercased() == listingID.lowercased() else {
            throw MarketplaceError.propertyScopeMismatch
        }
        return inquiry
    }

    func sendMarketInquiryMessage(
        inquiryID: String,
        body: String,
        clientMessageID: UUID,
        reopen: Bool
    ) async throws -> MarketInquiryMessage {
        try requireUUID(inquiryID)
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4_000).contains(trimmed.count) else { throw MarketplaceError.invalidMessage }
        let token = try await userToken()
        let request = SendMarketInquiryMessageRequest(
            inquiryID: inquiryID,
            body: trimmed,
            clientMessageID: clientMessageID.uuidString.lowercased(),
            reopen: reopen
        )
        let data = try await rpc("send_market_inquiry_message", body: request, accessToken: token)
        let message = try decodeRequiredObject(MarketInquiryMessage.self, from: data)
        guard message.inquiryID.lowercased() == inquiryID.lowercased() else {
            throw MarketplaceError.invalidResponse
        }
        return message
    }

    func closeMarketInquiry(id: String) async throws -> MarketInquiry {
        try requireUUID(id)
        let token = try await userToken()
        let data = try await rpc(
            "close_market_inquiry",
            body: MarketInquiryIDRequest(inquiryID: id),
            accessToken: token
        )
        return try decodeRequiredObject(MarketInquiry.self, from: data)
    }

    func markMarketInquiryRead(id: String) async throws {
        try requireUUID(id)
        let token = try await userToken()
        _ = try await rpc(
            "mark_market_inquiry_read",
            body: MarketInquiryIDRequest(inquiryID: id),
            accessToken: token
        )
    }

    // MARK: Landlord lightweight management

    func listManagedProperties() async throws -> [MarketplacePropertyOption] {
        let token = try await userToken()
        // No owner_id predicate: RLS/scope grants define the manageable set.
        // Filtering by owner_id here would incorrectly hide delegated managers.
        let propertyQuery = [
            URLQueryItem(name: "select", value: "id,name,layout_mode,archived_at"),
            URLQueryItem(name: "order", value: "created_at.asc")
        ]
        let data = try await send(
            path: "rest/v1/properties",
            query: propertyQuery,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: token
        )
        let properties = try decodeRows([MarketplacePropertyOption].self, from: data)
        guard properties.allSatisfy({ UUID(uuidString: $0.id) != nil }) else {
            throw MarketplaceError.invalidResponse
        }
        guard !properties.isEmpty else { return [] }

        // Query by property_id only. A whole-home property legitimately returns
        // zero rows; no synthetic/fallback unit is constructed here.
        let propertyList = properties.map(\.id).joined(separator: ",")
        let unitQuery = [
            URLQueryItem(name: "select", value: "id,property_id,name,archived_at"),
            URLQueryItem(name: "property_id", value: "in.(\(propertyList))"),
            URLQueryItem(name: "order", value: "created_at.asc")
        ]
        let unitData = try await send(
            path: "rest/v1/units",
            query: unitQuery,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: token
        )
        let units = try decodeRows([MarketplaceUnitOption].self, from: unitData)
        guard units.allSatisfy({ unit in
            UUID(uuidString: unit.id) != nil
                && properties.contains { $0.id.lowercased() == unit.propertyID.lowercased() }
        }) else {
            throw MarketplaceError.propertyScopeMismatch
        }
        return properties.map { property in
            MarketplacePropertyOption(
                id: property.id,
                name: property.name,
                layoutMode: property.layoutMode,
                archivedAt: property.archivedAt,
                units: units.filter { $0.propertyID.lowercased() == property.id.lowercased() }
            )
        }
    }

    func listManagedListings() async throws -> [ManagedMarketplaceListing] {
        try await listManagedListings(propertyID: nil, unitID: nil)
    }

    func listManagedListings(propertyID: String?, unitID: String?) async throws -> [ManagedMarketplaceListing] {
        if let propertyID { try requireUUID(propertyID) }
        if let unitID {
            try requireUUID(unitID)
            guard propertyID != nil else { throw MarketplaceError.propertyScopeMismatch }
        }
        let token = try await userToken()
        var query = [
            URLQueryItem(name: "select", value: ApplicationColumns.managedListing),
            URLQueryItem(name: "order", value: "updated_at.desc")
        ]
        if let propertyID {
            query.append(URLQueryItem(name: "property_id", value: "eq.\(propertyID)"))
        }
        if let unitID {
            // Exact-unit view. With no unit filter, property-only listing
            // intentionally includes both NULL and real unit scopes.
            query.append(URLQueryItem(name: "unit_id", value: "eq.\(unitID)"))
        }
        let data = try await send(
            path: "rest/v1/listings",
            query: query,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: token
        )
        let rows = try decodeRows([ManagedMarketplaceListing].self, from: data)
        try rows.forEach { listing in
            if let propertyID, listing.propertyID.lowercased() != propertyID.lowercased() {
                throw MarketplaceError.propertyScopeMismatch
            }
            if let unitID, listing.unitID?.lowercased() != unitID.lowercased() {
                throw MarketplaceError.propertyScopeMismatch
            }
        }
        return rows
    }

    func createListing(
        scope: MarketplaceListingScope,
        values: MarketplaceListingValues
    ) async throws -> ManagedMarketplaceListing {
        try requireUUID(scope.propertyID)
        if let unitID = scope.unitID { try requireUUID(unitID) }
        let values = try values.validated()
        let token = try await userToken()
        let request = CreateListingRequest(
            unitID: scope.unitID,
            values: values,
            propertyID: scope.propertyID
        )
        let data = try await rpc("create_listing", body: request, accessToken: token)
        let listing = try decodeRequiredObject(ManagedMarketplaceListing.self, from: data)
        guard listing.propertyID.lowercased() == scope.propertyID.lowercased(),
              listing.unitID?.lowercased() == scope.unitID?.lowercased() else {
            throw MarketplaceError.propertyScopeMismatch
        }
        return listing
    }

    func updateListing(
        id: String,
        expectedRevision: Int,
        values: MarketplaceListingValues
    ) async throws -> ManagedMarketplaceListing {
        try requireUUID(id)
        guard expectedRevision > 0 else { throw MarketplaceError.conflict }
        let values = try values.validated()
        let token = try await userToken()
        let request = SaveListingRequest(
            listingID: id,
            values: values,
            expectedRevision: expectedRevision
        )
        let data = try await rpc("save_listing", body: request, accessToken: token)
        return try decodeRequiredObject(ManagedMarketplaceListing.self, from: data)
    }

    func transitionListing(id: String, to status: MarketplaceListingStatus) async throws -> ManagedMarketplaceListing {
        try requireUUID(id)
        let token = try await userToken()
        let request = TransitionListingRequest(listingID: id, status: status.rawValue)
        let data = try await rpc("transition_listing", body: request, accessToken: token)
        return try decodeRequiredObject(ManagedMarketplaceListing.self, from: data)
    }

    func upsertReview(applicationID: String, note: String, rating: Int?) async throws {
        try requireUUID(applicationID)
        guard note.count <= 4_000, rating == nil || (1...5).contains(rating!) else {
            throw MarketplaceError.invalidAnswers
        }
        let token = try await userToken()
        let request = ReviewRequest(applicationID: applicationID, note: note, rating: rating)
        _ = try await rpc("upsert_application_review", body: request, accessToken: token)
    }

    // MARK: Transport helpers

    private func userToken() async throws -> String {
        do {
            let token = try await tokenProvider()
            guard !token.isEmpty else { throw MarketplaceError.unauthorized }
            return token
        } catch let error as MarketplaceError {
            throw error
        } catch {
            let mapped = MarketplaceError(error)
            if mapped == .cancelled { throw CancellationError() }
            throw mapped
        }
    }

    private func rpc<Body: Encodable>(_ name: String, body: Body, accessToken: String?) async throws -> Data {
        do {
            return try await send(
                path: "rest/v1/rpc/\(name)",
                method: "POST",
                body: body,
                accessToken: accessToken
            )
        } catch let error as MarketplaceError {
            throw error
        } catch {
            let mapped = MarketplaceError(error)
            if mapped == .cancelled { throw CancellationError() }
            throw mapped
        }
    }

    private func send<Body: Encodable>(
        path: String,
        query: [URLQueryItem] = [],
        method: String,
        body: Body?,
        accessToken: String?
    ) async throws -> Data {
        do {
            return try await client.send(
                path: path,
                query: query,
                method: method,
                body: body,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
        } catch {
            let mapped = MarketplaceError(error)
            if mapped == .cancelled { throw CancellationError() }
            throw mapped
        }
    }

    private func requireUUID(_ value: String) throws {
        guard UUID(uuidString: value) != nil else { throw MarketplaceError.invalidResponse }
    }

    private func decodeRows<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do { return try decoder.decode(type, from: data) }
        catch { throw MarketplaceError.invalidResponse }
    }

    private func decodeOptionalObject<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value? {
        let trimmed = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" || trimmed == "[]" { return nil }
        if let row = try? decoder.decode(Value.self, from: data) { return row }
        let rows = try decodeRows([Value].self, from: data)
        return rows.first
    }

    private func decodeRequiredObject<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        guard let row = try decodeOptionalObject(type, from: data) else {
            throw MarketplaceError.invalidResponse
        }
        return row
    }
}

private enum ApplicationColumns {
    static let applicant = "id,listing_id,form_version_id,form_snapshot,answers,status,submitted_at,last_status_at,updated_at"
    static let managedListing = "id,property_id,unit_id,status,title,description,area_summary,rent_amount,rent_currency,rental_type,property_type,bedrooms,bathrooms,square_feet,available_from,highlights,pets_allowed,revision,application_form_id,published_at,updated_at"
}

private struct SubmitApplicationRequest: Encodable {
    let listingID: String
    let answers: [String: MarketplaceAnswerValue]
    let clientSubmissionID: String
    let formVersionID: String

    enum CodingKeys: String, CodingKey {
        case listingID = "p_listing_id"
        case answers = "p_answers"
        case clientSubmissionID = "p_client_submission_id"
        case formVersionID = "p_form_version_id"
    }
}

private struct MarketInquiryListRequest: Encodable {
    let scope: String
    enum CodingKeys: String, CodingKey { case scope = "p_scope" }
}

private struct MarketInquiryIDRequest: Encodable {
    let inquiryID: String
    enum CodingKeys: String, CodingKey { case inquiryID = "p_inquiry_id" }
}

private struct MarketInquiryMessagesRequest: Encodable {
    let inquiryID: String
    let limit: Int
    enum CodingKeys: String, CodingKey {
        case inquiryID = "p_inquiry_id"
        case limit = "p_limit"
    }
}

private struct StartMarketInquiryRequest: Encodable {
    let listingID: String
    let body: String
    let clientMessageID: String
    enum CodingKeys: String, CodingKey {
        case listingID = "p_listing_id"
        case body = "p_body"
        case clientMessageID = "p_client_message_id"
    }
}

private struct SendMarketInquiryMessageRequest: Encodable {
    let inquiryID: String
    let body: String
    let clientMessageID: String
    let reopen: Bool
    enum CodingKeys: String, CodingKey {
        case inquiryID = "p_inquiry_id"
        case body = "p_body"
        case clientMessageID = "p_client_message_id"
        case reopen = "p_reopen"
    }
}

private struct TransitionApplicationRequest: Encodable {
    let applicationID: String
    let status: String

    enum CodingKeys: String, CodingKey {
        case applicationID = "p_application_id"
        case status = "p_to_status"
    }
}

private struct ApplicationRentalOfferRPCRequest: Encodable {
    let applicationID: String
    let terms: RentalOfferTermsInput
    let ruleVersionID: String? = nil
    let ruleTitle: String?
    let ruleBody: String?
    let ruleChangeSummary: String
    let expiresInSeconds: Int
    let role: String
    let tenancyID: String? = nil

    enum CodingKeys: String, CodingKey {
        case applicationID = "p_application_id"
        case terms = "p_terms"
        case ruleVersionID = "p_rule_version_id"
        case ruleTitle = "p_rule_title"
        case ruleBody = "p_rule_body"
        case ruleChangeSummary = "p_rule_change_summary"
        case expiresInSeconds = "p_expires_in_seconds"
        case role = "p_role"
        case tenancyID = "p_tenancy_id"
    }
}

private struct SendApplicationMessageRequest: Encodable {
    let applicationID: String
    let body: String
    let clientMessageID: String

    enum CodingKeys: String, CodingKey {
        case applicationID = "p_application_id"
        case body = "p_body"
        case clientMessageID = "p_client_message_id"
    }
}

private struct CreateListingRequest: Encodable {
    let unitID: String?
    let values: MarketplaceListingValues
    let propertyID: String

    enum CodingKeys: String, CodingKey {
        case unitID = "p_unit_id"
        case values = "p_values"
        case propertyID = "p_property_id"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // encodeNil is required: JSONEncoder omits absent optional values only
        // when using encodeIfPresent. Whole-home must send p_unit_id: null.
        try c.encode(unitID, forKey: .unitID)
        try c.encode(values, forKey: .values)
        try c.encode(propertyID, forKey: .propertyID)
    }
}

private struct SaveListingRequest: Encodable {
    let listingID: String
    let values: MarketplaceListingValues
    let expectedRevision: Int

    enum CodingKeys: String, CodingKey {
        case listingID = "p_listing_id"
        case values = "p_values"
        case expectedRevision = "p_expected_revision"
    }
}

private struct TransitionListingRequest: Encodable {
    let listingID: String
    let status: String

    enum CodingKeys: String, CodingKey {
        case listingID = "p_listing_id"
        case status = "p_to_status"
    }
}

private struct ReviewRequest: Encodable {
    let applicationID: String
    let note: String
    let rating: Int?

    enum CodingKeys: String, CodingKey {
        case applicationID = "p_application_id"
        case note = "p_note"
        case rating = "p_rating"
    }
}

private extension AnyEncodable {
    init<Value: Encodable>(optional value: Value?) {
        if let value {
            self.init(value)
        } else {
            self.init(Optional<String>.none as String?)
        }
    }
}

enum MarketplacePhotoPayload {
    static func isImage(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff { return true }
        if bytes.count >= 8 && bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { return true }
        if bytes.count >= 12 && bytes[0...3] == [0x52, 0x49, 0x46, 0x46]
            && bytes[8...11] == [0x57, 0x45, 0x42, 0x50] { return true }
        return false
    }
}
