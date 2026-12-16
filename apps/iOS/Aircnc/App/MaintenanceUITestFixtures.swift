import Foundation

#if DEBUG
@MainActor
final class MockMaintenanceDataService: MaintenanceDataServicing {
    private let launchArguments: [String]
    private var requests: [String: MaintenanceRequest] = [:]
    private var events: [String: [MaintenanceEvent]] = [:]
    private var submittedClientIDs = Set<String>()
    private var eventClientIDs = Set<String>()
    private var submissionAttempts: [String: Int] = [:]
    private(set) var uploadPaths: [String] = []

    init(launchArguments: [String]) {
        self.launchArguments = launchArguments
        let landlordStatus = launchArguments.contains("-uiMaintenanceInProgress") ? "in_progress" : "submitted"
        let tenantStatus = launchArguments.contains("-uiMaintenanceClosed") ? "closed" : "resolved"
        requests["request-landlord"] = Self.request(
            id: "request-landlord", reference: "MR-000101", status: landlordStatus,
            category: "water_leak", urgency: "urgent", description: "Kitchen pipe is dripping under the sink.",
            access: "Weekdays after 6 PM", tenancy: "tenancy-landlord", unit: "unit-landlord-a",
            property: "property-owner", propertyName: "Owner Residence", unitName: "Owner Unit A",
            role: "landlord", createdAt: "2026-12-08T09:00:00Z"
        )
        requests["request-tenant"] = Self.request(
            id: "request-tenant", reference: "MR-000102", status: tenantStatus,
            category: "heating_cooling", urgency: "routine", description: "The bedroom heater stops overnight.",
            access: nil, tenancy: "tenancy-a", unit: "unit-tenant-a",
            property: "property-rental", propertyName: "Rental Home", unitName: "Tenant Unit A",
            role: "tenant", createdAt: "2026-12-07T09:00:00Z"
        )
        if launchArguments.contains("-uiMaintenanceMultiProperty") {
            requests["request-landlord-b"] = Self.request(
                id: "request-landlord-b", reference: "MR-000103", status: "submitted",
                category: "electrical", urgency: "routine", description: "Hall light is flickering.",
                access: nil, tenancy: "tenancy-landlord-b", unit: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
                property: "property-owner", propertyName: "Owner Residence", unitName: "Owner Unit B",
                role: "landlord", createdAt: "2026-12-09T09:00:00Z"
            )
            requests["request-second-property"] = Self.request(
                id: "request-second-property", reference: "MR-000104", status: "submitted",
                category: "appliance", urgency: "routine", description: "Dishwasher needs inspection.",
                access: nil, tenancy: "tenancy-second", unit: "unit-second",
                property: "property-second", propertyName: "Second Home", unitName: "Second Unit",
                role: "landlord", createdAt: "2026-12-06T09:00:00Z"
            )
        }
        for id in requests.keys {
            events[id] = [
                MaintenanceEvent(
                    id: "event-submitted-\(id)", eventType: "submitted",
                    toStatus: "submitted", body: "", createdAt: "2026-12-08T09:00:00Z",
                    attachments: id == "request-landlord" ? [
                        MaintenanceAttachment(
                            id: "attachment-secret", mimeType: "image/png",
                            sizeBytes: 10, kind: "photo"
                        )
                    ] : []
                )
            ]
        }
    }

    func listRequests(
        propertyId: String?,
        scope: MaintenanceListScope,
        unitId: String?,
        accessToken: String
    ) async throws -> [MaintenanceRequest] {
        if launchArguments.contains("-uiMaintenanceListFailure") { throw MaintenanceServiceError.network }
        let filtered = requests.values.filter { request in
            if let propertyId, request.propertyId != propertyId { return false }
            switch scope {
            case .accessible:
                return true
            case .propertyAll:
                return true
            case .publicArea, .unit:
                return request.unitId == unitId
            }
        }
        let decorated = filtered.map { Self.withEvents($0, events: events[$0.id] ?? []) }
        return decorated.sorted { $0.createdAt > $1.createdAt }
    }

    func getRequest(requestId: String, accessToken: String) async throws -> MaintenanceRequest {
        guard let request = requests[requestId] else { throw MaintenanceServiceError.notAccessible }
        return Self.withEvents(request, events: events[requestId] ?? [])
    }

