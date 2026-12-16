import Foundation

/// T7-owned copy. These keys mirror the pending shared-Copy merge list; the
/// feature remains compilable while Web work owns the two shared JSON files.
enum MKey {
    static let title = "maintenance.title"
    static let subtitle = "maintenance.subtitle"
    static let newRequest = "maintenance.new-request"
    static let emptyTitle = "maintenance.empty.title"
    static let emptyBody = "maintenance.empty.body"
    static let listError = "maintenance.list.error"
    static let listRefreshError = "maintenance.list.refresh-error"
    static let selectContext = "maintenance.context.select"
    static let landlordScope = "maintenance.context.landlord"
    static let tenantScope = "maintenance.context.tenant"
    static let privacy = "maintenance.privacy"

    static let formTitle = "maintenance.form.title"
    static let category = "maintenance.form.category"
    static let urgency = "maintenance.form.urgency"
    static let description = "maintenance.form.description"
    static let descriptionPlaceholder = "maintenance.form.description-placeholder"
    static let accessWindow = "maintenance.form.access-window"
    static let accessPlaceholder = "maintenance.form.access-placeholder"
    static let photos = "maintenance.form.photos"
    static let photosHint = "maintenance.form.photos-hint"
    static let addPhoto = "maintenance.form.add-photo"
    static let removePhoto = "maintenance.form.remove-photo"
    static let submit = "maintenance.form.submit"
    static let submitting = "maintenance.form.submitting"
    static let uploading = "maintenance.form.uploading"
    static let retrySubmit = "maintenance.form.retry-submit"
    static let emergencyTitle = "maintenance.emergency.title"
    static let emergencyBody = "maintenance.emergency.body"
    static let descriptionRequired = "maintenance.form.description-required"
    static let photoInvalid = "maintenance.form.photo-invalid"
    static let photoCount = "maintenance.form.photo-count"
    static let leaveWarning = "maintenance.form.leave-warning"

    static let successTitle = "maintenance.success.title"
    static let successBody = "maintenance.success.body"
    static let successEmergency = "maintenance.success.emergency"
    static let viewDetails = "maintenance.success.view-details"
    static let done = "maintenance.success.done"

    static let categoryPlumbing = "maintenance.category.plumbing"
    static let categoryElectrical = "maintenance.category.electrical"
    static let categoryHVAC = "maintenance.category.heating-cooling"
    static let categoryAppliance = "maintenance.category.appliance"
    static let categoryLock = "maintenance.category.lock-security"
    static let categoryLeak = "maintenance.category.water-leak"
    static let categoryPest = "maintenance.category.pest"
    static let categoryOther = "maintenance.category.other"

    static let urgencyRoutine = "maintenance.urgency.routine"
    static let urgencyUrgent = "maintenance.urgency.urgent"
    static let urgencyEmergency = "maintenance.urgency.emergency"
    static let urgencyRoutineDetail = "maintenance.urgency.routine-detail"
    static let urgencyUrgentDetail = "maintenance.urgency.urgent-detail"
    static let urgencyEmergencyDetail = "maintenance.urgency.emergency-detail"

    static let statusSubmitted = "maintenance.status.submitted"
    static let statusInProgress = "maintenance.status.in-progress"
    static let statusResolved = "maintenance.status.resolved"
    static let statusClosed = "maintenance.status.closed"
    static let statusReopened = "maintenance.status.reopened"
    static let statusCancelled = "maintenance.status.cancelled"

    static let eventSubmitted = "maintenance.event.submitted"
    static let eventComment = "maintenance.event.comment"
    static let eventAcknowledged = "maintenance.event.acknowledged"
    static let eventResolved = "maintenance.event.resolved"
    static let eventClosed = "maintenance.event.closed"
    static let eventReopened = "maintenance.event.reopened"
    static let eventCancelled = "maintenance.event.cancelled"

