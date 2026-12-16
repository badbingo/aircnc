import Foundation
import Combine
import ImageIO
import UniformTypeIdentifiers
import UIKit

// MARK: - Property content scope

/// Explicit read/mutation scope for property assets and photos. nil `unitID`
/// means public only; `.propertyAll` is the sole wildcard for property queries.
enum PropertyContentScope: Equatable, Hashable {
    case propertyPublic
    case unit(String)
    case propertyAll

    var unitID: String? {
        if case let .unit(unitID) = self { return unitID }
        return nil
    }

    var isPropertyAll: Bool { self == .propertyAll }

    func matches(propertyID: String, unitID: String?) -> Bool {
        switch self {
        case .propertyPublic:
            return unitID == nil
        case let .unit(expectedUnitID):
            return unitID == expectedUnitID
        case .propertyAll:
            return true
        }
    }
}

// MARK: - Unit photos

struct UnitPhotoRecord: Codable, Equatable, Identifiable {
    let id: String
    let propertyId: String
    /// nil means property-wide/shared content. It is not a wildcard during
    /// scoped queries; callers must explicitly request `.propertyAll`.
    let unitId: String?
    let storagePath: String
    var caption: String
    var sortOrder: Int
    var isCover: Bool
    var sharedWithTenants: Bool
    let width: Int?
    let height: Int?
    let sizeBytes: Int?
    var archivedAt: String?
    let createdAt: String?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case unitId = "unit_id"
        case storagePath = "storage_path"
        case caption
        case sortOrder = "sort_order"
        case isCover = "is_cover"
        case sharedWithTenants = "shared_with_tenants"
        case width, height
        case sizeBytes = "size_bytes"
        case archivedAt = "archived_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    var isArchived: Bool { archivedAt != nil }
}

enum UnitPhotoCover {
    static func selection(from photos: [UnitPhotoRecord]) -> UnitPhotoRecord? {
        let active = photos.filter { !$0.isArchived }.sorted(by: order)
        return active.first(where: \.isCover) ?? active.first
    }

    static func order(_ lhs: UnitPhotoRecord, _ rhs: UnitPhotoRecord) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        let created = lhs.createdAt ?? ""
        let otherCreated = rhs.createdAt ?? ""
        if created != otherCreated { return created < otherCreated }
        return lhs.id < rhs.id
    }
}

enum UnitPhotoFormat: String, Equatable {
    case jpeg, png, webp

    var mimeType: String {
        switch self {
        case .jpeg: "image/jpeg"
        case .png: "image/png"
        case .webp: "image/webp"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .webp: "webp"
        }
    }

    init?(mimeType: String) {
        switch mimeType.lowercased() {
        case "image/jpeg": self = .jpeg
        case "image/png": self = .png
        case "image/webp": self = .webp
        default: return nil
        }
    }

    init?(pathExtension: String) {
        switch pathExtension.lowercased() {
        case "jpg": self = .jpeg
        case "png": self = .png
        case "webp": self = .webp
        default: return nil
        }
    }
}

enum UnitPhotoValidationError: Error, Equatable {
    case empty, tooLarge, unsupportedType, unreadable, caption, sortOrder, scope
}

struct UnitPhotoPayload: Equatable {
    let data: Data
    let format: UnitPhotoFormat
    let width: Int
    let height: Int

    static let maximumBytes = 10_485_760

    init?(data: Data) {
        guard (1...Self.maximumBytes).contains(data.count),
              let format = Self.detectFormat(data),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let width = properties?[kCGImagePropertyPixelWidth] as? Int,
              let height = properties?[kCGImagePropertyPixelHeight] as? Int,
              (1...20_000).contains(width), (1...20_000).contains(height) else { return nil }
        self.data = data
        self.format = format
        self.width = width
        self.height = height
    }

    static func detectFormat(_ data: Data) -> UnitPhotoFormat? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.count >= 3, bytes[0] == 0xff, bytes[1] == 0xd8, bytes[2] == 0xff { return .jpeg }
        if bytes.count >= 8,
           bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4e, bytes[3] == 0x47,
           bytes[4] == 0x0d, bytes[5] == 0x0a, bytes[6] == 0x1a, bytes[7] == 0x0a { return .png }
        if bytes.count >= 12,
           String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
           String(bytes: bytes[8..<12], encoding: .ascii) == "WEBP" { return .webp }
        return nil
    }

    /// PhotosPicker may return HEIC. Preserve valid original JPEG/PNG/WebP;
    /// transcode only when UIKit can produce a valid JPEG within the limit.
    static func preparePickedData(_ data: Data) -> Result<UnitPhotoPayload, UnitPhotoValidationError> {
        if data.isEmpty { return .failure(.empty) }
        if let payload = UnitPhotoPayload(data: data) { return .success(payload) }
        if let image = UIImage(data: data) {
            for quality in [0.86, 0.72, 0.58, 0.42] {
                if let jpeg = image.jpegData(compressionQuality: quality),
                   let payload = UnitPhotoPayload(data: jpeg) {
                    return .success(payload)
                }
            }
        }
        if data.count > maximumBytes { return .failure(.tooLarge) }
        return .failure(detectFormat(data) == nil ? .unsupportedType : .unreadable)
    }
}

