import Foundation

public enum FilamentColorStyle: String, Codable, CaseIterable, Sendable {
    case solid, multicolor
    public var title: String { self == .solid ? "Tek renk" : "Çok renkli" }
}
