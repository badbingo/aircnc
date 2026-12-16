import Foundation

struct RentalTenancy: Codable, Equatable {
    let id: String
    let role: String
    let startsOn: String?
    let endsOn: String?

    enum CodingKeys: String, CodingKey {
        case id, role
        case startsOn = "starts_on"
        case endsOn = "ends_on"
    }
}

struct RentalProperty: Codable, Equatable {
    let id: String
    let name: String
    let addressLine1: String?
    let addressLine2: String?
    let city: String?
    let state: String?
    let postalCode: String?
    let country: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case addressLine1 = "address_line1"
        case addressLine2 = "address_line2"
        case city, state
        case postalCode = "postal_code"
        case country
    }

    var addressSummary: String {
        let street = [addressLine1, addressLine2]
            .compactMap { $0?.nilIfEmpty }
            .joined(separator: ", ")
        let cityState = [city, state]
            .compactMap { $0?.nilIfEmpty }
            .joined(separator: ", ")
        let region = [cityState.nilIfEmpty, postalCode?.nilIfEmpty]
            .compactMap { $0 }
            .joined(separator: " ")
        return [street, region, country].compactMap { $0?.nilIfEmpty }
            .joined(separator: " · ")
    }
}

struct RentalUnit: Codable, Equatable {
    let id: String
    let name: String
    let bedrooms: Double?
    let bathrooms: Double?
    let squareFeet: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, bedrooms, bathrooms
        case squareFeet = "square_feet"
    }
}

struct RentalAttachment: Codable, Equatable, Identifiable {
    let id: String
    let originalName: String
    let mimeType: String
    let sizeBytes: Int
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case originalName = "original_name"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case createdAt = "created_at"
    }

    var isPDF: Bool { mimeType == "application/pdf" }
}

struct RentalItem: Codable, Equatable, Identifiable {
    let id: String
    let category: String
    let title: String
    let body: String
    let sortOrder: Int
    let createdAt: String?
    let updatedAt: String?
    let attachments: [RentalAttachment]

    enum CodingKeys: String, CodingKey {
        case id, category, title, body
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case attachments
    }

    var safeCategory: ProfileCategory? {
        guard let category = ProfileCategory(rawValue: category), category.isShareable else { return nil }
        return category
    }

    var isSafeToDisplay: Bool { safeCategory != nil }
}

struct RentalPhoto: Codable, Equatable, Identifiable {
    let id: String
    let caption: String
    let storagePath: String
    let sortOrder: Int
    let isCover: Bool
    let width: Int?
    let height: Int?

    enum CodingKeys: String, CodingKey {
        case id, caption
        case storagePath = "storage_path"
        case sortOrder = "sort_order"
        case isCover = "is_cover"
        case width, height
    }
}

struct RentalDetails: Codable, Equatable {
    let tenancy: RentalTenancy
    let property: RentalProperty
    let unit: RentalUnit?
    let photos: [RentalPhoto]
    let items: [RentalItem]

    enum CodingKeys: String, CodingKey {
        case tenancy, property, unit, photos, items
    }

    init(tenancy: RentalTenancy, property: RentalProperty, unit: RentalUnit?, items: [RentalItem], photos: [RentalPhoto] = []) {
        self.tenancy = tenancy
        self.property = property
        self.unit = unit
        self.photos = photos
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tenancy = try container.decode(RentalTenancy.self, forKey: .tenancy)
        property = try container.decode(RentalProperty.self, forKey: .property)
        unit = try container.decodeIfPresent(RentalUnit.self, forKey: .unit)
        // Old get_my_rental responses and fixtures omit photos. Missing means
        // an empty gallery; an explicitly malformed present value still fails.
        photos = try container.decodeIfPresent([RentalPhoto].self, forKey: .photos) ?? []
        items = try container.decode([RentalItem].self, forKey: .items)
    }

    /// The RPC is already whitelisted. This second boundary ensures an
    /// unexpected future server payload can never render private categories.
    var safeItems: [RentalItem] {
        items.filter(\.isSafeToDisplay)
    }

    var orderedPhotos: [RentalPhoto] {
        photos.sorted { lhs, rhs in
            if lhs.isCover != rhs.isCover { return lhs.isCover && !rhs.isCover }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.id < rhs.id
        }
    }
}

struct RentalSearchResult: Codable, Equatable, Identifiable {
    let id: String
    let category: String
    let title: String
    let body: String
    let sortOrder: Int
    let matchedField: String
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, category, title, body
        case sortOrder = "sort_order"
        case matchedField = "matched_field"
        case updatedAt = "updated_at"
    }

    var safeCategory: ProfileCategory? {
        guard let category = ProfileCategory(rawValue: category), category.isShareable else { return nil }
        return category
    }
}

struct RentalAttachmentAccess: Codable, Equatable {
    let storagePath: String
    let originalName: String
    let mimeType: String
    let sizeBytes: Int

    enum CodingKeys: String, CodingKey {
        case storagePath = "storage_path"
        case originalName = "original_name"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
    }
}

struct RentalDownload: Equatable {
    let url: URL
    let originalName: String
    let mimeType: String
}

extension ProfileCategory {
    var rentalTitleKey: CopyKey {
        switch self {
        case .checkIn: .propertyCategoryCheckIn
        case .checkOut: .propertyCategoryCheckOut
        case .parkingAccess: .propertyCategoryParking
        case .utilities: .propertyCategoryUtilities
        case .internet: .propertyCategoryInternet
        case .appliances: .propertyCategoryAppliances
        case .instructions: .propertyCategoryInstructions
        case .warranty: .propertyCategoryWarranty
        case .maintenance: .propertyCategoryMaintenance
        case .financial: .propertyCategoryFinancial
        case .privateNote: .propertyCategoryPrivate
        case .other: .propertyCategoryOther
        }
    }

    var rentalIconName: String {
        switch self {
        case .checkIn: "door.left.hand.open"
        case .checkOut: "arrow.right.square"
        case .parkingAccess: "car.fill"
        case .utilities: "bolt.fill"
        case .internet: "wifi"
        case .appliances: "washer.fill"
        case .instructions: "list.bullet.rectangle"
        case .warranty: "checkmark.seal.fill"
        case .maintenance: "wrench.and.screwdriver.fill"
        case .financial: "dollarsign.circle.fill"
        case .privateNote: "eye.slash.fill"
        case .other: "folder.fill"
        }
    }
}

enum RentalFormatting {
    static func attachmentSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(Int((Double(bytes) / 1024).rounded())) KB" }
        let megabytes = (Double(bytes) / 1_048_576 * 10).rounded() / 10
        return "\(megabytes) MB"
    }
}
