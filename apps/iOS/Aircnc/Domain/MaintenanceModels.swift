import Foundation

enum MaintenanceCategory: String, CaseIterable, Codable, Identifiable {
    case plumbing
    case electrical
    case heatingCooling = "heating_cooling"
    case appliance
    case lockSecurity = "lock_security"
    case waterLeak = "water_leak"
    case pest
    case other

    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .plumbing: MKey.categoryPlumbing
        case .electrical: MKey.categoryElectrical
        case .heatingCooling: MKey.categoryHVAC
        case .appliance: MKey.categoryAppliance
        case .lockSecurity: MKey.categoryLock
        case .waterLeak: MKey.categoryLeak
        case .pest: MKey.categoryPest
        case .other: MKey.categoryOther
        }
    }

    var icon: String {
        switch self {
        case .plumbing: "wrench.adjustable.fill"
        case .electrical: "bolt.fill"
        case .heatingCooling: "thermometer.medium"
        case .appliance: "washer.fill"
        case .lockSecurity: "lock.shield.fill"
        case .waterLeak: "drop.fill"
        case .pest: "ladybug.fill"
        case .other: "ellipsis.circle.fill"
        }
    }
}

enum MaintenanceUrgency: String, CaseIterable, Codable, Identifiable {
    case routine
    case urgent
    case emergency

    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .routine: MKey.urgencyRoutine
        case .urgent: MKey.urgencyUrgent
        case .emergency: MKey.urgencyEmergency
        }
    }

    var detailKey: String {
        switch self {
        case .routine: MKey.urgencyRoutineDetail
        case .urgent: MKey.urgencyUrgentDetail
        case .emergency: MKey.urgencyEmergencyDetail
        }
    }

    var tone: HPBadgeTone {
        switch self {
        case .routine: .neutral
        case .urgent: .warning
        case .emergency: .danger

        }
    }
}

enum MaintenanceStatus: String, Codable {
    case submitted
    case inProgress = "in_progress"
    case resolved
    case closed
    case reopened
    case cancelled

    var titleKey: String {
        switch self {
        case .submitted: MKey.statusSubmitted
        case .inProgress: MKey.statusInProgress
        case .resolved: MKey.statusResolved
        case .closed: MKey.statusClosed
        case .reopened: MKey.statusReopened
        case .cancelled: MKey.statusCancelled
        }
    }

    var tone: HPBadgeTone {
        switch self {
        case .submitted: .info
        case .inProgress: .warning
        case .resolved: .success
        case .closed: .neutral
        case .reopened: .danger
        case .cancelled: .neutral
        }
    }

    var canAcknowledge: Bool { self == .submitted || self == .reopened }
    var canResolve: Bool { self == .inProgress }
    var canClose: Bool { self == .resolved }
    var canReopen: Bool { self == .resolved || self == .closed }
    var canCancel: Bool { self == .submitted || self == .reopened || self == .inProgress }
}

enum MaintenanceAction: String, Codable, Hashable {
    case comment
    case acknowledge
    case resolve
    case close
    case reopen
    case cancel
}

enum MaintenanceEventType: String, Codable {
    case submitted
    case comment
    case acknowledge
    case resolve
    case close
    case reopen
    case cancel

    var titleKey: String {
        switch self {
        case .submitted: MKey.eventSubmitted
        case .comment: MKey.eventComment
        case .acknowledge: MKey.eventAcknowledged
        case .resolve: MKey.eventResolved
        case .close: MKey.eventClosed
        case .reopen: MKey.eventReopened
        case .cancel: MKey.eventCancelled
        }
    }

    var icon: String {
        switch self {
        case .submitted: "paperplane.fill"
        case .comment: "bubble.left.fill"
        case .acknowledge: "hammer.fill"
        case .resolve: "checkmark.circle.fill"
        case .close: "archivebox.fill"
        case .reopen: "arrow.uturn.backward.circle.fill"
        case .cancel: "xmark.circle.fill"
        }
    }
}

struct MaintenanceProperty: Codable, Equatable {
    let id: String
    let name: String
}

struct MaintenanceUnit: Codable, Equatable {
    let id: String
    let name: String
}