    func submitRequest(
        tenancyId: String,
        clientRequestId: String,
        category: MaintenanceCategory,
        description: String,
        urgency: MaintenanceUrgency,
        accessWindow: String?,
        attachments: [MaintenanceAttachmentInput],
        accessToken: String
    ) async throws -> MaintenanceSubmissionResult {
        let attempt = (submissionAttempts[clientRequestId] ?? 0) + 1
        submissionAttempts[clientRequestId] = attempt
        if launchArguments.contains("-uiMaintenanceFailFirstSubmit"), attempt == 1 {
            throw MaintenanceServiceError.network
        }
        let duplicate = submittedClientIDs.contains(clientRequestId)
        submittedClientIDs.insert(clientRequestId)
        if let existing = requests["request-new-\(clientRequestId)"] {
            return MaintenanceSubmissionResult(
                id: existing.id, reference: existing.reference, status: existing.status,
                createdAt: existing.createdAt, duplicate: true
            )
        }
        let id = "request-new-\(clientRequestId)"
        let request = Self.request(
            id: id, reference: "MR-000200", status: "submitted",
            category: category.rawValue, urgency: urgency.rawValue, description: description,
            access: accessWindow, tenancy: tenancyId, unit: "unit-tenant-a",
            property: "property-rental", propertyName: "Rental Home", unitName: "Tenant Unit A",
            role: "tenant", createdAt: "2026-12-08T12:00:00Z"
        )
        requests[id] = request
        events[id] = [MaintenanceEvent(
            id: "event-new-\(clientRequestId)", eventType: "submitted",
            toStatus: "submitted", createdAt: "2026-12-08T12:00:00Z"
        )]
        return MaintenanceSubmissionResult(
            id: id, reference: request.reference, status: request.status,
            createdAt: request.createdAt, duplicate: duplicate
        )
    }

    func submitUnitRequest(
        context: MaintenanceContext,
        clientRequestId: String,
        category: MaintenanceCategory,
        description: String,
        urgency: MaintenanceUrgency,
        accessWindow: String?,
        attachments: [MaintenanceAttachmentInput],
        accessToken: String
    ) async throws -> MaintenanceSubmissionResult {
        if context.isLandlord {
            let attempt = (submissionAttempts[clientRequestId] ?? 0) + 1
            submissionAttempts[clientRequestId] = attempt
            if launchArguments.contains("-uiMaintenanceFailFirstSubmit"), attempt == 1 {
                throw MaintenanceServiceError.network
            }
            let duplicate = submittedClientIDs.contains(clientRequestId)
            submittedClientIDs.insert(clientRequestId)
            let id = "request-new-\(clientRequestId)"
            let request = Self.request(
                id: id, reference: "MR-000201", status: "submitted",
                category: category.rawValue, urgency: urgency.rawValue, description: description,
                access: accessWindow, tenancy: nil, unit: context.unitId,
                property: context.propertyId, propertyName: "Owner Property", unitName: context.unitId == nil ? "" : "Owner Unit A",
                role: "landlord", createdAt: "2026-12-08T12:00:00Z"
            )
            requests[id] = request
            events[id] = [MaintenanceEvent(
                id: "event-new-\(clientRequestId)", eventType: "submitted",
                toStatus: "submitted", createdAt: "2026-12-08T12:00:00Z"
            )]
            return MaintenanceSubmissionResult(
                id: id, reference: request.reference, status: request.status,
                createdAt: request.createdAt, duplicate: duplicate
            )
        }
        guard let tenancyId = context.tenancyId else { throw MaintenanceServiceError.invalidInput }
        return try await submitRequest(
            tenancyId: tenancyId, clientRequestId: clientRequestId,
            category: category, description: description, urgency: urgency,
            accessWindow: accessWindow, attachments: attachments, accessToken: accessToken
        )
    }

