import Foundation

public struct FilamentProductGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let brand: String
    public let material: String
    public let spools: [Filament]
    public var title: String { "\(brand) · \(material)" }
    public var colors: [FilamentColorGroup] { FilamentColorGroup.group(spools) }
    public var profile: String { Set(spools.map(\.profile)).count == 1 ? spools.first?.profile ?? "" : "" }
    public var hasMixedProfiles: Bool { Set(spools.map(\.profile)).count > 1 }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-04).
    public static func group(_ spools: [Filament]) -> [Self] {
        Dictionary(grouping: spools) { key($0.brand) + "\u{1f}" + key($0.material) }.map { id, members in
            let ordered = members.sorted { $0.id < $1.id }
            return Self(id: id, brand: ordered[0].brand, material: ordered[0].material, spools: ordered)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func key(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
}
