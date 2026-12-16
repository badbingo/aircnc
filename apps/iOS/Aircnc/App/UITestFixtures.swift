import Foundation
import UIKit

#if DEBUG
@MainActor
enum UITestFixtures {
    static let marker = "-uiTestAuth"

    static func makeAppModelIfRequested(
        launchArguments: [String],
        userDefaults: UserDefaults,
        preferredLanguages: [String]
    ) -> AppModel? {
        guard launchArguments.contains(marker) else { return nil }
        // UI tests must start from a deterministic context without deleting a
        // real account's saved selection.
        if launchArguments.contains("-uiResetContext") {
            for key in userDefaults.dictionaryRepresentation().keys where key.hasPrefix(LocalPreferenceStore.contextKeyPrefix) {
                userDefaults.removeObject(forKey: key)
            }
        }
        let auth = MockAuthService()
        let accounts = MockAccountService()
        if launchArguments.contains("-uiTenantEnded") { accounts.markTenantMembershipsEnded() }
        if launchArguments.contains("-uiPropertyScopeSummaries") { accounts.replaceLandlordUnitRowsWithSummaries() }
        if launchArguments.contains("-uiNoMemberships") { accounts.rows = [] }
        if launchArguments.contains("-uiWholeHomeCover") {
            accounts.rows = accounts.rows.filter { $0.role != "landlord" }
            accounts.rows.append(Membership(
                membershipId: "owner-property-scope",
                propertyId: "property-owner",
                propertyName: "Owner Residence",
                unitId: "",
                unitName: "",
                tenancyId: nil,
                role: "landlord",
                status: "active",
                joinedAt: nil,
                city: "Austin",
                state: "TX",
                propertyType: "single_family"
            ))
        }
        if launchArguments.contains("-uiFailProfileSave") { accounts.failProfileSave = true }
        let properties: MockPropertyDataService = launchArguments.contains("-uiHouseholdRoster") || launchArguments.contains("-uiServiceSummary") || launchArguments.contains("-uiPrivateDetails") || launchArguments.contains("-uiPrivatePartialDetails") || launchArguments.contains("-uiFailPrivateOverviewLoad") || launchArguments.contains("-uiR8DeepLinks")
            ? HouseholdPropertyDataService(
                accounts: accounts,
                showUnitPhotos: launchArguments.contains("-uiUnitPhotos"),
                showWholeHomeCover: launchArguments.contains("-uiWholeHomeCover"),
                serviceSummary: launchArguments.contains("-uiServiceSummary")
            )
            : MockPropertyDataService(accounts: accounts)
        properties.failNextUnitLoad = launchArguments.contains("-uiFailFirstUnitLoad")
        properties.failNextItemLoad = launchArguments.contains("-uiFailFirstItemLoad")
        properties.armItemRefreshFailureAfterNextCreate = launchArguments.contains("-uiFailItemRefreshAfterCreate")
        if let index = launchArguments.firstIndex(of: "-uiFailUnitLoadOnCall"),
           let call = Int(launchArguments[index + 1]) {
            properties.failUnitLoadOnCall = call
        }
        if launchArguments.contains("-uiLegacyInferredWholeHome") {
            properties.markOwnerLegacyInferredWholeHome()
        }
        if launchArguments.contains("-uiSingleUnitMultiUnit") {
            properties.markOwnerSingleUnitMultiUnit()
        }
        if launchArguments.contains("-uiThreeUnits") {
            properties.markOwnerThreeUnits()
        }
        if launchArguments.contains("-uiR7BlockedPropertyDelete") {
            properties.markR7BlockedPropertyDelete()
        }
        if launchArguments.contains("-uiWholeHomeCover") {
            properties.markOwnerWholeHomeForCover()
        }
        properties.returnNoUnits = launchArguments.contains("-uiNoUnits")
        properties.returnNoProperties = launchArguments.contains("-uiNoProperties")
            || launchArguments.contains("-uiNoMemberships")
        properties.failNextPropertyLoad = launchArguments.contains("-uiFailFirstPropertyLoad")
            || launchArguments.contains("-uiFailFirstOwnedPropertyLoad")
        properties.skippedPropertyLoadsBeforeFailure = launchArguments.contains("-uiFailFirstPropertyLoad") ? 1 : 0
        let invitations = MockInvitationDataService(accounts: accounts)
        let visibility = MockProfileVisibilityDataService()
        let rental = MockMyRentalDataService()
        let messages = MockMessagesDataService(launchArguments: launchArguments)
        let maintenance = MockMaintenanceDataService(launchArguments: launchArguments)
        let household = MockHouseholdService(launchArguments: launchArguments)
        let store = MockSessionStore()
        let apple = MockAppleCoordinator()
        let session = AppSessionModel(
            isConfigured: true,
            auth: auth,
            accounts: accounts,
            propertyData: properties,
            invitationData: invitations,
            profileVisibilityData: visibility,
            rentalData: rental,
            messagesData: launchArguments.contains("-uiNoMessages") ? nil : messages,
            maintenanceData: maintenance,
            householdServiceData: household,
            notificationsData: launchArguments.contains("-uiNotificationMaintenance") ? MockNotificationDataService() : nil,
            sessionStore: store,
            emailLinks: EmailLinkCoordinator(auth: auth, verifierStore: MockPKCEStore()),
            contextStore: LocalPreferenceStore(userDefaults: userDefaults),
            apple: apple
        )
        let model = AppModel(
            userDefaults: userDefaults,
            preferredLanguages: preferredLanguages,
            launchArguments: launchArguments,
            environment: [:],
            infoDictionary: [:],
            session: session
        )
        model.marketplaceService = MockMarketplaceDataService()
        let screen = Self.screenArgument(in: launchArguments)
        if launchArguments.contains("-uiScreen"), screen == "home" {
            Task { @MainActor in await session.activate(MockAuthService.session(userId: "ui-test-user")) }
        } else if screen == "invitation", launchArguments.contains("-uiInvitationSignedIn") {
            Task { @MainActor in await session.activate(MockAuthService.session(userId: "ui-test-user")) }
        }
        return model
    }

    private static func screenArgument(in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: "-uiScreen"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}

@MainActor
private final class MockAuthService: AuthServicing {
    var shouldFailCode = false
    var requests: [(email: String, options: EmailOTPOptions)] = []

    func requestEmailCode(email: String, options: EmailOTPOptions) async throws {
        requests.append((email, options))
    }

    func verifyEmailCode(email: String, code: String) async throws -> AuthSession {
        if shouldFailCode { throw AircncError(.invalidCredentials) }
        return Self.session(userId: "ui-test-user")
    }

    func exchangeAuthorizationCode(_ code: String, verifier: String) async throws -> AuthSession {
        Self.session(userId: "ui-test-user")
    }

    func fetchUser(accessToken: String) async throws -> AuthUser {
        AuthUser(id: "ui-test-user", email: "uitest@example.com")
    }

    func refreshedSession(_ session: AuthSession) async throws -> AuthSession {
        Self.session(userId: session.user.id)
    }

    func signOut(_ session: AuthSession?) async throws {}

    func signInWithApple(idToken: String, nonce: String) async throws -> AuthSession {
        Self.session(userId: "ui-test-apple-user")
    }

    static func session(userId: String) -> AuthSession {
        AuthSession(
            accessToken: "ui-test-access-token",
            refreshToken: "ui-test-refresh-token",
            expiresAt: Date().addingTimeInterval(3600),
            user: AuthUser(id: userId, email: "uitest@example.com")
        )
    }
}

@MainActor
private final class MockAccountService: AccountDataServicing {
    var profile = Profile(id: "ui-test-user", displayName: "Test User", preferredLanguage: .en)
    var failProfileSave = false
    var rows: [Membership] = [
        Membership(
            membershipId: "owner-membership-shared",
            propertyId: "property-owner",
            propertyName: "Owner Residence",
            unitId: "unit-landlord-a",
            unitName: "Owner Unit A",
            tenancyId: nil,
            role: "landlord",
            status: "active",
            joinedAt: nil
        ),
        Membership(
            membershipId: "owner-membership-shared",
            propertyId: "property-owner",
            propertyName: "Owner Residence",
            unitId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
            unitName: "Owner Unit B",
            tenancyId: nil,
            role: "landlord",
            status: "active",
            joinedAt: nil
        ),
        Membership(
            membershipId: "tenant-membership",
            propertyId: "property-rental",
            propertyName: "Rental Home",
            unitId: "unit-tenant-a",
            unitName: "Tenant Unit A",
            tenancyId: "tenancy-a",
            role: "tenant",
            status: "active",
            joinedAt: nil
        )
    ]
    var updateCalls = 0

