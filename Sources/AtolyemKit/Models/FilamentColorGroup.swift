import Foundation

public struct FilamentColorGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let style: FilamentColorStyle
    public let spools: [Filament]
    public var hex: String { spools.first(where: { !$0.hex.isEmpty })?.hex ?? "" }

    public static func group(_ spools: [Filament]) -> [Self] {
        Dictionary(grouping: spools) { FilamentProductGroup.key($0.color) + "\u{1f}" + $0.color_style.rawValue }.map { id, members in
            let ordered = members.sorted { $0.id < $1.id }, first = ordered[0]
            return Self(id: id, name: first.color.isEmpty ? "Renk bilinmiyor" : first.color, style: first.color_style, spools: ordered)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