enum UnitPhotoPath {
    /// The first storage component is the real unit for unit-level photos and
    /// the property for property-wide photos. Never manufacture a unit UUID.
    static func make(propertyID: String, unitID: String? = nil, photoID: String, format: UnitPhotoFormat) -> String? {
        let namespaceID = unitID ?? propertyID
        guard let namespace = UUID(uuidString: namespaceID),
              unitID == nil || UUID(uuidString: propertyID) != nil,
              let photo = UUID(uuidString: photoID) else { return nil }
        return "\(namespace.uuidString.lowercased())/\(photo.uuidString.lowercased()).\(format.fileExtension)"
    }

    static func isValid(_ path: String, propertyID: String? = nil, unitID: String? = nil) -> Bool {
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("..") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2,
              let namespace = UUID(uuidString: String(components[0])),
              namespace.uuidString.lowercased() == components[0].lowercased() else { return false }
        let filename = components[1].split(separator: ".", omittingEmptySubsequences: false)
        guard filename.count == 2,
              let photo = UUID(uuidString: String(filename[0])),
              photo.uuidString.lowercased() == filename[0].lowercased(),
              UnitPhotoFormat(pathExtension: String(filename[1])) != nil else { return false }
        if let propertyID {
            guard let property = UUID(uuidString: propertyID) else { return false }
            let expectedNamespace: UUID
            if let unitID {
                guard let unit = UUID(uuidString: unitID) else { return false }
                expectedNamespace = unit
            } else {
                expectedNamespace = property
            }
            guard namespace.uuidString.lowercased() == expectedNamespace.uuidString.lowercased() else { return false }
        }
        return true
    }

    /// Namespace-only validation retained for rental downloads, whose
    /// tenancy context supplies either the property or unit as `namespaceID`.
    static func isValid(_ path: String, unitID: String) -> Bool {
        guard let namespace = UUID(uuidString: unitID) else { return false }
        return isValid(path) && path.split(separator: "/", omittingEmptySubsequences: false).first
            .map { $0.lowercased() == namespace.uuidString.lowercased() } == true
    }

    static func format(for path: String) -> UnitPhotoFormat? {
        guard let extensionValue = path.split(separator: ".").last else { return nil }
        return UnitPhotoFormat(pathExtension: String(extensionValue))
    }
}

struct UnitPhotoEditDraft: Equatable {
    var caption: String
    var sortOrder: Int
    var sharedWithTenants: Bool

    init(photo: UnitPhotoRecord) {
        caption = photo.caption
        sortOrder = photo.sortOrder
        sharedWithTenants = photo.sharedWithTenants
    }

    var validationError: UnitPhotoValidationError? {
        guard caption.count <= 240 else { return .caption }
        guard (0...9_999).contains(sortOrder) else { return .sortOrder }
        return nil
    }
}

struct PendingPhotoUpload: Identifiable, Equatable {
    let id: String
    let propertyID: String
    let unitID: String?
    let data: Data
    let format: UnitPhotoFormat
    let width: Int
    let height: Int
    var attempt: Int = 0

    var storagePath: String? {
        UnitPhotoPath.make(propertyID: propertyID, unitID: unitID, photoID: id, format: format)
    }
}

// MARK: - Private acquisition details

enum PrivateOwnershipType: String, Codable, CaseIterable, Identifiable {
    case individual, joint, trust, llc, other
    var id: String { rawValue }
}

enum PrivateHoaFrequency: String, Codable, CaseIterable, Identifiable {
    case monthly, quarterly, annually
    var id: String { rawValue }
}

enum PrivateDetailField: String, Codable, Hashable, Identifiable, CaseIterable {
    case yearBuilt, renovatedYear, lotSize, purchasedOn, purchaseYear, purchasePrice
    case ownershipType, ownershipEntity, parcelAPN
    case insuranceProvider, insurancePolicyNumber, insuranceCoverageAmount, insuranceRenewsOn, insuranceNote
    case annualPropertyTax, taxNote
    case hoaName, hoaAmount, hoaFrequency, mortgageLender, mortgageMonthlyAmount
    case privateNote

    var id: String { rawValue }

    var group: PrivateDetailGroup {
        switch self {
        case .yearBuilt, .renovatedYear, .lotSize: .home
        case .purchasedOn, .purchaseYear, .purchasePrice: .purchase
        case .ownershipType, .ownershipEntity, .parcelAPN: .ownership
        case .insuranceProvider, .insurancePolicyNumber, .insuranceCoverageAmount, .insuranceRenewsOn, .insuranceNote: .insurance
        case .annualPropertyTax, .taxNote: .tax
        case .hoaName, .hoaAmount, .hoaFrequency, .mortgageLender, .mortgageMonthlyAmount: .costs
        case .privateNote: .notes
        }
    }
}

enum PrivateDetailGroup: String, CaseIterable, Identifiable {
    case purchase, ownership, home, insurance, tax, costs, notes
    var id: String { rawValue }
}

