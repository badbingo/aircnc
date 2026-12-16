import Foundation

/// Owner-only household-service roster. Archiving is reversible; permanent
/// deletion requires an explicit owner confirmation in the UI.
protocol HouseholdServiceProviding {
    func loadProviders(
        propertyID: String,
        includeArchived: Bool,
        accessToken: String
    ) async throws -> [HouseholdServiceProvider]

    func createProvider(
        propertyID: String,
        draft: HouseholdServiceDraft,
        accessToken: String
    ) async throws -> HouseholdServiceProvider

    func updateProvider(
        id: String,
        propertyID: String,
        draft: HouseholdServiceDraft,
        accessToken: String
    ) async throws -> HouseholdServiceProvider

    func setProviderArchived(
        id: String,
        propertyID: String,
        archived: Bool,
        accessToken: String
    ) async throws -> HouseholdServiceProvider

    func deleteProvider(
        id: String,
        propertyID: String,
        accessToken: String
    ) async throws
}

extension HouseholdServiceProviding {
    func load(propertyID: String, includeArchived: Bool, token: String) async throws -> [HouseholdServiceProvider] {
        try await loadProviders(propertyID: propertyID, includeArchived: includeArchived, accessToken: token)
    }

    func create(propertyID: String, draft: HouseholdServiceDraft, token: String) async throws -> HouseholdServiceProvider {
        try await createProvider(propertyID: propertyID, draft: draft, accessToken: token)
    }

    func update(id: String, propertyID: String, draft: HouseholdServiceDraft, token: String) async throws -> HouseholdServiceProvider {
        try await updateProvider(id: id, propertyID: propertyID, draft: draft, accessToken: token)
    }

    func updateProvider(
        _ provider: HouseholdServiceProvider,
        draft: HouseholdServiceDraft,
        accessToken: String
    ) async throws -> HouseholdServiceProvider {
        try await updateProvider(
            id: provider.id,
            propertyID: provider.propertyId,
            draft: draft,
            accessToken: accessToken
        )
    }

    func setProviderArchived(
        _ provider: HouseholdServiceProvider,
        archived: Bool,
        accessToken: String
    ) async throws -> HouseholdServiceProvider {
        try await setProviderArchived(
            id: provider.id,
            propertyID: provider.propertyId,
            archived: archived,
            accessToken: accessToken
        )
    }

    func deleteProvider(
        _ provider: HouseholdServiceProvider,
        accessToken: String
    ) async throws {
        try await deleteProvider(
            id: provider.id,
            propertyID: provider.propertyId,
            accessToken: accessToken
        )
    }
}

enum HouseholdServiceError: Error, Equatable {
    case configuration, network, unauthorized, forbidden, notFound
    case invalidScope, invalidResponse, invalidInput, conflict, rateLimited, server

    init(_ error: Error) {
        if let household = error as? HouseholdServiceError {
            self = household
            return
        }
        if error is DecodingError {
            self = .invalidResponse
            return
        }
        guard let aircnc = error as? AircncError else {
            self = .server
            return
        }
        let detail = aircnc.detail?.lowercased() ?? ""
        let missingBackend = detail.contains("could not find the table")
            || detail.contains("could not find the relation")
            || (detail.contains("household_service_providers") && detail.contains("does not exist"))
            || (detail.contains("relation ") && detail.contains("does not exist"))
            || detail.contains("pgrst205")
        if missingBackend {
            self = .server
        } else if detail.contains("frequency_required")
            || detail.contains("weekdays_valid")
            || detail.contains("monthly_count_valid")
            || detail.contains("display_name")
            || detail.contains("category_valid") {
            self = .invalidInput
        } else if detail.contains("foreign key")
                    || detail.contains("unit_property_fk")
                    || detail.contains("23503") {
            self = .invalidScope
        } else if detail.contains("duplicate key") || detail.contains("23505") {
            self = .conflict
        } else if detail.contains("rate limit") || detail.contains("too many") {
            self = .rateLimited
        } else {
            switch aircnc.kind {
            case .configuration: self = .configuration
            case .network: self = .network
            case .invalidCredentials, .missingSession: self = .unauthorized
            case .forbidden: self = .forbidden
            case .rateLimited: self = .rateLimited
            case .cancelled: self = .network
            default: self = .server
            }
        }
    }
}

