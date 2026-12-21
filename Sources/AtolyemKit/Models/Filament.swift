import Foundation

/// `filaments` tablosu satırı: eldeki bir makara. `hex` `RRGGBB`, renk adı ve kodu girilmediyse boş; `profile` Bambu Studio `filament_id`'si, seçilmediyse boş.
/// `limits` üreticinin sıcaklık aralığıdır; `nozzle_min`, `nozzle_max`, `bed_min`, `bed_max` sütunlarında durur.
/// `remaining` makarada kalan gramdır; alan eklenmeden önce yazılmış makarada `nil` (bilinmiyor). `remainingApprox` bir baskının
/// gramı düşülemediği için kalanın yaklaşık olduğunu söyler (FI-07).
public struct Filament: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let brand: String
    public let material: String
    public let color: String
    public let hex: String
    public let profile: String
    public let created: String
    public let label: String
    public let color_style: FilamentColorStyle
    public let status: FilamentStatus
    public let limits: FilamentLimits
    public let remaining: Double?
    public let remainingApprox: Bool

    public init(id: String, brand: String, material: String, color: String, hex: String, profile: String, created: String, status: FilamentStatus = .available, label: String = "", colorStyle: FilamentColorStyle = .solid, limits: FilamentLimits = FilamentLimits(),
                remaining: Double? = nil, remainingApprox: Bool = false) {
        self.id = id; self.brand = brand; self.material = material; self.color = color
        self.hex = hex; self.profile = profile; self.created = created; self.status = status; self.label = label; self.color_style = colorStyle
        self.limits = limits; self.remaining = remaining; self.remainingApprox = remainingApprox
    }

    /// Yeni makaranın varsayılan kalanı: 1 kg'lık makaranın net ağırlığı.
    public static let netGrams: Double = 1000

    /// Arşivin kendi eklediği makaralarla aynı biçimde yeni kimlik; uygulamada oluşturulan makara kayıt dosyasına bununla eklenir.
    public static func newID() -> String { ArchiveFiles.uuidHex() }

    /// Oluşturma zamanı dışındaki bütün alanlar aynı mı.
    public func sameRecord(as other: Filament) -> Bool {
        (id, brand, material, color, hex, profile) == (other.id, other.brand, other.material, other.color, other.hex, other.profile)
            && (label, color_style, status, limits) == (other.label, other.color_style, other.status, other.limits)
            && (remaining, remainingApprox) == (other.remaining, other.remainingApprox)
    }

    public var displayLabel: String { label.isEmpty ? "Makara · " + id.prefix(6) : label }

    /// Listede gösterilen kalan: "880 g", yaklaşıksa "≈ 880 g"; bilinmiyorsa `nil`.
    public var remainingTitle: String? {
        remaining.map { (remainingApprox ? "≈ " : "") + "\(Int($0.rounded())) g" }
    }

    public var materialFamily: String { Self.materialFamily(material) }
    public static func materialFamily(_ value: String) -> String {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "PLA", "SMART PLA", "XPLA", "SILK PLA", "PLA SILK", "PLA BASIC", "PLA+", "PLA MATTE": "PLA"
        case "TPU FLEX 98A": "TPU"
        case "PETG", "PETG TRANSPARAN", "PETG TRANSPARENT": "PETG"
        default: value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
    }

    private enum CodingKeys: String, CodingKey { case id, brand, material, color, hex, profile, created, status, label, color_style, nozzle_min, nozzle_max, bed_min, bed_max, remaining_grams, remaining_approx }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), brand: try c.decode(String.self, forKey: .brand),
                  material: try c.decode(String.self, forKey: .material), color: try c.decode(String.self, forKey: .color),
                  hex: try c.decode(String.self, forKey: .hex), profile: try c.decode(String.self, forKey: .profile),
                  created: try c.decode(String.self, forKey: .created), status: try c.decodeIfPresent(FilamentStatus.self, forKey: .status) ?? .available,
                  label: try c.decodeIfPresent(String.self, forKey: .label) ?? "",
                  colorStyle: try c.decodeIfPresent(FilamentColorStyle.self, forKey: .color_style) ?? .solid,
                  limits: FilamentLimits(nozzleMin: try c.decodeIfPresent(Int.self, forKey: .nozzle_min), nozzleMax: try c.decodeIfPresent(Int.self, forKey: .nozzle_max),
                                         bedMin: try c.decodeIfPresent(Int.self, forKey: .bed_min), bedMax: try c.decodeIfPresent(Int.self, forKey: .bed_max)),
                  remaining: try c.decodeIfPresent(Double.self, forKey: .remaining_grams),
                  remainingApprox: try c.decodeIfPresent(Bool.self, forKey: .remaining_approx) ?? false)
    }
}
