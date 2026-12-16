import Foundation

// MARK: - Public marketplace DTOs
//
// These types deliberately declare an allowlist of public fields. In particular,
// they have no properties for street address, postal code, phone, email, owner
// identity, purchase documents, original storage paths or applicant answers.

struct MarketPhoto: Decodable, Equatable, Identifiable {
    let id: String
    let caption: String
    let publicPath: String?
    let sortOrder: Int
    let isCover: Bool
    let width: Int?
    let height: Int?

    enum CodingKeys: String, CodingKey {
        case id = "photo_id"
        case caption
        case publicPath = "public_path"
        case sortOrder = "sort_order"
        case isCover = "is_cover"
        case width, height
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        caption = (try? container.decode(String.self, forKey: .caption)) ?? ""
        let rawPath = try? container.decodeIfPresent(String.self, forKey: .publicPath)
        publicPath = rawPath.flatMap { Self.safePublicPath($0) }
        sortOrder = (try? container.decode(Int.self, forKey: .sortOrder)) ?? 0
        isCover = (try? container.decode(Bool.self, forKey: .isCover)) ?? false
        width = try? container.decodeIfPresent(Int.self, forKey: .width)
        height = try? container.decodeIfPresent(Int.self, forKey: .height)
    }

    /// Only the generated two-UUID marketing path is accepted. Original home
    // photo paths and arbitrary URLs can never reach the image loader.
    static func safePublicPath(_ value: String?) -> String? {
        guard let value,
              !value.hasPrefix("/"),
              !value.contains("\\"),
              !value.contains(".."),
              value.range(
                of: #"^[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}\.(jpg|png|webp)$"#,
                options: .regularExpression
              ) != nil else { return nil }
        let parts = value.split(separator: "/")
        guard parts.count == 2,
              UUID(uuidString: String(parts[0])) != nil,
              UUID(uuidString: String(parts[1].split(separator: ".")[0])) != nil else {
            return nil
        }
        return value
    }
}

struct MarketListing: Decodable, Equatable, Identifiable {
    let id: String
    /// Scope anchors are optional only because the existing privacy-safe public
    /// payload does not currently expose them. When present, they must be valid.
    let propertyID: String?
    let unitID: String?
    let title: String
    let description: String
    /// City/region only, as derived by the database. Never a street address.
    let areaSummary: String?
    let rentAmount: Decimal?
    let rentCurrency: String
    let rentalType: String?
    let propertyType: String?
    let bedrooms: Double?
    let bathrooms: Double?
    let squareFeet: Int?
    let availableFrom: String?
    let highlights: [String]
    let petsAllowed: Bool
    let publishedVersion: Int
    let publishedAt: String?
    let lastPublishedAt: String?
    let updatedAt: String?
    let coverPhoto: MarketPhoto?
    let photos: [MarketPhoto]

    enum CodingKeys: String, CodingKey {
        case id
        case propertyID = "property_id"
        case unitID = "unit_id"
        case title, description
        case areaSummary = "area_summary"
        case rentAmount = "rent_amount"
        case rentCurrency = "rent_currency"
        case rentalType = "rental_type"
        case propertyType = "property_type"
        case bedrooms, bathrooms
        case squareFeet = "square_feet"
        case availableFrom = "available_from"
        case highlights
        case petsAllowed = "pets_allowed"
        case publishedVersion = "published_version"
        case publishedAt = "published_at"
        case lastPublishedAt = "last_published_at"
        case updatedAt = "updated_at"
        case coverPhoto = "cover_photo"
        case photos
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let decodedPropertyID = try c.decodeIfPresent(String.self, forKey: .propertyID)?.nilIfEmpty
        let decodedUnitID = try c.decodeIfPresent(String.self, forKey: .unitID)?.nilIfEmpty
        if decodedUnitID != nil, decodedPropertyID == nil {
            throw DecodingError.dataCorruptedError(
                forKey: .propertyID, in: c, debugDescription: "unit-scoped listing must include property_id"
            )
        }
        propertyID = decodedPropertyID
        unitID = decodedUnitID
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        areaSummary = try? c.decodeIfPresent(String.self, forKey: .areaSummary)
        rentAmount = try c.decodeDecimalIfPresent(forKey: .rentAmount)
        rentCurrency = (try? c.decode(String.self, forKey: .rentCurrency)) ?? "USD"
        rentalType = try? c.decodeIfPresent(String.self, forKey: .rentalType)
        propertyType = try? c.decodeIfPresent(String.self, forKey: .propertyType)
        bedrooms = try c.decodeDoubleIfPresent(forKey: .bedrooms)
        bathrooms = try c.decodeDoubleIfPresent(forKey: .bathrooms)
        squareFeet = try c.decodeFlexibleIntIfPresent(forKey: .squareFeet)
        availableFrom = try? c.decodeIfPresent(String.self, forKey: .availableFrom)
        highlights = (try? c.decode([String].self, forKey: .highlights)) ?? []
        petsAllowed = (try? c.decode(Bool.self, forKey: .petsAllowed)) ?? false
        publishedVersion = (try? c.decode(Int.self, forKey: .publishedVersion)) ?? 0
        publishedAt = try? c.decodeIfPresent(String.self, forKey: .publishedAt)
        lastPublishedAt = try? c.decodeIfPresent(String.self, forKey: .lastPublishedAt)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        coverPhoto = try? c.decodeIfPresent(MarketPhoto.self, forKey: .coverPhoto)
        photos = (try? c.decode([MarketPhoto].self, forKey: .photos)) ?? []
    }

    var visiblePhotos: [MarketPhoto] {
        var result = photos.compactMap { $0.publicPath == nil ? nil : $0 }
        if result.isEmpty, let coverPhoto, coverPhoto.publicPath != nil {
            result = [coverPhoto]
        }
        return result
    }