struct MaintenanceAttachment: Codable, Equatable, Identifiable {
    let id: String
    let mimeType: String
    let sizeBytes: Int?
    let kind: String
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, kind
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case createdAt = "created_at"
    }

    init(id: String, mimeType: String, sizeBytes: Int? = nil, kind: String = "photo", createdAt: String? = nil) {
        self.id = id
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.kind = kind
        self.createdAt = createdAt
    }

    var isImage: Bool { mimeType.hasPrefix("image/") }
    var isPDF: Bool { mimeType == "application/pdf" }
    var isCompletion: Bool { kind == "completion" }
    var isInvoice: Bool { kind == "invoice" }
}

struct MaintenanceEvent: Codable, Equatable, Identifiable {
    let id: String
    let actorId: String?
    let actorName: String?
    let eventType: String
    let fromStatus: String?
    let toStatus: String?
    let body: String
    let createdAt: String
    let attachments: [MaintenanceAttachment]

    enum CodingKeys: String, CodingKey {
        case id, body, attachments
        case actorId = "actor_id"
        case actorName = "actor_name"
        case eventType = "event_type"
        case fromStatus = "from_status"
        case toStatus = "to_status"
        case createdAt = "created_at"
    }

    init(
        id: String,
        actorId: String? = nil,
        actorName: String? = nil,
        eventType: String,
        fromStatus: String? = nil,
        toStatus: String? = nil,
        body: String = "",
        createdAt: String,
        attachments: [MaintenanceAttachment] = []
    ) {
        self.id = id
        self.actorId = actorId
        self.actorName = actorName
        self.eventType = eventType
        self.fromStatus = fromStatus
        self.toStatus = toStatus
        self.body = body
        self.createdAt = createdAt
        self.attachments = attachments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        actorId = try c.decodeIfPresent(String.self, forKey: .actorId)
        actorName = try c.decodeIfPresent(String.self, forKey: .actorName)
        eventType = try c.decode(String.self, forKey: .eventType)
        fromStatus = try c.decodeIfPresent(String.self, forKey: .fromStatus)
        toStatus = try c.decodeIfPresent(String.self, forKey: .toStatus)
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        attachments = try c.decodeIfPresent([MaintenanceAttachment].self, forKey: .attachments) ?? []
    }

    var type: MaintenanceEventType? { MaintenanceEventType(rawValue: eventType) }
    var action: MaintenanceAction? {
        switch eventType {
        case "acknowledge": .acknowledge
        case "resolve": .resolve
        case "close": .close
        case "reopen": .reopen
        case "cancel": .cancel
        case "comment": .comment
        default: nil
        }
    }
}

struct MaintenanceRequest: Codable, Equatable, Identifiable {
    let id: String
    let reference: String
    let category: String
    let urgency: String
    let description: String
    let accessWindow: String?
    let status: String
    let createdBy: String?
    let createdAt: String
    let updatedAt: String?
    let lastEventAt: String?
    let tenancyId: String?
    let unitId: String?
    let propertyId: String
    let canWrite: Bool?
    let viewerRole: String
    let property: MaintenanceProperty
    let unit: MaintenanceUnit?
    let events: [MaintenanceEvent]?
    let photoCount: Int?
    let eventCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, reference, category, urgency, description, status, property, unit, events
        case accessWindow = "access_window"
        case createdBy = "created_by"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastEventAt = "last_event_at"
        case tenancyId = "tenancy_id"
        case unitId = "unit_id"
        case propertyId = "property_id"
        case canWrite = "can_write"
        case viewerRole = "viewer_role"
        case photoCount = "photo_count"
        case eventCount = "event_count"
    }

    var categoryValue: MaintenanceCategory? { MaintenanceCategory(rawValue: category) }
    var urgencyValue: MaintenanceUrgency { MaintenanceUrgency(rawValue: urgency) ?? .routine }
    var statusValue: MaintenanceStatus? { MaintenanceStatus(rawValue: status) }
    var isLandlord: Bool { viewerRole == "landlord" }
    var writable: Bool { canWrite ?? true }
    var timeline: [MaintenanceEvent] { events ?? [] }
    var allAttachments: [MaintenanceAttachment] {
        timeline.flatMap(\.attachments)
    }

    func belongs(to context: MaintenanceContext) -> Bool {
        guard let propertyId = propertyId.nilIfEmpty,
              propertyId == context.propertyId,
              unitId?.nilIfEmpty == context.unitId else { return false }
        if context.isLandlord {
            // Landlords intentionally retain read-only history for ended
            // tenancies of the selected property/unit. RPC authorization remains
            // authoritative for every row.
            return true
        }
        // Rows created through a tenancy remain visible only in that exact active
        // tenancy context. NULL-tenancy landlord/public rows belong to anyone
        // with the same active property/unit membership; the RPC re-checks that
        // relationship and never treats a NULL unit as a wildcard.
        if let tenancyId = tenancyId?.nilIfEmpty {
            return context.tenancyId != nil && tenancyId == context.tenancyId
        }
        return context.isLandlord || context.tenancyId != nil || context.allowsTenantWithoutTenancy
    }

    func belongs(toListScope scope: MaintenanceScope) -> Bool {
        guard let propertyID = propertyId.nilIfEmpty else { return false }
        switch scope {
        case .allProperties:
            return true
        case let .property(expectedPropertyID):
            return propertyID == expectedPropertyID.nilIfEmpty
        case let .publicArea(expectedPropertyID):
            return propertyID == expectedPropertyID.nilIfEmpty && unitId?.nilIfEmpty == nil
        case let .unit(context):
            return propertyID == context.propertyId
                && unitId?.nilIfEmpty == context.unitId
        }
    }
}

