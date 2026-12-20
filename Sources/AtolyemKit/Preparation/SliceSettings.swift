import Foundation

/// Hazırlıkta düzenlenen işlem ayarları. Başlangıç değeri kaynağın `project_settings.config`'idir; Studio'ya yalnız
/// değişenler gider (`changes`), dokunulmayan ayar 3MF'te kaldığı gibi dilimlenir.
public struct SliceSettings: Codable, Equatable, Sendable {
    /// Studio'nun `brim_type` değerleri.
    public enum Brim: String, CaseIterable, Codable, Sendable {
        case auto = "auto_brim", outer = "outer_only", inner = "inner_only", both = "outer_and_inner", ears = "brim_ears", noBrim = "no_brim"
    }

    /// Studio'nun `seam_slope_type` değerleri (dikiş eğimi / scarf).
    public enum SeamSlope: String, CaseIterable, Codable, Sendable {
        case none, external, all
    }

    /// Studio process'teki `seam_slope_type`'ı yalnız bu anahtar "1" iken uygular; değilse filament profilininki geçer.
    public static let seamOverrideKey = "override_filament_scarf_seam_setting"

    public static let layerHeights: ClosedRange<Double> = 0.08...0.28
    public static let wallLoopRange: ClosedRange<Int> = 1...10

    public var layerHeight: Double
    public var wallLoops: Int
    public var infillPercent: Int
    public var support: Bool
    public var brim: Brim
    public var seamSlope: SeamSlope
    /// Studio'nun `reduce_crossing_wall` ayarı: hareketlerde duvarı geçmekten kaçınır.
    public var avoidCrossingWalls: Bool

    public init(layerHeight: Double = 0.2, wallLoops: Int = 2, infillPercent: Int = 15, support: Bool = false, brim: Brim = .auto,
                seamSlope: SeamSlope = .none, avoidCrossingWalls: Bool = false) {
        self.layerHeight = layerHeight; self.wallLoops = wallLoops; self.infillPercent = infillPercent; self.support = support; self.brim = brim
        self.seamSlope = seamSlope; self.avoidCrossingWalls = avoidCrossingWalls
    }

    private enum CodingKeys: String, CodingKey {
        case layerHeight, wallLoops, infillPercent, support, brim, seamSlope, avoidCrossingWalls
    }

    /// Dikiş ayarları eklenmeden önce yazılmış bulut kayıtlarında iki alan yoktur; varsayılanla okunur.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        layerHeight = try container.decode(Double.self, forKey: .layerHeight)
        wallLoops = try container.decode(Int.self, forKey: .wallLoops)
        infillPercent = try container.decode(Int.self, forKey: .infillPercent)
        support = try container.decode(Bool.self, forKey: .support)
        brim = try container.decode(Brim.self, forKey: .brim)
        seamSlope = try container.decodeIfPresent(SeamSlope.self, forKey: .seamSlope) ?? .none
        avoidCrossingWalls = try container.decodeIfPresent(Bool.self, forKey: .avoidCrossingWalls) ?? false
    }

    /// Kaynakta bulunmayan anahtar Studio'nun A1 varsayılanıyla gelir.
    public init(config: [String: Any]) {
        let defaults = SliceSettings()
        let text = { (key: String) in config[key] as? String }
        layerHeight = text("layer_height").flatMap(Double.init) ?? defaults.layerHeight
        wallLoops = text("wall_loops").flatMap(Int.init) ?? defaults.wallLoops
        infillPercent = text("sparse_infill_density").flatMap { Int($0.replacingOccurrences(of: "%", with: "")) } ?? defaults.infillPercent
        support = text("enable_support").map { $0 == "1" } ?? defaults.support
        brim = text("brim_type").flatMap(Brim.init(rawValue:)) ?? defaults.brim
        // Ezme kapalıyken dikişi filament belirler; Studio'nun sistem filamentlerinin hepsinde eğim yoktur.
        seamSlope = text(Self.seamOverrideKey) == "1" ? text("seam_slope_type").flatMap(SeamSlope.init(rawValue:)) ?? defaults.seamSlope : .none
        avoidCrossingWalls = text("reduce_crossing_wall").map { $0 == "1" } ?? defaults.avoidCrossingWalls
    }

    public static func embedded(in source: String) throws -> SliceSettings {
        SliceSettings(config: try Preparation.projectSettings(source: source))
    }

    /// Studio anahtarı → değer; biçim `project_settings.config` ile aynıdır.
    public var values: [String: String] {
        ["layer_height": String(format: "%g", layerHeight), "wall_loops": String(wallLoops), "sparse_infill_density": "\(infillPercent)%",
         "enable_support": support ? "1" : "0", "brim_type": brim.rawValue,
         "seam_slope_type": seamSlope.rawValue, Self.seamOverrideKey: "1", "reduce_crossing_wall": avoidCrossingWalls ? "1" : "0"]
    }

    public func changes(from base: SliceSettings) -> [String: String] {
        let old = base.values
        var changes = values.filter { old[$0.key] != $0.value }
        if changes["seam_slope_type"] != nil { changes[Self.seamOverrideKey] = "1" }
        return changes
    }

    public func validate() throws {
        guard Self.layerHeights.contains(layerHeight) else { throw ArchiveError("Katman yüksekliği 0,4 mm uç için 0,08–0,28 mm arasında olmalı.") }
        guard Self.wallLoopRange.contains(wallLoops) else { throw ArchiveError("Duvar sayısı 1–10 arasında olmalı.") }
        guard (0...100).contains(infillPercent) else { throw ArchiveError("Dolgu yüzde 0–100 arasında olmalı.") }
    }
}
