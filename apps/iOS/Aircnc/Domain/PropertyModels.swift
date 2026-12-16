import Foundation

enum PropertyLayoutMode: String, Codable, CaseIterable, Identifiable {
    case wholeHome = "whole_home"
    case multiUnit = "multi_unit"

    var id: String { rawValue }
}

/// Canonical property/unit scope. A nil unit means property-level content;
/// blank strings are never sent or stored as a synthetic unit identifier.
struct PropertyScope: Equatable {
    let propertyID: String
    let unitID: String?

    init?(propertyID: String?, unitID: String? = nil) {
        guard let propertyID = propertyID?.nilIfEmpty else { return nil }
        self.propertyID = propertyID
        self.unitID = unitID?.nilIfEmpty
    }

    static func wholeHome(propertyID: String?) -> PropertyScope? {
        PropertyScope(propertyID: propertyID, unitID: nil)
    }

    /// Unit-level multi-unit content must carry a real unit ID. Property-level
    /// multi-unit content can use the regular initializer with nil instead.
    static func multiUnit(propertyID: String?, unitID: String?) -> PropertyScope? {
        guard let unitID = unitID?.nilIfEmpty else { return nil }
        return PropertyScope(propertyID: propertyID, unitID: unitID)
    }

    func matches(propertyID otherPropertyID: String?, unitID otherUnitID: String?) -> Bool {
        guard let otherPropertyID = otherPropertyID?.nilIfEmpty else { return false }
        return otherPropertyID == propertyID && otherUnitID?.nilIfEmpty == unitID
    }

    func matches(unit: UnitRecord) -> Bool {
        unitID != nil && unit.id == unitID && unit.propertyId == propertyID
    }
}

enum PropertyRentalIntent: String, Codable, CaseIterable, Identifiable {
    case undecided
    case wholeHome = "whole_home"
    case multiUnit = "multi_unit"
    case notRenting = "not_renting"

    var id: String { rawValue }

    var impliedLayout: PropertyLayoutMode? {
        switch self {
        case .wholeHome: .wholeHome
        case .multiUnit: .multiUnit
        case .notRenting, .undecided: nil
        }
    }
}

struct PropertyRecord: Codable, Equatable, Identifiable {
    let id: String
    let ownerId: String
    var name: String
    var addressLine1: String?
    var addressLine2: String?
    var city: String?
    var state: String?
    var postalCode: String?
    var country: String
    var propertyType: String
    var layoutMode: PropertyLayoutMode? = nil
    var rentalIntent: PropertyRentalIntent? = nil
    var bedrooms: Double? = nil
    var bathrooms: Double? = nil
    var squareFeet: Int? = nil
    var archivedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case ownerId = "owner_id"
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
        case archivedAt = "archived_at"
    }

    var isArchived: Bool { archivedAt != nil }
    var addressSummary: String {
        [addressLine1, addressLine2, city, state, postalCode]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            .joined(separator: ", ")
    }

    /// Legacy rows have no explicit mode. Infer the simplified IA only for the
    /// exact default whole-home unit and never for an arbitrary single unit.
    func isWholeHomeLayout(units: [UnitRecord]) -> Bool {
        if let layoutMode { return layoutMode == .wholeHome }
        let activeUnits = units.filter { $0.propertyId == id && !$0.isArchived }
        guard activeUnits.count == 1 else { return false }
        let name = activeUnits[0].name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return Self.legacyWholeHomeUnitNames.contains(name)
    }

    private static let legacyWholeHomeUnitNames: Set<String> = [
        "whole home", "整套住宅"
    ]
}

extension PropertyRecord {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        ownerId = try container.decode(String.self, forKey: .ownerId)
        name = try container.decode(String.self, forKey: .name)
        addressLine1 = try container.decodeIfPresent(String.self, forKey: .addressLine1)
        addressLine2 = try container.decodeIfPresent(String.self, forKey: .addressLine2)
        city = try container.decodeIfPresent(String.self, forKey: .city)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        postalCode = try container.decodeIfPresent(String.self, forKey: .postalCode)
        country = try container.decode(String.self, forKey: .country)
        propertyType = try container.decode(String.self, forKey: .propertyType)
        layoutMode = try container.decodeIfPresent(PropertyLayoutMode.self, forKey: .layoutMode)
        rentalIntent = try container.decodeIfPresent(PropertyRentalIntent.self, forKey: .rentalIntent)
        // Tolerate responses from a database before these additive columns migrate.
        bedrooms = try container.decodeIfPresent(Double.self, forKey: .bedrooms)
        bathrooms = try container.decodeIfPresent(Double.self, forKey: .bathrooms)
        squareFeet = try container.decodeIfPresent(Int.self, forKey: .squareFeet)
        archivedAt = try container.decodeIfPresent(String.self, forKey: .archivedAt)
    }
}

