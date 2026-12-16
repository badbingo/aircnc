import Foundation

protocol ProfileVisibilityDataServicing {
    func loadVisibilityTenancies(propertyId: String, unitId: String?, accessToken: String) async throws -> [VisibilityTenancy]
    func loadActiveMembers(tenancyId: String, accessToken: String) async throws -> [VisibilityMember]
    func loadVisibilityItems(propertyId: String, unitId: String?, accessToken: String) async throws -> [VisibilityItem]
    func loadGrants(propertyId: String, unitId: String?, tenancyId: String, accessToken: String) async throws -> [ProfileItemGrant]
    func setItemGrant(
        item: VisibilityItem,
        tenancyId: String,
        enabled: Bool,
        memberId: String?,
        accessToken: String
    ) async throws -> ProfileItemGrant
    func setUnitGrants(
        propertyId: String,
        unitId: String?,
        tenancyId: String,
        mode: ProfileGrantMode,
        accessToken: String
    ) async throws -> Int
}

private struct VisibilityRPCRequest: Encodable {
    let itemId: String?
    let unitId: String?
    let tenancyId: String?
    let enabled: Bool?
    let memberId: String?
    let mode: String?
    let encodesUnitScope: Bool

    enum CodingKeys: String, CodingKey {
        case itemId = "p_item_id"
        case unitId = "p_unit_id"
        case tenancyId = "p_tenancy_id"
        case enabled = "p_enabled"
        case memberId = "p_member_id"
        case mode = "p_mode"
    }

    init(
        itemId: String? = nil,
        unitId: String? = nil,
        tenancyId: String? = nil,
        enabled: Bool? = nil,
        memberId: String? = nil,
        mode: String? = nil,
        encodesUnitScope: Bool = false
    ) {
        self.itemId = itemId
        self.unitId = unitId
        self.tenancyId = tenancyId
        self.enabled = enabled
        self.memberId = memberId
        self.mode = mode
        self.encodesUnitScope = encodesUnitScope
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(itemId, forKey: .itemId)
        // set_unit_profile_grants has a required uuid parameter; property-level
        // tenancies must send JSON null rather than omit p_unit_id.
        if encodesUnitScope {
            try container.encode(unitId, forKey: .unitId)
        }
        try container.encodeIfPresent(tenancyId, forKey: .tenancyId)
        try container.encodeIfPresent(enabled, forKey: .enabled)
        // p_member_id has a server default, but sending explicit null makes
        // the tenancy-wide audience unambiguous.
        if itemId != nil {
            try container.encode(memberId, forKey: .memberId)
        } else {
            try container.encodeIfPresent(memberId, forKey: .memberId)
        }
        try container.encodeIfPresent(mode, forKey: .mode)
    }
}

