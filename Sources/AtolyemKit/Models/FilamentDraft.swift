import Foundation

public struct FilamentDraft: Codable, Equatable, Sendable {
    public var id = ""
    public var brand = ""
    public var material = ""
    public var color = ""
    public var hex = ""
    public var profile = ""
    public var status: FilamentStatus = .available
    public var label = ""
    public var colorStyle: FilamentColorStyle = .solid
    public var limits = FilamentLimits()
    /// Makarada kalan gram; yeni makarada net ağırlık, alanı olmayan eski makarada boş.
    public var remaining: Double? = Filament.netGrams
    public var remainingApprox = false

    public init(filament: Filament? = nil) {
        guard let filament else { return }
        id = filament.id; brand = filament.brand; material = filament.material
        color = filament.color; hex = filament.hex; profile = filament.profile
        status = filament.status; label = filament.label; colorStyle = filament.color_style; limits = filament.limits
        remaining = filament.remaining; remainingApprox = filament.remainingApprox
    }

    private enum CodingKeys: String, CodingKey { case id, brand, material, color, hex, profile, status, label, colorStyle, limits, remaining, remainingApprox }
    /// `limits` eklenmeden önce yazılmış istekler aralıksız okunur.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); brand = try c.decode(String.self, forKey: .brand)
        material = try c.decode(String.self, forKey: .material); color = try c.decode(String.self, forKey: .color)
        hex = try c.decode(String.self, forKey: .hex); profile = try c.decode(String.self, forKey: .profile)
        status = try c.decode(FilamentStatus.self, forKey: .status); label = try c.decode(String.self, forKey: .label)
        colorStyle = try c.decode(FilamentColorStyle.self, forKey: .colorStyle)
        limits = try c.decodeIfPresent(FilamentLimits.self, forKey: .limits) ?? FilamentLimits()
        remaining = try c.decodeIfPresent(Double.self, forKey: .remaining)
        remainingApprox = try c.decodeIfPresent(Bool.self, forKey: .remainingApprox) ?? false
    }

    public var isValid: Bool {
        [brand, material].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        && [brand, material, color, label].allSatisfy { $0.count <= 80 && !$0.contains("\n") }
        && (try? limits.validate()) != nil
        && remaining.map(FilamentRules.validRemaining.contains) != false
    }
}