struct PropertyPrivateDetailsRecord: Codable, Equatable {
    /// Newer environments may expose a surrogate row ID. The original table can
    /// also be represented by its property key, so decoding remains backward compatible.
    let id: String?
    let propertyId: String
    var yearBuilt: Int?
    var renovatedYear: Int?
    var purchasedOn: String?
    var purchaseYear: Int?
    var purchasePrice: Decimal?
    var purchaseCurrency: String
    var lotSquareFeet: Int?
    var insuranceNote: String
    var taxNote: String
    var privateNote: String
    var ownershipType: PrivateOwnershipType?
    var ownershipEntity: String
    var parcelAPN: String
    var insuranceProvider: String
    var insurancePolicyNumber: String
    var insuranceCoverageAmount: Decimal?
    var insuranceRenewsOn: String?
    var insuranceRenewsYear: Int?
    var annualPropertyTax: Decimal?
    var hoaName: String
    var hoaAmount: Decimal?
    var hoaFrequency: PrivateHoaFrequency?
    var mortgageLender: String
    var mortgageMonthlyAmount: Decimal?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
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
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        propertyId = try c.decode(String.self, forKey: .propertyId)
        yearBuilt = try c.decodeIfPresent(Int.self, forKey: .yearBuilt)
        renovatedYear = try c.decodeIfPresent(Int.self, forKey: .renovatedYear)
        purchasedOn = try c.decodeIfPresent(String.self, forKey: .purchasedOn)
        purchaseYear = try c.decodeIfPresent(Int.self, forKey: .purchaseYear)
        purchasePrice = try c.decodeIfPresent(Decimal.self, forKey: .purchasePrice)
        purchaseCurrency = try c.decodeIfPresent(String.self, forKey: .purchaseCurrency) ?? "USD"
        lotSquareFeet = try c.decodeIfPresent(Int.self, forKey: .lotSquareFeet)
        insuranceNote = try c.decodeIfPresent(String.self, forKey: .insuranceNote) ?? ""
        taxNote = try c.decodeIfPresent(String.self, forKey: .taxNote) ?? ""
        privateNote = try c.decodeIfPresent(String.self, forKey: .privateNote) ?? ""
        ownershipType = try c.decodeIfPresent(PrivateOwnershipType.self, forKey: .ownershipType)
        ownershipEntity = try c.decodeIfPresent(String.self, forKey: .ownershipEntity) ?? ""
        parcelAPN = try c.decodeIfPresent(String.self, forKey: .parcelAPN) ?? ""
        insuranceProvider = try c.decodeIfPresent(String.self, forKey: .insuranceProvider) ?? ""
        insurancePolicyNumber = try c.decodeIfPresent(String.self, forKey: .insurancePolicyNumber) ?? ""
        insuranceCoverageAmount = try c.decodeIfPresent(Decimal.self, forKey: .insuranceCoverageAmount)
        insuranceRenewsOn = try c.decodeIfPresent(String.self, forKey: .insuranceRenewsOn)
        insuranceRenewsYear = try c.decodeIfPresent(Int.self, forKey: .insuranceRenewsYear)
        annualPropertyTax = try c.decodeIfPresent(Decimal.self, forKey: .annualPropertyTax)
        hoaName = try c.decodeIfPresent(String.self, forKey: .hoaName) ?? ""
        hoaAmount = try c.decodeIfPresent(Decimal.self, forKey: .hoaAmount)
        hoaFrequency = try c.decodeIfPresent(PrivateHoaFrequency.self, forKey: .hoaFrequency)
        mortgageLender = try c.decodeIfPresent(String.self, forKey: .mortgageLender) ?? ""
        mortgageMonthlyAmount = try c.decodeIfPresent(Decimal.self, forKey: .mortgageMonthlyAmount)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encode(propertyId, forKey: .propertyId)
        try c.encodeIfPresent(yearBuilt, forKey: .yearBuilt)
        try c.encodeIfPresent(renovatedYear, forKey: .renovatedYear)
        try c.encodeIfPresent(purchasedOn, forKey: .purchasedOn)
        try c.encodeIfPresent(purchaseYear, forKey: .purchaseYear)
        try c.encodeIfPresent(purchasePrice, forKey: .purchasePrice)
        try c.encode(purchaseCurrency, forKey: .purchaseCurrency)
        try c.encodeIfPresent(lotSquareFeet, forKey: .lotSquareFeet)
        try c.encode(insuranceNote, forKey: .insuranceNote)
        try c.encode(taxNote, forKey: .taxNote)
        try c.encode(privateNote, forKey: .privateNote)
        try c.encodeIfPresent(ownershipType, forKey: .ownershipType)
        try c.encode(ownershipEntity, forKey: .ownershipEntity)
        try c.encode(parcelAPN, forKey: .parcelAPN)
        try c.encode(insuranceProvider, forKey: .insuranceProvider)
        try c.encode(insurancePolicyNumber, forKey: .insurancePolicyNumber)
        try c.encodeIfPresent(insuranceCoverageAmount, forKey: .insuranceCoverageAmount)
        try c.encodeIfPresent(insuranceRenewsOn, forKey: .insuranceRenewsOn)
        try c.encodeIfPresent(insuranceRenewsYear, forKey: .insuranceRenewsYear)
        try c.encodeIfPresent(annualPropertyTax, forKey: .annualPropertyTax)
        try c.encode(hoaName, forKey: .hoaName)
        try c.encodeIfPresent(hoaAmount, forKey: .hoaAmount)
        try c.encodeIfPresent(hoaFrequency, forKey: .hoaFrequency)
        try c.encode(mortgageLender, forKey: .mortgageLender)
        try c.encodeIfPresent(mortgageMonthlyAmount, forKey: .mortgageMonthlyAmount)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }

    init(
        id: String? = nil,
        propertyId: String,
        yearBuilt: Int? = nil,
        renovatedYear: Int? = nil,
        purchasedOn: String? = nil,
        purchaseYear: Int? = nil,
        purchasePrice: Decimal? = nil,
        purchaseCurrency: String = "USD",
        lotSquareFeet: Int? = nil,
        insuranceNote: String = "",
        taxNote: String = "",
        privateNote: String = "",
        ownershipType: PrivateOwnershipType? = nil,
        ownershipEntity: String = "",
        parcelAPN: String = "",
        insuranceProvider: String = "",
        insurancePolicyNumber: String = "",
        insuranceCoverageAmount: Decimal? = nil,
        insuranceRenewsOn: String? = nil,
        insuranceRenewsYear: Int? = nil,
        annualPropertyTax: Decimal? = nil,
        hoaName: String = "",
        hoaAmount: Decimal? = nil,
        hoaFrequency: PrivateHoaFrequency? = nil,
        mortgageLender: String = "",
        mortgageMonthlyAmount: Decimal? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.propertyId = propertyId
        self.yearBuilt = yearBuilt
        self.renovatedYear = renovatedYear
        self.purchasedOn = purchasedOn
        self.purchaseYear = purchaseYear
        self.purchasePrice = purchasePrice
        self.purchaseCurrency = purchaseCurrency
        self.lotSquareFeet = lotSquareFeet
        self.insuranceNote = insuranceNote
        self.taxNote = taxNote
        self.privateNote = privateNote
        self.ownershipType = ownershipType
        self.ownershipEntity = ownershipEntity
        self.parcelAPN = parcelAPN
        self.insuranceProvider = insuranceProvider
        self.insurancePolicyNumber = insurancePolicyNumber
        self.insuranceCoverageAmount = insuranceCoverageAmount
        self.insuranceRenewsOn = insuranceRenewsOn
        self.insuranceRenewsYear = insuranceRenewsYear
        self.annualPropertyTax = annualPropertyTax
        self.hoaName = hoaName
        self.hoaAmount = hoaAmount
        self.hoaFrequency = hoaFrequency
        self.mortgageLender = mortgageLender
        self.mortgageMonthlyAmount = mortgageMonthlyAmount
        self.updatedAt = updatedAt
    }
}

