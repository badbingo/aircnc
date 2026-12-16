import Foundation

/// Pure selection rules. The server remains the source of every membership;
/// this type only remembers which already-authorized row the user selected.
struct SessionContext: Equatable {
    private(set) var memberships: [Membership] = []
    private(set) var selectedKey: MembershipContextKey?

    mutating func replaceMemberships(_ rows: [Membership], preferredKey: MembershipContextKey? = nil) {
        memberships = rows.sorted { lhs, rhs in
            if lhs.appRole != rhs.appRole { return lhs.appRole == .landlord }
            if lhs.propertyName != rhs.propertyName {
                return lhs.propertyName.localizedStandardCompare(rhs.propertyName) == .orderedAscending
            }
            if lhs.unitName != rhs.unitName {
                return lhs.unitName.localizedStandardCompare(rhs.unitName) == .orderedAscending
            }
            return lhs.unitId < rhs.unitId
        }
        if let preferredKey, rows.contains(where: { $0.contextKey == preferredKey }) {
            selectedKey = preferredKey
        } else if let selectedKey, rows.contains(where: { $0.contextKey == selectedKey }) {
            self.selectedKey = selectedKey
        } else {
            selectedKey = memberships.first?.contextKey
        }
    }

    mutating func select(_ membership: Membership) {
        guard memberships.contains(where: { $0.contextKey == membership.contextKey }) else { return }
        selectedKey = membership.contextKey
    }

    mutating func select(key: MembershipContextKey) {
        guard memberships.contains(where: { $0.contextKey == key }) else { return }
        selectedKey = key
    }

    var selectedMembership: Membership? {
        guard let selectedKey else { return nil }
        return memberships.first { $0.contextKey == selectedKey }
    }

    func memberships(for role: UserRole) -> [Membership] {
        memberships.filter { $0.appRole == role }
    }

    /// Resource requests must use the selected row's IDs. A missing context must
    /// never fall back to another role or another unit's IDs.
    func resourceScope(for key: MembershipContextKey?) -> String? {
        guard let key, let row = memberships.first(where: { $0.contextKey == key }) else { return nil }
        return row.resourceScope
    }
}
