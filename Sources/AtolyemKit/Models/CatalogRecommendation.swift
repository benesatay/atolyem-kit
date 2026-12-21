import Foundation

/// Günün önerisinin kaydı (kayıt dosyasının `recommendations` koleksiyonu, kimliği gün); bulunamayan aday yazılmaz.
public struct CatalogRecommendation: Codable, Equatable, Identifiable, Sendable {
    /// Gün, `yyyy-MM-dd`.
    public let id: String
    /// Ana aday: 180 dakikaya kadar süren model.
    public let short: String?
    /// Alternatif: daha uzun süren model.
    public let long: String?

    public init(id: String, short: String?, long: String?) {
        self.id = id; self.short = short; self.long = long
    }
}

/// Önerilen model ve sırası; 0 ana aday, 1 alternatif.
public struct CatalogPick: Equatable, Sendable {
    public let model: CatalogModel
    public let slot: Int
}