    var displayRent: String {
        guard let rentAmount else { return "—" }
        return MarketplaceFormat.money(rentAmount, currency: rentCurrency)
    }

    var availableDate: Date? { MarketplaceDates.dateOnly(availableFrom) }
}

struct MarketplaceSearchFilters: Equatable {
    var query: String = ""
    var city: String = ""
    var state: String = ""
    var minRent: Decimal?
    var maxRent: Decimal?
    var bedrooms: Double?
    var bathrooms: Double?
    var propertyType: String?
    var petsOnly = false
    var limit = 24
    var offset = 0

    func validated() throws -> MarketplaceSearchFilters {
        var result = self
        result.query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        result.city = String(city.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        result.state = String(state.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        if query.trimmingCharacters(in: .whitespacesAndNewlines).count > 120 {
            throw MarketplaceError.invalidFilters
        }
        if let minRent, minRent < 0 { throw MarketplaceError.invalidFilters }
        if let maxRent, maxRent < 0 { throw MarketplaceError.invalidFilters }
        if let minRent, let maxRent, minRent > maxRent {
            throw MarketplaceError.invalidFilters
        }
        for value in [bedrooms, bathrooms] {
            if let value, !value.isFinite || value < 0 || value > 50 {
                throw MarketplaceError.invalidFilters
            }
        }
        result.limit = min(50, max(1, limit))
        result.offset = max(0, offset)
        return result
    }

    var isEmpty: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && state.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && minRent == nil && maxRent == nil && bedrooms == nil
            && bathrooms == nil && (propertyType == nil || propertyType?.isEmpty == true)
            && !petsOnly
    }
}

// MARK: - Application form and answers

enum ApplicationFieldType: String, Decodable, Equatable {
    case text, number, date, select, multiselect, textarea
}

struct MarketplaceApplicationField: Decodable, Equatable, Identifiable {
    let key: String
    let label: String
    let type: ApplicationFieldType
    let required: Bool
    let options: [String]
    let order: Int

    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, label, type, required, options, order
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = (try? c.decode(String.self, forKey: .label)) ?? key
        type = try c.decode(ApplicationFieldType.self, forKey: .type)
        required = (try? c.decode(Bool.self, forKey: .required)) ?? false
        options = (try? c.decode([String].self, forKey: .options)) ?? []
        order = (try? c.decode(Int.self, forKey: .order)) ?? 0
    }

    init(key: String, label: String, type: ApplicationFieldType, required: Bool, options: [String], order: Int) {
        self.key = key
        self.label = label
        self.type = type
        self.required = required
        self.options = options
        self.order = order
    }
}

struct MarketplaceApplicationForm: Decodable, Equatable {
    let formID: String?
    let versionID: String
    let version: Int
    let fields: [MarketplaceApplicationField]

