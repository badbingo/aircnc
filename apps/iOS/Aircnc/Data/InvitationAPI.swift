import Foundation

protocol InvitationDataServicing {
    func loadInvitations(propertyId: String, unitId: String?, accessToken: String) async throws -> [UnitInvitation]
    func createUnitInvitation(
        propertyId: String,
        unitId: String?,
        email: String,
        expiresInSeconds: Int,
        tenancyId: String?,
        role: String,
        accessToken: String
    ) async throws -> CreatedUnitInvitation
    func createRentalOffer(_ input: RentalOfferInput, accessToken: String) async throws -> CreatedUnitInvitation
    func revokeUnitInvitation(id: String, accessToken: String) async throws
    func previewUnitInvitation(token: String, accessToken: String?) async throws -> InvitationPreview
    func acceptUnitInvitation(token: String, accessToken: String) async throws -> AcceptedInvitation
    func previewRentalOffer(token: String, accessToken: String?) async throws -> InvitationPreview
    func acceptRentalOffer(token: String, offer: RentalOfferPreview, confirmed: Bool, accessToken: String) async throws -> AcceptedInvitation
    func declineRentalOffer(token: String, accessToken: String) async throws

    func loadActiveTenancies(propertyId: String, unitId: String?, accessToken: String) async throws -> [TenancyRecord]
    func loadActiveMembers(tenancyIds: [String], accessToken: String) async throws -> [TenantMemberRecord]
    func removeTenantMember(_ member: TenantMemberRecord, accessToken: String) async throws -> TenantMemberRecord
    func endTenancy(_ tenancy: TenancyRecord, propertyId: String, unitId: String?, accessToken: String) async throws -> TenancyRecord
}

enum InvitationErrorClassifier {
    static func classify(_ error: Error) -> InvitationError {
        if let invitation = error as? InvitationError { return invitation }
        guard let aircnc = error as? AircncError else { return InvitationError(error) }
        let detail = (aircnc.detail ?? "").lowercased()
        let known: [(String, InvitationError)] = [
            ("invitation_not_found", .notFound),
            ("invitation_expired", .expired),
            ("invitation_revoked", .revoked),
            ("invitation_used", .used),
            ("invitation_email_mismatch", .emailMismatch),
            ("rental_offer_confirmation_required", .confirmationRequired),
            ("rental_offer_terms_changed", .termsChanged),
            ("rental_offer_rules_changed", .rulesChanged),
            ("rental_offer_not_pending", .offerNotPending),
            ("active_tenancy_already_exists", .activeTenancyExists),
            ("rental offer requires current house rules", .rulesRequired),
            ("invalid rental terms", .invalidTerms),
            ("invalid rental date range", .invalidTerms),
            ("tenancy_not_active", .tenancyNotActive),
            ("membership_revoked", .membershipRevoked),
            ("authentication_required", .unauthorized),
            ("jwt expired", .unauthorized),
            ("invalid jwt", .unauthorized),
            ("not authorized", .forbidden),
            ("invalid invitation email", .invalidEmail),
            ("invalid tenancy for unit", .tenancyNotActive),
            ("invalid tenancy for property scope", .tenancyNotActive),
            ("multi-unit tenancy/invitation/message requires unit_id", .unitRequired),
            ("multi-unit requires unit", .unitRequired),
            ("property_id is required", .scope),
            ("unit must belong to property", .scope),
            ("unit/property scope mismatch", .scope),
            ("whole_home scope cannot contain a unit", .scope)
        ]
        for (reason, result) in known where detail.contains(reason) {
            return result
        }
        return InvitationError(aircnc)
    }
}

private struct InvitationRPCRequest: Encodable {
    let propertyId: String?
    let unitId: String?
    let invitationId: String?
    let token: String?
    let email: String?
    let expiresInSeconds: Int?
    let tenancyId: String?
    let role: String?
    let encodeScope: Bool

    enum CodingKeys: String, CodingKey {
        case propertyId = "p_property_id"
        case unitId = "p_unit_id"
        case invitationId = "p_invitation_id"
        case token = "p_token"
        case email = "p_email"
        case expiresInSeconds = "p_expires_in_seconds"
        case tenancyId = "p_tenancy_id"
        case role = "p_role"
    }

