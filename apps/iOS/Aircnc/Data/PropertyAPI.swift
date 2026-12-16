import Foundation

protocol PropertyDataServicing {
    func loadProperties(ownerId: String, accessToken: String) async throws -> [PropertyRecord]
    func createProperty(_ draft: PropertyDraft, accessToken: String) async throws -> PropertyRecord
    func loadProperty(id: String, accessToken: String) async throws -> PropertyRecord
    func updateProperty(id: String, draft: PropertyDraft, archived: Bool?, accessToken: String) async throws -> PropertyRecord

    func createUnit(propertyId: String, draft: UnitDraft, accessToken: String) async throws -> UnitRecord
    func loadUnits(propertyId: String, accessToken: String) async throws -> [UnitRecord]
    func updateUnit(id: String, propertyId: String, draft: UnitDraft, archived: Bool?, accessToken: String) async throws -> UnitRecord
    func deleteProperty(id: String, accessToken: String) async throws -> PropertyDeletionResult
    func deleteUnit(id: String, propertyId: String, accessToken: String) async throws -> PropertyDeletionResult

    func loadItems(propertyId: String, unitId: String?, accessToken: String) async throws -> [ProfileItemRecord]
    func createItem(propertyId: String, unitId: String?, draft: ProfileItemDraft, accessToken: String) async throws -> ProfileItemRecord
    func updateItem(_ item: ProfileItemRecord, draft: ProfileItemDraft, archived: Bool?, accessToken: String) async throws -> ProfileItemRecord
    func deleteItem(_ item: ProfileItemRecord, accessToken: String) async throws
    func deleteAttachment(_ attachment: AttachmentRecord, accessToken: String) async throws

    func loadAttachments(propertyId: String, unitId: String?, accessToken: String) async throws -> [AttachmentRecord]
    func addAttachment(to item: ProfileItemRecord, file: AttachmentFile, accessToken: String) async throws -> AttachmentRecord
    func updateAttachment(_ attachment: AttachmentRecord, archived: Bool, accessToken: String) async throws -> AttachmentRecord
    func signedAttachmentURL(_ attachment: AttachmentRecord, accessToken: String) async throws -> URL

    func loadAudit(propertyId: String, unitId: String?, accessToken: String) async throws -> [AuditEventRecord]
}

extension PropertyDataServicing {
    func deleteProperty(id: String, accessToken: String) async throws -> PropertyDeletionResult {
        throw PropertyWorkbenchError.scope
    }
    func deleteUnit(id: String, propertyId: String, accessToken: String) async throws -> PropertyDeletionResult {
        throw PropertyWorkbenchError.scope
    }
    func deleteItem(_ item: ProfileItemRecord, accessToken: String) async throws {
        throw PropertyWorkbenchError.scope
    }
    func deleteAttachment(_ attachment: AttachmentRecord, accessToken: String) async throws {
        throw PropertyWorkbenchError.scope
    }
}

struct PropertyWrite: Encodable {
    let name: String
    let addressLine1: NullableValue<String>
    let addressLine2: NullableValue<String>
    let city: NullableValue<String>
    let state: NullableValue<String>
    let postalCode: NullableValue<String>
    let country: String
    let propertyType: String
    let layoutMode: String?
    let rentalIntent: String?
    let bedrooms: NullableValue<Double>
    let bathrooms: NullableValue<Double>
    let squareFeet: NullableValue<Int>

    enum CodingKeys: String, CodingKey {
        case name
        case addressLine1 = "address_line1"
        case addressLine2 = "address_line2"
        case city, state
        case postalCode = "postal_code"
        case country
        case propertyType = "property_type"
        case layoutMode = "layout_mode"
        case rentalIntent = "rental_intent"
        case bedrooms, bathrooms
        case squareFeet = "square_feet"
    }