private struct HouseholdServiceWrite: Encodable {
    let unitID: String?
    let displayName: String
    let category: String
    let contactName: String?
    let contactPhone: String?
    let contactEmail: String?
    let weekdays: [Int]
    let monthlyCount: Int?
    let serviceDetails: String
    let notes: String

    enum CodingKeys: String, CodingKey {
        case category, weekdays, notes
        case unitID = "unit_id"
        case displayName = "display_name"
        case contactName = "contact_name"
        case contactPhone = "contact_phone"
        case contactEmail = "contact_email"
        case monthlyCount = "monthly_count"
        case serviceDetails = "service_details"
    }

    init(_ draft: HouseholdServiceDraft) {
        unitID = draft.unitID
        displayName = draft.displayName
        category = draft.category
        contactName = draft.contactName
        contactPhone = draft.contactPhone
        contactEmail = draft.contactEmail
        weekdays = draft.weekdays
        monthlyCount = draft.monthlyCount
        serviceDetails = draft.serviceDetails
        notes = draft.notes
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // Explicit nulls clear an existing optional unit/contact/monthly value.
        try c.encode(unitID, forKey: .unitID)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(category, forKey: .category)
        try c.encode(contactName, forKey: .contactName)
        try c.encode(contactPhone, forKey: .contactPhone)
        try c.encode(contactEmail, forKey: .contactEmail)
        try c.encode(weekdays, forKey: .weekdays)
        try c.encode(monthlyCount, forKey: .monthlyCount)
        try c.encode(serviceDetails, forKey: .serviceDetails)
        try c.encode(notes, forKey: .notes)
    }
}

private struct HouseholdArchiveWrite: Encodable {
    let archivedAt: String?

    enum CodingKeys: String, CodingKey { case archivedAt = "archived_at" }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(archivedAt, forKey: .archivedAt)
    }
}