    init(
        propertyId: String? = nil,
        unitId: String? = nil,
        invitationId: String? = nil,
        token: String? = nil,
        email: String? = nil,
        expiresInSeconds: Int? = nil,
        tenancyId: String? = nil,
        role: String? = nil,
        encodeScope: Bool = false
    ) {
        self.propertyId = propertyId
        self.unitId = unitId
        self.invitationId = invitationId
        self.token = token
        self.email = email
        self.expiresInSeconds = expiresInSeconds
        self.tenancyId = tenancyId
        self.role = role
        self.encodeScope = encodeScope
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if encodeScope {
            try container.encode(propertyId, forKey: .propertyId)
            try container.encode(unitId, forKey: .unitId)
        }
        try container.encodeIfPresent(invitationId, forKey: .invitationId)
        try container.encodeIfPresent(token, forKey: .token)
        try container.encodeIfPresent(email, forKey: .email)
        try container.encodeIfPresent(expiresInSeconds, forKey: .expiresInSeconds)
        try container.encodeIfPresent(tenancyId, forKey: .tenancyId)
        try container.encodeIfPresent(role, forKey: .role)
    }
}

struct RentalOfferInput {
    var propertyId: String
    var unitId: String?
    var email: String
    var role: String
    var expiresInSeconds: Int
    var tenancyId: String?
    var monthlyRent: Double?
    var currency: String = "USD"
    var deposit: Double?
    var startsOn: String?
    var endsOn: String?
    var paymentNote: String = ""
    var additionalTerms: String = ""
    var ruleTitle: String = ""
    var ruleBody: String = ""
    var ruleChangeSummary: String = ""
}

struct RentalOfferTermsInput: Encodable {
    let monthlyRent: Double?
    let currency: String
    let deposit: Double?
    let startsOn: String?
    let endsOn: String?
    let paymentNote: String
    let additionalTerms: String

    enum CodingKeys: String, CodingKey {
        case monthlyRent = "monthly_rent"
        case currency, deposit
        case startsOn = "starts_on"
        case endsOn = "ends_on"
        case paymentNote = "payment_note"
        case additionalTerms = "additional_terms"
    }
}

private struct RentalOfferRPCRequest: Encodable {
    let propertyId: String
    let unitId: String?
    let email: String
    let terms: RentalOfferTermsInput
    let ruleVersionID: String? = nil
    let ruleTitle: String?
    let ruleBody: String?
    let ruleChangeSummary: String
    let expiresInSeconds: Int
    let role: String
    let tenancyId: String?

    enum CodingKeys: String, CodingKey {
        case propertyId = "p_property_id"
        case unitId = "p_unit_id"
        case email = "p_email"
        case terms = "p_terms"
        case ruleVersionID = "p_rule_version_id"
        case ruleTitle = "p_rule_title"
        case ruleBody = "p_rule_body"
        case ruleChangeSummary = "p_rule_change_summary"
        case expiresInSeconds = "p_expires_in_seconds"
        case role = "p_role"
        case tenancyId = "p_tenancy_id"
    }
}

private struct CreatedRentalOffer: Decodable {
    let invitationId: String
    let offerId: String
    let propertyId: String
    let unitId: String?
    let tenancyId: String?
    let email: String
    let role: String
    let status: String
    let expiresAt: String?
    let createdAt: String?
    let token: String

    enum CodingKeys: String, CodingKey {
        case invitationId = "invitation_id"
        case offerId = "offer_id"
        case propertyId = "property_id"
        case unitId = "unit_id"
        case tenancyId = "tenancy_id"
        case email, role, status
        case expiresAt = "expires_at"
        case createdAt = "created_at"
        case token
    }

    var createdInvitation: CreatedUnitInvitation {
        CreatedUnitInvitation(
            id: invitationId, propertyId: propertyId, unitId: unitId,
            tenancyId: tenancyId, email: email, role: role, status: status,
            expiresAt: expiresAt, createdAt: createdAt, token: token
        )
    }
}

private struct AcceptRentalOfferRPCRequest: Encodable {
    let token: String
    let termsHash: String
    let rulesHash: String?
    let confirmed: Bool