    init(_ draft: PropertyDraft) {
        name = draft.trimmedName
        addressLine1 = NullableValue(value: Self.optional(draft.addressLine1))
        addressLine2 = NullableValue(value: Self.optional(draft.addressLine2))
        city = NullableValue(value: Self.optional(draft.city))
        state = NullableValue(value: Self.optional(draft.state))
        postalCode = NullableValue(value: Self.optional(draft.postalCode))
        country = draft.country.uppercased()
        propertyType = draft.propertyType
        layoutMode = draft.preservesUnsetLayoutMode ? nil : draft.layoutMode.rawValue
        rentalIntent = draft.preservesUnsetRentalIntent ? nil : draft.rentalIntent?.rawValue
        bedrooms = NullableValue(value: !draft.bedrooms.isEmpty ? Double(draft.bedrooms) : nil)
        bathrooms = NullableValue(value: !draft.bathrooms.isEmpty ? Double(draft.bathrooms) : nil)
        squareFeet = NullableValue(value: !draft.squareFeet.isEmpty ? Int(draft.squareFeet) : nil)
    }

    private static func optional(_ value: String) -> String? {
        let text = PropertyDraft.trimmed(value)
        return text.isEmpty ? nil : text
    }
}

struct ArchiveWrite: Encodable {
    let archivedAt: String?

    enum CodingKeys: String, CodingKey { case archivedAt = "archived_at" }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Unlike encodeIfPresent, encoding an Optional as T writes JSON null.
        try container.encode(archivedAt, forKey: .archivedAt)
    }
}

struct UnitWrite: Encodable {
    let name: String
    let bedrooms: NullableValue<Double>
    let bathrooms: NullableValue<Double>
    let squareFeet: NullableValue<Int>
    let status: String
    let usageMode: String

    enum CodingKeys: String, CodingKey {
        case name, bedrooms, bathrooms
        case squareFeet = "square_feet"
        case status
        case usageMode = "usage_mode"
    }

    init(draft: UnitDraft) {
        name = draft.trimmedName
        bedrooms = NullableValue(value: draft.bedrooms.isEmpty ? nil : Double(draft.bedrooms))
        bathrooms = NullableValue(value: draft.bathrooms.isEmpty ? nil : Double(draft.bathrooms))
        squareFeet = NullableValue(value: draft.squareFeet.isEmpty ? nil : Int(draft.squareFeet))
        status = draft.status
        usageMode = draft.usageMode
    }
}

private struct ProfileItemWrite: Encodable {
    let propertyId: String
    let unitId: NullableValue<String>
    let category: String
    let title: String
    let body: String
    let sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case propertyId = "property_id"
        case unitId = "unit_id"
        case category, title, body
        case sortOrder = "sort_order"
    }

    init(propertyId: String, unitId: String?, draft: ProfileItemDraft) {
        self.propertyId = propertyId
        self.unitId = NullableValue(value: unitId?.nilIfEmpty)
        category = draft.category.rawValue
        title = draft.trimmedTitle
        body = draft.body
        sortOrder = draft.sortOrder
    }
}

private struct AttachmentWrite: Encodable {
    let id: String
    let profileItemId: String
    let propertyId: String
    let unitId: NullableValue<String>
    let storagePath: String
    let originalName: String
    let mimeType: String
    let sizeBytes: Int
    let readyAt: String
    let archivedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case profileItemId = "profile_item_id"
        case propertyId = "property_id"
        case unitId = "unit_id"
        case storagePath = "storage_path"
        case originalName = "original_name"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case readyAt = "ready_at"
        case archivedAt = "archived_at"
    }
}

struct NullableValue<Value: Encodable>: Encodable {
    let value: Value?
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void
    init(_ value: some Encodable) { encodeValue = value.encode }
    func encode(to encoder: Encoder) throws { try encodeValue(encoder) }
}

private struct SignedURLRequest: Encodable { let expiresIn: Int }
private struct SignedURLResponse: Decodable { let signedURL: String }
private struct DeletePropertyRequest: Encodable { let propertyID: String; enum CodingKeys: String, CodingKey { case propertyID = "p_property_id" } }
private struct DeleteUnitRequest: Encodable {
    let unitID: String
    let expectedPropertyID: String
    enum CodingKeys: String, CodingKey {
        case unitID = "p_unit_id"
        case expectedPropertyID = "p_expected_property_id"
    }
}

