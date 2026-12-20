import Foundation

public struct MaterialSlot: Equatable, Sendable, Identifiable {
    public let id: Int
    public let material: String
    public init(id: Int, material: String) { self.id = id; self.material = material }
}
