import Foundation

public struct FilamentCheck: Equatable, Codable, Sendable {
    public let filamentID: String
    public let empty: Bool
    public let color: String
    public init(filamentID: String, empty: Bool, color: String) {
        self.filamentID = filamentID; self.empty = empty; self.color = color
    }

    /// `job_filaments.result` değeri; makaranın yeni durumu da budur.
    public var result: FilamentStatus { empty ? .empty : .available }

    /// Yanıtın makaraya etkisi: durum, girilen renk ve renk adı değiştiyse boş renk kodu. Arşiv ve kayıt dosyası yazımı aynı kuralı kullanır.
    public func answered(_ spool: Filament) throws -> Filament {
        let color = color.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !color.isEmpty else { throw ArchiveError("Eksik renk bilgisini girin.") }
        _ = try FilamentRules.values(brand: spool.brand, material: spool.material, color: color, hex: spool.hex, profile: spool.profile)
        // Renk adı değişince eski renk kodu artık güvenilir değildir.
        return Filament(id: spool.id, brand: spool.brand, material: spool.material, color: color, hex: color == spool.color ? spool.hex : "",
                        profile: spool.profile, created: spool.created, status: result, label: spool.label, colorStyle: spool.color_style, limits: spool.limits,
                        remaining: spool.remaining, remainingApprox: spool.remainingApprox)
    }
}
