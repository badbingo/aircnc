import Foundation

struct NotificationMessageRoute: Equatable, Identifiable {
    let id: String
    let conversation: MessageConversation

    var tenancyID: String { conversation.tenancy.id }
    var propertyID: String? { conversation.tenancy.propertyId.nilIfEmpty }
    var unitID: String? { conversation.tenancy.unitId?.nilIfEmpty }
}

struct NotificationMaintenanceRoute: Equatable, Identifiable {
    let id: String
    let request: MaintenanceRequest
    let context: MaintenanceContext
}

struct NotificationInvitationRoute: Equatable, Identifiable {
    let id: String
    let propertyID: String
    let unitID: String?
    let unitName: String
}

enum NotificationResourceRoute: Identifiable {
    case message(NotificationMessageRoute)
    case maintenance(NotificationMaintenanceRoute)
    case invitation(NotificationInvitationRoute)

    var id: String {
        switch self {
        case let .message(route): "message.\(route.id)"
        case let .maintenance(route): "maintenance.\(route.id)"
        case let .invitation(route): "invitation.\(route.id)"
        }
    }
}

@MainActor
struct NotificationResourceLoader {
    let messages: MessagesDataServicing?
    let maintenance: MaintenanceDataServicing?
    let invitations: InvitationDataServicing?
    let memberships: [Membership]
    let tokenProvider: () async throws -> String

    func load(_ notification: AppNotification) async throws -> NotificationResourceRoute? {
        guard let resourceID = notification.resourceID?.nilIfEmpty else { return nil }
        let token = try await tokenProvider()
        switch notification.resourceType {
        case "message":
            guard let messages, let tenancyID = notification.tenancyID?.nilIfEmpty else {
                throw NotificationServiceError.notAccessible
            }
            // The explicit get_messages call is a second resource-level check.
            // ChatView continues pagination/read authorization after opening.
            _ = try await messages.getMessages(
                tenancyId: tenancyID, beforeSeq: nil, limit: 40, accessToken: token
            )
            let conversations = try await messages.listConversations(accessToken: token)
            guard let conversation = conversations.first(where: {
                $0.tenancy.id == tenancyID
                    && (notification.propertyID == nil || $0.tenancy.propertyId == notification.propertyID)
                    && (notification.unitID == nil || $0.tenancy.unitId == notification.unitID)
            }) else {
                throw NotificationServiceError.notAccessible
            }
            return .message(NotificationMessageRoute(id: resourceID, conversation: conversation))

        case "maintenance_request":
            guard let maintenance else { throw NotificationServiceError.notAccessible }
            let request = try await maintenance.getRequest(requestId: resourceID, accessToken: token)
            guard request.id == resourceID,
                  notification.propertyID == nil || request.propertyId == notification.propertyID,
                  notification.tenancyID == nil || request.tenancyId?.nilIfEmpty == notification.tenancyID,
                  notification.unitID == nil || request.unitId == notification.unitID else {
                throw NotificationServiceError.notAccessible
            }
            let context = MaintenanceContext(
                propertyId: request.propertyId,
                unitId: request.unitId,
                tenancyId: request.tenancyId?.nilIfEmpty,
                isLandlord: request.viewerRole == "landlord",
                canWrite: request.writable
            )
            return .maintenance(NotificationMaintenanceRoute(id: resourceID, request: request, context: context))

        case "invitation":
            guard let invitations,
                  let propertyID = notification.propertyID?.nilIfEmpty
                    ?? memberships.first(where: {
                        $0.appRole == .landlord
                            && ($0.normalizedUnitId == notification.unitID?.nilIfEmpty
                                || (notification.unitID?.nilIfEmpty == nil && $0.normalizedUnitId == nil))
                    })?.propertyId.nilIfEmpty else {
                throw NotificationServiceError.notAccessible
            }
            let unitID = notification.unitID?.nilIfEmpty
            let rows = try await invitations.loadInvitations(
                propertyId: propertyID, unitId: unitID, accessToken: token
            )
            guard rows.contains(where: { $0.id == resourceID }) else {
                throw NotificationServiceError.notAccessible
            }
            let membership = memberships.first {
                $0.propertyId == propertyID
                    && $0.appRole == .landlord
                    && $0.normalizedUnitId == unitID
            } ?? memberships.first {
                $0.propertyId == propertyID && $0.appRole == .landlord
            }
            guard let membership else { throw NotificationServiceError.notAccessible }
            return .invitation(NotificationInvitationRoute(
                id: resourceID,
                propertyID: propertyID,
                unitID: unitID,
                unitName: unitID == nil ? membership.propertyName : membership.scopeDisplayName
            ))

        default:
            return nil
        }
    }
}