struct PropertyDeletionDependency: Codable, Equatable, Identifiable {
    let table: String
    let count: Int

    var id: String { table }
}

struct PropertyDeletionResult: Codable, Equatable {
    let deleted: Bool
    let reason: String?
    let dependencies: [PropertyDeletionDependency]
    let propertyID: String?
    let unitID: String?

    enum CodingKeys: String, CodingKey {
        case deleted, reason, dependencies
        case propertyID = "property_id"
        case unitID = "unit_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deleted = try container.decode(Bool.self, forKey: .deleted)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        dependencies = try container.decodeIfPresent([PropertyDeletionDependency].self, forKey: .dependencies) ?? []
        propertyID = try container.decodeIfPresent(String.self, forKey: .propertyID)
        unitID = try container.decodeIfPresent(String.self, forKey: .unitID)
    }

    init(deleted: Bool, reason: String? = nil, dependencies: [PropertyDeletionDependency] = [], propertyID: String? = nil, unitID: String? = nil) {
        self.deleted = deleted
        self.reason = reason
        self.dependencies = dependencies
        self.propertyID = propertyID
        self.unitID = unitID
    }

    var isBlockedByHistory: Bool { !deleted && reason == "dependencies" }
    var isLastUnit: Bool { !deleted && reason == "last_unit" }
}

struct UnitRecord: Codable, Equatable, Identifiable {
    let id: String
    let propertyId: String
    var name: String
    var bedrooms: Double?
    var bathrooms: Double?
    var squareFeet: Int?
    var status: String
    var usageMode: String? = nil
    var archivedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case name, bedrooms, bathrooms
        case squareFeet = "square_feet"
        case status
        case usageMode = "usage_mode"
        case archivedAt = "archived_at"
    }

    var isArchived: Bool { archivedAt != nil }
}

enum PropertyOverviewMetrics {
    static func shouldShowAddPhotoAction(
        serviceAvailable: Bool,
        unit: UnitRecord?,
        photos: [UnitPhotoRecord]?
    ) -> Bool {
        guard serviceAvailable,
              let unit,
              !unit.isArchived,
              let photos else { return false }
        return !photos.contains { photo in
            !photo.isArchived && photo.propertyId == unit.propertyId && photo.unitId == unit.id
        }
    }

    static func completeSum(_ values: [Double?]) -> Double? {
        guard !values.isEmpty else { return nil }
        let present = values.compactMap { $0 }
        guard present.count == values.count else { return nil }
        return present.reduce(0, +)
    }

    static func areaTotal(for units: [UnitRecord]) -> Int? {
        guard !units.isEmpty else { return nil }
        let values = units.compactMap(\.squareFeet)
        guard values.count == units.count else { return nil }
        return values.reduce(0, +)
    }

    static func usageCounts(
        for units: [UnitRecord],
        resolve: (UnitRecord) -> UnitUsageState
    ) -> [UnitUsageState: Int] {
        units.reduce(into: [:]) { counts, unit in
            counts[resolve(unit), default: 0] += 1
        }
    }
}

enum ProfileCategory: String, Codable, CaseIterable, Identifiable {
    case checkIn = "check_in"
    case checkOut = "check_out"
    case parkingAccess = "parking_access"
    case utilities
    case internet
    case appliances
    case instructions
    case warranty
    case maintenance
    case financial
    case privateNote = "private_note"
    case other

    var id: String { rawValue }
    var isSensitive: Bool { self == .financial || self == .privateNote }
}

struct ProfileItemRecord: Codable, Equatable, Identifiable {
    let id: String
    let propertyId: String
    let unitId: String?
    var category: String
    var title: String
    var body: String
    var sortOrder: Int
    var archivedAt: String?
    var createdAt: String?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case unitId = "unit_id"
        case category, title, body
        case sortOrder = "sort_order"
        case archivedAt = "archived_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    var isArchived: Bool { archivedAt != nil }
    var categoryValue: ProfileCategory { ProfileCategory(rawValue: category) ?? .other }
}

struct AttachmentRecord: Codable, Equatable, Identifiable {
    let id: String
    let profileItemId: String
    let propertyId: String
    let unitId: String?
    let storagePath: String
    var originalName: String
    let mimeType: String
    let sizeBytes: Int
    var readyAt: String?
    var archivedAt: String?
    var createdAt: String?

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
        case createdAt = "created_at"
    }

    var isArchived: Bool { archivedAt != nil }
    var isPDF: Bool { mimeType == "application/pdf" }
}