extension SupabaseAPIClient: ProfileVisibilityDataServicing {
    func loadVisibilityTenancies(propertyId: String, unitId: String?, accessToken: String) async throws -> [VisibilityTenancy] {
        guard let scope = try? InvitationQueryScope(propertyId: propertyId, unitId: unitId) else {
            throw RentalServiceError.scope
        }
        var query = [
            URLQueryItem(name: "select", value: "id,property_id,unit_id,status,starts_on,ends_on"),
            URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)"),
            URLQueryItem(name: "status", value: "eq.active"),
            URLQueryItem(name: "order", value: "created_at.desc")
        ]
        query.append(scope.unitQueryItem(column: "unit_id"))
        let rows: [VisibilityTenancy] = try await getVisibilityRows(
            path: "rest/v1/tenancies", query: query, accessToken: accessToken
        )
        guard rows.allSatisfy({
            $0.propertyId == scope.propertyID && $0.unitId == scope.unitID && $0.isActive
        }) else { throw RentalServiceError.scope }
        return rows
    }

    func loadActiveMembers(tenancyId: String, accessToken: String) async throws -> [VisibilityMember] {
        let rows: [VisibilityMember] = try await getVisibilityRows(
            path: "rest/v1/tenant_members",
            query: [
                URLQueryItem(name: "select", value: "id,tenancy_id,role,joined_at"),
                URLQueryItem(name: "tenancy_id", value: "eq.\(tenancyId)"),
                URLQueryItem(name: "status", value: "eq.active"),
                URLQueryItem(name: "order", value: "joined_at.asc")
            ],
            accessToken: accessToken
        )
        guard rows.allSatisfy({ $0.tenancyId == tenancyId }) else { throw RentalServiceError.scope }
        return rows
    }

    func loadVisibilityItems(propertyId: String, unitId: String?, accessToken: String) async throws -> [VisibilityItem] {
        guard let scope = try? InvitationQueryScope(propertyId: propertyId, unitId: unitId) else {
            throw RentalServiceError.scope
        }
        var query = [
            URLQueryItem(name: "select", value: "id,property_id,unit_id,category,title,body,sort_order,archived_at"),
            URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)"),
            URLQueryItem(name: "archived_at", value: "is.null"),
            URLQueryItem(name: "order", value: "sort_order.asc,created_at.asc")
        ]
        query.append(scope.unitQueryItem(column: "unit_id"))
        let rows: [VisibilityItem] = try await getVisibilityRows(
            path: "rest/v1/profile_items", query: query, accessToken: accessToken
        )
        // Validate returned rows as well as the query so a future server/RLS
        // change cannot mix property-level and unit-level shared information.
        guard rows.allSatisfy({
            $0.archivedAt == nil
                && $0.propertyId == scope.propertyID
                && $0.unitId == scope.unitID
        }) else { throw RentalServiceError.scope }
        return rows
    }

    func loadGrants(propertyId: String, unitId: String?, tenancyId: String, accessToken: String) async throws -> [ProfileItemGrant] {
        guard (try? InvitationQueryScope(propertyId: propertyId, unitId: unitId)) != nil else {
            throw RentalServiceError.scope
        }
        guard !tenancyId.isEmpty else { throw RentalServiceError.scope }
        // profile_item_grants has no property/unit columns. Its exact tenancy
        // foreign key plus RLS is the grant scope; the caller validates that
        // this tenancy came from the matching property/unit tenancy query.
        let rows: [ProfileItemGrant] = try await getVisibilityRows(
            path: "rest/v1/profile_item_grants",
            query: [
                URLQueryItem(name: "select", value: "id,profile_item_id,tenancy_id,member_id,revoked_at"),
                URLQueryItem(name: "tenancy_id", value: "eq.\(tenancyId)")
            ],
            accessToken: accessToken
        )
        guard rows.allSatisfy({ $0.tenancyId == tenancyId }) else { throw RentalServiceError.scope }
        return rows
    }

    func setItemGrant(
        item: VisibilityItem,
        tenancyId: String,
        enabled: Bool,
        memberId: String?,
        accessToken: String
    ) async throws -> ProfileItemGrant {
        // Defense in depth: the UI cannot trigger this path for financial or
        // private_note, and direct callers cannot either.
        guard item.isShareable, !item.id.isEmpty, !tenancyId.isEmpty,
              memberId?.isEmpty == false || memberId == nil else {
            throw RentalServiceError.scope
        }
        let data = try await sendVisibilityRPC(
            name: "set_profile_item_grant",
            body: VisibilityRPCRequest(
                itemId: item.id,
                tenancyId: tenancyId,
                enabled: enabled,
                memberId: memberId
            ),
            accessToken: accessToken
        )
        let grant = try RentalPayload.decodeObject(ProfileItemGrant.self, from: data)
        guard grant.profileItemId == item.id, grant.tenancyId == tenancyId,
              grant.memberId == memberId else {
            throw RentalServiceError.scope
        }
        return grant
    }

    func setUnitGrants(
        propertyId: String,
        unitId: String?,
        tenancyId: String,
        mode: ProfileGrantMode,
        accessToken: String
    ) async throws -> Int {
        guard let scope = try? InvitationQueryScope(propertyId: propertyId, unitId: unitId) else {
            throw RentalServiceError.scope
        }
        guard !tenancyId.isEmpty else { throw RentalServiceError.scope }
        let data = try await sendVisibilityRPC(
            name: "set_unit_profile_grants",
            body: VisibilityRPCRequest(
                unitId: scope.unitID,
                tenancyId: tenancyId,
                mode: mode.rawValue,
                encodesUnitScope: true
            ),
            accessToken: accessToken
        )
        do {
            return try JSONDecoder().decode(Int.self, from: data)
        } catch {
            throw RentalServiceError.invalidResponse
        }
    }

    private func getVisibilityRows<Row: Decodable>(
        path: String,
        query: [URLQueryItem],
        accessToken: String
    ) async throws -> [Row] {
        do {
            let data = try await send(
                path: path,
                query: query,
                method: "GET",
                body: Optional<EmptyRequest>.none,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            return try JSONDecoder().decode([Row].self, from: data)
        } catch let error as RentalServiceError {
            throw error
        } catch {
            throw RentalServiceError(error)
        }
    }

    private func sendVisibilityRPC<Body: Encodable>(
        name: String,
        body: Body,
        accessToken: String
    ) async throws -> Data {
        do {
            return try await send(
                path: "rest/v1/rpc/\(name)",
                method: "POST",
                body: body,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
        } catch {
            throw RentalServiceError(error)
        }
    }
}