    func replaceLandlordUnitRowsWithSummaries() {
        let landlordRows = rows.filter { $0.appRole == .landlord }
        let byProperty = Dictionary(grouping: landlordRows, by: \.propertyId)
        var seenProperties = Set<String>()
        rows = rows.compactMap { row -> Membership? in
            guard row.appRole == .landlord else { return row }
            guard seenProperties.insert(row.propertyId).inserted else { return nil }
            let summaries = byProperty[row.propertyId]?.compactMap { unit -> MembershipUnitSummary? in
                guard let id = unit.unitId.nilIfEmpty else { return nil }
                return MembershipUnitSummary(
                    id: id,
                    name: unit.unitName,
                    usageMode: unit.usageMode,
                    activeTenancyId: unit.activeTenancyId,
                    bedrooms: unit.bedrooms,
                    bathrooms: unit.bathrooms,
                    squareFeet: unit.squareFeet,
                    status: unit.unitStatus
                )
            } ?? []
            return Membership(
                membershipId: row.membershipId,
                propertyId: row.propertyId,
                propertyName: row.propertyName,
                unitId: "",
                unitName: "",
                tenancyId: nil,
                role: row.role,
                status: row.status,
                joinedAt: row.joinedAt,
                usageMode: nil,
                activeTenancyId: nil,
                bedrooms: row.bedrooms,
                bathrooms: row.bathrooms,
                squareFeet: row.squareFeet,
                unitStatus: nil,
                city: row.city,
                state: row.state,
                propertyType: row.propertyType,
                unitSummaries: summaries
            )
        }
    }

    func markTenantMembershipsEnded() {
        rows = rows.map { row in
            guard row.appRole == .tenant else { return row }
            return Membership(
                membershipId: row.membershipId, propertyId: row.propertyId,
                propertyName: row.propertyName, unitId: row.unitId,
                unitName: row.unitName, tenancyId: row.tenancyId,
                role: row.role, status: "ended", joinedAt: row.joinedAt
            )
        }
    }

    func loadProfile(userId: String, accessToken: String) async throws -> Profile {
        Profile(id: userId, displayName: profile.displayName, preferredLanguage: profile.preferredLanguage)
    }

    func updateProfile(_ profile: Profile, accessToken: String) async throws -> Profile {
        updateCalls += 1
        if failProfileSave { throw AircncError(.server) }
        self.profile = profile
        return profile
    }