struct AuditEventRecord: Codable, Equatable, Identifiable {
    let id: Int64
    let action: String
    let entityType: String
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, action
        case entityType = "entity_type"
        case createdAt = "created_at"
    }
}

struct PropertyDraft: Equatable {
    var name = ""
    var addressLine1 = ""
    var addressLine2 = ""
    var city = ""
    var state = ""
    var postalCode = ""
    var country = "US"
    var propertyType = "single_family"
    var layoutMode: PropertyLayoutMode = .wholeHome
    var rentalIntent: PropertyRentalIntent? = .undecided
    var bedrooms = ""
    var bathrooms = ""
    var squareFeet = ""
    /// Legacy rows keep NULL unless the landlord explicitly changes the layout.
    var preservesUnsetLayoutMode = false
    /// Editing only the rental intention must not infer a physical layout change.
    var preservesUnsetRentalIntent = false

    init() {}

    init(record: PropertyRecord) {
        name = record.name
        addressLine1 = record.addressLine1 ?? ""
        addressLine2 = record.addressLine2 ?? ""
        city = record.city ?? ""
        state = record.state ?? ""
        postalCode = record.postalCode ?? ""
        country = record.country
        propertyType = record.propertyType
        layoutMode = record.layoutMode ?? .multiUnit
        rentalIntent = record.rentalIntent
        bedrooms = record.bedrooms.map(UnitDraft.numberText) ?? ""
        bathrooms = record.bathrooms.map(UnitDraft.numberText) ?? ""
        squareFeet = record.squareFeet.map(String.init) ?? ""
        preservesUnsetLayoutMode = record.layoutMode == nil
        preservesUnsetRentalIntent = record.rentalIntent == nil
    }

    var trimmedName: String { Self.trimmed(name) }
    var validationError: PropertyValidationError? {
        guard !trimmedName.isEmpty, trimmedName.count <= 120 else { return .name }
        guard addressLine1.count <= 160, addressLine2.count <= 160, city.count <= 100,
              state.count <= 60, postalCode.count <= 20, country.count == 2 else { return .address }
        if !bedrooms.isEmpty {
            guard let value = Double(bedrooms), value >= 0, value <= 50 else { return .bedrooms }
        }
        if !bathrooms.isEmpty {
            guard let value = Double(bathrooms), value >= 0, value <= 50 else { return .bathrooms }
        }
        if !squareFeet.isEmpty {
            guard let value = Int(squareFeet), value > 0, value <= 1_000_000 else { return .squareFeet }
        }
        return nil
    }

    var json: [String: Any?] {
        [
            "name": trimmedName,
            "address_line1": Self.optional(addressLine1),
            "address_line2": Self.optional(addressLine2),
            "city": Self.optional(city),
            "state": Self.optional(state),
            "postal_code": Self.optional(postalCode),
            "country": country.uppercased(),
            "property_type": propertyType,
            "layout_mode": preservesUnsetLayoutMode ? nil : layoutMode.rawValue,
            "rental_intent": preservesUnsetRentalIntent ? nil : rentalIntent?.rawValue,
            "bedrooms": bedrooms.isEmpty ? nil : Double(bedrooms),
            "bathrooms": bathrooms.isEmpty ? nil : Double(bathrooms),
            "square_feet": squareFeet.isEmpty ? nil : Int(squareFeet)
        ]
    }

    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func optional(_ value: String) -> String? {
        let text = trimmed(value)
        return text.isEmpty ? nil : text
    }
}

struct UnitDraft: Equatable {
    var name = ""
    var bedrooms = ""
    var bathrooms = ""
    var squareFeet = ""
    var status = "available"
    var usageMode = "unknown"

    init() {}

    init(record: UnitRecord) {
        name = record.name
        bedrooms = record.bedrooms.map(UnitDraft.numberText) ?? ""
        bathrooms = record.bathrooms.map(UnitDraft.numberText) ?? ""
        squareFeet = record.squareFeet.map(String.init) ?? ""
        status = record.status
        usageMode = record.usageMode ?? "unknown"
    }

    var trimmedName: String { PropertyDraft.trimmed(name) }
    var validationError: UnitValidationError? {
        guard !trimmedName.isEmpty, trimmedName.count <= 120 else { return .name }
        if !bedrooms.isEmpty {
            guard let value = Double(bedrooms), value >= 0, value <= 50 else { return .bedrooms }
        }
        if !bathrooms.isEmpty {
            guard let value = Double(bathrooms), value >= 0, value <= 50 else { return .bathrooms }
        }
        if !squareFeet.isEmpty {
            guard let value = Int(squareFeet), value > 0, value <= 1_000_000 else { return .squareFeet }
        }
        guard ["available", "occupied", "unavailable"].contains(status) else { return .status }
        return ["unknown", "rental_ready", "rented", "owner_occupied", "unavailable"].contains(usageMode) ? nil : .status
    }

