import Foundation

protocol MaintenanceDataServicing {
    func listRequests(
        propertyId: String?,
        scope: MaintenanceListScope,
        unitId: String?,
        accessToken: String
    ) async throws -> [MaintenanceRequest]
    func getRequest(requestId: String, accessToken: String) async throws -> MaintenanceRequest
    func submitRequest(
        tenancyId: String,
        clientRequestId: String,
        category: MaintenanceCategory,
        description: String,
        urgency: MaintenanceUrgency,
        accessWindow: String?,
        attachments: [MaintenanceAttachmentInput],
        accessToken: String
    ) async throws -> MaintenanceSubmissionResult
    func submitUnitRequest(
        context: MaintenanceContext,
        clientRequestId: String,
        category: MaintenanceCategory,
        description: String,
        urgency: MaintenanceUrgency,
        accessWindow: String?,
        attachments: [MaintenanceAttachmentInput],
        accessToken: String
    ) async throws -> MaintenanceSubmissionResult
    func addEvent(
        requestId: String,
        clientEventId: String,
        action: MaintenanceAction,
        body: String,
        expectedStatus: MaintenanceStatus?,
        attachments: [MaintenanceAttachmentInput],
        accessToken: String
    ) async throws -> MaintenanceEventResult
    func uploadPhoto(
        tenancyId: String,
        userId: String,
        photo: MaintenancePhotoPayload,
        accessToken: String
    ) async throws -> String
    func downloadAttachment(attachmentId: String, accessToken: String) async throws -> MaintenanceDownload
}

extension MaintenanceDataServicing {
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
        guard let tenancyId = context.submissionTenancyId else {
            throw MaintenanceServiceError.invalidInput
        }
        return try await submitRequest(
            tenancyId: tenancyId,
            clientRequestId: clientRequestId,
            category: category,
            description: description,
            urgency: urgency,
            accessWindow: accessWindow,
            attachments: attachments,
            accessToken: accessToken
        )
    }
}

struct MaintenanceAttachmentInput: Equatable, Encodable {
    let storagePath: String
    let mimeType: String
    let sizeBytes: Int
    let kind: String

    enum CodingKeys: String, CodingKey {
        case kind
        case storagePath = "storage_path"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
    }

    init(storagePath: String, mimeType: String, sizeBytes: Int, kind: String = "photo") {
        self.storagePath = storagePath
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.kind = kind
    }

    init?(photo: MaintenancePhotoPayload) {
        guard let path = photo.storagePath,
              SupabaseAPIClient.isSafeStoragePath(path) else { return nil }
        storagePath = path
        mimeType = photo.mimeType
        sizeBytes = photo.data.count
        kind = "photo"
    }
}

private struct MaintenanceRPCRequest: Encodable {
    let unitId: String?
    let propertyId: String?
    let scope: MaintenanceListScope?
    let requestId: String?
    let tenancyId: String?
    let clientRequestId: String?
    let clientEventId: String?
    let category: String?
    let description: String?
    let urgency: String?
    let accessWindow: String?
    let action: String?
    let body: String?
    let expectedStatus: String?
    let attachments: [MaintenanceAttachmentInput]?
    let attachmentId: String?

    enum CodingKeys: String, CodingKey {
        case unitId = "p_unit_id"
        case propertyId = "p_property_id"
        case scope = "p_scope"
        case requestId = "p_request_id"
        case tenancyId = "p_tenancy_id"
        case clientRequestId = "p_client_request_id"
        case clientEventId = "p_client_event_id"
        case category = "p_category"
        case description = "p_description"
        case urgency = "p_urgency"
        case accessWindow = "p_access_window"
        case action = "p_action"
        case body = "p_body"
        case expectedStatus = "p_expected_status"
        case attachments = "p_attachments"
        case attachmentId = "p_attachment_id"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if unitId != nil || propertyId != nil || scope != nil {
            try c.encode(unitId, forKey: .unitId)
        }
        if propertyId != nil || scope != nil {
            try c.encode(propertyId, forKey: .propertyId)
        }
        try c.encodeIfPresent(scope, forKey: .scope)
        try c.encodeIfPresent(requestId, forKey: .requestId)
        try c.encodeIfPresent(tenancyId, forKey: .tenancyId)
        try c.encodeIfPresent(clientRequestId, forKey: .clientRequestId)
        try c.encodeIfPresent(clientEventId, forKey: .clientEventId)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(urgency, forKey: .urgency)
        if accessWindow != nil { try c.encode(accessWindow, forKey: .accessWindow) }
        try c.encodeIfPresent(action, forKey: .action)
        try c.encodeIfPresent(body, forKey: .body)
        if expectedStatus != nil { try c.encode(expectedStatus, forKey: .expectedStatus) }
        try c.encodeIfPresent(attachments, forKey: .attachments)
        try c.encodeIfPresent(attachmentId, forKey: .attachmentId)
    }
}