    enum CodingKeys: String, CodingKey {
        case token = "p_token"
        case termsHash = "p_terms_hash"
        case rulesHash = "p_rules_hash"
        case confirmed = "p_confirmed"
    }
}

private struct DeclineRentalOfferRPCRequest: Encodable {
    let token: String
    enum CodingKeys: String, CodingKey { case token = "p_token" }
}

extension InvitationDataServicing {
    func createRentalOffer(_ input: RentalOfferInput, accessToken: String) async throws -> CreatedUnitInvitation {
        throw InvitationError.invalidState
    }
    func previewRentalOffer(token: String, accessToken: String?) async throws -> InvitationPreview {
        try await previewUnitInvitation(token: token, accessToken: accessToken)
    }
    func acceptRentalOffer(token: String, offer: RentalOfferPreview, confirmed: Bool, accessToken: String) async throws -> AcceptedInvitation {
        try await acceptUnitInvitation(token: token, accessToken: accessToken)
    }
    func declineRentalOffer(token: String, accessToken: String) async throws {
        throw InvitationError.invalidState
    }
}

private struct MemberLifecycleWrite: Encodable {
    let status: String
    let removedAt: String?

    enum CodingKeys: String, CodingKey {
        case status
        case removedAt = "removed_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(removedAt, forKey: .removedAt)
    }
}

private struct TenancyLifecycleWrite: Encodable {
    let status: String
}

struct InvitationQueryScope: Equatable {
    let propertyID: String
    let unitID: String?

    init(propertyId: String, unitId: String?) throws {
        guard let propertyID = InvitationScope.normalizedPropertyID(propertyId) else {
            throw InvitationError.scope
        }
        self.propertyID = propertyID
        self.unitID = InvitationScope.normalizedUnitID(unitId)
    }

    func unitQueryItem(column: String) -> URLQueryItem {
        if let unitID {
            return URLQueryItem(name: column, value: "eq.\(unitID)")
        }
        return URLQueryItem(name: column, value: "is.null")
    }
}

