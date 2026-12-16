import Foundation
import Combine
import os

@MainActor
final class TenantAccessModel: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var isWorking = false
    @Published var error: InvitationError?
    @Published private(set) var notice: CopyKey?
    @Published private(set) var invitations: [UnitInvitation] = []
    @Published private(set) var tenancies: [TenancyRecord] = []
    @Published private(set) var tenants: [InvitationTenant] = []
    enum EmailRequestState: Equatable {
        case idle
        case sending
        case requested
        case failed
        case rateLimited
    }

    @Published private(set) var createdLink: URL?
    @Published private(set) var createdOffer = false
    @Published private(set) var copied = false
    @Published private(set) var emailRequestState: EmailRequestState = .idle
    @Published private(set) var invitedEmail = ""
    @Published var selectedTenancyId = ""
    @Published var offerMode = false
    @Published var monthlyRent = ""
    @Published var currency = "USD"
    @Published var deposit = ""
    @Published var startsOn = Date()
    @Published var endsOn = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    @Published var hasStartDate = false
    @Published var hasEndDate = false
    @Published var paymentNote = ""
    @Published var additionalTerms = ""
    @Published var ruleTitle = "房屋规则"
    @Published var ruleBody = ""

    let propertyId: String
    let unitId: String?
    private let service: InvitationDataServicing
    private let auth: AuthServicing?
    private let tokenProvider: () async throws -> String
    private let onLifecycleChange: (() -> Void)?
    private var requestGeneration = UUID()
    private var isRequestingInvitationEmail = false
    private static let emailLogger = Logger(subsystem: "com.aircnc.app", category: "invitation-email")

    init(
        propertyId: String,
        unitId: String? = nil,
        service: InvitationDataServicing,
        auth: AuthServicing? = nil,
        tokenProvider: @escaping () async throws -> String,
        onLifecycleChange: (() -> Void)? = nil
    ) {
        self.propertyId = propertyId
        self.unitId = unitId?.nilIfEmpty
        self.service = service
        self.auth = auth
        self.tokenProvider = tokenProvider
        self.onLifecycleChange = onLifecycleChange
    }

    var activeTenancies: [TenancyRecord] { tenancies.filter { $0.status == "active" } }

    func load() async {
        guard (try? InvitationQueryScope(propertyId: propertyId, unitId: unitId)) != nil else {
            error = .scope
            return
        }
        requestGeneration = UUID()
        let generation = requestGeneration
        isLoading = true
        error = nil
        defer { if generation == requestGeneration { isLoading = false } }
        do {
            let token = try await tokenProvider()
            try await loadData(token: token, generation: generation)
        } catch {
            guard generation == requestGeneration else { return }
            self.error = InvitationErrorClassifier.classify(error)
        }
    }

    func createInvitation(email: String, role: InvitationRole, expiry: InvitationExpiry) async -> Bool {
        let normalizedEmail = AuthInputValidator.normalizedEmail(email)
        guard AuthInputValidator.isValidEmail(normalizedEmail) else {
            error = .invalidEmail
            return false
        }
        let tenancyId = selectedTenancyId.nilIfEmpty
        if let tenancyId, !activeTenancies.contains(where: { $0.id == tenancyId }) {
            error = .scope
            return false
        }
        guard !isWorking else { return false }
        isWorking = true
        error = nil
        notice = nil
        copied = false
        createdOffer = false
        emailRequestState = .idle
        defer { isWorking = false }
        do {
            let token = try await tokenProvider()
            let created = try await service.createUnitInvitation(
                propertyId: propertyId,
                unitId: unitId,
                email: normalizedEmail,
                expiresInSeconds: expiry.rawValue,
                tenancyId: tenancyId,
                role: role.rawValue,
                accessToken: token
            )
            guard InvitationScope.matches(
                propertyId: propertyId,
                unitId: unitId,
                actualPropertyID: created.propertyId,
                actualUnitID: created.unitId
            ) else { throw InvitationError.scope }
            if let tenancyId, created.tenancyId != tenancyId { throw InvitationError.scope }
            let summary = created.invitation
            if let index = invitations.firstIndex(where: { $0.id == summary.id }) {
                invitations[index] = summary
            } else {
                invitations.insert(summary, at: 0)
            }
            createdLink = InvitationToken.webLink(token: created.token)
            invitedEmail = normalizedEmail
            notice = .invitationCreated
            await requestInvitationEmail(token: created.token, email: normalizedEmail)
            return true
        } catch {
            self.error = InvitationErrorClassifier.classify(error)
            return false
        }
    }

    func createRentalOffer(email: String, role: InvitationRole, expiry: InvitationExpiry) async -> Bool {
        let normalizedEmail = AuthInputValidator.normalizedEmail(email)
        guard AuthInputValidator.isValidEmail(normalizedEmail) else { error = .invalidEmail; return false }
        guard !isWorking else { return false }
        let rent = Double(monthlyRent.replacingOccurrences(of: ",", with: ""))
        let depositValue = deposit.isEmpty ? nil : Double(deposit.replacingOccurrences(of: ",", with: ""))
        guard let rent, rent >= 0, rent <= 100_000_000,
              depositValue == nil || (depositValue! >= 0 && depositValue! <= 100_000_000),
              (!hasStartDate || !hasEndDate || endsOn >= startsOn) else {
            error = .invalidTerms
            return false
        }
        if role == .coTenant && selectedTenancyId.isEmpty { error = .scope; return false }
        isWorking = true
        error = nil
        notice = nil
        copied = false
        createdOffer = false
        emailRequestState = .idle
        defer { isWorking = false }
        do {
            let token = try await tokenProvider()
            let input = RentalOfferInput(
                propertyId: propertyId, unitId: unitId, email: normalizedEmail,
                role: role.rawValue, expiresInSeconds: expiry.rawValue,
                tenancyId: selectedTenancyId.nilIfEmpty,
                monthlyRent: rent, currency: currency.uppercased(), deposit: depositValue,
                startsOn: hasStartDate ? Self.dateString(startsOn) : nil,
                endsOn: hasEndDate ? Self.dateString(endsOn) : nil,
                paymentNote: paymentNote, additionalTerms: additionalTerms,
                ruleTitle: ruleTitle, ruleBody: ruleBody
            )
            let created = try await service.createRentalOffer(input, accessToken: token)
            guard InvitationScope.matches(propertyId: propertyId, unitId: unitId,
                                          actualPropertyID: created.propertyId,
                                          actualUnitID: created.unitId) else { throw InvitationError.scope }
            invitations.insert(created.invitation, at: 0)
            createdLink = InvitationToken.webLink(token: created.token)
            createdOffer = true
            invitedEmail = normalizedEmail
            notice = .invitationCreated
            await requestInvitationEmail(token: created.token, email: normalizedEmail)
            return true
        } catch {
            self.error = InvitationErrorClassifier.classify(error)
            return false
        }
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func resendCreatedInvitationEmail() async {
        guard let token = InvitationToken.normalized(createdLink?.absoluteString ?? "").nilIfEmpty,
              !invitedEmail.isEmpty, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        await requestInvitationEmail(token: token, email: invitedEmail)
    }

    private func requestInvitationEmail(token: String, email: String) async {
        guard !isRequestingInvitationEmail else { return }
        guard let auth else {
            emailRequestState = .failed
            Self.emailLogger.error("invitation email request skipped: auth client unavailable")
            return
        }
        isRequestingInvitationEmail = true
        defer { isRequestingInvitationEmail = false }
        emailRequestState = .sending
        Self.emailLogger.info("invitation email request started, scope=\(self.unitId == nil ? "property" : "unit", privacy: .public)")
        do {
            let redirect = URL(string: "https://aircnc.cc/?invite_callback=1&invite_token=\(token)")!
            try await auth.requestEmailCode(
                email: email,
                options: EmailOTPOptions(redirectTo: redirect, codeChallenge: nil)
            )
            emailRequestState = .requested
            Self.emailLogger.info("invitation email request accepted by Auth; delivery not confirmed")
        } catch {
            let kind = (error as? AircncError)?.kind
            if kind == .rateLimited {
                emailRequestState = .rateLimited
            } else {
                emailRequestState = .failed
            }
            Self.emailLogger.error("invitation email request failed, category=\(String(describing: kind), privacy: .public)")
        }
    }

    func copyCreatedLink() {
        guard let createdLink else { return }
        #if canImport(UIKit)
        UIPasteboard.general.string = createdLink.absoluteString
        #endif
        copied = true
        notice = .invitationCopied
    }

    func clearCreatedLink() {
        createdLink = nil
        copied = false
        createdOffer = false
    }

    func revoke(_ invitation: UnitInvitation) async {
        guard InvitationScope.matches(
            propertyId: propertyId,
            unitId: unitId,
            actualPropertyID: invitation.propertyId,
            actualUnitID: invitation.unitId
        ), invitation.displayStatus() == .pending else {
            error = .scope
            return
        }
        await performLifecycleOperation {
            let token = try await self.tokenProvider()
            try await self.service.revokeUnitInvitation(id: invitation.id, accessToken: token)
            let generation = self.requestGeneration
            try await self.loadData(token: token, generation: generation)
            self.notice = .invitationRevoked
        }
    }

    func removeMember(_ tenant: InvitationTenant) async {
        guard InvitationScope.matches(
            propertyId: propertyId,
            unitId: unitId,
            actualPropertyID: tenant.tenancy.propertyId,
            actualUnitID: tenant.tenancy.unitId
        ), tenant.member.tenancyId == tenant.tenancy.id,
              tenant.member.isActive else {
            error = .scope
            return
        }
        await performLifecycleOperation {
            let token = try await self.tokenProvider()
            _ = try await self.service.removeTenantMember(tenant.member, accessToken: token)
            self.tenants.removeAll { $0.id == tenant.id }
            self.notice = .invitationMemberRemoved
            self.onLifecycleChange?()
        }
    }

    func endTenancy(_ tenancy: TenancyRecord) async {
        guard InvitationScope.matches(
            propertyId: propertyId,
            unitId: unitId,
            actualPropertyID: tenancy.propertyId,
            actualUnitID: tenancy.unitId
        ), tenancy.status == "active" else {
            error = .scope
            return
        }
        await performLifecycleOperation {
            let token = try await self.tokenProvider()
            let ended = try await self.service.endTenancy(
                tenancy,
                propertyId: self.propertyId,
                unitId: self.unitId,
                accessToken: token
            )
            if let index = self.tenancies.firstIndex(where: { $0.id == ended.id }) {
                self.tenancies[index] = ended
            }
            self.tenants.removeAll { $0.tenancyId == tenancy.id }
            if self.selectedTenancyId == tenancy.id { self.selectedTenancyId = "" }
            self.notice = .invitationTenancyEnded
            self.onLifecycleChange?()
        }
    }

    func clearError() { error = nil }

    private func loadData(token: String, generation: UUID) async throws {
        let propertyId = propertyId
        let unitId = unitId
        async let invitationRows = service.loadInvitations(
            propertyId: propertyId, unitId: unitId, accessToken: token
        )
        async let tenancyRows = service.loadActiveTenancies(
            propertyId: propertyId, unitId: unitId, accessToken: token
        )
        let (loadedInvitations, loadedTenancies) = try await (invitationRows, tenancyRows)
        guard generation == requestGeneration else { return }
        guard loadedInvitations.allSatisfy({
            InvitationScope.matches(
                propertyId: propertyId, unitId: unitId,
                actualPropertyID: $0.propertyId, actualUnitID: $0.unitId
            )
        }), loadedTenancies.allSatisfy({
            $0.status == "active" && InvitationScope.matches(
                propertyId: propertyId, unitId: unitId,
                actualPropertyID: $0.propertyId, actualUnitID: $0.unitId
            )
        }) else {
            throw InvitationError.scope
        }
        let tenancyIDs = loadedTenancies.map(\.id)
        let memberRows = try await service.loadActiveMembers(tenancyIds: tenancyIDs, accessToken: token)
        guard generation == requestGeneration else { return }
        let tenanciesByID = Dictionary(uniqueKeysWithValues: loadedTenancies.map { ($0.id, $0) })
        guard memberRows.allSatisfy({ $0.status == "active" && tenanciesByID[$0.tenancyId] != nil }) else {
            throw InvitationError.scope
        }
        invitations = loadedInvitations
        tenancies = loadedTenancies
        tenants = memberRows.compactMap { member in
            guard let tenancy = tenanciesByID[member.tenancyId] else { return nil }
            return InvitationTenant(member: member, tenancy: tenancy)
        }
        if !selectedTenancyId.isEmpty, !tenancyIDs.contains(selectedTenancyId) {
            selectedTenancyId = ""
        }
        // Property ownership was already established by the workspace. Keeping
        // the non-empty property anchor here prevents a unit-only response from
        // being reused if this model is ever moved to another property.
        guard !propertyId.isEmpty else { throw InvitationError.scope }
    }

    private func performLifecycleOperation(_ operation: @escaping () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        notice = nil
        defer { isWorking = false }
        do {
            try await operation()
        } catch {
            self.error = InvitationErrorClassifier.classify(error)
        }
    }
}

#if canImport(UIKit)
import UIKit
#endif