enum PrivateDetailsValidationError: Error, Equatable {
    case empty, yearBuilt, renovatedYear, purchasedOn, price, currency, lot
    case ownershipEntity, parcelAPN, insuranceProvider, policyNumber, coverageAmount, insuranceRenewal
    case insurance, tax, annualTax, hoaName, hoaAmount, mortgageLender, mortgagePayment, notes

    var field: PrivateDetailField? {
        switch self {
        case .empty: nil
        case .yearBuilt: .yearBuilt
        case .renovatedYear: .renovatedYear
        case .purchasedOn: .purchasedOn
        case .price: .purchasePrice
        case .currency: .purchasePrice
        case .lot: .lotSize
        case .ownershipEntity: .ownershipEntity
        case .parcelAPN: .parcelAPN
        case .insuranceProvider: .insuranceProvider
        case .policyNumber: .insurancePolicyNumber
        case .coverageAmount: .insuranceCoverageAmount
        case .insuranceRenewal: .insuranceRenewsOn
        case .insurance: .insuranceNote
        case .tax: .taxNote
        case .annualTax: .annualPropertyTax
        case .hoaName: .hoaName
        case .hoaAmount: .hoaAmount
        case .mortgageLender: .mortgageLender
        case .mortgagePayment: .mortgageMonthlyAmount
        case .notes: .privateNote
        }
    }
}

struct PrivatePropertyDraft: Equatable {
    var yearBuilt = ""
    var renovatedYear = ""
    var purchasedOn = ""
    var purchaseYear = ""
    var purchasePrice = ""
    var purchaseCurrency = "USD"
    var lotSquareFeet = ""
    var insuranceNote = ""
    var taxNote = ""
    var privateNote = ""
    var ownershipType: PrivateOwnershipType?
    var ownershipEntity = ""
    var parcelAPN = ""
    var insuranceProvider = ""
    var insurancePolicyNumber = ""
    var insuranceCoverageAmount = ""
    var insuranceRenewsOn = ""
    var annualPropertyTax = ""
    var hoaName = ""
    var hoaAmount = ""
    var hoaFrequency: PrivateHoaFrequency?
    var mortgageLender = ""
    var mortgageMonthlyAmount = ""

    init() {}