    enum CodingKeys: String, CodingKey {
        case formID = "form_id"
        case versionID = "version_id"
        case version
        case fields
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formID = try? c.decodeIfPresent(String.self, forKey: .formID)
        versionID = try c.decode(String.self, forKey: .versionID)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        let decoded = (try? c.decode([MarketplaceApplicationField].self, forKey: .fields)) ?? []
        fields = decoded
            .filter { $0.key.range(of: #"^[a-z][a-z0-9_]{0,63}$"#, options: .regularExpression) != nil }
            .sorted { $0.order < $1.order }
    }

    init(formID: String?, versionID: String, version: Int, fields: [MarketplaceApplicationField]) {
        self.formID = formID
        self.versionID = versionID
        self.version = version
        self.fields = fields.sorted { $0.order < $1.order }
    }

    /// Returns field-keyed validation codes. The server remains authoritative.
    func validate(textValues: [String: String], selections: [String: Set<String>]) -> [String: String] {
        var errors: [String: String] = [:]
        let knownKeys = Set(fields.map(\.key))
        for key in textValues.keys where !knownKeys.contains(key) {
            errors[key] = "unknown"
        }
        for field in fields {
            let raw = textValues[field.key] ?? ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let selected = selections[field.key] ?? []
            let isEmpty = trimmed.isEmpty && selected.isEmpty
            if field.required && isEmpty {
                errors[field.key] = "required"
                continue
            }
            if isEmpty { continue }
            switch field.type {
            case .text:
                if raw.count > 2_000 { errors[field.key] = "invalid" }
            case .textarea:
                if raw.count > 10_000 { errors[field.key] = "invalid" }
            case .number:
                guard let value = Double(trimmed), value.isFinite,
                      (-1_000_000_000_000...1_000_000_000_000).contains(value) else {
                    errors[field.key] = "invalid"
                    continue
                }
            case .date:
                guard MarketplaceDates.isValidDateOnly(trimmed) else {
                    errors[field.key] = "invalid"
                    continue
                }
            case .select:
                if !field.options.contains(trimmed) { errors[field.key] = "invalid" }
            case .multiselect:
                if selected.count > 50 || selected.contains(where: { !field.options.contains($0) }) {
                    errors[field.key] = "invalid"
                }
            }
        }
        return errors
    }

    func answers(textValues: [String: String], selections: [String: Set<String>]) -> [String: MarketplaceAnswerValue] {
        var result: [String: MarketplaceAnswerValue] = [:]
        for field in fields {
            let raw = textValues[field.key] ?? ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            switch field.type {
            case .multiselect:
                let values = Array(selections[field.key] ?? []).sorted()
                if !values.isEmpty { result[field.key] = .array(values.map(MarketplaceAnswerValue.string)) }
            case .number:
                if let number = Double(trimmed) { result[field.key] = .number(number) }
            case .text, .textarea, .date, .select:
                if !trimmed.isEmpty { result[field.key] = .string(trimmed) }
            }
        }
        return result
    }
}

enum MarketplaceAnswerValue: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([MarketplaceAnswerValue])
    case object([String: MarketplaceAnswerValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Double.self) { self = .number(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode([Self].self) { self = .array(value) }
        else if let value = try? c.decode([String: Self].self) { self = .object(value) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported answer") }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .bool(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        case .null: try c.encodeNil()
        }
    }

    var displayText: String? {
        switch self {
        case .string(let value): value
        case .number(let value): value.formatted(.number.precision(.fractionLength(0...2)))
        case .bool(let value): value ? "✓" : "—"
        case .array(let values): values.compactMap(\.displayText).joined(separator: ", ")
        case .object, .null: nil
        }
    }
}

// MARK: - Application and listing statuses

enum MarketplaceApplicationStatus: Equatable, RawRepresentable, Decodable {
    case new, reviewing, shortlisted, accepted, rejected, withdrawn
    case unknown(String)

    static let knownCases: [Self] = [.new, .reviewing, .shortlisted, .accepted, .rejected, .withdrawn]

    var rawValue: String {
        switch self {
        case .new: "new"
        case .reviewing: "reviewing"
        case .shortlisted: "shortlisted"
        case .accepted: "accepted"
        case .rejected: "rejected"
        case .withdrawn: "withdrawn"
        case .unknown(let value): value
        }
    }

    init(rawValue: String) {
        switch rawValue {
        case "new": self = .new
        case "reviewing": self = .reviewing
        case "shortlisted": self = .shortlisted
        case "accepted": self = .accepted
        case "rejected": self = .rejected
        case "withdrawn": self = .withdrawn
        default: self = .unknown(rawValue)
        }
    }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self.init(rawValue: value)
    }

    var canWithdraw: Bool { Self.applicantTransitions.contains(self) }
    var canMessage: Bool { self == .new || self == .reviewing || self == .shortlisted || self == .accepted }
    var canSendRentalOffer: Bool { self == .new || self == .reviewing || self == .shortlisted }
    var isClosed: Bool { self == .rejected || self == .withdrawn }

    static func allowedTransitions(from status: Self, actor: MarketplaceActor) -> [Self] {
        switch actor {
        case .applicant:
            return status.canWithdraw ? [.withdrawn] : []
        case .landlord:
            switch status {
            case .new: return [.reviewing, .shortlisted, .rejected]
            case .reviewing: return [.shortlisted, .rejected]
            case .shortlisted: return [.rejected]
            default: return []
            }
        }
    }

    private static var applicantTransitions: [Self] { [.new, .reviewing, .shortlisted] }
}

enum MarketplaceActor {
    case applicant, landlord
}

struct MarketplaceApplication: Decodable, Equatable, Identifiable {
    let id: String
    let listingID: String
    /// Optional denormalized scope if a deployment exposes it. The baseline
    /// applications table inherits scope through listing_id and omits both.
    /// Missing keys and JSON null therefore both decode as nil here; callers
    /// use separate presence flags before enforcing response scope equality.
    let propertyID: String?
    let unitID: String?
    let exposesPropertyScope: Bool
    let exposesUnitScope: Bool
    let formVersionID: String
    let formSnapshot: MarketplaceApplicationForm?
    let answers: [String: MarketplaceAnswerValue]
    let status: MarketplaceApplicationStatus
    let submittedAt: String
    let lastStatusAt: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case listingID = "listing_id"
        case propertyID = "property_id"
        case unitID = "unit_id"
        case formVersionID = "form_version_id"
        case formSnapshot = "form_snapshot"
        case answers, status
        case submittedAt = "submitted_at"
        case lastStatusAt = "last_status_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        listingID = try c.decode(String.self, forKey: .listingID)
        let decodedPropertyID = try c.decodeIfPresent(String.self, forKey: .propertyID)?.nilIfEmpty
        let decodedUnitID = try c.decodeIfPresent(String.self, forKey: .unitID)?.nilIfEmpty
        if decodedUnitID != nil, decodedPropertyID == nil {
            throw DecodingError.dataCorruptedError(
                forKey: .propertyID, in: c, debugDescription: "unit-scoped application must include property_id"
            )
        }
        propertyID = decodedPropertyID
        unitID = decodedUnitID
        exposesPropertyScope = c.contains(.propertyID)
        exposesUnitScope = c.contains(.unitID)
        formVersionID = try c.decode(String.self, forKey: .formVersionID)
        formSnapshot = try? c.decodeIfPresent(MarketplaceApplicationForm.self, forKey: .formSnapshot)
        answers = (try? c.decode([String: MarketplaceAnswerValue].self, forKey: .answers)) ?? [:]
        status = try c.decode(MarketplaceApplicationStatus.self, forKey: .status)
        submittedAt = (try? c.decode(String.self, forKey: .submittedAt)) ?? ""
        lastStatusAt = try? c.decodeIfPresent(String.self, forKey: .lastStatusAt)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    var submittedDate: Date? { MarketplaceDates.timestamp(submittedAt) }
}

enum MarketInquiryScope: String {
    case all, mine, landlord
}

enum MarketInquiryStatus: String, Decodable, Equatable {
    case waitingLandlord = "waiting_landlord"
    case waitingApplicant = "waiting_applicant"
    case closed
}

struct MarketInquiry: Decodable, Equatable, Identifiable {
    let id: String
    let listingID: String
    let listingTitle: String
    let areaSummary: String?
    var status: MarketInquiryStatus
    let lastMessageAt: String?
    let createdAt: String
    let updatedAt: String?
    let closedAt: String?
    let viewerRole: String
    var unreadCount: Int
    let lastMessageBody: String?

