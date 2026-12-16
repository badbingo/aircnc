import Foundation

/// Stable category values for the household-service roster. The database also
/// accepts other non-empty values so future categories need not break decoding.
enum HouseholdServiceCategory: String, Codable, CaseIterable, Identifiable {
    case cleaning
    case landscaping
    case pool
    case pestControl = "pest_control"
    case hvac
    case plumbing
    case electrical
    case appliance
    case handyman
    case childcare
    case other

    var id: String { rawValue }
}

/// 1 means Monday ... 7 means Sunday. Values intentionally follow ISO-8601.
enum HouseholdWeekday {
    static let validRange = 1...7

    static func symbols(locale: Locale = .current, short: Bool = false) -> [Int: String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let source = short ? calendar.shortWeekdaySymbols : calendar.weekdaySymbols
        guard source.count == 7 else { return [:] }
        var result: [Int: String] = [:]
        for weekday in validRange {
            // Calendar weekday numbering is Sunday=1; ISO Monday=1 maps to 2.
            let calendarIndex = weekday % 7
            result[weekday] = source[calendarIndex]
        }
        return result
    }
}

struct HouseholdServiceProvider: Codable, Equatable, Identifiable {
    let id: String
    let propertyId: String
    var unitId: String?
    var displayName: String
    var category: String
    var contactName: String?
    var contactPhone: String?
    var contactEmail: String?
    var weekdays: [Int]
    var monthlyCount: Int?
    var serviceDetails: String
    var notes: String
    var archivedAt: String?
    let createdBy: String?
    let createdAt: String?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, category, weekdays, notes
        case propertyId = "property_id"
        case unitId = "unit_id"
        case displayName = "display_name"
        case contactName = "contact_name"
        case contactPhone = "contact_phone"
        case contactEmail = "contact_email"
        case monthlyCount = "monthly_count"
        case serviceDetails = "service_details"
        case archivedAt = "archived_at"
        case createdBy = "created_by"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(
        id: String,
        propertyId: String,
        unitId: String? = nil,
        displayName: String,
        category: String = HouseholdServiceCategory.other.rawValue,
        contactName: String? = nil,
        contactPhone: String? = nil,
        contactEmail: String? = nil,
        weekdays: [Int] = [],
        monthlyCount: Int? = nil,
        serviceDetails: String = "",
        notes: String = "",
        archivedAt: String? = nil,
        createdBy: String? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.propertyId = propertyId
        self.unitId = unitId
        self.displayName = displayName
        self.category = category
        self.contactName = contactName
        self.contactPhone = contactPhone
        self.contactEmail = contactEmail
        self.weekdays = weekdays
        self.monthlyCount = monthlyCount
        self.serviceDetails = serviceDetails
        self.notes = notes
        self.archivedAt = archivedAt
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        propertyId = try c.decode(String.self, forKey: .propertyId)
        unitId = try c.decodeIfPresent(String.self, forKey: .unitId)
        displayName = try c.decode(String.self, forKey: .displayName)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? HouseholdServiceCategory.other.rawValue
        contactName = try c.decodeIfPresent(String.self, forKey: .contactName)
        contactPhone = try c.decodeIfPresent(String.self, forKey: .contactPhone)
        contactEmail = try c.decodeIfPresent(String.self, forKey: .contactEmail)
        weekdays = try c.decodeIfPresent([Int].self, forKey: .weekdays) ?? []
        monthlyCount = try c.decodeIfPresent(Int.self, forKey: .monthlyCount)
        serviceDetails = try c.decodeIfPresent(String.self, forKey: .serviceDetails) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        archivedAt = try c.decodeIfPresent(String.self, forKey: .archivedAt)
        createdBy = try c.decodeIfPresent(String.self, forKey: .createdBy)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    var isArchived: Bool { archivedAt != nil }
    var servesEntireProperty: Bool { unitId == nil }
    var categoryValue: HouseholdServiceCategory {
        HouseholdServiceCategory(rawValue: category) ?? .other
    }

    var scheduledWeekdays: [Int] {
        Set(weekdays).filter { HouseholdWeekday.validRange.contains($0) }.sorted()
    }

    var hasWeeklySchedule: Bool { !scheduledWeekdays.isEmpty }
    var hasMonthlySchedule: Bool { monthlyCount != nil }
    var hasFrequency: Bool { hasWeeklySchedule || hasMonthlySchedule }

    /// View layer supplies the surrounding Copy format; this only returns
    /// OS-localized weekday labels in ISO weekday order.
    func localizedWeekdayNames(locale: Locale = .current, short: Bool = false) -> [String] {
        let symbols = HouseholdWeekday.symbols(locale: locale, short: short)
        return scheduledWeekdays.compactMap { symbols[$0] }
    }

    var trimmedContactPhone: String? {
        contactPhone?.trimmingCharacters(in: .whitespacesAndNewlines).householdNilIfEmpty
    }

    var trimmedContactEmail: String? {
        contactEmail?.trimmingCharacters(in: .whitespacesAndNewlines).householdNilIfEmpty
    }

    var phoneURL: URL? {
        guard let phone = trimmedContactPhone, phone.count <= 40 else { return nil }
        let digits = phone.filter(\.isNumber)
        guard (3...15).contains(digits.count),
              phone.range(of: "^[0-9+() .-]+$", options: .regularExpression) != nil else { return nil }
        let prefix = phone.hasPrefix("+") ? "+" : ""
        return URL(string: "tel:\(prefix)\(digits)")
    }

    var emailURL: URL? {
        guard let email = trimmedContactEmail, email.count <= 254,
              email.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = email
        return components.url
    }
}

enum HouseholdServiceValidationError: Error, Equatable {
    case emptyName, nameTooLong, categoryTooLong
    case contactNameTooLong, contactPhoneTooLong, invalidPhone, contactEmailTooLong, invalidEmail
    case serviceDetailsTooLong, notesTooLong
    case invalidWeekday, invalidMonthlyCount, frequencyRequired, invalidUnitScope
}

struct HouseholdServiceDraft: Equatable {
    var unitID: String?
    var displayName: String
    var category: String
    var contactName: String?
    var contactPhone: String?
    var contactEmail: String?
    var weekdays: [Int]
    var monthlyCount: Int?
    var serviceDetails: String
    var notes: String