    init(record: PropertyPrivateDetailsRecord?) {
        guard let record else { return }
        yearBuilt = record.yearBuilt.map(String.init) ?? ""
        renovatedYear = record.renovatedYear.map(String.init) ?? ""
        // purchaseYear is the sole acquisition-date editor. Keep its legacy
        // name for compatibility while allowing a full ISO date as its value.
        purchasedOn = ""
        purchaseYear = record.purchasedOn ?? record.purchaseYear.map(String.init) ?? ""
        purchasePrice = record.purchasePrice.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        purchaseCurrency = record.purchaseCurrency
        lotSquareFeet = record.lotSquareFeet.map(String.init) ?? ""
        insuranceNote = record.insuranceNote
        taxNote = record.taxNote
        privateNote = record.privateNote
        ownershipType = record.ownershipType
        ownershipEntity = record.ownershipEntity
        parcelAPN = record.parcelAPN
        insuranceProvider = record.insuranceProvider
        insurancePolicyNumber = record.insurancePolicyNumber
        insuranceCoverageAmount = Self.amountString(record.insuranceCoverageAmount)
        insuranceRenewsOn = record.insuranceRenewsOn ?? record.insuranceRenewsYear.map(String.init) ?? ""
        annualPropertyTax = Self.amountString(record.annualPropertyTax)
        hoaName = record.hoaName
        hoaAmount = Self.amountString(record.hoaAmount)
        hoaFrequency = record.hoaFrequency
        mortgageLender = record.mortgageLender
        mortgageMonthlyAmount = Self.amountString(record.mortgageMonthlyAmount)
    }

    private static func amountString(_ value: Decimal?) -> String {
        guard let value else { return "" }
        return NSDecimalNumber(decimal: value).stringValue
    }

    var validationError: PrivateDetailsValidationError? {
        if isEmpty { return .empty }
        if !yearBuilt.isEmpty {
            guard let year = Int(yearBuilt), (1800...2200).contains(year) else { return .yearBuilt }
        }
        if !renovatedYear.isEmpty {
            guard let year = Int(renovatedYear), (1800...2200).contains(year) else { return .renovatedYear }
            if let built = Int(yearBuilt), year < built { return .renovatedYear }
        }
        if !purchaseYear.isEmpty {
            guard let purchase = PropertyDate.dateParts(purchaseYear),
                  (1800...2200).contains(purchase.year) else { return .purchasedOn }
        }
        if !purchasePrice.isEmpty, !Self.validAmount(purchasePrice) { return .price }
        if purchaseCurrency.range(of: "^[A-Za-z]{3}$", options: .regularExpression) == nil { return .currency }
        if !lotSquareFeet.isEmpty {
            guard let area = Int(lotSquareFeet), (1...2_147_483_647).contains(area) else { return .lot }
        }
        guard ownershipEntity.count <= 200 else { return .ownershipEntity }
        guard parcelAPN.count <= 80 else { return .parcelAPN }
        guard insuranceProvider.count <= 160 else { return .insuranceProvider }
        guard insurancePolicyNumber.count <= 120 else { return .policyNumber }
        guard Self.validOptionalAmount(insuranceCoverageAmount) else { return .coverageAmount }
        if !insuranceRenewsOn.isEmpty {
            guard let renewal = PropertyDate.dateParts(insuranceRenewsOn),
                  (1800...2200).contains(renewal.year) else { return .insuranceRenewal }
        }
        guard Self.validOptionalAmount(annualPropertyTax) else { return .annualTax }
        guard hoaName.count <= 160 else { return .hoaName }
        guard Self.validOptionalAmount(hoaAmount) else { return .hoaAmount }
        guard mortgageLender.count <= 160 else { return .mortgageLender }
        guard Self.validOptionalAmount(mortgageMonthlyAmount) else { return .mortgagePayment }
        guard insuranceNote.count <= 4_000 else { return .insurance }
        guard taxNote.count <= 4_000 else { return .tax }
        guard privateNote.count <= 8_000 else { return .notes }
        return nil
    }

    private static func validOptionalAmount(_ text: String) -> Bool {
        text.isEmpty || validAmount(text)
    }

    private static func validAmount(_ text: String) -> Bool {
        guard let amount = PropertyMoney.decimal(text), amount >= 0,
              amount < 1_000_000_000_000 else { return false }
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        return parts.count <= 2 && (parts.count == 1 || parts[1].count <= 2)
    }

    var isEmpty: Bool {
        PrivateDetailGroup.allCases.allSatisfy { !hasContent(in: $0) }
    }

    func hasContent(in group: PrivateDetailGroup) -> Bool {
        PrivateDetailField.allCases.contains { field in
            field.group == group && hasValue(for: field)
        }
    }

    var populatedFieldCount: Int {
        // purchaseYear is the legacy alias of purchasedOn in the editor.
        PrivateDetailField.allCases.reduce(into: 0) { count, field in
            if field != .purchaseYear && hasValue(for: field) { count += 1 }
        }
    }

    var missingQuickStartGroups: [PrivateDetailGroup] {
        [.purchase, .ownership, .home, .insurance, .tax, .costs].filter { !hasContent(in: $0) }
    }