/// Explicit RPC list scope. `unit` is NULL-safe: a nil unit means property-level
/// rows only, not every unit. `accessible` leaves property/unit filtering to
/// the caller's authorized memberships.
enum MaintenanceListScope: String, Encodable, Equatable {
    case propertyAll = "property_all"
    case publicArea = "public"
    case unit
    case accessible
}

enum MaintenancePropertyScopeReload: Equatable {
    case ready(MaintenanceScope)
    case unavailable
}

struct MaintenanceContext: Equatable {
    let propertyId: String
    let unitId: String?
    /// Tenant contexts always carry their current active tenancy. Landlord and
    /// property-level public tenant rows may legitimately have no tenancy ID.
    let tenancyId: String?
    let isLandlord: Bool
    let canWrite: Bool
    /// Only a fetched NULL-tenancy request may opt into text comments without a
    /// tenancy ID. Submission still requires a real landlord/tenancy context.
    var allowsTenantWithoutTenancy: Bool

    init?(membership: Membership) {
        guard membership.status == "active",
              let propertyID = membership.propertyId.nilIfEmpty else { return nil }
        let tenancyID = membership.tenancyId?.nilIfEmpty
        if membership.appRole == .tenant, tenancyID == nil { return nil }
        propertyId = propertyID
        unitId = membership.unitId.nilIfEmpty
        tenancyId = tenancyID
        isLandlord = membership.appRole == .landlord
        canWrite = true
        allowsTenantWithoutTenancy = false
    }

    init(propertyId: String, unitId: String?, tenancyId: String?, isLandlord: Bool, canWrite: Bool = true) {
        self.propertyId = propertyId.nilIfEmpty ?? propertyId
        self.unitId = unitId?.nilIfEmpty
        self.tenancyId = tenancyId?.nilIfEmpty
        self.isLandlord = isLandlord
        self.canWrite = canWrite
        allowsTenantWithoutTenancy = false
    }

    /// Detail-only context for a fetched NULL-tenancy public request. List and
    /// submission contexts never enable this flag just because unitID is nil.
    init(
        request: MaintenanceRequest,
        isLandlord: Bool,
        allowsTenantWithoutTenancy: Bool = false
    ) {
        propertyId = request.propertyId
        unitId = request.unitId
        tenancyId = request.tenancyId?.nilIfEmpty
        self.isLandlord = isLandlord
        canWrite = true
        self.allowsTenantWithoutTenancy = allowsTenantWithoutTenancy
    }

    var scopeKey: String { "\(propertyId):\(unitId ?? "-"):\(tenancyId ?? "-"):\(isLandlord)" }
    var submissionTenancyId: String? { isLandlord ? nil : tenancyId }
    var isPropertyScope: Bool { unitId == nil }
}

/// A list-only navigation scope. Unit scopes retain the tenancy and write
/// semantics of `MaintenanceContext`; property/all scopes are landlord-wide.
enum MaintenanceScope: Equatable {
    case allProperties
    /// All authorized rows of one property, including unit_id NULL public rows.
    case property(propertyId: String)
    /// Explicit public/property-level rows only (unit_id IS NULL).
    case publicArea(propertyId: String)
    case unit(MaintenanceContext)

    /// Source-compatible initializer. Unit arrays are intentionally irrelevant:
    /// one property_all RPC replaces per-unit fan-out and never requires units.
    init?(propertyId: String, unitIds: [String]? = nil) {
        guard let propertyId = propertyId.nilIfEmpty else { return nil }
        self = .property(propertyId: propertyId)
    }

