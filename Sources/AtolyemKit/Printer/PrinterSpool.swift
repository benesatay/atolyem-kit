import Foundation

/// `print.vt_tray`: harici makara için yazıcıya ya da Bambu Studio'ya en son girilen filament. A1 makarayı
/// kendisi algılamaz; değerler girilen ayardır. Alan adları yazıcının gönderdiği anahtarlarla aynıdır.
public struct PrinterSpool: Codable, Equatable, Sendable {
    public var tray_type: String?
    /// `RRGGBBAA` onaltılık renk.
    public var tray_color: String?
    /// Bambu Studio filament profilinin `filament_id`'si.
    public var tray_info_idx: String?
    public var tray_sub_brands: String?

    public init() {}

    private static let fields: [(String, WritableKeyPath<PrinterSpool, String?>)] = [
        ("tray_type", \.tray_type), ("tray_color", \.tray_color), ("tray_info_idx", \.tray_info_idx),
        ("tray_sub_brands", \.tray_sub_brands),
    ]

    /// Beklenmeyen tipteki alan atılır; makara bilgisi yüzünden baskı durumu reddedilmez.
    static func filter(_ raw: [String: Any]) -> PrinterSpool {
        var spool = PrinterSpool()
        for (key, path) in fields {
            guard let text = raw[key] as? String else { continue }
            spool[keyPath: path] = String(String.UnicodeScalarView(text.unicodeScalars.prefix(64)))
        }
        if let color = spool.tray_color, color.count != 8 || !color.allSatisfy(\.isHexDigit) { spool.tray_color = nil }
        return spool
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-05).
    /// `tray_info_idx`'i aynı kullanılabilir makaralar; birden çoksa renk kodu tutanlar, profil yoksa boş.
    public func candidates(in inventory: [Filament]) -> [Filament] {
        guard let profile = tray_info_idx, !profile.isEmpty else { return [] }
        let matches = inventory.filter { $0.status == .available && $0.profile.caseInsensitiveCompare(profile) == .orderedSame }
        guard matches.count > 1, let color = tray_color?.prefix(6).uppercased() else { return matches }
        let sameColor = matches.filter { $0.hex.uppercased() == color }
        return sameColor.isEmpty ? matches : sameColor
    }

    mutating func merge(_ delta: PrinterSpool) {
        for (_, path) in Self.fields where delta[keyPath: path] != nil { self[keyPath: path] = delta[keyPath: path] }
    }
}
