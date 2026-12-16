import Foundation

extension Notification.Name {
    static let propertyServiceDataDidChange = Notification.Name("propertyServiceDataDidChange")
}

protocol PropertyV2DataServicing {
    func loadPhotos(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [UnitPhotoRecord]
    func registerPhoto(_ photo: UnitPhotoRecord, accessToken: String) async throws -> UnitPhotoRecord
    func updatePhoto(_ photo: UnitPhotoRecord, caption: String, sortOrder: Int, sharedWithTenants: Bool?, isCover: Bool?, archived: Bool?, accessToken: String) async throws -> UnitPhotoRecord
    func deletePhoto(_ photo: UnitPhotoRecord, propertyID: String, unitID: String?, accessToken: String) async throws
    func uploadPhotoObject(propertyID: String, unitID: String?, photoID: String, data: Data, format: UnitPhotoFormat, retry: Bool, accessToken: String) async throws
    func deletePhotoObject(propertyID: String, unitID: String?, photoID: String, format: UnitPhotoFormat, accessToken: String) async throws
    /// `namespaceID` is the coalesced storage namespace: real unit or property.
    func downloadPhotoData(bucket: String, storagePath: String, namespaceID: String, accessToken: String) async throws -> Data

    func loadPrivateDetails(propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord?
    func savePrivateDetails(_ draft: PrivatePropertyDraft, propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord
    func deletePrivateDetails(_ record: PropertyPrivateDetailsRecord, accessToken: String) async throws

    func loadAssets(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [PropertyAssetRecord]
    func createAsset(propertyID: String, draft: AssetDraft, accessToken: String) async throws -> PropertyAssetRecord
    func updateAsset(_ asset: PropertyAssetRecord, draft: AssetDraft, archived: Bool?, accessToken: String) async throws -> PropertyAssetRecord
    func deleteAsset(_ asset: PropertyAssetRecord, accessToken: String) async throws
}

extension PropertyV2DataServicing {
    /// Existing callers that only have an optional unit use nil = public,
    /// never "all units". Property overview explicitly opts into `.propertyAll`.
    func loadPhotos(propertyID: String, unitID: String?, accessToken: String) async throws -> [UnitPhotoRecord] {
        try await loadPhotos(
            propertyID: propertyID,
            scope: unitID.map(PropertyContentScope.unit) ?? .propertyPublic,
            accessToken: accessToken
        )
    }

    /// Optional-unit compatibility for assets: nil is public-only. Callers
    /// that need the complete property inventory must pass `.propertyAll`.
    func loadAssets(propertyID: String, unitID: String?, accessToken: String) async throws -> [PropertyAssetRecord] {
        try await loadAssets(
            propertyID: propertyID,
            scope: unitID.map(PropertyContentScope.unit) ?? .propertyPublic,
            accessToken: accessToken
        )
    }

    /// Compatibility for cover/rental callers that provide the coalesced
    /// storage namespace under the historical argument label.
    func downloadPhotoData(bucket: String, storagePath: String, unitID: String?, accessToken: String) async throws -> Data {
        let namespaceID = unitID ?? storagePath.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return try await downloadPhotoData(bucket: bucket, storagePath: storagePath, namespaceID: namespaceID, accessToken: accessToken)
    }
}

private struct PhotoRegistrationWrite: Encodable {
    let id, propertyID, storagePath, caption: String
    let unitID: NullableValue<String>
    let sortOrder: Int
    let isCover, sharedWithTenants: Bool
    let width, height, sizeBytes: Int

    enum CodingKeys: String, CodingKey {
        case id
        case propertyID = "property_id"
        case unitID = "unit_id"
        case storagePath = "storage_path"
        case caption
        case sortOrder = "sort_order"
        case isCover = "is_cover"
        case sharedWithTenants = "shared_with_tenants"
        case width, height
        case sizeBytes = "size_bytes"
    }
}

private struct PhotoUpdateWrite: Encodable {
    let caption: String?
    let sortOrder: Int?
    let isCover: Bool?
    let sharedWithTenants: Bool?
    let archivedAt: String?

    enum CodingKeys: String, CodingKey {
        case caption
        case sortOrder = "sort_order"
        case isCover = "is_cover"
        case sharedWithTenants = "shared_with_tenants"
        case archivedAt = "archived_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(caption, forKey: .caption)
        try container.encodeIfPresent(sortOrder, forKey: .sortOrder)
        try container.encodeIfPresent(isCover, forKey: .isCover)
        try container.encodeIfPresent(sharedWithTenants, forKey: .sharedWithTenants)
        if let archivedAt {
            try container.encode(archivedAt, forKey: .archivedAt)
        }
    }
}

private struct PrivateDetailsWrite: Encodable {
    let propertyID: String
    let yearBuilt: Int?
    let renovatedYear: Int?
    let purchasedOn: String?
    let purchaseYear: Int?
    let purchasePrice: Decimal?
    let purchaseCurrency: String
    let lotSquareFeet: Int?
    let insuranceNote: String
    let taxNote: String
    let privateNote: String
    let ownershipType: String?
    let ownershipEntity: String
    let parcelAPN: String
    let insuranceProvider: String
    let insurancePolicyNumber: String
    let insuranceCoverageAmount: Decimal?
    let insuranceRenewsOn: String?
    let insuranceRenewsYear: Int?
    let annualPropertyTax: Decimal?
    let hoaName: String
    let hoaAmount: Decimal?
    let hoaFrequency: String?
    let mortgageLender: String
    let mortgageMonthlyAmount: Decimal?

    enum CodingKeys: String, CodingKey {
        case propertyID = "property_id"
        case yearBuilt = "year_built"
        case renovatedYear = "renovated_year"
        case purchasedOn = "purchased_on"
        case purchaseYear = "purchase_year"
        case purchasePrice = "purchase_price"
        case purchaseCurrency = "purchase_currency"
        case lotSquareFeet = "lot_square_feet"
        case insuranceNote = "insurance_note"
        case taxNote = "tax_note"
        case privateNote = "private_note"
        case ownershipType = "ownership_type"
        case ownershipEntity = "ownership_entity"
        case parcelAPN = "parcel_apn"
        case insuranceProvider = "insurance_provider"
        case insurancePolicyNumber = "insurance_policy_number"
        case insuranceCoverageAmount = "insurance_coverage_amount"
        case insuranceRenewsOn = "insurance_renews_on"
        case insuranceRenewsYear = "insurance_renews_year"
        case annualPropertyTax = "annual_property_tax"
        case hoaName = "hoa_name"
        case hoaAmount = "hoa_amount"
        case hoaFrequency = "hoa_frequency"
        case mortgageLender = "mortgage_lender"
        case mortgageMonthlyAmount = "mortgage_monthly_amount"
    }

    init(propertyID: String, draft: PrivatePropertyDraft) {
        self.propertyID = propertyID
        yearBuilt = Int(draft.yearBuilt)
        renovatedYear = Int(draft.renovatedYear)
        let purchase = PropertyDate.dateParts(draft.purchaseYear)
        purchasedOn = purchase?.date
        purchaseYear = purchase?.year
        purchasePrice = draft.purchasePrice.isEmpty ? nil : PropertyMoney.decimal(draft.purchasePrice)
        purchaseCurrency = draft.purchaseCurrency.uppercased()
        lotSquareFeet = Int(draft.lotSquareFeet)
        insuranceNote = draft.insuranceNote
        taxNote = draft.taxNote
        privateNote = draft.privateNote
        ownershipType = draft.ownershipType?.rawValue
        ownershipEntity = draft.ownershipEntity.nilIfEmpty ?? ""
        parcelAPN = draft.parcelAPN.nilIfEmpty ?? ""
        insuranceProvider = draft.insuranceProvider.nilIfEmpty ?? ""
        insurancePolicyNumber = draft.insurancePolicyNumber.nilIfEmpty ?? ""
        insuranceCoverageAmount = draft.decimal(draft.insuranceCoverageAmount)
        let renewal = PropertyDate.dateParts(draft.insuranceRenewsOn)
        insuranceRenewsOn = renewal?.date
        insuranceRenewsYear = renewal?.year
        annualPropertyTax = draft.decimal(draft.annualPropertyTax)
        hoaName = draft.hoaName.nilIfEmpty ?? ""
        hoaAmount = draft.decimal(draft.hoaAmount)
        hoaFrequency = draft.hoaFrequency?.rawValue
        mortgageLender = draft.mortgageLender.nilIfEmpty ?? ""
        mortgageMonthlyAmount = draft.decimal(draft.mortgageMonthlyAmount)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(propertyID, forKey: .propertyID)
        try c.encode(yearBuilt, forKey: .yearBuilt)
        try c.encode(renovatedYear, forKey: .renovatedYear)
        try c.encode(purchasedOn, forKey: .purchasedOn)
        try c.encode(purchaseYear, forKey: .purchaseYear)
        try c.encode(purchasePrice, forKey: .purchasePrice)
        try c.encode(purchaseCurrency, forKey: .purchaseCurrency)
        try c.encode(lotSquareFeet, forKey: .lotSquareFeet)
        try c.encode(insuranceNote, forKey: .insuranceNote)
        try c.encode(taxNote, forKey: .taxNote)
        try c.encode(privateNote, forKey: .privateNote)
        // Optional ledger values are whole-form replacements. Encode nil as
        // NSNull so clearing a value removes the previous database value;
        // omitting these keys would silently retain stale coverage/tax data.
        try c.encode(ownershipType, forKey: .ownershipType)
        try c.encode(ownershipEntity, forKey: .ownershipEntity)
        try c.encode(parcelAPN, forKey: .parcelAPN)
        try c.encode(insuranceProvider, forKey: .insuranceProvider)
        try c.encode(insurancePolicyNumber, forKey: .insurancePolicyNumber)
        try c.encode(insuranceCoverageAmount, forKey: .insuranceCoverageAmount)
        try c.encode(insuranceRenewsOn, forKey: .insuranceRenewsOn)
        try c.encode(insuranceRenewsYear, forKey: .insuranceRenewsYear)
        try c.encode(annualPropertyTax, forKey: .annualPropertyTax)
        try c.encode(hoaName, forKey: .hoaName)
        try c.encode(hoaAmount, forKey: .hoaAmount)
        try c.encode(hoaFrequency, forKey: .hoaFrequency)
        try c.encode(mortgageLender, forKey: .mortgageLender)
        try c.encode(mortgageMonthlyAmount, forKey: .mortgageMonthlyAmount)
    }
}

struct AssetWrite: Encodable {
    let propertyID: String
    let unitID: String?
    let category: String
    let brand, model, serialNumber: String
    let installedOn, purchasedOn: String?
    let installedYear, purchasedYear: Int?
    let purchasePrice: Decimal?
    let purchaseCurrency: String
    let supplierName, supplierPhone, supplierWebsite: String
    let warrantyStartsOn, warrantyEndsOn: String?
    let warrantyStartsYear, warrantyEndsYear: Int?
    let supportPhone, supportWebsite, notes: String

    enum CodingKeys: String, CodingKey {
        case propertyID = "property_id"
        case unitID = "unit_id"
        case category, brand, model
        case serialNumber = "serial_number"
        case installedOn = "installed_on"
        case installedYear = "installed_year"
        case purchasedOn = "purchased_on"
        case purchasedYear = "purchased_year"
        case purchasePrice = "purchase_price"
        case purchaseCurrency = "purchase_currency"
        case supplierName = "supplier_name"
        case supplierPhone = "supplier_phone"
        case supplierWebsite = "supplier_website"
        case warrantyStartsOn = "warranty_starts_on"
        case warrantyStartsYear = "warranty_starts_year"
        case warrantyEndsOn = "warranty_ends_on"
        case warrantyEndsYear = "warranty_ends_year"
        case supportPhone = "support_phone"
        case supportWebsite = "support_website"
        case notes
    }

    init(propertyID: String, draft: AssetDraft) {
        self.propertyID = propertyID
        unitID = draft.unitID
        category = draft.category.rawValue
        brand = draft.brand.trimmed
        model = draft.model.trimmed
        serialNumber = draft.serialNumber.trimmed
        let installed = PropertyDate.dateParts(draft.installedOn)
        let purchased = PropertyDate.dateParts(draft.purchasedOn)
        installedOn = installed?.date
        installedYear = installed?.year
        purchasedOn = purchased?.date
        purchasedYear = purchased?.year
        purchasePrice = draft.purchasePrice.isEmpty ? nil : PropertyMoney.decimal(draft.purchasePrice)
        purchaseCurrency = draft.purchaseCurrency.uppercased()
        supplierName = draft.supplierName.trimmed
        supplierPhone = draft.supplierPhone.trimmed
        supplierWebsite = draft.supplierWebsite.trimmed
        let warrantyStart = PropertyDate.dateParts(draft.warrantyStartsOn)
        let warrantyEnd = PropertyDate.dateParts(draft.warrantyEndsOn)
        warrantyStartsOn = warrantyStart?.date
        warrantyStartsYear = warrantyStart?.year
        warrantyEndsOn = warrantyEnd?.date
        warrantyEndsYear = warrantyEnd?.year
        supportPhone = draft.supportPhone.trimmed
        supportWebsite = draft.supportWebsite.trimmed
        notes = draft.notes
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(propertyID, forKey: .propertyID)
        try c.encode(unitID, forKey: .unitID)
        try c.encode(category, forKey: .category)
        try c.encode(brand, forKey: .brand)
        try c.encode(model, forKey: .model)
        try c.encode(serialNumber, forKey: .serialNumber)
        try c.encode(installedOn, forKey: .installedOn)
        try c.encode(installedYear, forKey: .installedYear)
        try c.encode(purchasedOn, forKey: .purchasedOn)
        try c.encode(purchasedYear, forKey: .purchasedYear)
        try c.encode(purchasePrice, forKey: .purchasePrice)
        try c.encode(purchaseCurrency, forKey: .purchaseCurrency)
        try c.encode(supplierName, forKey: .supplierName)
        try c.encode(supplierPhone, forKey: .supplierPhone)
        try c.encode(supplierWebsite, forKey: .supplierWebsite)
        try c.encode(warrantyStartsOn, forKey: .warrantyStartsOn)
        try c.encode(warrantyStartsYear, forKey: .warrantyStartsYear)
        try c.encode(warrantyEndsOn, forKey: .warrantyEndsOn)
        try c.encode(warrantyEndsYear, forKey: .warrantyEndsYear)
        try c.encode(supportPhone, forKey: .supportPhone)
        try c.encode(supportWebsite, forKey: .supportWebsite)
        try c.encode(notes, forKey: .notes)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

private extension SupabaseAPIClient {
    static func unitScopeQuery(_ scope: PropertyContentScope) -> URLQueryItem? {
        switch scope {
        case .propertyPublic:
            return URLQueryItem(name: "unit_id", value: "is.null")
        case let .unit(unitID):
            return URLQueryItem(name: "unit_id", value: "eq.\(unitID)")
        case .propertyAll:
            return nil
        }
    }

    static func isValidPhotoPath(_ photo: UnitPhotoRecord) -> Bool {
        UnitPhotoPath.isValid(
            photo.storagePath,
            propertyID: photo.propertyId,
            unitID: photo.unitId
        )
    }

    static func nullableUnitQuery(_ unitID: String?) -> URLQueryItem {
        URLQueryItem(name: "unit_id", value: unitID.map { "eq.\($0)" } ?? "is.null")
    }
}

extension SupabaseAPIClient: PropertyV2DataServicing {
    func loadPhotos(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [UnitPhotoRecord] {
        guard Self.isSafeIdentifier(propertyID),
              scope.unitID == nil || Self.isSafeIdentifier(scope.unitID!) else {
            throw PropertyWorkbenchError.scope
        }
        var query = [
            URLQueryItem(name: "property_id", value: "eq.\(propertyID)"),
            URLQueryItem(name: "order", value: "sort_order.asc,created_at.asc")
        ]
        if let unitQuery = Self.unitScopeQuery(scope) { query.append(unitQuery) }
        let rows: [UnitPhotoRecord] = try await getV2Rows(
            path: "rest/v1/unit_photos", query: query, accessToken: accessToken
        )
        guard rows.allSatisfy({ photo in
            photo.propertyId == propertyID
                && scope.matches(propertyID: photo.propertyId, unitID: photo.unitId)
                && Self.isValidPhotoPath(photo)
        }) else {
            throw PropertyWorkbenchError.scope
        }
        return rows
    }

    func registerPhoto(_ photo: UnitPhotoRecord, accessToken: String) async throws -> UnitPhotoRecord {
        guard Self.isValidPhotoPath(photo) else { throw PropertyWorkbenchError.scope }
        let body = PhotoRegistrationWrite(
            id: photo.id, propertyID: photo.propertyId,
            storagePath: photo.storagePath, caption: photo.caption,
            unitID: NullableValue(value: photo.unitId), sortOrder: photo.sortOrder,
            isCover: photo.isCover, sharedWithTenants: photo.sharedWithTenants,
            width: photo.width ?? 0, height: photo.height ?? 0, sizeBytes: photo.sizeBytes ?? 0
        )
        let created: UnitPhotoRecord = try await writeV2Single(path: "rest/v1/unit_photos", method: "POST", body: body, query: [], accessToken: accessToken)
        guard created.propertyId == photo.propertyId, created.unitId == photo.unitId, created.id == photo.id,
              Self.isValidPhotoPath(created) else {
            throw PropertyWorkbenchError.scope
        }
        return created
    }

    func updatePhoto(_ photo: UnitPhotoRecord, caption: String, sortOrder: Int, sharedWithTenants: Bool?, isCover: Bool?, archived: Bool?, accessToken: String) async throws -> UnitPhotoRecord {
        let archivedAt: String?
        if let archived { archivedAt = archived ? SupabaseAPIClient.now : nil } else { archivedAt = nil }
        let body = PhotoUpdateWrite(
            caption: caption, sortOrder: sortOrder, isCover: isCover,
            sharedWithTenants: sharedWithTenants, archivedAt: archivedAt
        )
        guard Self.isValidPhotoPath(photo) else { throw PropertyWorkbenchError.scope }
        var query = [
            URLQueryItem(name: "id", value: "eq.\(photo.id)"),
            URLQueryItem(name: "property_id", value: "eq.\(photo.propertyId)")
        ]
        query.append(Self.nullableUnitQuery(photo.unitId))
        // nil means "not an archive operation"; an explicit restore must send null.
        if archived == nil, isCover == nil, sharedWithTenants == nil {
            query.append(URLQueryItem(name: "updated_at", value: "eq.\(photo.updatedAt ?? "")"))
        }
        let updated: UnitPhotoRecord = try await writeV2Single(
            path: "rest/v1/unit_photos", method: "PATCH", body: body, query: query, accessToken: accessToken
        )
        guard updated.id == photo.id, updated.propertyId == photo.propertyId,
              updated.unitId == photo.unitId, Self.isValidPhotoPath(updated) else {
            throw PropertyWorkbenchError.scope
        }
        return updated
    }

    func deletePhoto(_ photo: UnitPhotoRecord, propertyID: String, unitID: String?, accessToken: String) async throws {
        let expectedScope = unitID.map(PropertyContentScope.unit) ?? .propertyPublic
        guard photo.propertyId == propertyID,
              expectedScope.matches(propertyID: photo.propertyId, unitID: photo.unitId),
              Self.isValidPhotoPath(photo) else {
            throw PropertyWorkbenchError.scope
        }
        var query = [
            URLQueryItem(name: "id", value: "eq.\(photo.id)"),
            URLQueryItem(name: "property_id", value: "eq.\(propertyID)")
        ]
        query.append(Self.nullableUnitQuery(photo.unitId))
        let data = try await send(
            path: "rest/v1/unit_photos",
            query: query,
            method: "DELETE",
            prefer: "return=representation",
            body: EmptyRequest?.none,
            accessToken: accessToken,
            expectedStatuses: [200]
        )
        let deleted = try JSONDecoder().decode([UnitPhotoRecord].self, from: data)
        guard deleted.count == 1, deleted[0].id == photo.id,
              deleted[0].propertyId == propertyID,
              deleted[0].unitId == photo.unitId,
              Self.isValidPhotoPath(deleted[0]) else {
            // RLS can turn a filtered DELETE into an empty result instead of
            // an error. Never report success unless the target row was returned.
            throw PropertyWorkbenchError.scope
        }
    }

    func uploadPhotoObject(propertyID: String, unitID: String?, photoID: String, data: Data, format: UnitPhotoFormat, retry: Bool, accessToken: String) async throws {
        guard let path = UnitPhotoPath.make(propertyID: propertyID, unitID: unitID, photoID: photoID, format: format) else {
            throw PropertyWorkbenchError.scope
        }
        let encoded = Self.encodeStoragePath(path)
        _ = try await sendRaw(
            path: "storage/v1/object/home-photos/\(encoded)",
            method: retry ? "PUT" : "POST",
            rawBody: data,
            contentType: format.mimeType,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
    }

    func deletePhotoObject(propertyID: String, unitID: String?, photoID: String, format: UnitPhotoFormat, accessToken: String) async throws {
        guard let path = UnitPhotoPath.make(propertyID: propertyID, unitID: unitID, photoID: photoID, format: format) else {
            throw PropertyWorkbenchError.scope
        }
        _ = try await sendRaw(
            path: "storage/v1/object/home-photos/\(Self.encodeStoragePath(path))",
            method: "DELETE", rawBody: nil, contentType: nil,
            accessToken: accessToken, expectedStatuses: Set(200...299)
        )
    }

    func downloadPhotoData(bucket: String, storagePath: String, namespaceID: String, accessToken: String) async throws -> Data {
        guard ["home-photos"].contains(bucket),
              UnitPhotoPath.isValid(storagePath, unitID: namespaceID) else {
            throw RentalServiceError.scope
        }
        let url = try SupabaseEndpoint.url(
            base: config.url,
            path: "storage/v1/object/authenticated/\(bucket)/\(Self.encodeStoragePath(storagePath))"
        )
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("no-store, no-cache", forHTTPHeaderField: "Cache-Control")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  UnitPhotoPayload(data: data) != nil else {
                throw RentalServiceError.notShared
            }
            return data
        } catch let error as RentalServiceError {
            throw error
        } catch is CancellationError {
            throw RentalServiceError.server
        } catch {
            throw RentalServiceError(error)
        }
    }

    func loadPrivateDetails(propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord? {
        let rows: [PropertyPrivateDetailsRecord] = try await getV2Rows(
            path: "rest/v1/property_private_details",
            query: [URLQueryItem(name: "property_id", value: "eq.\(propertyID)")],
            accessToken: accessToken
        )
        guard rows.count <= 1, rows.allSatisfy({ $0.propertyId == propertyID }) else {
            throw PropertyWorkbenchError.scope
        }
        return rows.first
    }

    func savePrivateDetails(_ draft: PrivatePropertyDraft, propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord {
        // Existing rows are scoped PATCHes. POST/UPSERT is reserved for the
        // first row so unrelated future columns are not replaced by old clients.
        let existing = try await loadPrivateDetails(propertyID: propertyID, accessToken: accessToken)
        let saved: PropertyPrivateDetailsRecord
        if existing != nil {
            saved = try await writeV2Single(
                path: "rest/v1/property_private_details", method: "PATCH",
                body: PrivateDetailsWrite(propertyID: propertyID, draft: draft),
                query: [URLQueryItem(name: "property_id", value: "eq.\(propertyID)")],
                prefer: "return=representation",
                accessToken: accessToken
            )
        } else {
            saved = try await writeV2Single(
                path: "rest/v1/property_private_details", method: "POST",
                body: PrivateDetailsWrite(propertyID: propertyID, draft: draft),
                query: [], prefer: "return=representation,resolution=merge-duplicates",
                accessToken: accessToken
            )
        }
        guard saved.propertyId == propertyID else { throw PropertyWorkbenchError.scope }
        return saved
    }

    func deletePrivateDetails(_ record: PropertyPrivateDetailsRecord, accessToken: String) async throws {
        guard let rowID = record.id,
              Self.isSafeIdentifier(rowID), Self.isSafeIdentifier(record.propertyId) else {
            throw PropertyWorkbenchError.scope
        }
        let data = try await send(
            path: "rest/v1/property_private_details",
            query: [
                URLQueryItem(name: "id", value: "eq.\(rowID)"),
                URLQueryItem(name: "property_id", value: "eq.\(record.propertyId)")
            ],
            method: "DELETE",
            prefer: "return=representation",
            body: Optional<EmptyRequest>.none,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let deleted = try JSONDecoder().decode([PropertyPrivateDetailsRecord].self, from: data)
        guard deleted.count == 1,
              deleted[0].propertyId == record.propertyId,
              deleted[0].id == record.id else {
            // RLS can turn a scoped DELETE into an empty 200 response. Only an
            // exactly-one matching representation confirms deletion.
            throw PropertyWorkbenchError.scope
        }
    }

    func loadAssets(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [PropertyAssetRecord] {
        guard Self.isSafeIdentifier(propertyID),
              scope.unitID == nil || Self.isSafeIdentifier(scope.unitID!) else {
            throw PropertyWorkbenchError.scope
        }
        var query = [
            URLQueryItem(name: "property_id", value: "eq.\(propertyID)"),
            URLQueryItem(name: "order", value: "unit_id.asc,category.asc,created_at.desc")
        ]
        if let unitScope = Self.unitScopeQuery(scope) { query.append(unitScope) }
        let rows: [PropertyAssetRecord] = try await getV2Rows(
            path: "rest/v1/property_assets",
            query: query,
            accessToken: accessToken
        )
        guard rows.allSatisfy({ $0.propertyId == propertyID && scope.matches(propertyID: propertyID, unitID: $0.unitId) }) else {
            throw PropertyWorkbenchError.scope
        }
        return rows
    }

    func createAsset(propertyID: String, draft: AssetDraft, accessToken: String) async throws -> PropertyAssetRecord {
        let created: PropertyAssetRecord = try await writeV2Single(
            path: "rest/v1/property_assets", method: "POST",
            body: AssetWrite(propertyID: propertyID, draft: draft), query: [], accessToken: accessToken
        )
        guard created.propertyId == propertyID, created.unitId == draft.unitID else { throw PropertyWorkbenchError.scope }
        return created
    }

    func updateAsset(_ asset: PropertyAssetRecord, draft: AssetDraft, archived: Bool?, accessToken: String) async throws -> PropertyAssetRecord {
        let body: AnyEncodable
        if let archived {
            body = AnyEncodable(ArchiveWrite(archivedAt: archived ? SupabaseAPIClient.now : nil))
        } else {
            body = AnyEncodable(AssetWrite(propertyID: asset.propertyId, draft: draft))
        }
        let updated: PropertyAssetRecord = try await writeV2Single(
            path: "rest/v1/property_assets", method: "PATCH", body: body,
            query: [
                URLQueryItem(name: "id", value: "eq.\(asset.id)"),
                URLQueryItem(name: "property_id", value: "eq.\(asset.propertyId)"),
                Self.nullableUnitQuery(asset.unitId)
            ],
            accessToken: accessToken
        )
        guard updated.id == asset.id, updated.propertyId == asset.propertyId,
              updated.unitId == draft.unitID else { throw PropertyWorkbenchError.scope }
        return updated
    }

    func deleteAsset(_ asset: PropertyAssetRecord, accessToken: String) async throws {
        guard Self.isSafeIdentifier(asset.id),
              Self.isSafeIdentifier(asset.propertyId),
              asset.unitId == nil || Self.isSafeIdentifier(asset.unitId!) else {
            throw PropertyWorkbenchError.scope
        }
        let data = try await send(
            path: "rest/v1/property_assets",
            query: [
                URLQueryItem(name: "id", value: "eq.\(asset.id)"),
                URLQueryItem(name: "property_id", value: "eq.\(asset.propertyId)"),
                Self.nullableUnitQuery(asset.unitId)
            ],
            method: "DELETE",
            prefer: "return=representation",
            body: Optional<EmptyRequest>.none,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let rows = try JSONDecoder().decode([PropertyAssetRecord].self, from: data)
        guard rows.count == 1,
              rows[0].id == asset.id,
              rows[0].propertyId == asset.propertyId,
              rows[0].unitId == asset.unitId else {
            throw PropertyWorkbenchError.scope
        }
    }

    private func getV2Rows<Row: Decodable>(path: String, query: [URLQueryItem], accessToken: String) async throws -> [Row] {
        var query = query
        if !query.contains(where: { $0.name == "select" }) {
            query.insert(URLQueryItem(name: "select", value: "*"), at: 0)
        }
        let data = try await send(
            path: path, query: query, method: "GET", body: Optional<EmptyRequest>.none,
            accessToken: accessToken, expectedStatuses: Set(200...299)
        )
        return try JSONDecoder().decode([Row].self, from: data)
    }

    private func writeV2Single<Body: Encodable, Row: Decodable>(
        path: String, method: String, body: Body, query: [URLQueryItem],
        prefer: String = "return=representation", accessToken: String
    ) async throws -> Row {
        let data = try await send(
            path: path, query: query, method: method, prefer: prefer, body: body,
            accessToken: accessToken, expectedStatuses: Set(200...299)
        )
        let rows = try JSONDecoder().decode([Row].self, from: data)
        guard let first = rows.first else { throw PropertyWorkbenchError.scope }
        return first
    }

    static func encodeStoragePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "" }
            .joined(separator: "/")
    }
}