    enum CodingKeys: String, CodingKey {
        case id
        case listingID = "listing_id"
        case listingTitle = "listing_title"
        case areaSummary = "area_summary"
        case status
        case lastMessageAt = "last_message_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case closedAt = "closed_at"
        case viewerRole = "viewer_role"
        case unreadCount = "unread_count"
        case lastMessageBody = "last_message_body"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        listingID = try c.decode(String.self, forKey: .listingID)
        listingTitle = (try? c.decode(String.self, forKey: .listingTitle)) ?? ""
        areaSummary = try? c.decodeIfPresent(String.self, forKey: .areaSummary)
        status = (try? c.decode(MarketInquiryStatus.self, forKey: .status)) ?? .closed
        lastMessageAt = try? c.decodeIfPresent(String.self, forKey: .lastMessageAt)
        createdAt = (try? c.decode(String.self, forKey: .createdAt)) ?? ""
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        closedAt = try? c.decodeIfPresent(String.self, forKey: .closedAt)
        viewerRole = (try? c.decode(String.self, forKey: .viewerRole)) ?? "applicant"
        unreadCount = (try? c.decode(Int.self, forKey: .unreadCount)) ?? 0
        lastMessageBody = try? c.decodeIfPresent(String.self, forKey: .lastMessageBody)
    }

    var isClosed: Bool { status == .closed }
    var isLandlord: Bool { viewerRole == "landlord" }
}

struct MarketInquiryMessage: Decodable, Equatable, Identifiable {
    let id: String
    let inquiryID: String
    let senderID: String?
    let senderRole: String?
    let mine: Bool
    let body: String
    let createdAt: String
    let inquiryStatus: MarketInquiryStatus?

    enum CodingKeys: String, CodingKey {
        case id
        case inquiryID = "inquiry_id"
        case senderID = "sender_id"
        case senderRole = "sender_role"
        case mine
        case body
        case createdAt = "created_at"
        case inquiryStatus = "inquiry_status"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        inquiryID = try c.decode(String.self, forKey: .inquiryID)
        senderID = try? c.decodeIfPresent(String.self, forKey: .senderID)
        senderRole = try? c.decodeIfPresent(String.self, forKey: .senderRole)
        mine = (try? c.decode(Bool.self, forKey: .mine)) ?? false
        body = try c.decode(String.self, forKey: .body)
        createdAt = (try? c.decode(String.self, forKey: .createdAt)) ?? ""
        inquiryStatus = try? c.decodeIfPresent(MarketInquiryStatus.self, forKey: .inquiryStatus)
    }

    var createdDate: Date? { MarketplaceDates.timestamp(createdAt) }
}

struct MarketplaceApplicationMessage: Decodable, Equatable, Identifiable {
    let id: String
    let applicationID: String
    let body: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case applicationID = "application_id"
        case body
        case createdAt = "created_at"
    }

    var createdDate: Date? { MarketplaceDates.timestamp(createdAt) }
}

enum MarketplaceListingStatus: Equatable, RawRepresentable, Decodable {
    case draft, published, paused, rented, closed
    case unknown(String)

    var rawValue: String {
        switch self {
        case .draft: "draft"
        case .published: "published"
        case .paused: "paused"
        case .rented: "rented"
        case .closed: "closed"
        case .unknown(let value): value
        }
    }

    init(rawValue: String) {
        switch rawValue {
        case "draft": self = .draft
        case "published": self = .published
        case "paused": self = .paused
        case "rented": self = .rented
        case "closed": self = .closed
        default: self = .unknown(rawValue)
        }
    }

    init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    var allowedTransitions: [Self] {
        switch self {
        case .draft: [.published, .closed]
        case .published: [.paused, .rented, .closed]
        case .paused: [.published, .rented, .closed]
        case .rented: [.closed]
        default: []
        }
    }
}

/// Owner-side row. Only management fields are requested; this is never used as
/// a public DTO and never includes the property's street address or documents.
struct ManagedMarketplaceListing: Decodable, Equatable, Identifiable {
    let id: String
    let propertyID: String
    /// NULL means a property-scoped listing. Under the current database rules
    /// that is a whole-home listing; it is never replaced by a synthetic UUID.
    let unitID: String?
    let status: MarketplaceListingStatus
    let title: String
    let listingDescription: String
    let areaSummary: String?
    let rentAmount: Decimal?
    let rentCurrency: String
    let rentalType: String?
    let propertyType: String?
    let bedrooms: Double?
    let bathrooms: Double?
    let squareFeet: Int?
    let availableFrom: String?
    let highlights: [String]
    let petsAllowed: Bool
    let revision: Int
    let applicationFormID: String?
    let publishedAt: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyID = "property_id"
        case unitID = "unit_id"
        case status, title
        case listingDescription = "description"
        case areaSummary = "area_summary"
        case rentAmount = "rent_amount"
        case rentCurrency = "rent_currency"
        case rentalType = "rental_type"
        case propertyType = "property_type"
        case bedrooms, bathrooms
        case squareFeet = "square_feet"
        case availableFrom = "available_from"
        case highlights
        case petsAllowed = "pets_allowed"
        case revision
        case applicationFormID = "application_form_id"
        case publishedAt = "published_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        guard let decodedPropertyID = try c.decodeIfPresent(String.self, forKey: .propertyID)?.nilIfEmpty else {
            throw DecodingError.keyNotFound(
                CodingKeys.propertyID,
                DecodingError.Context(codingPath: c.codingPath, debugDescription: "listing property_id is required")
            )
        }
        propertyID = decodedPropertyID
        unitID = try c.decodeIfPresent(String.self, forKey: .unitID)?.nilIfEmpty
        status = try c.decode(MarketplaceListingStatus.self, forKey: .status)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        listingDescription = (try? c.decode(String.self, forKey: .listingDescription)) ?? ""
        areaSummary = try? c.decodeIfPresent(String.self, forKey: .areaSummary)
        rentAmount = try c.decodeDecimalIfPresent(forKey: .rentAmount)
        rentCurrency = (try? c.decode(String.self, forKey: .rentCurrency)) ?? "USD"
        rentalType = try? c.decodeIfPresent(String.self, forKey: .rentalType)
        propertyType = try? c.decodeIfPresent(String.self, forKey: .propertyType)
        bedrooms = try c.decodeDoubleIfPresent(forKey: .bedrooms)
        bathrooms = try c.decodeDoubleIfPresent(forKey: .bathrooms)
        squareFeet = try c.decodeFlexibleIntIfPresent(forKey: .squareFeet)
        availableFrom = try? c.decodeIfPresent(String.self, forKey: .availableFrom)
        highlights = (try? c.decode([String].self, forKey: .highlights)) ?? []
        petsAllowed = (try? c.decode(Bool.self, forKey: .petsAllowed)) ?? false
        revision = (try? c.decode(Int.self, forKey: .revision)) ?? 1
        applicationFormID = try? c.decodeIfPresent(String.self, forKey: .applicationFormID)
        publishedAt = try? c.decodeIfPresent(String.self, forKey: .publishedAt)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    var displayRent: String {
        guard let rentAmount else { return "—" }
        return MarketplaceFormat.money(rentAmount, currency: rentCurrency)
    }
}