extension SupabaseAPIClient: PropertyDataServicing {
    static var now: String { ISO8601DateFormatter().string(from: Date()) }

    func loadProperties(ownerId: String, accessToken: String) async throws -> [PropertyRecord] {
        try await getRows(
            path: "rest/v1/properties",
            query: [
                URLQueryItem(name: "owner_id", value: "eq.\(ownerId)"),
                URLQueryItem(name: "order", value: "created_at.asc")
            ],
            accessToken: accessToken
        )
    }

    func createProperty(_ draft: PropertyDraft, accessToken: String) async throws -> PropertyRecord {
        try await writeSingle(
            path: "rest/v1/properties",
            method: "POST",
            body: PropertyWrite(draft),
            query: [],
            accessToken: accessToken
        )
    }

    func loadProperty(id: String, accessToken: String) async throws -> PropertyRecord {
        let rows: [PropertyRecord] = try await getRows(
            path: "rest/v1/properties",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            accessToken: accessToken
        )
        guard let property = rows.first, property.id == id else { throw PropertyWorkbenchError.scope }
        return property
    }

    func updateProperty(id: String, draft: PropertyDraft, archived: Bool?, accessToken: String) async throws -> PropertyRecord {
        let query = [URLQueryItem(name: "id", value: "eq.\(id)")]
        if let archived {
            return try await writeSingle(
                path: "rest/v1/properties", method: "PATCH",
                body: ArchiveWrite(archivedAt: archived ? Self.now : nil),
                query: query, accessToken: accessToken
            )
        }
        return try await writeSingle(
            path: "rest/v1/properties",
            method: "PATCH",
            body: PropertyWrite(draft),
            query: query,
            accessToken: accessToken
        )
    }

    func deleteProperty(id: String, accessToken: String) async throws -> PropertyDeletionResult {
        guard UUID(uuidString: id) != nil else { throw PropertyWorkbenchError.scope }
        return try await deleteScopeRPC("delete_property_safely", body: DeletePropertyRequest(propertyID: id), accessToken: accessToken) { result in
            try validateDeletedID(result.propertyID, expected: id, result: result)
        }
    }

    func deleteUnit(id: String, propertyId: String, accessToken: String) async throws -> PropertyDeletionResult {
        guard UUID(uuidString: id) != nil, UUID(uuidString: propertyId) != nil else { throw PropertyWorkbenchError.scope }
        return try await deleteScopeRPC("delete_unit_safely", body: DeleteUnitRequest(unitID: id, expectedPropertyID: propertyId), accessToken: accessToken) { result in
            try validateDeletedID(result.unitID, expected: id, result: result)
            if result.deleted, let returnedPropertyID = result.propertyID,
               returnedPropertyID.lowercased() != propertyId.lowercased() {
                throw PropertyWorkbenchError.invalidResponse
            }
        }
    }

    private func validateDeletedID(_ actual: String?, expected: String, result: PropertyDeletionResult) throws {
        guard result.deleted else { return }
        guard let actual, actual.lowercased() == expected.lowercased() else {
            throw PropertyWorkbenchError.invalidResponse
        }
    }

    private func deleteScopeRPC<Body: Encodable>(_ name: String, body: Body, accessToken: String, validate: (PropertyDeletionResult) throws -> Void) async throws -> PropertyDeletionResult {
        let data = try await send(
            path: "rest/v1/rpc/\(name)", query: [], method: "POST", prefer: nil,
            body: body, accessToken: accessToken, expectedStatuses: Set(200...299)
        )
        if let result = try? JSONDecoder().decode(PropertyDeletionResult.self, from: data) {
            try validate(result)
            return result
        }
        if let rows = try? JSONDecoder().decode([PropertyDeletionResult].self, from: data), let result = rows.first {
            guard rows.count == 1 else { throw PropertyWorkbenchError.invalidResponse }
            try validate(result)
            return result
        }
        throw PropertyWorkbenchError.invalidResponse
    }