    mutating func setUsageMode(_ mode: String) {
        usageMode = mode
        // Keep the legacy column coherent for older clients and SQL reports.
        // Active tenancies remain authoritative when resolving display state.
        switch mode {
        case "rented": status = "occupied"
        case "unavailable": status = "unavailable"
        default: status = "available"
        }
    }

    var json: [String: Any?] {
        [
            "name": trimmedName,
            "bedrooms": bedrooms.isEmpty ? nil : Double(bedrooms),
            "bathrooms": bathrooms.isEmpty ? nil : Double(bathrooms),
            "square_feet": squareFeet.isEmpty ? nil : Int(squareFeet),
            "status": status,
            "usage_mode": usageMode
        ]
    }

    static func numberText(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }
}

struct ProfileItemDraft: Equatable {
    var category: ProfileCategory = .instructions
    var title = ""
    var body = ""
    var sortOrder = 0

    init() {}

    init(record: ProfileItemRecord) {
        category = record.categoryValue
        title = record.title
        body = record.body
        sortOrder = record.sortOrder
    }

    var trimmedTitle: String { PropertyDraft.trimmed(title) }
    var validationError: ProfileItemValidationError? {
        guard !trimmedTitle.isEmpty, trimmedTitle.count <= 120 else { return .title }
        guard body.count <= 50_000 else { return .body }
        guard (0...9_999).contains(sortOrder) else { return .sortOrder }
        return nil
    }
}

enum PropertyValidationError: Equatable { case name, address, bedrooms, bathrooms, squareFeet }
enum UnitValidationError: Equatable { case name, bedrooms, bathrooms, squareFeet, status }
enum ProfileItemValidationError: Equatable { case title, body, sortOrder }
enum AttachmentValidationError: Equatable { case empty, tooLarge, unsupportedType, unreadable }

struct AttachmentFile {
    let data: Data
    let originalName: String
    let mimeType: String

    static let maxBytes = 10_485_760
    static let supportedMIMETypes: Set<String> = ["image/jpeg", "image/png", "image/webp", "application/pdf"]

    static func validate(data: Data, mimeType: String) -> AttachmentValidationError? {
        if data.isEmpty { return .empty }
        if data.count > maxBytes { return .tooLarge }
        guard supportedMIMETypes.contains(mimeType.lowercased()) else { return .unsupportedType }
        return nil
    }

    var storageSuffix: String {
        switch mimeType {
        case "image/jpeg": return "jpg"
        case "image/png": return "png"
        case "image/webp": return "webp"
        default: return "pdf"
        }
    }
}

enum PropertyFilePath {
    static func make(propertyId: String, unitId: String?, itemId: String, attachmentId: String, file: AttachmentFile) -> String {
        // Storage policies use the property UUID as the property-level namespace.
        let namespace = unitId?.nilIfEmpty ?? propertyId
        return "\(namespace)/\(itemId)/\(attachmentId)-content.\(file.storageSuffix)"
    }
}

enum PropertyWorkbenchError: Error, Equatable {
    case configuration, network, forbidden, invalid, server, scope, cancelled
    case invalidResponse
    case invalidName, invalidAddress, invalidBedrooms, invalidBathrooms, invalidSquareFeet
    case invalidItemTitle, invalidItemBody, invalidItemSortOrder
    case multipleUnitsPreventWholeHome
    case attachment(AttachmentValidationError)
    case invalidPhoto(UnitPhotoValidationError)
    case invalidPrivateDetails(PrivateDetailsValidationError)
    case invalidAsset(AssetValidationError)

    init(_ error: Error) {
        if let workbench = error as? PropertyWorkbenchError { self = workbench; return }
        if error is CancellationError { self = .cancelled; return }
        if error is DecodingError {
            self = .invalidResponse
            return
        }
        let aircnc = error as? AircncError
        switch aircnc?.kind {
        case .configuration: self = .configuration
        case .network: self = .network
        case .forbidden: self = .forbidden
        case .invalidCredentials, .missingSession: self = .forbidden
        case .rateLimited, .server, .unavailable: self = .server
        case .cancelled: self = .cancelled
        default: self = .server
        }
    }
}

extension String {
    var nilIfEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
