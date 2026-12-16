import Foundation

protocol MyRentalDataServicing {
    func getMyRental(tenancyId: String?, accessToken: String) async throws -> RentalDetails
    func searchMyRentalItems(tenancyId: String, query: String, accessToken: String) async throws -> [RentalSearchResult]
    func downloadRentalAttachment(attachmentId: String, accessToken: String) async throws -> RentalDownload
    func downloadRentalPhoto(photo: RentalPhoto, propertyID: String, unitID: String?, accessToken: String) async throws -> Data
}

private struct MyRentalRPCRequest: Encodable {
    let tenancyId: String?
    let query: String?
    let attachmentId: String?

    enum CodingKeys: String, CodingKey {
        case tenancyId = "p_tenancy_id"
        case query = "p_query"
        case attachmentId = "p_attachment_id"
    }

    init(tenancyId: String? = nil, query: String? = nil, attachmentId: String? = nil) {
        self.tenancyId = tenancyId
        self.query = query
        self.attachmentId = attachmentId
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if tenancyId != nil || query == nil && attachmentId == nil {
            try container.encode(tenancyId, forKey: .tenancyId)
        }
        try container.encodeIfPresent(query, forKey: .query)
        try container.encodeIfPresent(attachmentId, forKey: .attachmentId)
    }
}

extension SupabaseAPIClient: MyRentalDataServicing {
    func getMyRental(tenancyId: String?, accessToken: String) async throws -> RentalDetails {
        let data = try await sendRentalRPC(
            name: "get_my_rental",
            body: MyRentalRPCRequest(tenancyId: tenancyId?.nilIfEmpty),
            accessToken: accessToken
        )
        let rental = try RentalPayload.decodeObject(RentalDetails.self, from: data)
        guard !rental.tenancy.id.isEmpty, !rental.property.id.isEmpty else {
            throw RentalServiceError.scope
        }
        if let unitID = rental.unit?.id {
            guard !unitID.isEmpty else { throw RentalServiceError.scope }
        }
        if let tenancyId = tenancyId?.nilIfEmpty, rental.tenancy.id != tenancyId {
            throw RentalServiceError.scope
        }
        return rental
    }

    func searchMyRentalItems(tenancyId: String, query: String, accessToken: String) async throws -> [RentalSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tenancyId.isEmpty, (1...120).contains(trimmed.count) else {
            throw RentalServiceError.invalidQuery
        }
        let data = try await sendRentalRPC(
            name: "search_my_rental_items",
            body: MyRentalRPCRequest(tenancyId: tenancyId, query: trimmed),
            accessToken: accessToken
        )
        let rows = try RentalPayload.decodeArray(RentalSearchResult.self, from: data)
        return rows.filter { $0.safeCategory != nil }
    }

    func getAttachmentAccess(attachmentId: String, accessToken: String) async throws -> RentalAttachmentAccess {
        guard !attachmentId.isEmpty else { throw RentalServiceError.scope }
        let data = try await sendRentalRPC(
            name: "get_attachment_access",
            body: MyRentalRPCRequest(attachmentId: attachmentId),
            accessToken: accessToken
        )
        let rows = try RentalPayload.decodeArray(RentalAttachmentAccess.self, from: data)
        guard let access = rows.first else { throw RentalServiceError.notShared }
        guard !access.storagePath.isEmpty,
              Self.isSafeStoragePath(access.storagePath) else {
            throw RentalServiceError.invalidResponse
        }
        return access
    }

    func downloadRentalAttachment(attachmentId: String, accessToken: String) async throws -> RentalDownload {
        let access = try await getAttachmentAccess(attachmentId: attachmentId, accessToken: accessToken)
        let encodedPath = access.storagePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { component in
                String(component).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            }
            .joined(separator: "/")
        guard !encodedPath.isEmpty else { throw RentalServiceError.invalidResponse }
        let url = try SupabaseEndpoint.url(
            base: config.url,
            path: "storage/v1/object/authenticated/property-files/\(encodedPath)"
        )
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("no-store, no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        // Never use the shared URLCache for tenant files: accounts and grants
        // can change, and a revoked object must not be served from cache.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aircnc-rental-\(UUID().uuidString)")
            .appendingPathExtension(Self.downloadPathExtension(access: access))
        do {
            let (sourceURL, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw AircncError(AuthErrorClassifier.classify(status: status, code: nil, message: nil))
            }
            try FileManager.default.moveItem(at: sourceURL, to: temporaryURL)
            return RentalDownload(url: temporaryURL, originalName: access.originalName, mimeType: access.mimeType)
        } catch let error as AircncError {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw RentalServiceError(error)
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw RentalServiceError(error)
        }
    }

    func downloadRentalPhoto(photo: RentalPhoto, propertyID: String, unitID: String?, accessToken: String) async throws -> Data {
        guard UnitPhotoPath.isValid(photo.storagePath, propertyID: propertyID, unitID: unitID) else {
            throw RentalServiceError.scope
        }
        // Property-level tenancies pass nil unit and validate the property ID
        // as namespace; unit-level tenancies validate the real unit ID. The
        // shared downloader and storage RLS recheck current access.
        return try await downloadPhotoData(
            bucket: "home-photos", storagePath: photo.storagePath,
            unitID: unitID ?? propertyID, accessToken: accessToken
        )
    }

    static func isSafeStoragePath(_ path: String) -> Bool {
        guard !path.hasPrefix("/"), !path.contains("\\") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        return !components.isEmpty && components.allSatisfy { $0 != "." && $0 != ".." }
    }

    private static func downloadPathExtension(access: RentalAttachmentAccess) -> String {
        let originalExtension = (access.originalName as NSString).pathExtension
        if !originalExtension.isEmpty, originalExtension.count <= 12,
           originalExtension.range(of: "^[A-Za-z0-9]+$", options: .regularExpression) != nil {
            return originalExtension
        }
        switch access.mimeType.lowercased() {
        case "application/pdf": return "pdf"
        case "image/png": return "png"
        case "image/webp": return "webp"
        default: return "jpg"
        }
    }

    private func sendRentalRPC<Body: Encodable>(
        name: String,
        body: Body,
        accessToken: String
    ) async throws -> Data {
        do {
            return try await send(
                path: "rest/v1/rpc/\(name)",
                method: "POST",
                body: body,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
        } catch let error as RentalServiceError {
            throw error
        } catch {
            throw RentalServiceError(error)
        }
    }
}