    func loadMemberships(accessToken: String) async throws -> [Membership] { rows }
}

@MainActor
private class MockPropertyDataService: PropertyDataServicing {
    private let accounts: MockAccountService
    var failNextUnitLoad = false
    var failNextItemLoad = false
    var armItemRefreshFailureAfterNextCreate = false
    var failNextItemRefresh = false
    var failUnitLoadOnCall: Int?
    var unitLoadCallCount = 0
    var returnNoUnits = false
    var returnNoProperties = false
    var failNextPropertyLoad = false
    var skippedPropertyLoadsBeforeFailure = 0
    private var properties: [PropertyRecord] = []
    private let initialProperty = PropertyRecord(
        id: "property-owner", ownerId: "ui-test-user", name: "Owner Residence",
        addressLine1: "100 Main St", addressLine2: nil, city: "Austin", state: "TX",
        postalCode: "78701", country: "US", propertyType: "single_family", layoutMode: .multiUnit, rentalIntent: .undecided, archivedAt: nil
    )
    private var property: PropertyRecord {
        get { properties[0] }
        set { properties[0] = newValue }
    }
    private var units = [
        UnitRecord(id: "unit-landlord-a", propertyId: "property-owner", name: "Owner Unit A", bedrooms: 2, bathrooms: 1, squareFeet: 900, status: "occupied", archivedAt: nil),
        UnitRecord(id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", propertyId: "property-owner", name: "Owner Unit B", bedrooms: 1, bathrooms: 1, squareFeet: 620, status: "available", archivedAt: nil)
    ]
    private var items = [
        ProfileItemRecord(id: "item-a", propertyId: "property-owner", unitId: "unit-landlord-a", category: "internet", title: "Unit A Wi-Fi", body: "Network: unit-a-private", sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
    ]
    private var attachments: [AttachmentRecord] = []
    private var audit: [AuditEventRecord] = []
    private var sequence = 1
    private var r7BlocksPropertyDelete = false

    func markR7BlockedPropertyDelete() { r7BlocksPropertyDelete = true }

    init(accounts: MockAccountService) {
        self.accounts = accounts
        properties = [initialProperty]
    }

    func markOwnerWholeHomeForCover() {
        property.layoutMode = .wholeHome
        units.removeAll { $0.propertyId == property.id }
    }

    func markOwnerSingleUnitMultiUnit() {
        property.layoutMode = .multiUnit
        units.removeAll { $0.id == "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb" }
    }

    func markOwnerThreeUnits() {
        property.layoutMode = .multiUnit
        units[0].usageMode = "rental_ready"
        units[1].usageMode = "owner_occupied"
        units.append(UnitRecord(
            id: "unit-landlord-c", propertyId: "property-owner", name: "Owner Unit C",
            bedrooms: nil, bathrooms: 1, squareFeet: nil, status: "unavailable",
            usageMode: "unavailable", archivedAt: nil
        ))
    }

    func markOwnerLegacyInferredWholeHome() {
        property.layoutMode = nil
        property.rentalIntent = nil
        if let index = units.firstIndex(where: { $0.id == "unit-landlord-a" }) {
            let unit = units[index]
            units[index] = UnitRecord(
                id: unit.id, propertyId: unit.propertyId, name: "整套住宅",
                bedrooms: unit.bedrooms, bathrooms: unit.bathrooms,
                squareFeet: unit.squareFeet, status: unit.status,
                usageMode: unit.usageMode, archivedAt: unit.archivedAt
            )
        }
        if let index = units.firstIndex(where: { $0.id == "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb" }) {
            let unit = units[index]
            units[index] = UnitRecord(
                id: unit.id, propertyId: unit.propertyId, name: unit.name,
                bedrooms: unit.bedrooms, bathrooms: unit.bathrooms,
                squareFeet: unit.squareFeet, status: unit.status,
                usageMode: unit.usageMode, archivedAt: "2026-12-01T00:00:00Z"
            )
        }
    }

    func loadProperties(ownerId: String, accessToken: String) async throws -> [PropertyRecord] {
        if skippedPropertyLoadsBeforeFailure > 0 {
            skippedPropertyLoadsBeforeFailure -= 1
        } else if failNextPropertyLoad {
            failNextPropertyLoad = false
            throw AircncError(.server)
        }
        return returnNoProperties ? [] : properties
    }
    func createProperty(_ draft: PropertyDraft, accessToken: String) async throws -> PropertyRecord {
        // Empty-portfolio fixtures model the pre-create state. Once the first
        // property is created it must be visible to the workspace scope check.
        returnNoProperties = false
        sequence += 1
        let created = PropertyRecord(id: "property-\(sequence)", ownerId: "ui-test-user", name: draft.trimmedName, addressLine1: draft.addressLine1, addressLine2: draft.addressLine2, city: draft.city, state: draft.state, postalCode: draft.postalCode, country: draft.country, propertyType: draft.propertyType, layoutMode: draft.layoutMode, rentalIntent: draft.rentalIntent, bedrooms: Double(draft.bedrooms), bathrooms: Double(draft.bathrooms), squareFeet: Int(draft.squareFeet), archivedAt: nil)
        accounts.rows.append(Membership(
            membershipId: "owner-membership-\(created.id)",
            propertyId: created.id,
            propertyName: created.name,
            unitId: "",
            unitName: "",
            tenancyId: nil,
            role: "landlord",
            status: "active",
            joinedAt: nil,
            bedrooms: nil,
            bathrooms: nil,
            squareFeet: nil,
            city: created.city,
            state: created.state,
            propertyType: created.propertyType
        ))
        properties.append(created)
        return created
    }
    func loadProperty(id: String, accessToken: String) async throws -> PropertyRecord {
        properties.first { $0.id == id } ?? property
    }
    func updateProperty(id: String, draft: PropertyDraft, archived: Bool?, accessToken: String) async throws -> PropertyRecord {
        if let archived {
            property.archivedAt = archived ? "2026-12-07T00:00:00Z" : nil
        } else {
            property.name = draft.trimmedName
            if !draft.preservesUnsetLayoutMode {
                property.layoutMode = draft.layoutMode
            }
            if !draft.preservesUnsetRentalIntent {
                property.rentalIntent = draft.rentalIntent
            }
            property.bedrooms = Double(draft.bedrooms)
            property.bathrooms = Double(draft.bathrooms)
            property.squareFeet = Int(draft.squareFeet)
        }
        return property
    }
    func createUnit(propertyId: String, draft: UnitDraft, accessToken: String) async throws -> UnitRecord {
        sequence += 1
        let unit = UnitRecord(id: "unit-\(sequence)", propertyId: propertyId, name: draft.trimmedName, bedrooms: Double(draft.bedrooms), bathrooms: Double(draft.bathrooms), squareFeet: Int(draft.squareFeet), status: draft.status, usageMode: draft.usageMode, archivedAt: nil)
        units.append(unit)
        return unit
    }
    func loadUnits(propertyId: String, accessToken: String) async throws -> [UnitRecord] {
        unitLoadCallCount += 1
        if failNextUnitLoad {
            failNextUnitLoad = false
            throw AircncError(.server)
        }
        if failUnitLoadOnCall == unitLoadCallCount {
            throw AircncError(.server)
        }
        if returnNoUnits { return [] }
        let layout = properties.first(where: { $0.id == propertyId })?.layoutMode
        if layout == .wholeHome { return [] }
        return units.filter { $0.propertyId == propertyId }
    }
    func updateUnit(id: String, propertyId: String, draft: UnitDraft, archived: Bool?, accessToken: String) async throws -> UnitRecord {
        guard let index = units.firstIndex(where: { $0.id == id }) else { throw PropertyWorkbenchError.scope }
        units[index].name = draft.trimmedName
        units[index].status = draft.status
        units[index].usageMode = draft.usageMode
        units[index].archivedAt = archived == true ? "2026-12-07T00:00:00Z" : nil
        return units[index]
    }
    func loadItems(propertyId: String, unitId: String?, accessToken: String) async throws -> [ProfileItemRecord] {
        if failNextItemLoad || failNextItemRefresh {
            failNextItemLoad = false
            failNextItemRefresh = false
            throw AircncError(.server)
        }
        return items.filter { $0.propertyId == propertyId && $0.unitId == unitId }
    }
    func createItem(propertyId: String, unitId: String?, draft: ProfileItemDraft, accessToken: String) async throws -> ProfileItemRecord {
        sequence += 1
        let item = ProfileItemRecord(id: "item-\(sequence)", propertyId: propertyId, unitId: unitId, category: draft.category.rawValue, title: draft.trimmedTitle, body: draft.body, sortOrder: draft.sortOrder, archivedAt: nil, createdAt: nil, updatedAt: nil)
        items.append(item)
        if armItemRefreshFailureAfterNextCreate {
            armItemRefreshFailureAfterNextCreate = false
            failNextItemRefresh = true
        }
        audit.insert(AuditEventRecord(id: Int64(sequence), action: "profile_item.created", entityType: "profile_item", createdAt: nil), at: 0)
        return item
    }
    func deleteItem(_ item: ProfileItemRecord, accessToken: String) async throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { throw PropertyWorkbenchError.scope }
        items.remove(at: index)
        attachments.removeAll { $0.profileItemId == item.id }
    }
    func deleteAttachment(_ attachment: AttachmentRecord, accessToken: String) async throws {
        attachments.removeAll { $0.id == attachment.id }
    }
    func deleteProperty(id: String, accessToken: String) async throws -> PropertyDeletionResult {
        if r7BlocksPropertyDelete {
            return PropertyDeletionResult(deleted: false, reason: "dependencies", dependencies: [PropertyDeletionDependency(table: "tenancies", count: 1)])
        }
        guard properties.contains(where: { $0.id == id }) else { throw PropertyWorkbenchError.scope }
        properties.removeAll { $0.id == id }
        units.removeAll { $0.propertyId == id }
        return PropertyDeletionResult(deleted: true, reason: nil, dependencies: [])
    }
    func deleteUnit(id: String, propertyId: String, accessToken: String) async throws -> PropertyDeletionResult {
        guard let index = units.firstIndex(where: { $0.id == id && $0.propertyId == propertyId }) else { throw PropertyWorkbenchError.scope }
        if units.filter({ $0.propertyId == propertyId }).count <= 1 {
            return PropertyDeletionResult(deleted: false, reason: "last_unit", dependencies: [])
        }
        units.remove(at: index)
        return PropertyDeletionResult(deleted: true, reason: nil, dependencies: [])
    }
    func updateItem(_ item: ProfileItemRecord, draft: ProfileItemDraft, archived: Bool?, accessToken: String) async throws -> ProfileItemRecord {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { throw PropertyWorkbenchError.scope }
        items[index].title = draft.trimmedTitle
        items[index].body = draft.body
        items[index].category = draft.category.rawValue
        items[index].archivedAt = archived == true ? "2026-12-07T00:00:00Z" : nil
        return items[index]
    }
    func loadAttachments(propertyId: String, unitId: String?, accessToken: String) async throws -> [AttachmentRecord] {
        attachments.filter { $0.propertyId == propertyId && $0.unitId == unitId }
    }
    func addAttachment(to item: ProfileItemRecord, file: AttachmentFile, accessToken: String) async throws -> AttachmentRecord {
        sequence += 1
        let attachment = AttachmentRecord(id: "attachment-\(sequence)", profileItemId: item.id, propertyId: item.propertyId, unitId: item.unitId, storagePath: PropertyFilePath.make(propertyId: item.propertyId, unitId: item.unitId, itemId: item.id, attachmentId: "attachment-\(sequence)", file: file), originalName: file.originalName, mimeType: file.mimeType, sizeBytes: file.data.count, readyAt: nil, archivedAt: nil, createdAt: nil)
        attachments.append(attachment)
        return attachment
    }
    func updateAttachment(_ attachment: AttachmentRecord, archived: Bool, accessToken: String) async throws -> AttachmentRecord {
        guard let index = attachments.firstIndex(where: { $0.id == attachment.id }) else { throw PropertyWorkbenchError.scope }
        attachments[index].archivedAt = archived ? "2026-12-07T00:00:00Z" : nil
        return attachments[index]
    }
    func signedAttachmentURL(_ attachment: AttachmentRecord, accessToken: String) async throws -> URL {
        URL(string: "https://example.supabase.co/storage/v1/object/sign/property-files/example?token=expired")!
    }
    func loadAudit(propertyId: String, unitId: String?, accessToken: String) async throws -> [AuditEventRecord] { audit }
}

@MainActor
private final class HouseholdPropertyDataService: MockPropertyDataService, PropertyV2DataServicing, MaintenancePlanDataServicing {
    private let showUnitPhotos: Bool
    private let showWholeHomeCover: Bool
    private let failFirstDeletion: Bool
    private let failPrivateLoads: Bool
    private var assetDeleteAttempts = 0
    private var planDeleteAttempts = 0
    private var assets: [PropertyAssetRecord] = []
    private var plans: [MaintenancePlan] = []
    private var privateRecord: PropertyPrivateDetailsRecord?
    private var privateDeleteAttempts = 0
    private var privateSaveAttempts = 0

    init(accounts: MockAccountService, showUnitPhotos: Bool, showWholeHomeCover: Bool = false, serviceSummary: Bool = false) {
        self.showUnitPhotos = showUnitPhotos
        self.showWholeHomeCover = showWholeHomeCover
        let arguments = ProcessInfo.processInfo.arguments
        self.failFirstDeletion = arguments.contains("-uiDeleteFailureOnce")
        self.failPrivateLoads = arguments.contains("-uiFailPrivateOverviewLoad")
        super.init(accounts: accounts)
        if serviceSummary { seedServiceSummary() }
        if arguments.contains("-uiPrivateDetails") {
            privateRecord = Self.makePrivateRecord(propertyID: accounts.rows.first?.propertyId ?? "property-owner")
        } else if arguments.contains("-uiPrivatePartialDetails") {
            privateRecord = Self.makePartialPrivateRecord(propertyID: accounts.rows.first?.propertyId ?? "property-owner")
        }
    }