extension SupabaseAPIClient: MaintenanceDataServicing {
    func listRequests(
        propertyId: String?,
        scope: MaintenanceListScope,
        unitId: String?,
        accessToken: String
    ) async throws -> [MaintenanceRequest] {
        let normalizedPropertyID = propertyId?.nilIfEmpty
        let normalizedUnitID = unitId?.nilIfEmpty
        if let normalizedPropertyID, !Self.isSafeIdentifier(normalizedPropertyID) {
            throw MaintenanceServiceError.invalidInput
        }
        if let normalizedUnitID, !Self.isSafeIdentifier(normalizedUnitID) {
            throw MaintenanceServiceError.invalidInput
        }
        switch scope {
        case .propertyAll, .publicArea:
            guard normalizedPropertyID != nil else { throw MaintenanceServiceError.invalidInput }
        case .unit:
            // nil is meaningful here: it selects property-level/public rows.
            guard normalizedPropertyID != nil else { throw MaintenanceServiceError.invalidInput }
        case .accessible:
            break
        }
        let data = try await maintenanceRPC(
            name: "list_maintenance_requests",
            body: MaintenanceRPCRequest(
                unitId: normalizedUnitID, propertyId: normalizedPropertyID, scope: scope,
                requestId: nil, tenancyId: nil, clientRequestId: nil,
                clientEventId: nil, category: nil, description: nil, urgency: nil,
                accessWindow: nil, action: nil, body: nil, expectedStatus: nil,
                attachments: nil, attachmentId: nil
            ),
            accessToken: accessToken
        )
        let rows = try MaintenancePayload.decodeArray(MaintenanceRequest.self, from: data)
        if let normalizedPropertyID,
           rows.contains(where: { $0.propertyId != normalizedPropertyID }) {
            throw MaintenanceServiceError.invalidResponse
        }
        switch scope {
        case .propertyAll:
            break
        case .publicArea:
            if rows.contains(where: { $0.unitId != nil }) {
                throw MaintenanceServiceError.invalidResponse
            }
        case .unit:
            if rows.contains(where: { $0.unitId?.nilIfEmpty != normalizedUnitID }) {
                throw MaintenanceServiceError.invalidResponse
            }
        case .accessible:
            if rows.contains(where: { $0.propertyId.nilIfEmpty == nil }) {
                throw MaintenanceServiceError.invalidResponse
            }
        }
        return rows
    }