    func createUnit(propertyId: String, draft: UnitDraft, accessToken: String) async throws -> UnitRecord {
        struct CreateUnit: Encodable {
            let propertyId: String
            let name: String
            let bedrooms: Double?
            let bathrooms: Double?
            let squareFeet: Int?
            let status: String
            let usageMode: String

            enum CodingKeys: String, CodingKey {
                case propertyId = "property_id"
                case name, bedrooms, bathrooms
                case squareFeet = "square_feet"
                case status
                case usageMode = "usage_mode"
            }
        }
        let payload = CreateUnit(
            propertyId: propertyId,
            name: draft.trimmedName,
            bedrooms: draft.bedrooms.isEmpty ? nil : Double(draft.bedrooms),
            bathrooms: draft.bathrooms.isEmpty ? nil : Double(draft.bathrooms),
            squareFeet: draft.squareFeet.isEmpty ? nil : Int(draft.squareFeet),
            status: draft.status,
            usageMode: draft.usageMode
        )
        return try await writeSingle(path: "rest/v1/units", method: "POST", body: payload, query: [], accessToken: accessToken)
    }

    func loadUnits(propertyId: String, accessToken: String) async throws -> [UnitRecord] {
        let units: [UnitRecord] = try await getRows(
            path: "rest/v1/units",
            query: [
                URLQueryItem(name: "property_id", value: "eq.\(propertyId)"),
                URLQueryItem(name: "order", value: "created_at.asc")
            ],
            accessToken: accessToken
        )
        guard units.allSatisfy({ $0.propertyId == propertyId }) else { throw PropertyWorkbenchError.scope }
        return units
    }

    func updateUnit(id: String, propertyId: String, draft: UnitDraft, archived: Bool?, accessToken: String) async throws -> UnitRecord {
        try await writeSingle(
            path: "rest/v1/units",
            method: "PATCH",
            body: archived == nil
                ? AnyEncodable(UnitWrite(draft: draft))
                : AnyEncodable(ArchiveWrite(archivedAt: archived == true ? Self.now : nil)),
            query: [
                URLQueryItem(name: "id", value: "eq.\(id)"),
                URLQueryItem(name: "property_id", value: "eq.\(propertyId)")
            ],
            accessToken: accessToken
        )
    }