    var normalized: MaintenanceScope {
        switch self {
        case .allProperties:
            return .allProperties
        case let .property(propertyId):
            guard let propertyID = propertyId.nilIfEmpty else { return self }
            return .property(propertyId: propertyID)
        case let .publicArea(propertyId):
            guard let propertyID = propertyId.nilIfEmpty else { return self }
            return .publicArea(propertyId: propertyID)
        case let .unit(context):
            return .unit(context)
        }
    }

    var scopeKey: String {
        switch self {
        case .allProperties:
            return "all-properties"
        case let .property(propertyId):
            return "property-all:\(propertyId)"
        case let .publicArea(propertyId):
            return "property-public:\(propertyId)"
        case let .unit(context):
            return context.scopeKey
        }
    }

    var unitContext: MaintenanceContext? {
        if case let .unit(context) = self { return context }
        return nil
    }

    /// Property overview can compose a landlord submission context without
    /// inventing a Unit. Public-area browsing itself remains read-only unless a
    /// real membership context is supplied by the caller.
    var submissionContext: MaintenanceContext? {
        if let unitContext { return unitContext }
        switch self {
        case let .property(propertyId), let .publicArea(propertyId):
            return MaintenanceContext(
                propertyId: propertyId, unitId: nil, tenancyId: nil,
                isLandlord: true
            )
        case .allProperties, .unit:
            return nil
        }
    }

    var propertyId: String? {
        switch self {
        case .allProperties:
            return nil
        case let .property(propertyId), let .publicArea(propertyId):
            return propertyId
        case let .unit(context):
            return context.propertyId
        }
    }

    var unitId: String? { unitContext?.unitId }
    var tenancyId: String? { unitContext?.tenancyId }
    var isLandlord: Bool { unitContext?.isLandlord ?? true }
    var canWrite: Bool { unitContext?.canWrite ?? false }
    var canSubmitRequest: Bool {
        guard let context = submissionContext, context.canWrite else { return false }
        return context.isLandlord || context.tenancyId != nil
    }
}

struct MaintenanceSubmissionResult: Codable, Equatable {
    let id: String
    let reference: String
    let status: String
    let createdAt: String?
    let duplicate: Bool

    enum CodingKeys: String, CodingKey {
        case id, reference, status, duplicate
        case createdAt = "created_at"
    }

    init(id: String, reference: String, status: String, createdAt: String? = nil, duplicate: Bool = false) {
        self.id = id
        self.reference = reference
        self.status = status
        self.createdAt = createdAt
        self.duplicate = duplicate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        reference = try c.decodeIfPresent(String.self, forKey: .reference) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "submitted"
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        duplicate = try c.decodeIfPresent(Bool.self, forKey: .duplicate) ?? false
    }
}

struct MaintenanceEventResult: Codable, Equatable {
    let id: String
    let requestId: String?
    let status: String?
    let createdAt: String?
    let duplicate: Bool

    enum CodingKeys: String, CodingKey {
        case id, status, duplicate
        case requestId = "request_id"
        case createdAt = "created_at"
    }

    init(id: String, requestId: String? = nil, status: String? = nil, createdAt: String? = nil, duplicate: Bool = false) {
        self.id = id
        self.requestId = requestId
        self.status = status
        self.createdAt = createdAt
        self.duplicate = duplicate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        requestId = try c.decodeIfPresent(String.self, forKey: .requestId)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        duplicate = try c.decodeIfPresent(Bool.self, forKey: .duplicate) ?? false
    }
}

struct MaintenanceAttachmentAccess: Codable, Equatable {
    let storagePath: String
    let mimeType: String
    let sizeBytes: Int?
    let kind: String

    enum CodingKeys: String, CodingKey {
        case kind
        case storagePath = "storage_path"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
    }
}

struct MaintenanceDownload: Equatable {
    let url: URL
    let mimeType: String
    let kind: String
}

struct MaintenancePhotoPayload: Equatable, Identifiable {
    let id: String
    let data: Data
    let mimeType: String
    var storagePath: String?

    static let maximumBytes = 10 * 1024 * 1024
    static let maximumCount = 6

    init?(data: Data, id: String = UUID().uuidString.lowercased()) {
        guard (1...Self.maximumBytes).contains(data.count),
              let mime = Self.detectMIME(data) else { return nil }
        self.id = id
        self.data = data
        self.mimeType = mime
        self.storagePath = nil
    }

