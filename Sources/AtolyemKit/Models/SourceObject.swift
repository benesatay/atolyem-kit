import Foundation

/// Kaynak 3MF'teki nesne (`Metadata/model_settings.config` `<object>`): kimliği, adı, bulunduğu plakalar ve Studio'da nesneye
/// verilmiş ayarlar (`name` dışındaki nesne metadata'sı).
public struct SourceObject: Equatable, Sendable {
    public let id: Int
    public let name: String
    public let plates: [Int]
    public let settings: [String: String]

    public init(id: Int, name: String, plates: [Int], settings: [String: String]) {
        self.id = id; self.name = name; self.plates = plates; self.settings = settings
    }
}