// MARK: - Landlord property scope and listing write values

struct MarketplaceUnitOption: Decodable, Equatable, Identifiable {
    let id: String
    let propertyID: String
    let name: String
    let archivedAt: String?

    var isActive: Bool { archivedAt == nil }

    enum CodingKeys: String, CodingKey {
        case id
        case propertyID = "property_id"
        case name
        case archivedAt = "archived_at"
    }

    init(id: String, propertyID: String, name: String, archivedAt: String? = nil) {
        self.id = id
        self.propertyID = propertyID
        self.name = name
        self.archivedAt = archivedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        propertyID = try c.decode(String.self, forKey: .propertyID)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        archivedAt = try? c.decodeIfPresent(String.self, forKey: .archivedAt)
    }
}

struct MarketplacePropertyOption: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
    let layoutMode: PropertyLayoutMode?
    let archivedAt: String?
    let units: [MarketplaceUnitOption]

    var isActive: Bool { archivedAt == nil }

    enum CodingKeys: String, CodingKey {
        case id, name
        case layoutMode = "layout_mode"
        case archivedAt = "archived_at"
        case units
    }

    init(
        id: String,
        name: String,
        layoutMode: PropertyLayoutMode?,
        archivedAt: String? = nil,
        units: [MarketplaceUnitOption] = []
    ) {
        self.id = id
        self.name = name
        self.layoutMode = layoutMode
        self.archivedAt = archivedAt
        self.units = units
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        let rawLayoutMode = try c.decodeIfPresent(String.self, forKey: .layoutMode)
        layoutMode = rawLayoutMode.flatMap(PropertyLayoutMode.init(rawValue:))
        archivedAt = try? c.decodeIfPresent(String.self, forKey: .archivedAt)
        units = (try? c.decode([MarketplaceUnitOption].self, forKey: .units)) ?? []
    }

    var activeUnits: [MarketplaceUnitOption] { units.filter(\.isActive) }

    /// Validates both halves of the scope on the client. This is not the
    /// authorization boundary; RPC/RLS remain authoritative.
    func validatedUnitID(_ unitID: String?) throws -> String? {
        let normalized = unitID?.nilIfEmpty
        guard let normalized else {
            // Only an explicit whole-home layout may omit unit_id. An unknown
            // layout must fail closed; zero returned units is not evidence that
            // the property is whole-home.
            guard layoutMode == .wholeHome else { throw MarketplaceError.unitRequired }
            return nil
        }
        guard UUID(uuidString: normalized) != nil,
              activeUnits.contains(where: { $0.id.lowercased() == normalized.lowercased() }) else {
            throw MarketplaceError.propertyScopeMismatch
        }
        return normalized
    }
}

struct MarketplaceListingScope: Equatable {
    let propertyID: String
    let unitID: String?

    init(propertyID: String, unitID: String?) throws {
        guard UUID(uuidString: propertyID) != nil else {
            throw MarketplaceError.propertyScopeMismatch
        }
        if let unitID {
            guard UUID(uuidString: unitID) != nil else {
                throw MarketplaceError.propertyScopeMismatch
            }
        }
        self.propertyID = propertyID
        self.unitID = unitID
    }

    init(property: MarketplacePropertyOption, unitID: String?) throws {
        guard UUID(uuidString: property.id) != nil else {
            throw MarketplaceError.propertyScopeMismatch
        }
        propertyID = property.id
        self.unitID = try property.validatedUnitID(unitID)
    }

    /// Edit commands cannot move a listing to another property or unit.
    init(listing: ManagedMarketplaceListing) throws {
        guard UUID(uuidString: listing.propertyID) != nil else {
            throw MarketplaceError.propertyScopeMismatch
        }
        if let unitID = listing.unitID, UUID(uuidString: unitID) == nil {
            throw MarketplaceError.propertyScopeMismatch
        }
        propertyID = listing.propertyID
        unitID = listing.unitID
    }
}

struct MarketplaceListingValues: Encodable, Equatable {
    enum NullableField: String, Codable {
        case rentAmount = "rent_amount"
        case bedrooms
        case bathrooms
    }

    var title: String? = nil
    var description: String? = nil
    var rentAmount: Decimal? = nil
    var rentCurrency: String? = nil
    var bedrooms: Double? = nil
    var bathrooms: Double? = nil
    var petsAllowed: Bool? = nil
    /// Explicit JSON nulls for clearing optional numeric values on edit.
    var nullFields: Set<NullableField> = []