    var fileExtension: String {
        switch mimeType {
        case "image/png": "png"
        case "image/webp": "webp"
        default: "jpg"
        }
    }

    var attachmentJSON: [String: Any] {
        [
            "storage_path": storagePath ?? "",
            "mime_type": mimeType,
            "size_bytes": data.count,
            "kind": "photo"
        ]
    }

    private static func detectMIME(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.count >= 3, bytes[0] == 0xff, bytes[1] == 0xd8, bytes[2] == 0xff {
            return "image/jpeg"
        }
        if bytes.count >= 8,
           bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4e, bytes[3] == 0x47,
           bytes[4] == 0x0d, bytes[5] == 0x0a, bytes[6] == 0x1a, bytes[7] == 0x0a {
            return "image/png"
        }
        if bytes.count >= 12,
           String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
           String(bytes: bytes[8..<12], encoding: .ascii) == "WEBP" {
            return "image/webp"
        }
        return nil
    }
}

enum MaintenanceServiceError: Error, Equatable {
    case configuration
    case network
    case unauthorized
    case forbidden
    case notAccessible
    case invalidResponse
    case invalidInput
    case unitScopeUnavailable
    case invalidPhoto
    case tooManyPhotos
    case stateConflict
    case resolutionNoteRequired
    case reopenReasonRequired
    case rateLimited
    case server

    init(_ error: Error) {
        if let maintenance = error as? MaintenanceServiceError {
            self = maintenance
            return
        }
        if let message = error as? MessageServiceError {
            switch message {
            case .configuration: self = .configuration
            case .network: self = .network
            case .unauthorized: self = .unauthorized
            case .forbidden, .notAccessible: self = .notAccessible
            case .invalidImage: self = .invalidPhoto
            case .scope, .invalidResponse: self = .invalidResponse
            case .server, .readOnly: self = .server
            }
            return
        }
        guard let aircnc = error as? AircncError else {
            self = .server
            return
        }
        // Postgres business errors may arrive as 400/403/429 and the generic
        // auth classifier cannot distinguish them. Whitelist stable reason
        // fragments before mapping the transport-level kind.
        let detail = aircnc.detail?.lowercased() ?? ""
        if detail.contains("rate limit") || detail.contains("too many") {
            self = .rateLimited
        } else if detail.contains("resolution note") {
            self = .resolutionNoteRequired
        } else if detail.contains("reopen reason") {
            self = .reopenReasonRequired
        } else if detail.contains("status changed") || detail.contains("only submitted")
            || detail.contains("only in-progress") || detail.contains("only resolved")
            || detail.contains("can be reopened") || detail.contains("cancelled maintenance")
            || detail.contains("can be cancelled") {
            self = .stateConflict
        } else {
            switch aircnc.kind {
            case .configuration: self = .configuration
            case .network: self = .network
            case .invalidCredentials, .missingSession: self = .unauthorized
            case .rateLimited: self = .rateLimited
            case .forbidden: self = .forbidden
            case .cancelled: self = .network
            default: self = .server
            }
        }
    }
}

enum MaintenancePayload {
    static func decodeArray<Value: Decodable>(_ type: Value.Type = Value.self, from data: Data) throws -> [Value] {
        let decoder = JSONDecoder()
        let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "null" || trimmed.isEmpty { return [] }
        if let rows = try? decoder.decode([Value].self, from: data) { return rows }
        if let wrapped = try? decoder.decode([[Value]].self, from: data) { return wrapped.flatMap { $0 } }
        if let row = try? decoder.decode(Value.self, from: data) { return [row] }
        throw MaintenanceServiceError.invalidResponse
    }

    static func decodeObject<Value: Decodable>(_ type: Value.Type = Value.self, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        if let value = try? decoder.decode(Value.self, from: data) { return value }
        if let rows = try? decoder.decode([Value].self, from: data), let first = rows.first { return first }
        if let wrapped = try? decoder.decode([[Value]].self, from: data), let first = wrapped.first?.first { return first }
        throw MaintenanceServiceError.invalidResponse
    }
}

enum MaintenanceRawCopy {
    static func category(_ raw: String) -> String {
        MaintenanceCategory(rawValue: raw)?.titleKey ?? MKey.categoryOther
    }

    static func status(_ raw: String) -> String {
        MaintenanceStatus(rawValue: raw)?.titleKey ?? MKey.statusSubmitted
    }
}
