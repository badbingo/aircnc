import Foundation
import Combine
import SwiftUI
import PhotosUI
import UIKit

@MainActor
final class MaintenanceComposerModel: ObservableObject {
    @Published var category: MaintenanceCategory = .other
    @Published var urgency: MaintenanceUrgency = .routine
    @Published var descriptionText = ""
    @Published var accessWindow = ""
    @Published var photos: [MaintenancePhotoPayload] = []
    @Published private(set) var phase: Phase = .editing
    @Published private(set) var error: MaintenanceServiceError?
    @Published private(set) var fieldError: FieldError?
    @Published var selectedPhotoItem: PhotosPickerItem? {
        didSet {
            guard let item = selectedPhotoItem else { return }
            selectedPhotoItem = nil
            Task { await importPhoto(item) }
        }
    }

    enum Phase: Equatable {
        case editing
        case uploading
        case submitting
        case succeeded(MaintenanceSubmissionResult)
    }

    enum FieldError: Equatable {
        case description
        case photo
        case count
    }

    let clientRequestID: String
    let context: MaintenanceContext
    private let currentUserID: String
    private let service: MaintenanceDataServicing
    private let tokenProvider: () async throws -> String
    private var isSubmitting = false
    private var hasFrozenSubmission = false
    private var generation = UUID()
    private(set) var uploadAttempts = 0
    private(set) var submitAttempts = 0

    init(
        context: MaintenanceContext,
        currentUserID: String,
        service: MaintenanceDataServicing,
        tokenProvider: @escaping () async throws -> String,
        clientRequestID: String = UUID().uuidString.lowercased()
    ) {
        self.context = context
        self.currentUserID = currentUserID
        self.service = service
        self.tokenProvider = tokenProvider
        self.clientRequestID = clientRequestID
    }

    var isBusy: Bool { phase == .uploading || phase == .submitting }
    var canEdit: Bool { !hasFrozenSubmission && !isBusy }
    var didSucceed: Bool {
        if case .succeeded = phase { return true }
        return false
    }

    var canSubmit: Bool { !isBusy && !didSucceed }
    var uploadScopeID: String? { context.isLandlord ? context.unitId : context.tenancyId }

    func addPhotoData(_ data: Data) {
        guard canEdit else { return }
        guard photos.count < MaintenancePhotoPayload.maximumCount else {
            fieldError = .count
            return
        }
        guard let photo = MaintenancePhotoPayload(data: data) else {
            fieldError = .photo
            return
        }
        fieldError = nil
        photos.append(photo)
    }

    func removePhoto(id: String) {
        guard canEdit else { return }
        photos.removeAll { $0.id == id }
    }

    func submit() async {
        guard !isSubmitting, !didSucceed else { return }
        guard context.canWrite, context.isLandlord || context.tenancyId != nil else {
            error = .forbidden
            return
        }
        let trimmedDescription = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDescription.isEmpty else {
            fieldError = .description
            return
        }
        guard trimmedDescription.count <= 2000,
              accessWindow.trimmingCharacters(in: .whitespacesAndNewlines).count <= 200 else {
            error = .invalidInput
            return
        }
        guard photos.count <= MaintenancePhotoPayload.maximumCount else {
            fieldError = .count
            return
        }

        isSubmitting = true
        hasFrozenSubmission = true
        error = nil
        fieldError = nil
        let requestGeneration = generation
        defer {
            isSubmitting = false
            if generation == requestGeneration {
                if case .uploading = phase { phase = .editing }
                if case .submitting = phase { phase = .editing }
            }
        }

        do {
            let token = try await tokenProvider()
            phase = .uploading
            for index in photos.indices {
                if Task.isCancelled { throw MaintenanceServiceError.network }
                guard photos[index].storagePath == nil else { continue }
                uploadAttempts += 1
                guard let uploadScopeID else { throw MaintenanceServiceError.invalidInput }
                let path = try await service.uploadPhoto(
                    tenancyId: uploadScopeID,
                    userId: currentUserID,
                    photo: photos[index],
                    accessToken: token
                )
                guard generation == requestGeneration else { return }
                photos[index].storagePath = path
            }
            let attachments = try photos.map { photo -> MaintenanceAttachmentInput in
                guard let input = MaintenanceAttachmentInput(photo: photo) else {
                    throw MaintenanceServiceError.invalidPhoto
                }
                return input
            }
            phase = .submitting
            submitAttempts += 1
            let result = try await service.submitUnitRequest(
                context: context,
                clientRequestId: clientRequestID,
                category: category,
                description: trimmedDescription,
                urgency: urgency,
                accessWindow: accessWindow,
                attachments: attachments,
                accessToken: token
            )
            guard generation == requestGeneration else { return }
            phase = .succeeded(result)
        } catch {
            guard generation == requestGeneration else { return }
            self.error = MaintenanceServiceError(error)
        }
    }

    func resetForContext() {
        generation = UUID()
        photos = []
        phase = .editing
        error = nil
        fieldError = nil
        hasFrozenSubmission = false
        isSubmitting = false
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        guard canEdit else { return }
        do {
            guard var data = try await item.loadTransferable(type: Data.self) else {
                fieldError = .photo
                return
            }
            // PhotosPicker commonly returns HEIC. Storage accepts JPEG/PNG/WebP,
            // so transcode readable images before validation and upload.
            if MaintenancePhotoPayload(data: data) == nil, let image = UIImage(data: data) {
                for quality in [0.85, 0.7, 0.5] {
                    if let jpeg = image.jpegData(compressionQuality: quality),
                       jpeg.count <= MaintenancePhotoPayload.maximumBytes {
                        data = jpeg
                        break
                    }
                }
            }
            addPhotoData(data)
        } catch {
            fieldError = .photo
        }
    }
}