    func loadPhotos(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [UnitPhotoRecord] {
        if showWholeHomeCover, scope == .propertyPublic {
            return [UnitPhotoRecord(
                id: "property-photo-a",
                propertyId: propertyID,
                unitId: nil,
                storagePath: "\(propertyID)/property-a.jpg",
                caption: "",
                sortOrder: 0,
                isCover: true,
                sharedWithTenants: true,
                width: 120,
                height: 120,
                sizeBytes: nil,
                archivedAt: nil,
                createdAt: nil,
                updatedAt: nil
            )]
        }
        guard showUnitPhotos, scope == .unit("unit-landlord-a") else { return [] }
        return [UnitPhotoRecord(
            id: "unit-photo-a",
            propertyId: propertyID,
            unitId: scope.unitID,
            storagePath: "test/unit-a.jpg",
            caption: "",
            sortOrder: 0,
            isCover: true,
            sharedWithTenants: false,
            width: 120,
            height: 120,
            sizeBytes: nil,
            archivedAt: nil,
            createdAt: nil,
            updatedAt: nil
        )]
    }
    func registerPhoto(_ photo: UnitPhotoRecord, accessToken: String) async throws -> UnitPhotoRecord { photo }
    func updatePhoto(_ photo: UnitPhotoRecord, caption: String, sortOrder: Int, sharedWithTenants: Bool?, isCover: Bool?, archived: Bool?, accessToken: String) async throws -> UnitPhotoRecord { photo }
    func deletePhoto(_ photo: UnitPhotoRecord, propertyID: String, unitID: String?, accessToken: String) async throws {}
    func uploadPhotoObject(propertyID: String, unitID: String?, photoID: String, data: Data, format: UnitPhotoFormat, retry: Bool, accessToken: String) async throws {}
    func deletePhotoObject(propertyID: String, unitID: String?, photoID: String, format: UnitPhotoFormat, accessToken: String) async throws {}
    func downloadPhotoData(bucket: String, storagePath: String, namespaceID: String, accessToken: String) async throws -> Data {
        let isPropertyCover = showWholeHomeCover
            && namespaceID == "property-owner"
            && storagePath == "property-owner/property-a.jpg"
        guard isPropertyCover || (showUnitPhotos && namespaceID == "unit-landlord-a") else {
            throw AircncError(.server)
        }
        let size = CGSize(width: 240, height: 180)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.20, green: 0.39, blue: 0.34, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.83, green: 0.79, blue: 0.66, alpha: 1).setFill()
            context.fill(CGRect(x: 28, y: 76, width: 184, height: 76))
            UIColor(red: 0.12, green: 0.23, blue: 0.21, alpha: 1).setFill()
            context.fill(CGRect(x: 96, y: 104, width: 42, height: 48))
        }
        return image.jpegData(compressionQuality: 0.85) ?? Data()
    }
    func loadPrivateDetails(propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord? {
        if failPrivateLoads { throw AircncError(.server) }
        guard privateRecord?.propertyId == propertyID else { return nil }
        return privateRecord
    }

    func savePrivateDetails(_ draft: PrivatePropertyDraft, propertyID: String, accessToken: String) async throws -> PropertyPrivateDetailsRecord {
        privateSaveAttempts += 1
        if ProcessInfo.processInfo.arguments.contains("-uiPrivateSaveFailureOnce"), privateSaveAttempts == 1 {
            throw AircncError(.server)
        }
        let purchase = PropertyDate.dateParts(draft.purchaseYear)
        let renewal = PropertyDate.dateParts(draft.insuranceRenewsOn)
        let saved = PropertyPrivateDetailsRecord(
            id: privateRecord?.id ?? "private-row-1",
            propertyId: propertyID,
            yearBuilt: Int(draft.yearBuilt),
            renovatedYear: Int(draft.renovatedYear),
            purchasedOn: purchase?.date,
            purchaseYear: purchase?.year,
            purchasePrice: draft.purchasePrice.isEmpty ? nil : Decimal(string: draft.purchasePrice),
            purchaseCurrency: draft.purchaseCurrency,
            lotSquareFeet: Int(draft.lotSquareFeet),
            insuranceNote: draft.insuranceNote,
            taxNote: draft.taxNote,
            privateNote: draft.privateNote,
            ownershipType: draft.ownershipType,
            ownershipEntity: draft.ownershipEntity,
            parcelAPN: draft.parcelAPN,
            insuranceProvider: draft.insuranceProvider,
            insurancePolicyNumber: draft.insurancePolicyNumber,
            insuranceCoverageAmount: draft.decimal(draft.insuranceCoverageAmount),
            insuranceRenewsOn: renewal?.date,
            insuranceRenewsYear: renewal?.year,
            annualPropertyTax: draft.decimal(draft.annualPropertyTax),
            hoaName: draft.hoaName,
            hoaAmount: draft.decimal(draft.hoaAmount),
            hoaFrequency: draft.hoaFrequency,
            mortgageLender: draft.mortgageLender,
            mortgageMonthlyAmount: draft.decimal(draft.mortgageMonthlyAmount),
            updatedAt: "2026-12-12T00:00:00Z"
        )
        privateRecord = saved
        return saved
    }

    func deletePrivateDetails(_ record: PropertyPrivateDetailsRecord, accessToken: String) async throws {
        privateDeleteAttempts += 1
        if ProcessInfo.processInfo.arguments.contains("-uiPrivateDeleteFailureOnce"), privateDeleteAttempts == 1 {
            throw AircncError(.server)
        }
        guard privateRecord == record else { throw PropertyWorkbenchError.scope }
        privateRecord = nil
    }
    func loadAssets(propertyID: String, scope: PropertyContentScope, accessToken: String) async throws -> [PropertyAssetRecord] {
        assets.filter { $0.propertyId == propertyID && scope.matches(propertyID: propertyID, unitID: $0.unitId) }
    }
    func createAsset(propertyID: String, draft: AssetDraft, accessToken: String) async throws -> PropertyAssetRecord { throw AircncError(.server) }
    func updateAsset(_ asset: PropertyAssetRecord, draft: AssetDraft, archived: Bool?, accessToken: String) async throws -> PropertyAssetRecord { throw AircncError(.server) }
    func deleteAsset(_ asset: PropertyAssetRecord, accessToken: String) async throws {
        assetDeleteAttempts += 1
        if failFirstDeletion, assetDeleteAttempts == 1 { throw AircncError(.server) }
        guard let index = assets.firstIndex(where: { $0.id == asset.id && $0.propertyId == asset.propertyId }) else {
            throw AircncError(.server)
        }
        assets.remove(at: index)
    }
    func listPlans(propertyId: String, unitId: String?, includeAllUnits: Bool = false, accessToken: String) async throws -> [MaintenancePlan] {
        plans.filter {
            $0.propertyId == propertyId && (includeAllUnits || $0.unitId == unitId)
        }
    }
    func createPlan(_ draft: MaintenancePlanDraft, accessToken: String) async throws -> MaintenancePlan { throw AircncError(.server) }
    func updatePlan(_ plan: MaintenancePlan, update: MaintenancePlanUpdate, accessToken: String) async throws -> MaintenancePlan { throw AircncError(.server) }
    func setPlanActive(_ plan: MaintenancePlan, isActive: Bool, accessToken: String) async throws -> MaintenancePlan { throw AircncError(.server) }
    func deletePlan(_ plan: MaintenancePlan, accessToken: String) async throws {
        planDeleteAttempts += 1
        if failFirstDeletion, planDeleteAttempts == 1 { throw AircncError(.server) }
        guard let index = plans.firstIndex(where: { $0.id == plan.id && $0.propertyId == plan.propertyId }) else {
            throw AircncError(.server)
        }
        plans.remove(at: index)
    }
    func listCompletions(plan: MaintenancePlan, accessToken: String) async throws -> [MaintenancePlanCompletionRecord] { [] }
    func completePlan(_ plan: MaintenancePlan, completedOn: String, note: String, linkedRequestId: String?, accessToken: String) async throws -> MaintenancePlanCompletion { throw AircncError(.server) }

    private func seedServiceSummary() {
        let timestamp = "2026-12-11T00:00:00Z"
        assets = [
            makeAsset(id: "r4-asset-1", brand: "Samsung TV", archivedAt: nil),
            makeAsset(id: "r4-asset-2", brand: "Carrier AC", archivedAt: nil),
            makeAsset(id: "r4-asset-3", brand: "Old heater", archivedAt: timestamp)
        ]
        plans = [
            MaintenancePlan(
                id: "r4-plan-1", propertyId: "property-owner", unitId: "unit-landlord-a", assetId: "r4-asset-1",
                title: "Quarterly AC service", description: "", category: "hvac", intervalValue: 3,
                intervalUnit: .month, lastCompletedOn: nil, nextDueOn: "2026-12-20", remindDaysBefore: 7, isActive: true
            ),
            MaintenancePlan(
                id: "r4-plan-2", propertyId: "property-owner", unitId: "unit-landlord-a", assetId: nil,
                title: "Annual inspection", description: "", category: "inspection", intervalValue: 1,
                intervalUnit: .year, lastCompletedOn: nil, nextDueOn: "2027-01-10", remindDaysBefore: 14, isActive: false
            )
        ]
    }

    private func makeAsset(id: String, brand: String, archivedAt: String?) -> PropertyAssetRecord {
        PropertyAssetRecord(
            id: id, propertyId: "property-owner", unitId: "unit-landlord-a",
            category: "appliance", brand: brand, model: "R4", serialNumber: "",
            installedOn: nil, purchasedOn: "2026-01-01", purchasePrice: nil,
            purchaseCurrency: "USD", supplierName: "", supplierPhone: "", supplierWebsite: "",
            warrantyStartsOn: nil, warrantyEndsOn: nil, supportPhone: "", supportWebsite: "",
            notes: "R4 synthetic fixture", archivedAt: archivedAt,
            createdAt: "2026-12-11T00:00:00Z", updatedAt: timestampForFixture
        )
    }

    private var timestampForFixture: String { "2026-12-11T00:00:00Z" }

    private static func makePartialPrivateRecord(propertyID: String) -> PropertyPrivateDetailsRecord {
        var record = makePrivateRecord(propertyID: propertyID)
        record.yearBuilt = 2008
        record.renovatedYear = nil
        record.purchasedOn = nil
        record.purchaseYear = nil
        record.purchasePrice = nil
        record.purchaseCurrency = ""
        record.lotSquareFeet = nil
        record.insuranceNote = ""
        record.taxNote = ""
        record.privateNote = ""
        record.ownershipType = nil
        record.ownershipEntity = ""
        record.parcelAPN = ""
        record.insuranceProvider = ""
        record.insurancePolicyNumber = ""
        record.insuranceCoverageAmount = nil
        record.insuranceRenewsOn = nil
        record.insuranceRenewsYear = nil
        record.annualPropertyTax = nil
        record.hoaName = ""
        record.hoaAmount = nil
        record.hoaFrequency = nil
        record.mortgageLender = ""
        record.mortgageMonthlyAmount = nil
        return record
    }

    private static func makePrivateRecord(propertyID: String) -> PropertyPrivateDetailsRecord {
        PropertyPrivateDetailsRecord(
            id: "private-row-1",
            propertyId: propertyID,
            yearBuilt: 2008,
            renovatedYear: 2021,
            purchasedOn: "2019-06-18",
            purchaseYear: 2019,
            purchasePrice: Decimal(string: "865000"),
            purchaseCurrency: "USD",
            lotSquareFeet: 6200,
            insuranceNote: "Annual premium paid through December.",
            taxNote: "County statement kept in the secure folder.",
            privateNote: "Fixture-only private note.",
            ownershipType: .trust,
            ownershipEntity: "Example Family Trust",
            parcelAPN: "R8-TEST-001",
            insuranceProvider: "Example Insurance",
            insurancePolicyNumber: "TEST-POLICY-001",
            insuranceCoverageAmount: Decimal(string: "750000"),
            insuranceRenewsOn: "2027-06-30",
            annualPropertyTax: Decimal(string: "12600"),
            hoaName: "Example HOA",
            hoaAmount: Decimal(string: "420"),
            hoaFrequency: .monthly,
            mortgageLender: "Example Lender",
            mortgageMonthlyAmount: Decimal(string: "3150"),
            updatedAt: "2026-12-12T00:00:00Z"
        )
    }
}

@MainActor
private final class MockInvitationDataService: InvitationDataServicing {
    private let accounts: MockAccountService
    private var invitations: [UnitInvitation] = []
    private var tenancies: [TenancyRecord] = [
        TenancyRecord(id: "tenancy-active-a", propertyId: "property-owner", unitId: "unit-landlord-a", status: "active")
    ]
    private var members: [TenantMemberRecord] = [
        TenantMemberRecord(
            id: "member-active-a", tenancyId: "tenancy-active-a", userId: "tenant-user",
            role: "tenant", status: "active", joinedAt: "2026-12-01T00:00:00Z", removedAt: nil
        )
    ]
    private var sequence = 0
    private var offerPreviewEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiRentalOfferPreview")
    }
    private(set) var acceptedOfferWithoutConfirmation = false
    private var acceptedTokens = Set<String>()

