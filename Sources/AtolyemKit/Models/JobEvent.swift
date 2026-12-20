import Foundation

/// İşin bittiği ya da iptal edildiği an.
public struct JobEvent: Codable, Equatable, Sendable {
    public let kind: String
    public let created: String

    public init(kind: String, created: String) {
        self.kind = kind; self.created = created
    }
}
