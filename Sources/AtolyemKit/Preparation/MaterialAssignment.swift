import Foundation

public struct MaterialAssignment: Equatable, Codable, Sendable {
    public let slot: Int
    public let filamentID: String
    public let profileName: String
    public init(slot: Int, filamentID: String, profileName: String) {
        self.slot = slot; self.filamentID = filamentID; self.profileName = profileName
    }
}