    init(accounts: MockAccountService) {
        self.accounts = accounts
    }

    func loadInvitations(propertyId: String, unitId: String?, accessToken: String) async throws -> [UnitInvitation] {
        invitations.filter { $0.propertyId == propertyId && $0.unitId == unitId }
    }

    func createUnitInvitation(
        propertyId: String,
        unitId: String?,
        email: String,
        expiresInSeconds: Int,
        tenancyId: String?,
        role: String,
        accessToken: String
    ) async throws -> CreatedUnitInvitation {
        sequence += 1
        let token = "mock-invitation-token-\(sequence)"
        let id = "invitation-\(sequence)"
        let resolvedTenancy = tenancyId ?? "tenancy-new-\(sequence)"
        let expires = ISO8601DateFormatter().string(from: Date().addingTimeInterval(TimeInterval(expiresInSeconds)))
        let created = CreatedUnitInvitation(
            id: id, propertyId: propertyId, unitId: unitId, tenancyId: resolvedTenancy, email: email,
            role: role, status: "pending", expiresAt: expires,
            createdAt: "2026-12-07T00:00:00Z", token: token
        )
        invitations.insert(created.invitation, at: 0)
        acceptedTokens.insert(token)
        return created
    }

    func createRentalOffer(_ input: RentalOfferInput, accessToken: String) async throws -> CreatedUnitInvitation {
        try await createUnitInvitation(
            propertyId: input.propertyId, unitId: input.unitId, email: input.email,
            expiresInSeconds: input.expiresInSeconds, tenancyId: input.tenancyId,
            role: input.role, accessToken: accessToken
        )
    }

    func revokeUnitInvitation(id: String, accessToken: String) async throws {
        guard let index = invitations.firstIndex(where: { $0.id == id }) else {
            throw InvitationError.notFound
        }
        let old = invitations[index]
        invitations[index] = UnitInvitation(
            id: old.id, propertyId: old.propertyId, unitId: old.unitId, tenancyId: old.tenancyId, email: old.email,
            role: old.role, status: "revoked", expiresAt: old.expiresAt,
            acceptedAt: old.acceptedAt, revokedAt: "2026-12-07T01:00:00Z", createdAt: old.createdAt
        )
    }

    func previewUnitInvitation(token: String, accessToken: String?) async throws -> InvitationPreview {
        if token.contains("expired") {
            return preview(status: "expired")
        }
        if token.contains("revoked") {
            return preview(status: "revoked")
        }
        if token.contains("missing") {
            return preview(status: "not_found")
        }
        guard acceptedTokens.contains(token) || token.contains("mock-accept-token") else {
            throw InvitationError.notFound
        }
        return preview(status: "pending", offer: offerPreviewEnabled ? rentalOffer : nil)
    }

    func previewRentalOffer(token: String, accessToken: String?) async throws -> InvitationPreview {
        try await previewUnitInvitation(token: token, accessToken: accessToken)
    }

    func acceptRentalOffer(token: String, offer: RentalOfferPreview, confirmed: Bool, accessToken: String) async throws -> AcceptedInvitation {
        guard confirmed else { throw InvitationError.confirmationRequired }
        return try await acceptUnitInvitation(token: token, accessToken: accessToken)
    }

    func declineRentalOffer(token: String, accessToken: String) async throws {}

    private var rentalOffer: RentalOfferPreview {
        RentalOfferPreview(
            id: "offer-preview", status: "sent", version: 1,
            terms: RentalOfferTerms(
                monthlyRent: 4200, currency: "USD", deposit: 4200,
                startsOn: "2027-01-01", endsOn: "2027-12-31",
                paymentNote: "Rent due on the first day of each month.",
                additionalTerms: "No smoking inside the unit."
            ),
            termsHash: String(repeating: "a", count: 64),
            rules: RentalOfferRules(
                ruleVersionID: "rules-v1", version: 1, title: "Cottage rules",
                body: "Keep common areas clean. Quiet hours after 10 PM.",
                changeSummary: "Initial rules", effectiveAt: nil
            ),
            rulesHash: String(repeating: "b", count: 64),
            requiresRuleConfirmation: true, expiresAt: nil
        )
    }

    func acceptUnitInvitation(token: String, accessToken: String) async throws -> AcceptedInvitation {
        if token.contains("mismatch") { throw InvitationError.emailMismatch }
        if token.contains("expired") { throw InvitationError.expired }
        guard acceptedTokens.contains(token) || token.contains("mock-accept-token") else {
            throw InvitationError.notFound
        }
        let accepted = AcceptedInvitation(
            tenancyId: "tenancy-accepted", membershipId: "membership-accepted",
            unitId: "unit-invited", unitName: "Invited Unit", propertyId: "property-invited",
            propertyName: "Invited Residence", role: "tenant"
        )
        if !accounts.rows.contains(where: { $0.membershipId == accepted.membershipId }) {
            accounts.rows.append(Membership(
                membershipId: accepted.membershipId, propertyId: accepted.propertyId,
                propertyName: accepted.propertyName, unitId: accepted.unitId ?? "",
                unitName: accepted.unitName ?? "", tenancyId: accepted.tenancyId,
                role: accepted.role, status: "active", joinedAt: nil
            ))
        }
        return accepted
    }