    private func hasValue(for field: PrivateDetailField) -> Bool {
        switch field {
        case .yearBuilt: Self.hasText(yearBuilt)
        case .renovatedYear: Self.hasText(renovatedYear)
        case .lotSize: Self.hasText(lotSquareFeet)
        case .purchasedOn, .purchaseYear: Self.hasText(purchasedOn) || Self.hasText(purchaseYear)
        case .purchasePrice: Self.hasText(purchasePrice)
        case .ownershipType: ownershipType != nil
        case .ownershipEntity: Self.hasText(ownershipEntity)
        case .parcelAPN: Self.hasText(parcelAPN)
        case .insuranceProvider: Self.hasText(insuranceProvider)
        case .insurancePolicyNumber: Self.hasText(insurancePolicyNumber)
        case .insuranceCoverageAmount: Self.hasText(insuranceCoverageAmount)
        case .insuranceRenewsOn: Self.hasText(insuranceRenewsOn)
        case .insuranceNote: Self.hasText(insuranceNote)
        case .annualPropertyTax: Self.hasText(annualPropertyTax)
        case .taxNote: Self.hasText(taxNote)
        case .hoaName: Self.hasText(hoaName)
        case .hoaAmount: Self.hasText(hoaAmount)
        case .hoaFrequency: hoaFrequency != nil
        case .mortgageLender: Self.hasText(mortgageLender)
        case .mortgageMonthlyAmount: Self.hasText(mortgageMonthlyAmount)
        case .privateNote: Self.hasText(privateNote)
        }
    }

    private static func hasText(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    func decimal(_ text: String) -> Decimal? {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : PropertyMoney.decimal(text)
    }

    func int(_ text: String) -> Int? {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : Int(text)
    }
}

@MainActor
final class PrivateDetailsViewModel: ObservableObject {
    enum Mode: Equatable {
        case viewing, editing
    }

    enum Operation: Equatable {
        case load, save, delete
    }

    @Published private(set) var record: PropertyPrivateDetailsRecord?
    @Published private(set) var mode: Mode = .viewing
    @Published private(set) var hasLoaded = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var isDeleting = false
    @Published private(set) var failedOperation: Operation?
    @Published private(set) var error: PropertyWorkbenchError?
    @Published private(set) var didSave = false
    @Published private(set) var didDelete = false
    @Published var draft = PrivatePropertyDraft()

    let propertyID: String
    private let service: PropertyV2DataServicing
    private let tokenProvider: () async throws -> String
    private var loadedDraft = PrivatePropertyDraft()

    init(propertyID: String, service: PropertyV2DataServicing, tokenProvider: @escaping () async throws -> String) {
        self.propertyID = propertyID
        self.service = service
        self.tokenProvider = tokenProvider
    }

    var isBusy: Bool { isSaving || isDeleting }
    var isDirty: Bool { mode == .editing && draft != loadedDraft }
    var hasSavedRecord: Bool { record != nil }
    var showsEmptyState: Bool { !isLoading && record == nil && draft.isEmpty }

    func load(force: Bool = false) async {
        guard !isLoading, force || !hasLoaded else { return }
        isLoading = true
        error = nil
        failedOperation = nil
        didSave = false
        didDelete = false
        defer { isLoading = false }
        do {
            let token = try await tokenProvider()
            let rows = try await service.loadPrivateDetails(propertyID: propertyID, accessToken: token)
            if let rows, rows.propertyId != propertyID { throw PropertyWorkbenchError.scope }
            record = rows
            resetDraft(from: rows)
            mode = .viewing
            hasLoaded = true
        } catch {
            self.error = PropertyWorkbenchError(error)
            failedOperation = .load
        }
    }

    func startEditing() {
        guard !isBusy, hasLoaded else { return }
        error = nil
        failedOperation = nil
        didSave = false
        didDelete = false
        draft = PrivatePropertyDraft(record: record)
        loadedDraft = draft
        mode = .editing
    }

    func cancelEditing() {
        guard !isSaving, !isDeleting else { return }
        draft = loadedDraft
        error = nil
        failedOperation = nil
        didSave = false
        didDelete = false
        mode = .viewing
    }

    func draftDidChange() {
        guard mode == .editing else { return }
        if let current = error, case .invalidPrivateDetails = current { error = nil }
        if failedOperation == .save { failedOperation = nil }
    }

    @discardableResult
    func save() async -> Bool {
        guard hasLoaded, !isBusy else { return false }
        error = nil
        failedOperation = nil
        didSave = false
        didDelete = false
        if let invalid = draft.validationError {
            error = .invalidPrivateDetails(invalid)
            return false
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let token = try await tokenProvider()
            let saved = try await service.savePrivateDetails(draft, propertyID: propertyID, accessToken: token)
            guard saved.propertyId == propertyID else { throw PropertyWorkbenchError.scope }
            record = saved
            resetDraft(from: saved)
            mode = .viewing
            didSave = true
            NotificationCenter.default.post(name: .propertyServiceDataDidChange, object: nil)
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            failedOperation = .save
            return false
        }
    }

    @discardableResult
    func delete() async -> Bool {
        guard !isBusy, let record else { return false }
        isDeleting = true
        error = nil
        failedOperation = nil
        didSave = false
        didDelete = false
        defer { isDeleting = false }
        do {
            let token = try await tokenProvider()
            try await service.deletePrivateDetails(record, accessToken: token)
            self.record = nil
            resetDraft(from: nil)
            mode = .viewing
            didDelete = true
            NotificationCenter.default.post(name: .propertyServiceDataDidChange, object: nil)
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            failedOperation = .delete
            return false
        }
    }

