import Foundation

/// Kaynak 3MF'teki plaka (`Metadata/model_settings.config`): Studio'daki numarası ve kullanıcının verdiği ad.
public struct SourcePlate: Equatable, Hashable, Sendable {
    public let number: Int
    /// `plater_name`; verilmemişse boştur.
    public let name: String

    public init(number: Int, name: String) {
        self.number = number
        self.name = name
    }
}