    enum CodingKeys: String, CodingKey {
        case title, description
        case rentAmount = "rent_amount"
        case rentCurrency = "rent_currency"
        case bedrooms, bathrooms
        case petsAllowed = "pets_allowed"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // This is a partial patch. Nil means "not supplied", not JSON null:
        // several listing value validators reject null for title/description/
        // currency. Scope nulls are encoded separately by CreateListingRequest.
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(description, forKey: .description)
        if let rentAmount {
            try c.encode(rentAmount, forKey: .rentAmount)
        } else if nullFields.contains(.rentAmount) {
            try c.encodeNil(forKey: .rentAmount)
        }
        try c.encodeIfPresent(rentCurrency, forKey: .rentCurrency)
        if let bedrooms {
            try c.encode(bedrooms, forKey: .bedrooms)
        } else if nullFields.contains(.bedrooms) {
            try c.encodeNil(forKey: .bedrooms)
        }
        if let bathrooms {
            try c.encode(bathrooms, forKey: .bathrooms)
        } else if nullFields.contains(.bathrooms) {
            try c.encodeNil(forKey: .bathrooms)
        }
        try c.encodeIfPresent(petsAllowed, forKey: .petsAllowed)
    }

    func validated() throws -> MarketplaceListingValues {
        var result = self
        if let title {
            result.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            if title.trimmingCharacters(in: .whitespacesAndNewlines).count > 120 {
                throw MarketplaceError.invalidListingValues
            }
        }
        if let description {
            guard description.count <= 5_000 else { throw MarketplaceError.invalidListingValues }
            result.description = description
        }
        if let rentAmount {
            guard rentAmount >= 0, rentAmount <= Decimal(string: "9999999999.99")! else {
                throw MarketplaceError.invalidListingValues
            }
        }
        if let rentCurrency {
            let normalized = rentCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard normalized.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else {
                throw MarketplaceError.invalidListingValues
            }
            result.rentCurrency = normalized
        }
        for value in [bedrooms, bathrooms] {
            if let value, !value.isFinite || value < 0 || value > 50 {
                throw MarketplaceError.invalidListingValues
            }
        }
        return result
    }
}

// MARK: - Submission idempotency

/// One guard per listing keeps the same client UUID across retries while a
/// click in flight cannot start a second submission.
actor MarketplaceSubmissionGuard {
    private var inFlight: Set<String> = []
    private var identifiers: [String: UUID] = [:]

    func begin(key: String) -> UUID? {
        guard !inFlight.contains(key) else { return nil }
        inFlight.insert(key)
        if identifiers[key] == nil { identifiers[key] = UUID() }
        return identifiers[key]
    }

    func end(key: String) {
        inFlight.remove(key)
    }

    func reset(key: String) {
        inFlight.remove(key)
        identifiers.removeValue(forKey: key)
    }
}

// MARK: - Errors and formatting

struct ApplicationRentalOfferInput {
    let applicationID: String
    var monthlyRent: Double
    var currency = "USD"
    var deposit: Double?
    var startsOn: String?
    var endsOn: String?
    var paymentNote = ""
    var additionalTerms = ""
    var ruleTitle = ""
    var ruleBody = ""
    var ruleChangeSummary = ""
    var expiresInSeconds = 604_800
}

struct CreatedApplicationRentalOffer: Decodable, Equatable {
    let invitationID: String
    let offerID: String
    let applicationID: String
    let listingID: String
    let propertyID: String
    let unitID: String?
    let tenancyID: String?
    let email: String
    let status: String
    let token: String
    let termsHash: String
    let rulesHash: String?

    enum CodingKeys: String, CodingKey {
        case invitationID = "invitation_id"
        case offerID = "offer_id"
        case applicationID = "application_id"
        case listingID = "listing_id"
        case propertyID = "property_id"
        case unitID = "unit_id"
        case tenancyID = "tenancy_id"
        case email, status, token
        case termsHash = "terms_hash"
        case rulesHash = "rules_hash"
    }

    var invitationURL: URL { InvitationToken.webLink(token: token) }
}

enum MarketplaceError: Error, Equatable {
    case configuration
    case unavailable
    case network
    case unauthorized
    case forbidden
    case notFound
    case invalidFilters
    case invalidAnswers
    case invalidMessage
    case invalidListingValues
    case unitRequired
    case propertyScopeMismatch
    case invalidResponse
    case conflict
    case listingUnavailable
    case formUnavailable
    case duplicateSubmission
    case closedForMessages
    case rulesRequired
    case invalidOfferTerms
    case applicationClosed
    case applicationAlreadyAccepted
    case applicantEmailUnavailable
    case inquiryClosed
    case server
    case cancelled