    func clearMessages() {
        error = nil
        didSave = false
        didDelete = false
    }

    private func resetDraft(from record: PropertyPrivateDetailsRecord?) {
        let next = PrivatePropertyDraft(record: record)
        draft = next
        loadedDraft = next
    }
}

// MARK: - Property assets

enum AssetCategory: String, Codable, CaseIterable, Identifiable {
    case appliance, hvac, waterHeater = "water_heater", roof, electrical, plumbing
    case smokeDetector = "smoke_detector", security, furniture, other

    var id: String { rawValue }
}

struct PropertyAssetRecord: Codable, Equatable, Identifiable {
    let id: String
    let propertyId: String
    let unitId: String?
    var category: String
    var brand: String
    var model: String
    var serialNumber: String
    var installedOn: String?
    var installedYear: Int? = nil
    var purchasedOn: String?
    var purchasedYear: Int? = nil
    var purchasePrice: Decimal?
    var purchaseCurrency: String
    var supplierName: String
    var supplierPhone: String
    var supplierWebsite: String
    var warrantyStartsOn: String?
    var warrantyStartsYear: Int? = nil
    var warrantyEndsOn: String?
    var warrantyEndsYear: Int? = nil
    var supportPhone: String
    var supportWebsite: String
    var notes: String
    var archivedAt: String?
    let createdAt: String?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case unitId = "unit_id"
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
        case archivedAt = "archived_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    var isArchived: Bool { archivedAt != nil }
    var categoryValue: AssetCategory { AssetCategory(rawValue: category) ?? .other }
}

enum AssetValidationError: Error, Equatable {
    case scope, category, brand, model, serial, supplierName, supplierPhone, supplierWebsite
    case supportPhone, supportWebsite, notes, installedDate, purchasedDate
    case warrantyStart, warrantyEnd, warrantyOrder, price, currency
}

struct AssetDraft: Equatable {
    /// nil = explicitly property/public ownership. A non-nil blank or malformed
    /// value is rejected; it is never normalized into a wildcard or default unit.
    var unitID: String?
    var category: AssetCategory = .appliance
    var brand = ""
    var model = ""
    var serialNumber = ""
    var installedOn = ""
    var purchasedOn = ""
    var purchasePrice = ""
    var purchaseCurrency = "USD"
    var supplierName = ""
    var supplierPhone = ""
    var supplierWebsite = ""
    var warrantyStartsOn = ""
    var warrantyEndsOn = ""
    var supportPhone = ""
    var supportWebsite = ""
    var notes = ""

    init(unitID: String? = nil) { self.unitID = unitID }

    init(asset: PropertyAssetRecord) {
        unitID = asset.unitId
        category = asset.categoryValue
        brand = asset.brand
        model = asset.model
        serialNumber = asset.serialNumber
        installedOn = asset.installedOn ?? asset.installedYear.map(String.init) ?? ""
        purchasedOn = asset.purchasedOn ?? asset.purchasedYear.map(String.init) ?? ""
        purchasePrice = asset.purchasePrice.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        purchaseCurrency = asset.purchaseCurrency
        supplierName = asset.supplierName
        supplierPhone = asset.supplierPhone
        supplierWebsite = asset.supplierWebsite
        warrantyStartsOn = asset.warrantyStartsOn ?? asset.warrantyStartsYear.map(String.init) ?? ""
        warrantyEndsOn = asset.warrantyEndsOn ?? asset.warrantyEndsYear.map(String.init) ?? ""
        supportPhone = asset.supportPhone
        supportWebsite = asset.supportWebsite
        notes = asset.notes
    }

    var validationError: AssetValidationError? {
        if let unitID {
            guard UUID(uuidString: unitID) != nil else { return .scope }
        }
        guard AssetCategory(rawValue: category.rawValue) != nil else { return .category }
        guard brand.count <= 120 else { return .brand }
        guard model.count <= 160 else { return .model }
        guard serialNumber.count <= 160 else { return .serial }
        guard supplierName.count <= 160 else { return .supplierName }
        guard Self.validPhone(supplierPhone) else { return .supplierPhone }
        guard Self.validWebsiteText(supplierWebsite) else { return .supplierWebsite }
        guard Self.validPhone(supportPhone) else { return .supportPhone }
        guard Self.validWebsiteText(supportWebsite) else { return .supportWebsite }
        guard notes.count <= 8_000 else { return .notes }
        if !installedOn.isEmpty {
            guard let date = PropertyDate.dateParts(installedOn),
                  (1800...2200).contains(date.year) else { return .installedDate }
        }
        if !purchasedOn.isEmpty {
            guard let date = PropertyDate.dateParts(purchasedOn),
                  (1800...2200).contains(date.year) else { return .purchasedDate }
        }
        let start = warrantyStartsOn.isEmpty ? nil : PropertyDate.dateParts(warrantyStartsOn)
        let end = warrantyEndsOn.isEmpty ? nil : PropertyDate.dateParts(warrantyEndsOn)
        if !warrantyStartsOn.isEmpty,
           start == nil || !(1800...2200).contains(start!.year) { return .warrantyStart }
        if !warrantyEndsOn.isEmpty,
           end == nil || !(1800...2200).contains(end!.year) { return .warrantyEnd }
        if let start, let end, end.year < start.year
            || (end.year == start.year && end.date != nil && start.date != nil && end.date! < start.date!) {
            return .warrantyOrder
        }
        if !purchasePrice.isEmpty, PropertyMoney.decimal(purchasePrice) == nil { return .price }
        if purchaseCurrency.range(of: "^[A-Za-z]{3}$", options: .regularExpression) == nil { return .currency }
        return nil
    }