    static let detailTitle = "maintenance.detail.title"
    static let reference = "maintenance.detail.reference"
    static let reportedAt = "maintenance.detail.reported-at"
    static let details = "maintenance.detail.description"
    static let access = "maintenance.detail.access"
    static let timeline = "maintenance.detail.timeline"
    static let noEvents = "maintenance.detail.no-events"
    static let unknownActor = "maintenance.detail.unknown-actor"
    static let commentPlaceholder = "maintenance.detail.comment-placeholder"
    static let sendComment = "maintenance.detail.send-comment"
    static let comment = "maintenance.detail.comment"
    static let acknowledge = "maintenance.action.acknowledge"
    static let resolve = "maintenance.action.resolve"
    static let close = "maintenance.action.close"
    static let reopen = "maintenance.action.reopen"
    static let resolving = "maintenance.action.resolving"
    static let resolveTitle = "maintenance.resolve.title"
    static let resolvePlaceholder = "maintenance.resolve.placeholder"
    static let resolveConfirm = "maintenance.resolve.confirm"
    static let reopenTitle = "maintenance.reopen.title"
    static let reopenPlaceholder = "maintenance.reopen.placeholder"
    static let reopenConfirm = "maintenance.reopen.confirm"
    static let reasonHint = "maintenance.reopen.hint"
    static let cancel = "maintenance.action.cancel"
    static let cancelRequest = "maintenance.cancel.request"
    static let cancelTitle = "maintenance.cancel.title"
    static let cancelHint = "maintenance.cancel.hint"
    static let cancelReasonPlaceholder = "maintenance.cancel.reason-placeholder"
    static let cancelConfirm = "maintenance.cancel.confirm"
    static let cancelledReadonly = "maintenance.cancel.readonly"
    static let messageContext = "maintenance.message.open"
    static let messageUnavailable = "maintenance.message.unavailable"
    static let attachmentPhoto = "maintenance.attachment.photo"
    static let attachmentPDF = "maintenance.attachment.pdf"
    static let attachmentCompletion = "maintenance.attachment.completion"
    static let attachmentInvoice = "maintenance.attachment.invoice"
    static let attachmentOpen = "maintenance.attachment.open"
    static let attachmentRetry = "maintenance.attachment.retry"
    static let attachmentFailed = "maintenance.attachment.failed"
    static let attachmentsPrivate = "maintenance.attachment.private"
    static let actionFailed = "maintenance.action.failed"
    static let staleReloaded = "maintenance.action.stale-reloaded"

    static let errorConfiguration = "maintenance.error.configuration"
    static let errorNetwork = "maintenance.error.network"
    static let errorUnauthorized = "maintenance.error.unauthorized"
    static let errorForbidden = "maintenance.error.forbidden"
    static let errorNotFound = "maintenance.error.not-found"
    static let errorResponse = "maintenance.error.response"
    static let errorInput = "maintenance.error.input"
    static let errorUnitScope = "maintenance.error.unit-scope-unavailable"
    static let errorPhoto = "maintenance.error.photo"
    static let errorTooManyPhotos = "maintenance.error.too-many-photos"
    static let errorConflict = "maintenance.error.conflict"
    static let errorResolution = "maintenance.error.resolution-required"
    static let errorReopen = "maintenance.error.reopen-required"
    static let errorRateLimit = "maintenance.error.rate-limit"
    static let errorServer = "maintenance.error.server"
}

enum MaintenanceCopy {
    static func text(_ key: String, language: AppLanguage) -> String {
        guard let copyKey = CopyKey(rawValue: key) else { return key }
        return CopyTable.text(copyKey, language: language)
    }
}

extension AppModel {
    func mt(_ key: String) -> String {
        MaintenanceCopy.text(key, language: language)
    }

    func mt(_ key: String, replacing values: [String: String]) -> String {
        var text = mt(key)
        for (name, value) in values {
            text = text.replacingOccurrences(of: "{\(name)}", with: value)
        }
        return text
    }

    func mt(_ error: MaintenanceServiceError) -> String {
        let key: String
        switch error {
        case .configuration: key = MKey.errorConfiguration
        case .network: key = MKey.errorNetwork
        case .unauthorized: key = MKey.errorUnauthorized
        case .forbidden: key = MKey.errorForbidden
        case .notAccessible: key = MKey.errorNotFound
        case .invalidResponse: key = MKey.errorResponse
        case .invalidInput: key = MKey.errorInput
        case .unitScopeUnavailable: key = MKey.errorUnitScope
        case .invalidPhoto: key = MKey.errorPhoto
        case .tooManyPhotos: key = MKey.errorTooManyPhotos
        case .stateConflict: key = MKey.errorConflict
        case .resolutionNoteRequired: key = MKey.errorResolution
        case .reopenReasonRequired: key = MKey.errorReopen
        case .rateLimited: key = MKey.errorRateLimit
        case .server: key = MKey.errorServer
        }
        return mt(key)
    }
}