extension SupabaseAPIClient: InvitationDataServicing {
    func loadInvitations(propertyId: String, unitId: String?, accessToken: String) async throws -> [UnitInvitation] {
        let scope = try InvitationQueryScope(propertyId: propertyId, unitId: unitId)
        var query = [
            URLQueryItem(name: "select", value: "id,property_id,unit_id,tenancy_id,email,role,status,expires_at,accepted_at,revoked_at,created_at"),
            URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)"),
            URLQueryItem(name: "order", value: "created_at.desc,id.desc")
        ]
        query.append(scope.unitQueryItem(column: "unit_id"))
        let rows: [UnitInvitation] = try await getInvitationRows(
            path: "rest/v1/invitations",
            query: query,
            accessToken: accessToken
        )
        try rows.forEach {
            try InvitationScope.validate(
                invitation: $0, propertyId: scope.propertyID, unitId: scope.unitID
            )
        }
        return rows
    }

    func createUnitInvitation(
        propertyId: String,
        unitId: String?,
        email: String,
        expiresInSeconds: Int,
        tenancyId: String?,
        role: String,
        accessToken: String
    ) async throws -> CreatedUnitInvitation {
        let scope = try InvitationQueryScope(propertyId: propertyId, unitId: unitId)
        let data = try await sendInvitationRPC(
            name: "create_unit_invitation",
            body: InvitationRPCRequest(
                propertyId: scope.propertyID,
                unitId: scope.unitID,
                email: email,
                expiresInSeconds: expiresInSeconds,
                tenancyId: tenancyId,
                role: role,
                encodeScope: true
            ),
            accessToken: accessToken
        )
        let rows = try invitationDecoder.decode([CreatedUnitInvitation].self, from: data)
        guard let created = rows.first, !created.token.isEmpty,
              InvitationScope.matches(
                propertyId: scope.propertyID,
                unitId: scope.unitID,
                actualPropertyID: created.propertyId,
                actualUnitID: created.unitId
              ) else {
            throw InvitationError.scope
        }
        if let tenancyId, created.tenancyId != tenancyId { throw InvitationError.scope }
        return created
    }

    func revokeUnitInvitation(id: String, accessToken: String) async throws {
        _ = try await sendInvitationRPC(
            name: "revoke_unit_invitation",
            body: InvitationRPCRequest(invitationId: id),
            accessToken: accessToken
        )
    }

    func previewUnitInvitation(token: String, accessToken: String?) async throws -> InvitationPreview {
        let data = try await sendInvitationRPC(
            name: "preview_unit_invitation",
            body: InvitationRPCRequest(token: token),
            accessToken: accessToken
        )
        let rows = try invitationDecoder.decode([InvitationPreview].self, from: data)
        guard let preview = rows.first else { throw InvitationError.notFound }
        return preview
    }

    func acceptUnitInvitation(token: String, accessToken: String) async throws -> AcceptedInvitation {
        let data = try await sendInvitationRPC(
            name: "accept_unit_invitation",
            body: InvitationRPCRequest(token: token),
            accessToken: accessToken
        )
        let rows = try invitationDecoder.decode([AcceptedInvitation].self, from: data)
        guard let accepted = rows.first else { throw InvitationError.scope }
        try InvitationScope.validate(acceptance: accepted, expectedToken: token)
        return accepted
    }

    func createRentalOffer(_ input: RentalOfferInput, accessToken: String) async throws -> CreatedUnitInvitation {
        let scope = try InvitationQueryScope(propertyId: input.propertyId, unitId: input.unitId)
        let terms = RentalOfferTermsInput(
            monthlyRent: input.monthlyRent, currency: input.currency, deposit: input.deposit,
            startsOn: input.startsOn, endsOn: input.endsOn,
            paymentNote: input.paymentNote, additionalTerms: input.additionalTerms
        )
        let body = RentalOfferRPCRequest(
            propertyId: scope.propertyID, unitId: scope.unitID, email: input.email,
            terms: terms, ruleTitle: input.ruleTitle.nilIfEmpty,
            ruleBody: input.ruleBody.nilIfEmpty,
            ruleChangeSummary: input.ruleChangeSummary,
            expiresInSeconds: input.expiresInSeconds, role: input.role,
            tenancyId: input.tenancyId
        )
        let data = try await sendInvitationRPC(name: "send_rental_offer", body: body, accessToken: accessToken)
        let rows = try invitationDecoder.decode([CreatedRentalOffer].self, from: data)
        guard let created = rows.first?.createdInvitation, !created.token.isEmpty,
              InvitationScope.matches(propertyId: scope.propertyID, unitId: scope.unitID,
                                      actualPropertyID: created.propertyId, actualUnitID: created.unitId) else {
            throw InvitationError.scope
        }
        if let tenancyId = input.tenancyId, created.tenancyId != tenancyId { throw InvitationError.scope }
        return created
    }

    func previewRentalOffer(token: String, accessToken: String?) async throws -> InvitationPreview {
        let data = try await sendInvitationRPC(
            name: "preview_invitation_details",
            body: InvitationRPCRequest(token: token), accessToken: accessToken
        )
        let preview = try invitationDecoder.decode(InvitationPreview.self, from: data)
        return preview
    }

    func acceptRentalOffer(token: String, offer: RentalOfferPreview, confirmed: Bool, accessToken: String) async throws -> AcceptedInvitation {
        let body = AcceptRentalOfferRPCRequest(
            token: token, termsHash: offer.termsHash,
            rulesHash: offer.rulesHash, confirmed: confirmed
        )
        let data = try await sendInvitationRPC(name: "accept_rental_offer", body: body, accessToken: accessToken)
        let rows = try invitationDecoder.decode([AcceptedInvitation].self, from: data)
        guard let accepted = rows.first else { throw InvitationError.scope }
        try InvitationScope.validate(acceptance: accepted, expectedToken: token)
        return accepted
    }

    func declineRentalOffer(token: String, accessToken: String) async throws {
        _ = try await sendInvitationRPC(
            name: "decline_rental_offer",
            body: DeclineRentalOfferRPCRequest(token: token), accessToken: accessToken
        )
    }

    func loadActiveTenancies(propertyId: String, unitId: String?, accessToken: String) async throws -> [TenancyRecord] {
        let scope = try InvitationQueryScope(propertyId: propertyId, unitId: unitId)
        var query = [
            URLQueryItem(name: "select", value: "id,property_id,unit_id,status"),
            URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)"),
            URLQueryItem(name: "status", value: "eq.active"),
            URLQueryItem(name: "order", value: "created_at.desc")
        ]
        query.append(scope.unitQueryItem(column: "unit_id"))
        let rows: [TenancyRecord] = try await getInvitationRows(
            path: "rest/v1/tenancies",
            query: query,
            accessToken: accessToken
        )
        guard rows.allSatisfy({
            $0.status == "active" && InvitationScope.matches(
                propertyId: scope.propertyID,
                unitId: scope.unitID,
                actualPropertyID: $0.propertyId,
                actualUnitID: $0.unitId
            )
        }) else {
            throw InvitationError.scope
        }
        return rows
    }

    func loadActiveMembers(tenancyIds: [String], accessToken: String) async throws -> [TenantMemberRecord] {
        guard !tenancyIds.isEmpty else { return [] }
        let rows: [TenantMemberRecord] = try await getInvitationRows(
            path: "rest/v1/tenant_members",
            query: [
                URLQueryItem(name: "select", value: "id,tenancy_id,user_id,role,status,joined_at,removed_at"),
                URLQueryItem(name: "tenancy_id", value: "in.(\(tenancyIds.joined(separator: ",")))"),
                URLQueryItem(name: "status", value: "eq.active"),
                URLQueryItem(name: "order", value: "joined_at.desc,created_at.desc")
            ],
            accessToken: accessToken
        )
        guard rows.allSatisfy({ $0.status == "active" && tenancyIds.contains($0.tenancyId) }) else {
            throw InvitationError.scope
        }
        return rows
    }

    func removeTenantMember(_ member: TenantMemberRecord, accessToken: String) async throws -> TenantMemberRecord {
        let data = try await send(
            path: "rest/v1/tenant_members",
            query: [
                URLQueryItem(name: "id", value: "eq.\(member.id)"),
                URLQueryItem(name: "tenancy_id", value: "eq.\(member.tenancyId)")
            ],
            method: "PATCH",
            prefer: "return=representation",
            body: MemberLifecycleWrite(status: "removed", removedAt: Self.now),
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let rows = try invitationDecoder.decode([TenantMemberRecord].self, from: data)
        guard let updated = rows.first, updated.id == member.id,
              updated.tenancyId == member.tenancyId, updated.status == "removed" else {
            throw InvitationError.scope
        }
        return updated
    }

    func endTenancy(
        _ tenancy: TenancyRecord,
        propertyId: String,
        unitId: String?,
        accessToken: String
    ) async throws -> TenancyRecord {
        let scope = try InvitationQueryScope(propertyId: propertyId, unitId: unitId)
        guard InvitationScope.matches(
            propertyId: scope.propertyID,
            unitId: scope.unitID,
            actualPropertyID: tenancy.propertyId,
            actualUnitID: tenancy.unitId
        ) else { throw InvitationError.scope }
        var query = [
            URLQueryItem(name: "id", value: "eq.\(tenancy.id)"),
            URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)")
        ]
        query.append(scope.unitQueryItem(column: "unit_id"))
        let data = try await send(
            path: "rest/v1/tenancies",
            query: query,
            method: "PATCH",
            prefer: "return=representation",
            body: TenancyLifecycleWrite(status: "ended"),
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let rows = try invitationDecoder.decode([TenancyRecord].self, from: data)
        guard let updated = rows.first, updated.id == tenancy.id,
              updated.status == "ended",
              InvitationScope.matches(
                propertyId: scope.propertyID,
                unitId: scope.unitID,
                actualPropertyID: updated.propertyId,
                actualUnitID: updated.unitId
              ) else {
            throw InvitationError.scope
        }
        return updated
    }

    private var invitationDecoder: JSONDecoder { JSONDecoder() }

    private func getInvitationRows<Row: Decodable>(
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
            return try invitationDecoder.decode([Row].self, from: data)
        } catch {
            throw InvitationErrorClassifier.classify(error)
        }
    }

    private func sendInvitationRPC<Body: Encodable>(
        name: String,
        body: Body,
        accessToken: String?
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
            throw InvitationErrorClassifier.classify(error)
        }
    }
}