    init(_ error: Error) {
        if let marketplace = error as? MarketplaceError {
            self = marketplace
            return
        }
        if error is DecodingError {
            self = .invalidResponse
            return
        }
        guard let aircnc = error as? AircncError else {
            let ns = error as NSError
            self = ns.domain == NSURLErrorDomain ? .network : .server
            return
        }
        let detail = aircnc.detail?.lowercased() ?? ""
        if detail.contains("could not find the table")
            || detail.contains("could not find the function")
            || detail.contains("relation ") && detail.contains("does not exist")
            || detail.contains("function ") && detail.contains("does not exist")
            || detail.contains("schema cache")
            || aircnc.kind == .configuration {
            self = .unavailable
        } else if detail.contains("client_submission_id_reused") {
            self = .duplicateSubmission
        } else if detail.contains("listing_not_available") {
            self = .listingUnavailable
        } else if detail.contains("application_form_not_available")
                    || detail.contains("published_form_version_not_found") {
            self = .formUnavailable
        } else if detail.contains("application_closed_for_messages") {
            self = .closedForMessages
        } else if detail.contains("rental offer requires current house rules") {
            self = .rulesRequired
        } else if detail.contains("invalid rental offer terms") {
            self = .invalidOfferTerms
        } else if detail.contains("application_closed_for_invitation") {
            self = .applicationClosed
        } else if detail.contains("application_invitation_already_accepted") {
            self = .applicationAlreadyAccepted
        } else if detail.contains("applicant_email_unavailable") {
            self = .applicantEmailUnavailable
        } else if detail.contains("market_inquiry_closed") {
            self = .inquiryClosed
        } else if detail.contains("landlord_cannot_inquire_about_own_listing") {
            self = .forbidden
        } else if detail.contains("market inquiry not found or access denied") {
            self = .notFound
        } else if detail.contains("required field")
                    || detail.contains("invalid text answer")
                    || detail.contains("invalid number answer")
                    || detail.contains("invalid date answer")
                    || detail.contains("invalid select answer")
                    || detail.contains("invalid multiselect answer")
                    || detail.contains("invalid_application_answers") {
            self = .invalidAnswers
        } else if detail.contains("invalid message body") {
            self = .invalidMessage
        } else if detail.contains("multi_unit listings")
                    || detail.contains("unit_id is required")
                    || detail.contains("unit required") {
            self = .unitRequired
        } else if detail.contains("property/unit mismatch")
                    || detail.contains("property_scope_mismatch")
                    || detail.contains("unit must belong to property")
                    || detail.contains("whole_home scope cannot contain a unit")
                    || detail.contains("whole_home property cannot contain units")
                    || detail.contains("listing/photo scope mismatch")
                    || detail.contains("form/listing scope mismatch")
                    || detail.contains("cross-property")
                    || detail.contains("invalid scope") {
            self = .propertyScopeMismatch
        } else if detail.contains("invalid listing title")
                    || detail.contains("invalid listing description")
                    || detail.contains("invalid rent amount")
                    || detail.contains("invalid rent currency")
                    || detail.contains("invalid rental type")
                    || detail.contains("invalid property type")
                    || detail.contains("invalid bedrooms")
                    || detail.contains("invalid bathrooms")
                    || detail.contains("invalid area")
                    || detail.contains("invalid available date")
                    || detail.contains("invalid pets flag")
                    || detail.contains("invalid highlight")
                    || detail.contains("listing field is not writable") {
            self = .invalidListingValues
        } else if detail.contains("revision conflict")
                    || detail.contains("invalid listing status transition")
                    || detail.contains("invalid application status transition")
                    || detail.contains("only draft or paused")
                    || detail.contains("title_and_rent_required")
                    || detail.contains("active_listing_exists_for_scope")
                    || detail.contains("active_listing_exists_for_unit") {
            self = .conflict
        } else if detail.contains("not found") && detail.contains("access") {
            self = .notFound
        } else if detail.contains("authentication_required")
                    || detail.contains("jwt expired")
                    || detail.contains("session") {
            self = .unauthorized
        } else if detail.contains("not authorized")
                    || detail.contains("access denied")
                    || detail.contains("row-level security") {
            self = .forbidden
        } else {
            switch aircnc.kind {
            case .configuration: self = .unavailable
            case .network: self = .network
            case .invalidCredentials, .missingSession: self = .unauthorized
            case .forbidden: self = .forbidden
            case .cancelled: self = .cancelled
            default: self = .server
            }
        }
    }

    func message(isChinese: Bool) -> String {
        switch self {
        case .configuration, .unavailable:
            return isChinese
                ? "市场尚未配置，或当前环境缺少市场表/RPC。请确认已部署租赁市场迁移后重试。"
                : "Marketplace is not configured yet, or its tables/RPCs are missing. Deploy the rental marketplace migration and try again."
        case .network:
            return isChinese ? "网络连接失败，请检查网络后重试。" : "Network request failed. Check your connection and retry."
        case .unauthorized:
            return isChinese ? "请先登录后再继续。" : "Sign in to continue."
        case .forbidden:
            return isChinese ? "你没有执行此操作的权限。" : "You do not have permission for this action."
        case .notFound:
            return isChinese ? "记录不存在或你无权访问。" : "Not found or access denied."
        case .invalidFilters:
            return isChinese ? "请检查租金范围、卧室/浴室数量和关键词长度。" : "Check the rent range, room counts and keyword length."
        case .invalidAnswers:
            return isChinese ? "请检查表单中的必填项、日期和选项。" : "Check required fields, dates and choices in the form."
        case .invalidMessage:
            return isChinese ? "留言需为 1–4000 个字符。" : "Messages must contain 1–4000 characters."
        case .invalidListingValues:
            return isChinese ? "请检查房源标题、介绍、租金、户型和日期格式。" : "Check the listing title, description, rent, room counts and date."
        case .unitRequired:
            return isChinese ? "多户住宅的房源和申请必须选择同房产的真实单元。" : "A listing or application in a multi-unit property must select a real unit in that property."
        case .propertyScopeMismatch:
            return isChinese ? "房产与单元不匹配，或该单元不属于当前房产。请重新选择。" : "The property and unit do not match. Select a unit that belongs to the selected property."
        case .invalidResponse:
            return isChinese ? "服务器返回了无法识别的市场数据。请稍后重试。" : "The server returned unrecognized marketplace data. Try again later."
        case .conflict:
            return isChinese ? "状态或版本已变化，请刷新后重试。" : "The state or revision changed. Reload and try again."
        case .listingUnavailable:
            return isChinese ? "该房源已暂停、租出、关闭或不再接受申请。" : "This home is paused, rented, closed or no longer accepting applications."
        case .formUnavailable:
            return isChinese ? "房东尚未发布申请表，请稍后再试。" : "The landlord has not published an application form yet."
        case .duplicateSubmission:
            return isChinese ? "该提交编号已用于另一份申请，请刷新后重试。" : "This submission ID was used for another application. Reload and retry."
        case .closedForMessages:
            return isChinese ? "已拒绝或撤回的申请不能继续留言。" : "Messaging is closed for rejected or withdrawn applications."
        case .rulesRequired:
            return isChinese ? "当前没有可用房屋规则。请在要约中填写规则标题和正文后重试。" : "No current house rules exist. Add a rule title and body to this offer and try again."
        case .invalidOfferTerms:
            return isChinese ? "请检查租金、押金、日期和补充条款。" : "Check the rent, deposit, dates and additional terms."
        case .applicationClosed:
            return isChinese ? "已拒绝或撤回的申请不能再发要约。" : "Rejected or withdrawn applications cannot receive an offer."
        case .applicationAlreadyAccepted:
            return isChinese ? "该申请已有被接受的邀请，不能重复发要约。" : "This application already has an accepted invitation; another offer cannot be sent."
        case .applicantEmailUnavailable:
            return isChinese ? "申请人没有已验证且可用的邮箱，暂时无法发要约。" : "The applicant has no verified, available email address, so an offer cannot be sent."
        case .inquiryClosed:
            return isChinese ? "该咨询已关闭。请在会话中选择重新打开后再发送。" : "This inquiry is closed. Reopen it from the conversation before sending another message."
        case .server:
            return isChinese ? "市场服务暂时不可用，请稍后重试。" : "Marketplace is temporarily unavailable. Try again later."
        case .cancelled:
            return isChinese ? "操作已取消。" : "The request was cancelled."
        }
    }
}