    func loadActiveTenancies(propertyId: String, unitId: String?, accessToken: String) async throws -> [TenancyRecord] {
        tenancies.filter {
            $0.propertyId == propertyId && $0.unitId == unitId && $0.status == "active"
        }
    }

    func loadActiveMembers(tenancyIds: [String], accessToken: String) async throws -> [TenantMemberRecord] {
        members.filter { tenancyIds.contains($0.tenancyId) && $0.status == "active" }
    }

    func removeTenantMember(_ member: TenantMemberRecord, accessToken: String) async throws -> TenantMemberRecord {
        guard let index = members.firstIndex(where: { $0.id == member.id }) else {
            throw InvitationError.notFound
        }
        let updated = TenantMemberRecord(
            id: member.id, tenancyId: member.tenancyId, userId: member.userId,
            role: member.role, status: "removed", joinedAt: member.joinedAt,
            removedAt: "2026-12-07T02:00:00Z"
        )
        members[index] = updated
        return updated
    }

    func endTenancy(_ tenancy: TenancyRecord, propertyId: String, unitId: String?, accessToken: String) async throws -> TenancyRecord {
        guard let index = tenancies.firstIndex(where: {
            $0.id == tenancy.id && $0.propertyId == propertyId && $0.unitId == unitId
        }) else {
            throw InvitationError.scope
        }
        let ended = TenancyRecord(id: tenancy.id, propertyId: propertyId, unitId: unitId, status: "ended")
        tenancies[index] = ended
        return ended
    }

    private func preview(status: String, offer: RentalOfferPreview? = nil) -> InvitationPreview {
        InvitationPreview(
            status: status, unitName: "Invited Unit", propertyName: "Invited Residence",
            propertyCity: "Austin", invitedEmailHint: "t***@example.com",
            expiresAt: "2026-12-14T00:00:00Z", offer: offer
        )
    }
}

@MainActor
private final class MockProfileVisibilityDataService: ProfileVisibilityDataServicing {
    private var grants: [ProfileItemGrant] = [
        ProfileItemGrant(id: "grant-wifi", profileItemId: "visibility-wifi", tenancyId: "tenancy-active-a", memberId: nil, revokedAt: nil)
    ]

    func loadVisibilityTenancies(propertyId: String, unitId: String?, accessToken: String) async throws -> [VisibilityTenancy] {
        [VisibilityTenancy(id: "tenancy-active-a", propertyId: propertyId, unitId: unitId, status: "active", startsOn: "2026-12-01", endsOn: nil)]
    }

    func loadActiveMembers(tenancyId: String, accessToken: String) async throws -> [VisibilityMember] {
        [VisibilityMember(id: "member-active-a", tenancyId: tenancyId, role: "tenant", joinedAt: nil)]
    }

    func loadVisibilityItems(propertyId: String, unitId: String?, accessToken: String) async throws -> [VisibilityItem] {
        [
            VisibilityItem(id: "visibility-wifi", category: "internet", title: "Unit A Wi-Fi", body: "Network and password", sortOrder: 0, archivedAt: nil),
            VisibilityItem(id: "visibility-checkin", category: "check_in", title: "Front door code", body: "Use the keypad", sortOrder: 1, archivedAt: nil),
            VisibilityItem(id: "visibility-financial", category: "financial", title: "Mortgage", body: "Never visible", sortOrder: 2, archivedAt: nil),
            VisibilityItem(id: "visibility-private", category: "private_note", title: "Landlord note", body: "Never visible", sortOrder: 3, archivedAt: nil)
        ]
    }

    func loadGrants(propertyId: String, unitId: String?, tenancyId: String, accessToken: String) async throws -> [ProfileItemGrant] { grants }

    func setItemGrant(item: VisibilityItem, tenancyId: String, enabled: Bool, memberId: String?, accessToken: String) async throws -> ProfileItemGrant {
        guard item.isShareable else { throw RentalServiceError.scope }
        let grant = ProfileItemGrant(
            id: "grant-\(item.id)-\(memberId ?? "all")", profileItemId: item.id,
            tenancyId: tenancyId, memberId: memberId,
            revokedAt: enabled ? nil : "2026-12-07T00:00:00Z"
        )
        grants.removeAll { $0.profileItemId == item.id && $0.memberId == memberId }
        grants.append(grant)
        return grant
    }

    func setUnitGrants(propertyId: String, unitId: String?, tenancyId: String, mode: ProfileGrantMode, accessToken: String) async throws -> Int {
        let items = try await loadVisibilityItems(propertyId: propertyId, unitId: unitId, accessToken: accessToken).filter(\.isShareable)
        let now = "2026-12-07T00:00:00Z"
        grants = items.map { item in
            let enabled: Bool
            switch mode {
            case .all: enabled = true
            case .none: enabled = false
            case .recommended: enabled = item.exactCategory?.isRecommended == true
            }
            return ProfileItemGrant(
                id: "grant-\(item.id)", profileItemId: item.id, tenancyId: tenancyId,
                memberId: nil, revokedAt: enabled ? nil : now
            )
        }
        return items.count
    }
}

@MainActor
private final class MockMyRentalDataService: MyRentalDataServicing {
    func getMyRental(tenancyId: String?, accessToken: String) async throws -> RentalDetails {
        RentalDetails(
            tenancy: RentalTenancy(id: tenancyId ?? "tenancy-a", role: "tenant", startsOn: nil, endsOn: nil),
            property: RentalProperty(
                id: "property-rental", name: "Rental Home", addressLine1: "200 Oak Avenue",
                addressLine2: "Apt 3", city: "Austin", state: "TX", postalCode: "78702", country: "US"
            ),
            unit: RentalUnit(id: "unit-tenant-a", name: "Apt 3", bedrooms: 2, bathrooms: 1, squareFeet: 850),
            items: [
                RentalItem(
                    id: "rental-item-wifi", category: "internet", title: "Wi-Fi details",
                    body: "Network: rental-wifi\nPassword: welcome", sortOrder: 0,
                    createdAt: nil, updatedAt: nil,
                    attachments: [RentalAttachment(
                        id: "rental-att-wifi", originalName: "wifi-guide.pdf", mimeType: "application/pdf",
                        sizeBytes: 120_000, createdAt: nil
                    )]
                ),
                RentalItem(
                    id: "rental-item-checkin", category: "check_in", title: "Check-in instructions",
                    body: "Use the front door keypad. The code is in the secure welcome letter.",
                    sortOrder: 1, createdAt: nil, updatedAt: nil, attachments: []
                ),
                RentalItem(
                    id: "rental-item-private", category: "private_note", title: "Hidden landlord note",
                    body: "This must never render.", sortOrder: 2, createdAt: nil, updatedAt: nil, attachments: []
                )
            ]
        )
    }

    func searchMyRentalItems(tenancyId: String, query: String, accessToken: String) async throws -> [RentalSearchResult] {
        let rental = try await getMyRental(tenancyId: tenancyId, accessToken: accessToken)
        return rental.safeItems.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.body.localizedCaseInsensitiveContains(query)
        }.map {
            RentalSearchResult(id: $0.id, category: $0.category, title: $0.title, body: $0.body, sortOrder: $0.sortOrder, matchedField: "title", updatedAt: nil)
        }
    }

    func downloadRentalPhoto(photo: RentalPhoto, propertyID: String, unitID: String?, accessToken: String) async throws -> Data {
        Data()
    }

    func downloadRentalAttachment(attachmentId: String, accessToken: String) async throws -> RentalDownload {
        guard attachmentId == "rental-att-wifi" else { throw RentalServiceError.notShared }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ui-test-\(UUID().uuidString).pdf")
        try Data("%PDF-1.4\n".utf8).write(to: url)
        return RentalDownload(url: url, originalName: "wifi-guide.pdf", mimeType: "application/pdf")
    }
}

@MainActor
private final class MockMessagesDataService: MessagesDataServicing {
    private let launchArguments: [String]
    private var messages: [String: [ChatMessage]] = [:]
    private var conversations: [MessageConversation] = []
    private var sendAttempts: [String: Int] = [:]
    private var readSeq: [String: Int] = [:]