    static func validPhone(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        guard trimmed.count <= 40,
              trimmed.range(of: "^[0-9+() .-]+$", options: .regularExpression) != nil else { return false }
        let digits = trimmed.filter(\.isNumber)
        return (3...15).contains(digits.count)
    }

    /// Contact website text is intentionally free-form. Do not block saving a
    /// manufacturer or vendor page because the user omitted a URL scheme.
    static func validWebsiteText(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).count <= 500
    }

    static func openableWebsiteURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 500 else { return nil }
        let candidate: String
        if trimmed.contains("://") {
            candidate = trimmed
        } else {
            candidate = "https://" + trimmed
        }
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else { return nil }
        return components.url
    }
}

enum PropertyDate {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    static func isValid(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil,
              let date = formatter.date(from: trimmed) else { return false }
        return formatter.string(from: date) == trimmed
    }

    /// Acquisition dates may be known only by year. Full dates are normalized
    /// to ISO; a year-only value deliberately has no fabricated month/day.
    static func dateParts(_ value: String) -> (year: Int, date: String?)? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: "^[0-9]{4}$", options: .regularExpression) != nil,
           let year = Int(trimmed) {
            return (year, nil)
        }
        let rawParts = trimmed.split(separator: /[-\/]/, omittingEmptySubsequences: false)
        guard rawParts.count == 3,
              rawParts[0].count == 4,
              let month = Int(rawParts[1]), (1...12).contains(month),
              let day = Int(rawParts[2]), (1...31).contains(day) else { return nil }
        let normalized = String(rawParts[0]) + "-" + String(format: "%02d", month) + "-" + String(format: "%02d", day)
        guard isValid(normalized), let year = Int(rawParts[0]) else { return nil }
        return (year, normalized)
    }

    static func todayISO(now: Date = Date()) -> String {
        formatter.string(from: now)
    }

    static func date(from iso: String) -> Date? {
        guard isValid(iso) else { return nil }
        return formatter.date(from: iso)
    }

    static func iso(from date: Date) -> String {
        formatter.string(from: date)
    }

    static func display(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.range(of: "^[0-9]{4}$", options: .regularExpression) != nil { return value }
        let normalized = value.replacingOccurrences(of: "/", with: "-")
        guard isValid(normalized), let date = formatter.date(from: normalized) else { return nil }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

enum PropertyMoney {
    static func decimal(_ value: String) -> Decimal? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: "^[0-9]{1,12}(\\.[0-9]{1,2})?$", options: .regularExpression) != nil,
              let result = Decimal(string: trimmed), result >= 0 else { return nil }
        return result
    }
}

enum AssetWarrantyState: Equatable {
    case none, active, upcoming, expired, openEnded, uncertain

    var tone: HPBadgeTone {
        switch self {
        case .active: .success
        case .upcoming: .info
        case .expired: .warning
        case .uncertain: .warning
        case .openEnded: .neutral
        case .none: .neutral
        }
    }
}

enum AssetFormatting {
    static func warrantyState(_ asset: PropertyAssetRecord, now: Date = Date()) -> AssetWarrantyState {
        let startInput = asset.warrantyStartsOn ?? asset.warrantyStartsYear.map(String.init)
        let endInput = asset.warrantyEndsOn ?? asset.warrantyEndsYear.map(String.init)
        let start = startInput.flatMap(PropertyDate.dateParts)
        let end = endInput.flatMap(PropertyDate.dateParts)
        guard start != nil || end != nil else { return .none }
        let today = PropertyDate.todayISO(now: now)
        let currentYear = Int(today.prefix(4))
        if let start {
            if start.year > currentYear! || (start.date.map { today < $0 } ?? false) { return .upcoming }
        }
        if let end {
            if end.year < currentYear! || (end.date.map { today > $0 } ?? false) { return .expired }
        }
        // A year alone cannot settle a boundary in the current calendar year.
        if start?.date == nil, start?.year == currentYear { return .uncertain }
        if end?.date == nil, end?.year == currentYear { return .uncertain }
        if end == nil, start != nil { return .openEnded }
        return .active
    }

    static func price(_ asset: PropertyAssetRecord) -> String? {
        guard let price = asset.purchasePrice else { return nil }
        let amount = NSDecimalNumber(decimal: price).stringValue
        return amount + " " + asset.purchaseCurrency
    }

    static func dialURL(_ phone: String) -> URL? {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AssetDraft.validPhone(trimmed) else { return nil }
        let plus = trimmed.hasPrefix("+") ? "+" : ""
        let digits = trimmed.filter(\.isNumber)
        return URL(string: "tel:\(plus)\(digits)")
    }
}