enum MarketplaceDates {
    private static let timestampFormatters: [ISO8601DateFormatter] = {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return [fractional, plain]
    }()

    static func timestamp(_ value: String?) -> Date? {
        guard let value else { return nil }
        for formatter in timestampFormatters {
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    static func dateOnly(_ value: String?) -> Date? {
        guard let value,
              value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: value)
    }

    static func isValidDateOnly(_ value: String) -> Bool {
        dateOnly(value) != nil
    }

    static func shortDate(_ value: String?, isChinese: Bool) -> String {
        guard let date = timestamp(value) ?? dateOnly(value) else { return value ?? "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: isChinese ? "zh_CN" : "en_US_POSIX")
        formatter.dateStyle = .medium
        formatter.timeStyle = timestamp(value) == nil ? .none : .short
        return formatter.string(from: date)
    }
}

enum MarketplaceFormat {
    static func plainDecimal(_ amount: Decimal) -> String {
        NSDecimalNumber(decimal: amount).stringValue
    }

    static func scope(propertyName: String?, unitName: String?, unitID: String?, isChinese: Bool) -> String? {
        let property = propertyName?.nilIfEmpty
        let unit = unitName?.nilIfEmpty
        if let unit {
            return [property, unit].compactMap { $0 }.joined(separator: " · ")
        }
        if property != nil || unitID == nil {
            // A missing unit name must not be replaced with "Unit \(id)" or a
            // synthetic default. For property-scoped resources show only the
            // real property name; callers may omit this when it is unknown.
            return property
        }
        return nil
    }

    static func money(_ amount: Decimal, currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.maximumFractionDigits = 0
        formatter.minimumFractionDigits = 0
        return formatter.string(from: amount as NSDecimalNumber) ?? "\(currency) \(amount)"
    }

    static func number(_ value: Double?) -> String? {
        guard let value else { return nil }
        return value.formatted(.number.precision(.fractionLength(0...1)))
    }

    static func status(_ status: MarketplaceApplicationStatus, isChinese: Bool) -> String {
        switch status {
        case .new: return isChinese ? "新申请" : "New"
        case .reviewing: return isChinese ? "审核中" : "Reviewing"
        case .shortlisted: return isChinese ? "入围" : "Shortlisted"
        case .accepted: return isChinese ? "已录用" : "Accepted"
        case .rejected: return isChinese ? "未通过" : "Rejected"
        case .withdrawn: return isChinese ? "已撤回" : "Withdrawn"
        case .unknown(let value): return value.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func listingStatus(_ status: MarketplaceListingStatus, isChinese: Bool) -> String {
        switch status {
        case .draft: return isChinese ? "草稿" : "Draft"
        case .published: return isChinese ? "已发布" : "Published"
        case .paused: return isChinese ? "已暂停" : "Paused"
        case .rented: return isChinese ? "已租出" : "Rented"
        case .closed: return isChinese ? "已关闭" : "Closed"
        case .unknown(let value): return value.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func listingAction(_ status: MarketplaceListingStatus, isChinese: Bool) -> String {
        switch status {
        case .published: return isChinese ? "发布" : "Publish"
        case .paused: return isChinese ? "恢复发布" : "Resume"
        case .rented: return isChinese ? "标记已租" : "Mark rented"
        case .closed: return isChinese ? "关闭" : "Close"
        default: return status.rawValue.capitalized
        }
    }

    static func applicationAction(_ status: MarketplaceApplicationStatus, isChinese: Bool) -> String {
        switch status {
        case .reviewing: return isChinese ? "开始审核" : "Reviewing"
        case .shortlisted: return isChinese ? "入围" : "Shortlist"
        case .rejected: return isChinese ? "拒绝" : "Reject"
        case .withdrawn: return isChinese ? "撤回申请" : "Withdraw"
        default: return status.rawValue.capitalized
        }
    }
}

// MARK: - Decoding tolerance for numeric JSON values

private extension KeyedDecodingContainer {
    func decodeDecimalIfPresent(forKey key: Key) throws -> Decimal? {
        guard contains(key) else { return nil }
        if try decodeNil(forKey: key) { return nil }
        if let value = try? decode(String.self, forKey: key) {
            return Decimal(string: value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let value = try? decode(Double.self, forKey: key) {
            return Decimal(string: String(value))
        }
        return nil
    }

    func decodeDoubleIfPresent(forKey key: Key) throws -> Double? {
        guard contains(key) else { return nil }
        if try decodeNil(forKey: key) { return nil }
        if let value = try? decode(Double.self, forKey: key) { return value }
        if let raw = try? decode(String.self, forKey: key) { return Double(raw) }
        return nil
    }

    func decodeFlexibleIntIfPresent(forKey key: Key) throws -> Int? {
        if let value = try decodeDoubleIfPresent(forKey: key) { return Int(value) }
        return nil
    }
}