    func addEvent(
        requestId: String,
        clientEventId: String,
        action: MaintenanceAction,
        body: String,
        expectedStatus: MaintenanceStatus?,
        attachments: [MaintenanceAttachmentInput],
        accessToken: String
    ) async throws -> MaintenanceEventResult {
        if eventClientIDs.contains(clientEventId) {
            return MaintenanceEventResult(
                id: "event-\(clientEventId)", requestId: requestId,
                status: requests[requestId]?.status, createdAt: nil, duplicate: true
            )
        }
        guard var request = requests[requestId], let status = request.statusValue else {
            throw MaintenanceServiceError.notAccessible
        }
        if action != .comment, expectedStatus != status {
            throw MaintenanceServiceError.stateConflict
        }
        let next: MaintenanceStatus?
        switch action {
        case .comment: next = nil
        case .acknowledge where status.canAcknowledge: next = .inProgress
        case .resolve where status == .inProgress && !body.isEmpty: next = .resolved
        case .close where status == .resolved: next = .closed
        case .reopen where status.canReopen && body.count >= 5: next = .reopened
        case .cancel where status.canCancel: next = .cancelled
        default: throw MaintenanceServiceError.stateConflict
        }
        let event = MaintenanceEvent(
            id: "event-\(clientEventId)", actorId: "ui-test-user", actorName: "Test User",
            eventType: action.rawValue, fromStatus: status.rawValue, toStatus: next?.rawValue,
            body: body, createdAt: "2026-12-08T13:00:00Z"
        )
        events[requestId, default: []].append(event)
        eventClientIDs.insert(clientEventId)
        if let next {
            request = Self.copy(request, status: next.rawValue)
            requests[requestId] = request
        }
        return MaintenanceEventResult(
            id: event.id, requestId: requestId, status: next?.rawValue ?? status.rawValue,
            createdAt: event.createdAt, duplicate: false
        )
    }

    func uploadPhoto(
        tenancyId: String,
        userId: String,
        photo: MaintenancePhotoPayload,
        accessToken: String
    ) async throws -> String {
        if launchArguments.contains("-uiMaintenanceFailFirstUpload"), uploadPaths.isEmpty {
            throw MaintenanceServiceError.network
        }
        let path = "\(tenancyId)/\(userId)/\(photo.id).\(photo.fileExtension)"
        uploadPaths.append(path)
        return path
    }

    func downloadAttachment(attachmentId: String, accessToken: String) async throws -> MaintenanceDownload {
        if launchArguments.contains("-uiMaintenanceAttachmentFailure") {
            throw MaintenanceServiceError.notAccessible
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(attachmentId).png")
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4])
        try png.write(to: url)
        return MaintenanceDownload(url: url, mimeType: "image/png", kind: "photo")
    }

    private static func request(
        id: String,
        reference: String,
        status: String,
        category: String,
        urgency: String,
        description: String,
        access: String?,
        tenancy: String?,
        unit: String?,
        property: String,
        propertyName: String,
        unitName: String,
        role: String,
        createdAt: String
    ) -> MaintenanceRequest {
        MaintenanceRequest(
            id: id, reference: reference, category: category, urgency: urgency,
            description: description, accessWindow: access, status: status,
            createdBy: "other-user", createdAt: createdAt, updatedAt: createdAt,
            lastEventAt: createdAt, tenancyId: tenancy, unitId: unit, propertyId: property,
            canWrite: true, viewerRole: role,
            property: MaintenanceProperty(id: property, name: propertyName),
            unit: unit.map { MaintenanceUnit(id: $0, name: unitName) }, events: [],
            photoCount: 0, eventCount: 1
        )
    }

    private static func withEvents(_ request: MaintenanceRequest, events: [MaintenanceEvent]) -> MaintenanceRequest {
        MaintenanceRequest(
            id: request.id, reference: request.reference, category: request.category,
            urgency: request.urgency, description: request.description,
            accessWindow: request.accessWindow, status: request.status, createdBy: request.createdBy,
            createdAt: request.createdAt, updatedAt: request.updatedAt,
            lastEventAt: events.last?.createdAt ?? request.lastEventAt,
            tenancyId: request.tenancyId, unitId: request.unitId, propertyId: request.propertyId,
            canWrite: request.canWrite, viewerRole: request.viewerRole,
            property: request.property, unit: request.unit, events: events,
            photoCount: request.photoCount, eventCount: events.count
        )
    }

    private static func copy(_ request: MaintenanceRequest, status: String) -> MaintenanceRequest {
        withEvents(
            MaintenanceRequest(
                id: request.id, reference: request.reference, category: request.category,
                urgency: request.urgency, description: request.description,
                accessWindow: request.accessWindow, status: status, createdBy: request.createdBy,
                createdAt: request.createdAt, updatedAt: request.updatedAt,
                lastEventAt: request.lastEventAt, tenancyId: request.tenancyId,
                unitId: request.unitId, propertyId: request.propertyId, canWrite: request.canWrite,
                viewerRole: request.viewerRole, property: request.property, unit: request.unit,
                events: request.events, photoCount: request.photoCount, eventCount: request.eventCount
            ),
            events: request.events ?? []
        )
    }
}
#endif