    init(launchArguments: [String]) {
        self.launchArguments = launchArguments
        let ended = launchArguments.contains("-uiMessagesEnded")
        let empty = launchArguments.contains("-uiMessagesEmpty")
        let longText = "Maintenance update: please use the side entrance and keep the gate closed. " +
            "维修人员会在下午到达，请从侧门进入；如遇下雨，请把物品放在门廊并告诉我，谢谢。"
        let system = ChatMessage(
            id: "message-system-ended", seq: 7, tenancyId: "tenancy-a", senderId: "system",
            senderName: nil, body: "", kind: "system", eventCode: "tenancy.ended",
            createdAt: "2026-12-07T09:00:00Z", attachment: nil
        )
        let incoming = ChatMessage(
            id: "message-incoming", seq: 8, tenancyId: "tenancy-a", senderId: "landlord-user",
            senderName: "Owner", body: longText, kind: "user", eventCode: nil,
            createdAt: "2026-12-07T09:05:00Z",
            attachment: ChatMessage.image(id: "message-image-secret", mime: "image/png", size: 120)
        )
        let own = ChatMessage(
            id: "message-own", seq: 9, tenancyId: "tenancy-a", senderId: "ui-test-user",
            senderName: "Test User", body: "I will be there at six.", kind: "user", eventCode: nil,
            createdAt: "2026-12-07T09:06:00Z", attachment: nil,
            receipt: MessageReceiptSummary(recipientCount: 1, deliveredCount: 1, readCount: 1)
        )
        messages["tenancy-a"] = launchArguments.contains("-uiMessagesSystemOnly") ? [system] : [incoming, own]
        messages["tenancy-ended"] = [system]
        let row = Self.conversation(
            id: "tenancy-a", status: ended ? "ended" : "active",
            property: "Rental Home", unit: "Tenant Unit A", unread: 2,
            last: MessageLastMessage(
                id: incoming.id, body: incoming.body, senderId: incoming.senderId,
                kind: incoming.kind, eventCode: nil, createdAt: incoming.createdAt, hasImage: true
            )
        )
        let endedRow = Self.conversation(
            id: "tenancy-ended", status: "ended", property: "Rental Home", unit: "Ended Unit",
            unread: 0,
            last: MessageLastMessage(
                id: system.id, body: "", senderId: "system", kind: "system",
                eventCode: "tenancy.ended", createdAt: system.createdAt, hasImage: false
            )
        )
        conversations = empty ? [] : (ended ? [endedRow] : [row, endedRow])
        if launchArguments.contains("-uiNotificationMaintenance") {
            let landlordRow = MessageConversation(
                tenancy: MessageTenancy(id: "tenancy-landlord", propertyId: "property-owner", unitId: "unit-landlord-a", status: "active"),
                property: MessageProperty(id: "property-owner", name: "Owner Property"),
                unit: MessageUnit(id: "unit-landlord-a", name: "Landlord Unit A"),
                viewerRole: "landlord", memberId: "member-landlord", lastMessage: nil,
                unreadCount: 0, lastReadSeq: 0, lastDeliveredSeq: 0
            )
            conversations.append(landlordRow)
        }
    }

    func listConversations(accessToken: String) async throws -> [MessageConversation] {
        if launchArguments.contains("-uiMessagesListFailure") { throw MessageServiceError.network }
        return conversations
    }

    func getMessages(
        tenancyId: String,
        beforeSeq: Int?,
        limit: Int,
        accessToken: String
    ) async throws -> MessagePage {
        if launchArguments.contains("-uiMessagesThreadFailure") { throw MessageServiceError.network }
        let all = messages[tenancyId] ?? []
        if let beforeSeq {
            let older = all.filter { $0.seq < beforeSeq }.suffix(limit)
            return MessagePage(messages: Array(older), hasMore: false, lastReadSeq: readSeq[tenancyId] ?? 0)
        }
        let page = Array(all.suffix(limit))
        return MessagePage(messages: page, hasMore: false, lastReadSeq: readSeq[tenancyId] ?? 0)
    }

    func sendMessage(
        tenancyId: String,
        clientMessageId: String,
        body: String,
        storagePath: String?,
        mimeType: String?,
        sizeBytes: Int?,
        accessToken: String
    ) async throws -> SentMessage {
        let attempt = (sendAttempts[clientMessageId] ?? 0) + 1
        sendAttempts[clientMessageId] = attempt
        if launchArguments.contains("-uiMessagesFailFirstSend"), attempt == 1 {
            throw MessageServiceError.network
        }
        let seq = (messages[tenancyId]?.map(\.seq).max() ?? 0) + 1
        let message = ChatMessage(
            id: "sent-\(clientMessageId)", seq: seq, tenancyId: tenancyId,
            senderId: "ui-test-user", senderName: "Test User", body: body,
            kind: "user", eventCode: nil, createdAt: "2026-12-07T10:00:00Z",
            attachment: storagePath == nil ? nil : ChatMessage.image(
                id: "sent-image-\(seq)", mime: mimeType ?? "image/jpeg", size: sizeBytes
            )
        )
        messages[tenancyId, default: []].append(message)
        conversations = conversations.map { conversation in
            guard conversation.tenancy.id == tenancyId else { return conversation }
            return Self.conversation(
                id: tenancyId, status: conversation.tenancy.status,
                property: conversation.property.name, unit: conversation.unit?.name ?? "",
                unread: 0,
                last: MessageLastMessage(
                    id: message.id, body: body, senderId: message.senderId, kind: "user",
                    eventCode: nil, createdAt: message.createdAt, hasImage: storagePath != nil
                )
            )
        }
        return SentMessage(
            id: message.id, seq: seq, createdAt: message.createdAt,
            clientMessageId: clientMessageId, duplicate: attempt > 1, attachment: message.attachment
        )
    }

