import Foundation

enum AppScreen: Hashable {
    case welcome
    case auth
    case home
    case gallery
    case preview
    case invitation
    case publicMarket
}

enum UserRole: String, Codable, CaseIterable {
    case landlord
    case tenant
}