    func loadItems(propertyId: String, unitId: String?, accessToken: String) async throws -> [ProfileItemRecord] {
        guard let scope = PropertyScope(propertyID: propertyId, unitID: unitId) else {
            throw PropertyWorkbenchError.scope
        }
        let items: [ProfileItemRecord] = try await getRows(
            path: "rest/v1/profile_items",
            query: [
                URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)"),
                Self.unitScopeQueryItem(scope.unitID),
                URLQueryItem(name: "order", value: "sort_order.asc,created_at.asc")
            ],
            accessToken: accessToken
        )
        guard items.allSatisfy({ scope.matches(propertyID: $0.propertyId, unitID: $0.unitId) }) else {
            throw PropertyWorkbenchError.scope
        }
        return items
    }

    func createItem(propertyId: String, unitId: String?, draft: ProfileItemDraft, accessToken: String) async throws -> ProfileItemRecord {
        guard let scope = PropertyScope(propertyID: propertyId, unitID: unitId) else {
            throw PropertyWorkbenchError.scope
        }
        return try await writeSingle(
            path: "rest/v1/profile_items",
            method: "POST",
            body: ProfileItemWrite(propertyId: scope.propertyID, unitId: scope.unitID, draft: draft),
            query: [],
            accessToken: accessToken
        )
    }

    func updateItem(_ item: ProfileItemRecord, draft: ProfileItemDraft, archived: Bool?, accessToken: String) async throws -> ProfileItemRecord {
        guard let scope = PropertyScope(propertyID: item.propertyId, unitID: item.unitId) else {
            throw PropertyWorkbenchError.scope
        }
        return try await writeSingle(
            path: "rest/v1/profile_items",
            method: "PATCH",
            body: archived == nil
                ? AnyEncodable(ProfileItemWrite(propertyId: scope.propertyID, unitId: scope.unitID, draft: draft))
                : AnyEncodable(ArchiveWrite(archivedAt: archived == true ? Self.now : nil)),
            query: Self.scopedResourceQuery(id: item.id, scope: scope),
            accessToken: accessToken
        )
    }

    func deleteItem(_ item: ProfileItemRecord, accessToken: String) async throws {
        try await deleteScopedRow(path: "rest/v1/profile_items", id: item.id, propertyId: item.propertyId, unitId: item.unitId, accessToken: accessToken)
    }

    func deleteAttachment(_ attachment: AttachmentRecord, accessToken: String) async throws {
        try await deleteScopedRow(path: "rest/v1/attachments", id: attachment.id, propertyId: attachment.propertyId, unitId: attachment.unitId, accessToken: accessToken)
        let encodedPath = attachment.storagePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? attachment.storagePath
        _ = try? await sendRaw(path: "storage/v1/object/property-files/\(encodedPath)", method: "DELETE", rawBody: nil, contentType: nil, accessToken: accessToken, expectedStatuses: Set(200...299))
    }

    private func deleteScopedRow(path: String, id: String, propertyId: String, unitId: String?, accessToken: String) async throws {
        guard let scope = PropertyScope(propertyID: propertyId, unitID: unitId),
              UUID(uuidString: id) != nil,
              UUID(uuidString: scope.propertyID) != nil,
              scope.unitID == nil || UUID(uuidString: scope.unitID!) != nil else {
            throw PropertyWorkbenchError.scope
        }
        let data = try await send(
            path: path,
            query: Self.scopedResourceQuery(id: id, scope: scope),
            method: "DELETE", prefer: "return=representation", body: Optional<AnyEncodable>.none, accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        guard let rows else { throw PropertyWorkbenchError.invalidResponse }
        guard rows.count == 1 else { throw rows.isEmpty ? PropertyWorkbenchError.scope : PropertyWorkbenchError.invalidResponse }
    }

    func loadAttachments(propertyId: String, unitId: String?, accessToken: String) async throws -> [AttachmentRecord] {
        guard let scope = PropertyScope(propertyID: propertyId, unitID: unitId) else {
            throw PropertyWorkbenchError.scope
        }
        let attachments: [AttachmentRecord] = try await getRows(
            path: "rest/v1/attachments",
            query: [
                URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)"),
                Self.unitScopeQueryItem(scope.unitID),
                URLQueryItem(name: "order", value: "created_at.desc")
            ],
            accessToken: accessToken
        )
        guard attachments.allSatisfy({ scope.matches(propertyID: $0.propertyId, unitID: $0.unitId) }) else {
            throw PropertyWorkbenchError.scope
        }
        return attachments
    }

    func addAttachment(to item: ProfileItemRecord, file: AttachmentFile, accessToken: String) async throws -> AttachmentRecord {
        if let invalid = AttachmentFile.validate(data: file.data, mimeType: file.mimeType) {
            throw PropertyWorkbenchError.attachment(invalid)
        }
        guard let scope = PropertyScope(propertyID: item.propertyId, unitID: item.unitId),
              UUID(uuidString: item.id) != nil,
              UUID(uuidString: scope.propertyID) != nil,
              scope.unitID.map({ UUID(uuidString: $0) != nil }) ?? true else {
            throw PropertyWorkbenchError.scope
        }
        let attachmentId = UUID().uuidString.lowercased()
        let path = PropertyFilePath.make(propertyId: scope.propertyID, unitId: scope.unitID, itemId: item.id, attachmentId: attachmentId, file: file)
        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        _ = try await sendRaw(
            path: "storage/v1/object/property-files/\(encodedPath)",
            method: "POST",
            rawBody: file.data,
            contentType: file.mimeType,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        do {
            let body = AttachmentWrite(
                id: attachmentId,
                profileItemId: item.id,
                propertyId: scope.propertyID,
                unitId: NullableValue(value: scope.unitID),
                storagePath: path,
                originalName: String(file.originalName.prefix(240)),
                mimeType: file.mimeType,
                sizeBytes: file.data.count,
                readyAt: ISO8601DateFormatter().string(from: Date()),
                archivedAt: nil
            )
            return try await writeSingle(path: "rest/v1/attachments", method: "POST", body: body, query: [], accessToken: accessToken)
        } catch {
            // Best-effort orphan cleanup. Metadata is never shown if registration failed.
            let deletePath = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
            _ = try? await sendRaw(
                path: "storage/v1/object/property-files/\(deletePath)",
                method: "DELETE",
                rawBody: nil,
                contentType: nil,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            throw error
        }
    }

    func updateAttachment(_ attachment: AttachmentRecord, archived: Bool, accessToken: String) async throws -> AttachmentRecord {
        guard let scope = PropertyScope(propertyID: attachment.propertyId, unitID: attachment.unitId) else {
            throw PropertyWorkbenchError.scope
        }
        return try await writeSingle(
            path: "rest/v1/attachments",
            method: "PATCH",
            body: ArchiveWrite(archivedAt: archived ? Self.now : nil),
            query: Self.scopedResourceQuery(id: attachment.id, scope: scope),
            accessToken: accessToken
        )
    }

    func signedAttachmentURL(_ attachment: AttachmentRecord, accessToken: String) async throws -> URL {
        let encodedPath = attachment.storagePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? attachment.storagePath
        let data = try await send(
            path: "storage/v1/object/sign/property-files/\(encodedPath)",
            method: "POST",
            body: SignedURLRequest(expiresIn: 300),
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let response = try JSONDecoder().decode(SignedURLResponse.self, from: data)
        guard let url = Self.signedURL(from: response.signedURL, base: config.url) else {
            throw PropertyWorkbenchError.server
        }
        return url
    }

    static func signedURL(from value: String, base: URL) -> URL? {
        if value.hasPrefix("https://") || value.hasPrefix("http://") {
            return URL(string: value)
        }
        let path = value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fullPath = path.hasPrefix("storage/v1/") ? path : "storage/v1/\(path)"
        guard let root = URL(string: "/", relativeTo: base) else { return nil }
        return URL(string: fullPath, relativeTo: root)?.absoluteURL
    }

    func loadAudit(propertyId: String, unitId: String?, accessToken: String) async throws -> [AuditEventRecord] {
        guard let scope = PropertyScope(propertyID: propertyId, unitID: unitId) else {
            throw PropertyWorkbenchError.scope
        }
        return try await getRows(
            path: "rest/v1/audit_events",
            query: [
                URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)"),
                Self.unitScopeQueryItem(scope.unitID),
                URLQueryItem(name: "select", value: "id,action,entity_type,created_at"),
                URLQueryItem(name: "order", value: "created_at.desc,id.desc"),
                URLQueryItem(name: "limit", value: "30")
            ],
            accessToken: accessToken
        )
    }

    private static func unitScopeQueryItem(_ unitID: String?) -> URLQueryItem {
        URLQueryItem(name: "unit_id", value: unitID.map { "eq.\($0)" } ?? "is.null")
    }

    private static func scopedResourceQuery(id: String, scope: PropertyScope) -> [URLQueryItem] {
        [
            URLQueryItem(name: "id", value: "eq.\(id)"),
            URLQueryItem(name: "property_id", value: "eq.\(scope.propertyID)"),
            unitScopeQueryItem(scope.unitID)
        ]
    }

    private func getRows<Row: Decodable>(path: String, query: [URLQueryItem], accessToken: String) async throws -> [Row] {
        var query = query
        if !query.contains(where: { $0.name == "select" }) {
            query.insert(URLQueryItem(name: "select", value: "*"), at: 0)
        }
        let data = try await send(
            path: path,
            query: query,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        return try JSONDecoder().decode([Row].self, from: data)
    }

    private func writeSingle<Body: Encodable, Row: Decodable>(
        path: String,
        method: String,
        body: Body,
        query: [URLQueryItem],
        accessToken: String
    ) async throws -> Row {
        let data = try await send(
            path: path,
            query: query,
            method: method,
            prefer: "return=representation",
            body: body,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let rows = try JSONDecoder().decode([Row].self, from: data)
        guard let row = rows.first else { throw PropertyWorkbenchError.scope }
        return row
    }
}
