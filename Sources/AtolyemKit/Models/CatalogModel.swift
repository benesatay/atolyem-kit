import Foundation

/// Katalog modeli: MakerWorld koleksiyonlarından listede ve detayda gösterilen alanlar. Katalog Mac'te yerel dosyadır.
public struct CatalogModel: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let creator: String?
    public let url: String
    /// MakerWorld koleksiyon adları.
    public let collections: [String]
    /// Taramanın koleksiyon ve etiketlerden çıkardığı Türkçe kategoriler.
    public let categories: [String]
    /// Yayıncının en kısa profili; A1 dilimlemesi değildir.
    public let minutes: Double?
    /// Model sayfasında görünen baskı profillerinin etiketleri.
    public let profiles: [String]
    /// Model sayfasının açıklaması.
    public let description: String
    /// Koleksiyonların son güncellendiği gün (`yyyy-MM-dd`); bilinmiyorsa boş.
    public let scanned: String

    public init(id: String, name: String, creator: String? = nil, url: String, collections: [String] = [], categories: [String] = [],
                minutes: Double? = nil, profiles: [String] = [], description: String = "", scanned: String = "") {
        self.id = id; self.name = name; self.creator = creator; self.url = url; self.collections = collections; self.categories = categories
        self.minutes = minutes; self.profiles = profiles; self.description = description; self.scanned = scanned
    }

    public var makerWorldURL: URL? { ExternalLinks.makerWorldModel(url) }

    public var collectionsText: String { collections.joined(separator: ", ") }

    /// Listede gösterilen etiket: Türkçe kategoriler, yoksa MakerWorld koleksiyon adları.
    public var categoryText: String { categories.isEmpty ? collectionsText : categories.joined(separator: ", ") }

    public var durationText: String {
        minutes.map { Duration.seconds(Int($0) * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(Locale(identifier: "tr_TR"))) } ?? "Süre bilinmiyor"
    }
}