extension SupabaseAPIClient: HouseholdServiceProviding {
    func loadProviders(
        propertyID: String,
        includeArchived: Bool,
        accessToken: String
    ) async throws -> [HouseholdServiceProvider] {
        guard UUID(uuidString: propertyID) != nil else { throw HouseholdServiceError.invalidScope }
        var query = [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "property_id", value: "eq.\(propertyID.lowercased())"),
            URLQueryItem(name: "order", value: "display_name.asc,created_at.desc")
        ]
        if !includeArchived {
            query.append(URLQueryItem(name: "archived_at", value: "is.null"))
        }
        let rows = try await householdRows(
            path: "rest/v1/household_service_providers",
            method: "GET",
            body: Optional<EmptyRequest>.none,
            query: query,
            accessToken: accessToken
        )
        guard rows.allSatisfy({ $0.propertyId.lowercased() == propertyID.lowercased() }) else {
            throw HouseholdServiceError.invalidResponse
        }
        return rows
    }

    func createProvider(
        propertyID: String,
        draft: HouseholdServiceDraft,
        accessToken: String
    ) async throws -> HouseholdServiceProvider {
        guard UUID(uuidString: propertyID) != nil else { throw HouseholdServiceError.invalidScope }
        let normalized = try draft.validated()
        struct CreateBody: Encodable {
            let propertyID: String
            let provider: HouseholdServiceWrite

            enum CodingKeys: String, CodingKey { case propertyID = "property_id" }

            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(propertyID, forKey: .propertyID)
                try provider.encode(to: encoder)
            }
        }
        let created = try await householdSingle(
            method: "POST",
            body: CreateBody(propertyID: propertyID.lowercased(), provider: HouseholdServiceWrite(normalized)),
            query: [],
            accessToken: accessToken
        )
        guard created.propertyId.lowercased() == propertyID.lowercased(),
              created.unitId?.lowercased() == normalized.unitID?.lowercased(),
              created.displayName == normalized.displayName else {
            throw HouseholdServiceError.invalidResponse
        }
        return created
    }

    func updateProvider(
        id: String,
        propertyID: String,
        draft: HouseholdServiceDraft,
        accessToken: String
    ) async throws -> HouseholdServiceProvider {
        guard UUID(uuidString: id) != nil, UUID(uuidString: propertyID) != nil else {
            throw HouseholdServiceError.invalidScope
        }
        let normalized = try draft.validated()
        let updated = try await householdSingle(
            method: "PATCH",
            body: HouseholdServiceWrite(normalized),
            query: householdScopeQuery(id: id, propertyID: propertyID),
            accessToken: accessToken
        )
        guard updated.id.lowercased() == id.lowercased(),
              updated.propertyId.lowercased() == propertyID.lowercased(),
              updated.unitId?.lowercased() == normalized.unitID?.lowercased() else {
            throw HouseholdServiceError.invalidResponse
        }
        return updated
    }

    func setProviderArchived(
        id: String,
        propertyID: String,
        archived: Bool,
        accessToken: String
    ) async throws -> HouseholdServiceProvider {
        guard UUID(uuidString: id) != nil, UUID(uuidString: propertyID) != nil else {
            throw HouseholdServiceError.invalidScope
        }
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let updated = try await householdSingle(
            method: "PATCH",
            body: HouseholdArchiveWrite(archivedAt: archived ? timestamp : nil),
            query: householdScopeQuery(id: id, propertyID: propertyID),
            accessToken: accessToken
        )
        guard updated.id.lowercased() == id.lowercased(),
              updated.propertyId.lowercased() == propertyID.lowercased(),
              updated.isArchived == archived else {
            throw HouseholdServiceError.invalidResponse
        }
        return updated
    }

    func deleteProvider(
        id: String,
        propertyID: String,
        accessToken: String
    ) async throws {
        guard UUID(uuidString: id) != nil, UUID(uuidString: propertyID) != nil else {
            throw HouseholdServiceError.invalidScope
        }
        let rows = try await householdRows(
            path: "rest/v1/household_service_providers",
            method: "DELETE",
            body: Optional<EmptyRequest>.none,
            query: householdScopeQuery(id: id, propertyID: propertyID),
            accessToken: accessToken
        )
        guard rows.count == 1,
              rows[0].id.lowercased() == id.lowercased(),
              rows[0].propertyId.lowercased() == propertyID.lowercased() else {
            throw rows.isEmpty ? HouseholdServiceError.notFound : HouseholdServiceError.invalidResponse
        }
    }

    private func householdScopeQuery(id: String, propertyID: String) -> [URLQueryItem] {
        [
            URLQueryItem(name: "id", value: "eq.\(id.lowercased())"),
            URLQueryItem(name: "property_id", value: "eq.\(propertyID.lowercased())")
        ]
    }

    private func householdRows<Body: Encodable>(
        path: String,
        method: String,
        body: Body?,
        query: [URLQueryItem],
        accessToken: String
    ) async throws -> [HouseholdServiceProvider] {
        let data: Data
        do {
            data = try await send(
                path: path,
                query: query,
                method: method,
                prefer: "return=representation",
                body: body,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
        } catch {
            throw HouseholdServiceError(error)
        }
        do {
            let decoder = JSONDecoder()
            let first = data.first(where: { $0 != 32 && $0 != 9 && $0 != 10 && $0 != 13 })
            if first == UInt8(ascii: "[") {
                return try decoder.decode([HouseholdServiceProvider].self, from: data)
            }
            let row = try decoder.decode(HouseholdServiceProvider.self, from: data)
            return [row]
        } catch {
            throw HouseholdServiceError.invalidResponse
        }
    }

    private func householdSingle<Body: Encodable>(
        method: String,
        body: Body,
        query: [URLQueryItem],
        accessToken: String
    ) async throws -> HouseholdServiceProvider {
        let rows = try await householdRows(
            path: "rest/v1/household_service_providers",
            method: method,
            body: body,
            query: query,
            accessToken: accessToken
        )
        guard let first = rows.first, rows.count == 1 else {
            // RLS can make PATCH/POST return no rows. Never report success
            // unless exactly the requested representation came back.
            throw rows.isEmpty ? HouseholdServiceError.notFound : HouseholdServiceError.invalidResponse
        }
        return first
    }
}