    init(
        unitID: String? = nil,
        displayName: String = "",
        category: String = HouseholdServiceCategory.other.rawValue,
        contactName: String? = nil,
        contactPhone: String? = nil,
        contactEmail: String? = nil,
        weekdays: [Int] = [],
        monthlyCount: Int? = nil,
        serviceDetails: String = "",
        notes: String = ""
    ) {
        self.unitID = unitID
        self.displayName = displayName
        self.category = category
        self.contactName = contactName
        self.contactPhone = contactPhone
        self.contactEmail = contactEmail
        self.weekdays = weekdays
        self.monthlyCount = monthlyCount
        self.serviceDetails = serviceDetails
        self.notes = notes
    }

    init(provider: HouseholdServiceProvider) {
        unitID = provider.unitId
        displayName = provider.displayName
        category = provider.category
        contactName = provider.contactName
        contactPhone = provider.contactPhone
        contactEmail = provider.contactEmail
        weekdays = provider.weekdays
        monthlyCount = provider.monthlyCount
        serviceDetails = provider.serviceDetails
        notes = provider.notes
    }

    /// Returns a trimmed, normalized copy. Duplicate weekday selections are
    /// idempotent; at least one weekly day or a monthly count is required.
    func validated() throws -> HouseholdServiceDraft {
        var result = self
        result.unitID = try HouseholdServiceDraft.optionalUUID(unitID, error: .invalidUnitScope)
        result.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        result.category = category.trimmingCharacters(in: .whitespacesAndNewlines)
        result.contactName = try Self.optionalTrimmed(contactName, maximum: 120, error: .contactNameTooLong)
        result.contactPhone = try Self.optionalTrimmed(contactPhone, maximum: 40, error: .contactPhoneTooLong)
        result.contactEmail = try Self.optionalTrimmed(contactEmail, maximum: 254, error: .contactEmailTooLong)
        result.serviceDetails = serviceDetails.trimmingCharacters(in: .whitespacesAndNewlines)
        result.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !result.displayName.isEmpty else { throw HouseholdServiceValidationError.emptyName }
        guard result.displayName.count <= 160 else { throw HouseholdServiceValidationError.nameTooLong }
        guard (1...60).contains(result.category.count) else { throw HouseholdServiceValidationError.categoryTooLong }
        guard result.serviceDetails.count <= 4_000 else { throw HouseholdServiceValidationError.serviceDetailsTooLong }
        guard result.notes.count <= 4_000 else { throw HouseholdServiceValidationError.notesTooLong }
        if let phone = result.contactPhone {
            let digits = phone.filter(\.isNumber)
            guard (3...15).contains(digits.count),
                  phone.range(of: "^[0-9+() .-]+$", options: .regularExpression) != nil else {
                throw HouseholdServiceValidationError.invalidPhone
            }
        }
        if let email = result.contactEmail,
           email.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) == nil {
            throw HouseholdServiceValidationError.invalidEmail
        }
        guard weekdays.allSatisfy({ HouseholdWeekday.validRange.contains($0) }) else {
            throw HouseholdServiceValidationError.invalidWeekday
        }
        result.weekdays = Array(Set(weekdays)).sorted()
        if let monthlyCount {
            guard (1...31).contains(monthlyCount) else {
                throw HouseholdServiceValidationError.invalidMonthlyCount
            }
        }
        guard !result.weekdays.isEmpty || result.monthlyCount != nil else {
            throw HouseholdServiceValidationError.frequencyRequired
        }
        return result
    }

    private static func optionalTrimmed(
        _ value: String?, maximum: Int, error: HouseholdServiceValidationError
    ) throws -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= maximum else { throw error }
        return trimmed.householdNilIfEmpty
    }

    private static func optionalUUID(_ value: String?, error: HouseholdServiceValidationError) throws -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines).householdNilIfEmpty else {
            return nil
        }
        guard UUID(uuidString: value) != nil else { throw error }
        return value.lowercased()
    }
}

private extension String {
    var householdNilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
