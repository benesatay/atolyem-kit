import Foundation

public enum FilamentStatus: String, Codable, CaseIterable, Sendable {
    case available, pending, empty
    public var title: String {
        switch self {
        case .available: "Kullanılabilir"
        case .pending: "Teyit bekliyor"
        case .empty: "Bitti"
        }
    }
}