    func getRequest(requestId: String, accessToken: String) async throws -> MaintenanceRequest {
        guard Self.isSafeIdentifier(requestId) else { throw MaintenanceServiceError.invalidInput }
        let data = try await maintenanceRPC(
            name: "get_maintenance_request",
            body: MaintenanceRPCRequest(
                unitId: nil, propertyId: nil, scope: nil, requestId: requestId, tenancyId: nil, clientRequestId: nil,
                clientEventId: nil, category: nil, description: nil, urgency: nil,
                accessWindow: nil, action: nil, body: nil, expectedStatus: nil,
                attachments: nil, attachmentId: nil
            ),
            accessToken: accessToken
        )
        let request = try MaintenancePayload.decodeObject(MaintenanceRequest.self, from: data)
        guard request.id == requestId else { throw MaintenanceServiceError.notAccessible }
        return request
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
        guard Self.isSafeIdentifier(tenancyId), UUID(uuidString: clientRequestId) != nil else {
            throw MaintenanceServiceError.invalidInput
        }
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...2000).contains(trimmed.count),
              let window = Self.optionalTrimmed(accessWindow, limit: 200),
              attachments.count <= MaintenancePhotoPayload.maximumCount,
              attachments.allSatisfy(Self.validateAttachment) else {
            throw MaintenanceServiceError.invalidInput
        }
        let data = try await maintenanceRPC(
            name: "submit_maintenance_request",
            body: MaintenanceRPCRequest(
                unitId: nil, propertyId: nil, scope: nil, requestId: nil, tenancyId: tenancyId,
                clientRequestId: clientRequestId, clientEventId: nil,
                category: category.rawValue, description: trimmed, urgency: urgency.rawValue,
                accessWindow: window, action: nil, body: nil, expectedStatus: nil,
                attachments: attachments, attachmentId: nil
            ),
            accessToken: accessToken
        )
        let result = try MaintenancePayload.decodeObject(MaintenanceSubmissionResult.self, from: data)
        guard !result.id.isEmpty else { throw MaintenanceServiceError.invalidResponse }
        return result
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
            guard Self.isSafeIdentifier(context.propertyId),
                  context.unitId.map(Self.isSafeIdentifier) ?? true,
                  UUID(uuidString: clientRequestId) != nil else {
                throw MaintenanceServiceError.invalidInput
            }
            let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...2000).contains(trimmed.count),
                  let window = Self.optionalTrimmed(accessWindow, limit: 200),
                  attachments.count <= MaintenancePhotoPayload.maximumCount,
                  attachments.allSatisfy(Self.validateAttachment) else {
                throw MaintenanceServiceError.invalidInput
            }
            let data = try await maintenanceRPC(
                name: "submit_landlord_maintenance_request",
                body: MaintenanceRPCRequest(
                    unitId: context.unitId, propertyId: context.propertyId, scope: nil,
                    requestId: nil, tenancyId: nil,
                    clientRequestId: clientRequestId, clientEventId: nil,
                    category: category.rawValue, description: trimmed, urgency: urgency.rawValue,
                    accessWindow: window, action: nil, body: nil, expectedStatus: nil,
                    attachments: attachments, attachmentId: nil
                ),
                accessToken: accessToken
            )
            let result = try MaintenancePayload.decodeObject(MaintenanceSubmissionResult.self, from: data)
            guard !result.id.isEmpty else { throw MaintenanceServiceError.invalidResponse }
            return result
        }
        guard let tenancyId = context.tenancyId else { throw MaintenanceServiceError.invalidInput }
        return try await submitRequest(
            tenancyId: tenancyId,
            clientRequestId: clientRequestId,
            category: category,
            description: description,
            urgency: urgency,
            accessWindow: accessWindow,
            attachments: attachments,
            accessToken: accessToken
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
        guard Self.isSafeIdentifier(requestId), UUID(uuidString: clientEventId) != nil else {
            throw MaintenanceServiceError.invalidInput
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 2000,
              attachments.count <= 6,
              attachments.allSatisfy(Self.validateAttachment) else {
            throw MaintenanceServiceError.invalidInput
        }
        switch action {
        case .comment:
            guard !trimmed.isEmpty || !attachments.isEmpty else { throw MaintenanceServiceError.invalidInput }
        case .resolve:
            guard !trimmed.isEmpty else { throw MaintenanceServiceError.resolutionNoteRequired }
            guard expectedStatus == .inProgress else { throw MaintenanceServiceError.stateConflict }
        case .reopen:
            guard trimmed.count >= 5 else { throw MaintenanceServiceError.reopenReasonRequired }
            guard expectedStatus?.canReopen == true else { throw MaintenanceServiceError.stateConflict }
        case .acknowledge:
            guard expectedStatus?.canAcknowledge == true else { throw MaintenanceServiceError.stateConflict }
        case .close:
            guard expectedStatus == .resolved else { throw MaintenanceServiceError.stateConflict }
        case .cancel:
            guard expectedStatus?.canCancel == true else { throw MaintenanceServiceError.stateConflict }
        }
        let data = try await maintenanceRPC(
            name: "add_maintenance_event",
            body: MaintenanceRPCRequest(
                unitId: nil, propertyId: nil, scope: nil, requestId: requestId, tenancyId: nil, clientRequestId: nil,
                clientEventId: clientEventId, category: nil, description: nil, urgency: nil,
                accessWindow: nil, action: action.rawValue, body: trimmed,
                expectedStatus: expectedStatus?.rawValue, attachments: attachments,
                attachmentId: nil
            ),
            accessToken: accessToken
        )
        return try MaintenancePayload.decodeObject(MaintenanceEventResult.self, from: data)
    }

    func uploadPhoto(
        tenancyId: String,
        userId: String,
        photo: MaintenancePhotoPayload,
        accessToken: String
    ) async throws -> String {
        guard Self.isSafeIdentifier(tenancyId), Self.isSafeIdentifier(userId) else {
            throw MaintenanceServiceError.notAccessible
        }
        guard (1...MaintenancePhotoPayload.maximumBytes).contains(photo.data.count) else {
            throw MaintenanceServiceError.invalidPhoto
        }
        // A persisted path is never regenerated: retrying an uncertain upload
        // must address the same object and keep the RPC payload identical.
        let storagePath = photo.storagePath ??
            "\(tenancyId)/\(userId)/\(photo.id.lowercased()).\(photo.fileExtension)"
        guard Self.isSafeStoragePath(storagePath) else { throw MaintenanceServiceError.invalidInput }
        let encodedPath = Self.maintenanceEncodedPath(storagePath)
        let url = try SupabaseEndpoint.url(
            base: config.url,
            path: "storage/v1/object/maintenance-files/\(encodedPath)"
        )
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(photo.mimeType, forHTTPHeaderField: "Content-Type")
        // The path is a fresh random UUID per photo and remains stable across
        // retries. Storage allows overwrite only while unreferenced, so true
        // makes a lost upload response safely retryable without a 409 stall.
        request.setValue("true", forHTTPHeaderField: "x-upsert")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        do {
            let (_, response) = try await session.upload(for: request, from: photo.data)
            guard let http = response as? HTTPURLResponse else { throw MaintenanceServiceError.network }
            guard (200...299).contains(http.statusCode) else {
                throw Self.maintenanceHTTPError(http)
            }
            return storagePath
        } catch let error as MaintenanceServiceError {
            throw error
        } catch is CancellationError {
            throw MaintenanceServiceError.network
        } catch {
            throw MaintenanceServiceError(error)
        }
    }

    func downloadAttachment(attachmentId: String, accessToken: String) async throws -> MaintenanceDownload {
        guard Self.isSafeIdentifier(attachmentId) else { throw MaintenanceServiceError.notAccessible }
        let accessData = try await maintenanceRPC(
            name: "get_maintenance_attachment_access",
            body: MaintenanceRPCRequest(
                unitId: nil, propertyId: nil, scope: nil, requestId: nil, tenancyId: nil, clientRequestId: nil,
                clientEventId: nil, category: nil, description: nil, urgency: nil,
                accessWindow: nil, action: nil, body: nil, expectedStatus: nil,
                attachments: nil, attachmentId: attachmentId
            ),
            accessToken: accessToken
        )
        let rows = try MaintenancePayload.decodeArray(MaintenanceAttachmentAccess.self, from: accessData)
        guard let access = rows.first else { throw MaintenanceServiceError.notAccessible }
        guard Self.isSafeStoragePath(access.storagePath),
              ["image/jpeg", "image/png", "image/webp", "application/pdf"].contains(access.mimeType) else {
            throw MaintenanceServiceError.invalidResponse
        }
        let url = try SupabaseEndpoint.url(
            base: config.url,
            path: "storage/v1/object/authenticated/maintenance-files/\(Self.maintenanceEncodedPath(access.storagePath))"
        )
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("no-store, no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aircnc-maintenance-\(UUID().uuidString)")
            .appendingPathExtension(Self.maintenanceFileExtension(access.mimeType))
        do {
            let (sourceURL, response) = try await messageMediaSession.download(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                if let http = response as? HTTPURLResponse { throw Self.maintenanceHTTPError(http) }
                throw MaintenanceServiceError.network
            }
            try FileManager.default.moveItem(at: sourceURL, to: temporaryURL)
            return MaintenanceDownload(url: temporaryURL, mimeType: access.mimeType, kind: access.kind)
        } catch let error as MaintenanceServiceError {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw MaintenanceServiceError(error)
        }
    }

    private func maintenanceRPC<Body: Encodable>(name: String, body: Body, accessToken: String) async throws -> Data {
        do {
            return try await send(
                path: "rest/v1/rpc/\(name)", method: "POST", body: body,
                accessToken: accessToken, expectedStatuses: Set(200...299)
            )
        } catch let error as MaintenanceServiceError {
            throw error
        } catch {
            throw MaintenanceServiceError(error)
        }
    }

    private static func validateAttachment(_ item: MaintenanceAttachmentInput) -> Bool {
        isSafeStoragePath(item.storagePath) &&
            ["image/jpeg", "image/png", "image/webp", "application/pdf"].contains(item.mimeType) &&
            (1...MaintenancePhotoPayload.maximumBytes).contains(item.sizeBytes) &&
            ["photo", "completion", "invoice"].contains(item.kind)
    }

    private static func optionalTrimmed(_ value: String?, limit: Int) -> String?? {
        guard let value else { return .some(nil) }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= limit else { return nil }
        return .some(trimmed.isEmpty ? nil : trimmed)
    }

    private static func maintenanceEncodedPath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: true)
            .map {
                String($0).addingPercentEncoding(withAllowedCharacters: maintenancePathAllowed) ?? ""
            }
            .joined(separator: "/")
    }

    private static let maintenancePathAllowed: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return allowed
    }()

    private static func maintenanceFileExtension(_ mime: String) -> String {
        switch mime {
        case "image/png": "png"
        case "image/webp": "webp"
        case "application/pdf": "pdf"
        default: "jpg"
        }
    }

    private static func maintenanceHTTPError(_ response: HTTPURLResponse) -> MaintenanceServiceError {
        switch response.statusCode {
        case 401: .unauthorized
        case 403, 404: .notAccessible
        case 409: .stateConflict
        case 429: .rateLimited
        case 400, 413, 415, 422: .invalidInput
        default: .network
        }
    }
}