    func markMessagesRead(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt {
        readSeq[tenancyId] = seq
        return MessageReadReceipt(lastReadSeq: seq, lastDeliveredSeq: seq)
    }

    func markMessagesDelivered(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt {
        MessageReadReceipt(lastReadSeq: readSeq[tenancyId] ?? 0, lastDeliveredSeq: seq)
    }

    func uploadMessageImage(
        tenancyId: String,
        userId: String,
        image: MessageImagePayload,
        accessToken: String
    ) async throws -> String {
        "\(tenancyId)/\(userId)/fixture.\(image.fileExtension)"
    }

    func downloadMessageImage(attachmentId: String, accessToken: String) async throws -> MessageImageDownload {
        throw MessageServiceError.notAccessible
    }

    private static func conversation(
        id: String,
        status: String,
        property: String,
        unit: String,
        unread: Int,
        last: MessageLastMessage?
    ) -> MessageConversation {
        MessageConversation(
            tenancy: MessageTenancy(id: id, propertyId: "property-rental", unitId: "unit-tenant-a", status: status),
            property: MessageProperty(id: "property-rental", name: property),
            unit: MessageUnit(id: "unit-tenant-a", name: unit),
            viewerRole: "tenant", memberId: "member-a", lastMessage: last,
            unreadCount: unread, lastReadSeq: 0, lastDeliveredSeq: 8
        )
    }
}

@MainActor
private final class MockNotificationDataService: NotificationDataServicing {
    private var row = AppNotification(
        id: "notification-maintenance",
        category: NotificationCategory.maintenance.rawValue,
        kind: "request_updated",
        titleKey: "notification.title.maintenance",
        bodyKey: "notification.body.maintenance",
        resourceType: "maintenance_request",
        resourceID: "request-landlord",
        tenancyID: "tenancy-landlord",
        unitID: "unit-landlord-a",
        createdAt: Date(timeIntervalSince1970: 1_796_800_000),
        canOpen: true
    )

    func inbox(limit: Int, before: Date?, beforeID: String?, accessToken: String) async throws -> [AppNotification] {
        [row]
    }

    func unreadCount(accessToken: String) async throws -> Int { row.isUnread ? 1 : 0 }

    func markRead(notificationID: String, accessToken: String) async throws {
        if notificationID == row.id { row = Self.read(row) }
    }

    func markAllRead(accessToken: String) async throws { row = Self.read(row) }

    func open(notificationID: String, accessToken: String) async throws -> AppNotification? {
        notificationID == row.id ? row : nil
    }

    func preferences(accessToken: String) async throws -> [NotificationPreference] {
        NotificationCategory.allCases.flatMap { category in
            NotificationChannel.allCases.map {
                NotificationPreference(category: category, channel: $0, enabled: true)
            }
        }
    }

    func setPreference(category: NotificationCategory, channel: NotificationChannel, enabled: Bool, accessToken: String) async throws -> NotificationPreference {
        NotificationPreference(category: category, channel: channel, enabled: enabled)
    }

    func registerPushDevice(token: String, bundleID: String?, accessToken: String) async throws {}
    func unregisterPushDevice(token: String, accessToken: String) async throws {}

    private static func read(_ row: AppNotification) -> AppNotification {
        AppNotification(
            id: row.id, category: row.category, kind: row.kind,
            titleKey: row.titleKey, bodyKey: row.bodyKey, bodyParams: row.bodyParams,
            resourceType: row.resourceType, resourceID: row.resourceID,
            tenancyID: row.tenancyID, unitID: row.unitID,
            readAt: Date(), createdAt: row.createdAt, canOpen: row.canOpen
        )
    }
}

private extension ChatMessage {
    static func image(id: String, mime: String, size: Int?) -> MessageImageAttachment {
        MessageImageAttachment(id: id, mimeType: mime, sizeBytes: size)
    }
}

private final class MockSessionStore: SessionStoring {
    var session: AuthSession?
    func loadSession() throws -> AuthSession? { session }
    func saveSession(_ session: AuthSession) throws { self.session = session }
    func clearSession() throws { session = nil }
}

@MainActor
private final class MockAppleCoordinator: AppleSignInCoordinating {
    func signIn() async throws -> AppleSignInCredential {
        AppleSignInCredential(idToken: "ui-test-apple-token", nonce: "ui-test-nonce", displayName: nil)
    }
}

private final class MockPKCEStore: PKCEVerifierStoring {
    var verifier: String?
    func save(_ verifier: String) throws { self.verifier = verifier }
    func load() throws -> String? { verifier }
    func clear() throws { verifier = nil }
}

@MainActor
final class MockMarketplaceDataService: MarketplaceAPIProviding {
    private let decoder = JSONDecoder()
    private lazy var fixtureListing: MarketListing = decode(MarketListing.self, json: listingJSON)
    private lazy var managedListing: ManagedMarketplaceListing = decode(ManagedMarketplaceListing.self, json: managedJSON)
    private var applicationStatus = "reviewing"
    private(set) var applicationOfferInputs: [ApplicationRentalOfferInput] = []
    private var inquiryStatus = "waiting_landlord"
    private var inquiryBodies: [String] = []
    var application: MarketplaceApplication { decode(MarketplaceApplication.self, json: applicationJSON) }
    private let inquiryID = "77777777-7777-4777-8777-777777777777"

    func searchListings(_ filters: MarketplaceSearchFilters) async throws -> [MarketListing] {
        let query = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || fixtureListing.title.localizedCaseInsensitiveContains(query) ? [fixtureListing] : []
    }
    func getListing(id: String) async throws -> MarketListing? { id == fixtureListing.id ? fixtureListing : nil }
    func getApplicationForm(listingID: String) async throws -> MarketplaceApplicationForm? {
        try? decoder.decode(MarketplaceApplicationForm.self, from: Data(formJSON.utf8))
    }
    func listMyApplications() async throws -> [MarketplaceApplication] { [application] }
    func getApplication(id: String) async throws -> MarketplaceApplication? { application }
    func listListingApplications(listingID: String) async throws -> [MarketplaceApplication] { [application] }
    func listMessages(applicationID: String) async throws -> [MarketplaceApplicationMessage] { [] }
    func submitApplication(listingID: String, formVersionID: String, answers: [String: MarketplaceAnswerValue], clientSubmissionID: UUID) async throws -> MarketplaceApplication { application }
    func transitionApplication(id: String, to status: MarketplaceApplicationStatus) async throws -> MarketplaceApplication {
        applicationStatus = status.rawValue
        return application
    }
    func createRentalOfferForApplication(_ input: ApplicationRentalOfferInput) async throws -> CreatedApplicationRentalOffer {
        applicationOfferInputs.append(input)
        applicationStatus = "shortlisted"
        return CreatedApplicationRentalOffer(
            invitationID: "44444444-4444-4444-8444-444444444444",
            offerID: "55555555-5555-4555-8555-555555555555",
            applicationID: input.applicationID,
            listingID: listingID,
            propertyID: "property-owner",
            unitID: "unit-landlord-a",
            tenancyID: nil,
            email: "applicant@example.com",
            status: "pending",
            token: "application-offer-token",
            termsHash: String(repeating: "a", count: 64),
            rulesHash: String(repeating: "b", count: 64)
        )
    }
    func sendMessage(applicationID: String, body: String, clientMessageID: UUID) async throws -> MarketplaceApplicationMessage { throw MarketplaceError.invalidResponse }
    func listMarketInquiries(scope: MarketInquiryScope) async throws -> [MarketInquiry] { [inquiry] }
    func getMarketInquiry(id: String) async throws -> MarketInquiry { inquiry }
    func listMarketInquiryMessages(inquiryID: String) async throws -> [MarketInquiryMessage] {
        inquiryBodies.enumerated().map { index, body in
            decode(MarketInquiryMessage.self, json: """
            {"id":"88888888-8888-4888-8888-8888888888\(String(format: "%02d", index))",
             "inquiry_id":"\(self.inquiryID)","sender_id":"fixture-user","sender_role":"applicant",
             "mine":true,"body":"\(body.replacingOccurrences(of: "\"", with: "'"))",
             "created_at":"2026-12-16T10:0\(min(index, 9)):00Z"}
            """)
        }
    }
    func startMarketInquiry(listingID: String, body: String, clientMessageID: UUID) async throws -> MarketInquiry {
        if inquiryBodies.isEmpty { inquiryBodies.append(body) }
        inquiryStatus = "waiting_landlord"
        return inquiry
    }
    func sendMarketInquiryMessage(inquiryID: String, body: String, clientMessageID: UUID, reopen: Bool) async throws -> MarketInquiryMessage {
        inquiryBodies.append(body)
        inquiryStatus = "waiting_landlord"
        return decode(MarketInquiryMessage.self, json: """
        {"id":"\(UUID().uuidString)","inquiry_id":"\(inquiryID)",
         "sender_id":"fixture-user","sender_role":"applicant","mine":true,
         "body":"\(body.replacingOccurrences(of: "\"", with: "'"))",
         "created_at":"2026-12-16T10:10:00Z","inquiry_status":"waiting_landlord"}
        """)
    }
    func closeMarketInquiry(id: String) async throws -> MarketInquiry {
        inquiryStatus = "closed"
        return inquiry
    }
    func markMarketInquiryRead(id: String) async throws {}
    func listManagedListings() async throws -> [ManagedMarketplaceListing] { [managedListing] }
    func transitionListing(id: String, to status: MarketplaceListingStatus) async throws -> ManagedMarketplaceListing { managedListing }
    func upsertReview(applicationID: String, note: String, rating: Int?) async throws {}
    func loadPhotoData(publicPath: String) async throws -> Data { Data() }

    private func decode<T: Decodable>(_ type: T.Type, json: String) -> T {
        try! decoder.decode(T.self, from: Data(json.utf8))
    }
    private let listingID = "11111111-1111-4111-8111-111111111111"
    private let applicationID = "22222222-2222-4222-8222-222222222222"
    private let versionID = "33333333-3333-4333-8333-333333333333"
    private var listingJSON: String { """
    {"id":"\(listingID)","title":"Fixture light-filled studio","description":"A fictional home for deterministic interface tests.","area_summary":"Fixture District","rent_amount":2450,"rent_currency":"USD","rental_type":"whole","property_type":"apartment","bedrooms":1,"bathrooms":1,"square_feet":520,"available_from":"2027-01-01","highlights":["Fictional only"],"pets_allowed":true,"published_version":1,"published_at":"2026-12-01T00:00:00Z","cover_photo":null,"photos":[]}
    """ }
    private var managedJSON: String { """
    {"id":"\(listingID)","property_id":"property-owner","unit_id":"unit-landlord-a","status":"published","title":"Fixture light-filled studio","area_summary":"Fixture District","rent_amount":2450,"rent_currency":"USD","bedrooms":1,"bathrooms":1,"revision":1,"application_form_id":"form-fixture","updated_at":"2026-12-01T00:00:00Z"}
    """ }
    private var applicationJSON: String { """
    {"id":"\(applicationID)","listing_id":"\(listingID)","form_version_id":"\(versionID)","form_snapshot":\(formJSON),"answers":{"message":"Hello from the UI fixture"},"status":"\(applicationStatus)","submitted_at":"2026-12-02T00:00:00Z","last_status_at":"2026-12-03T00:00:00Z","updated_at":"2026-12-03T00:00:00Z"}
    """ }
    private var inquiry: MarketInquiry {
        decode(MarketInquiry.self, json: """
        {"id":"\(inquiryID)","listing_id":"\(listingID)","listing_title":"Fixture light-filled studio",
         "area_summary":"Fixture District","status":"\(inquiryStatus)","viewer_role":"applicant",
         "unread_count":0,"created_at":"2026-12-16T10:00:00Z","last_message_body":null}
        """)
    }
    private var formJSON: String { """
    {"form_id":"form-fixture","version_id":"\(versionID)","version":1,"fields":[{"key":"message","label":"Message","type":"textarea","required":true,"options":[],"order":0}]}
    """ }
}
#endif
