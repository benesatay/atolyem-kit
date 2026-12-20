import Foundation

/// MakerWorld'deki bir koleksiyon ve içindeki modeller; kullanıcının tarayıcısından dışa aktarılır.
public struct CatalogCollection: Equatable, Sendable {
    public let name: String
    public let designs: [CatalogDesign]

    public init(name: String, designs: [CatalogDesign]) { self.name = name; self.designs = designs }
}

/// Koleksiyon listesinde görünen model.
public struct CatalogDesign: Equatable, Sendable {
    public let id: String
    public let name: String
    public let creator: String

    public init(id: String, name: String, creator: String) { self.id = id; self.name = name; self.creator = creator }
}

/// MakerWorld'ün herkese açık model bilgisinden okunan ayrıntılar.
public struct CatalogDetail: Equatable, Sendable {
    /// Baskı profillerinin etiketleri.
    public let profiles: [String]
    /// Yayıncının en kısa profili.
    public let minutes: Double?
    public let description: String
    public let tags: [String]

    public init(profiles: [String], minutes: Double?, description: String, tags: [String]) {
        self.profiles = profiles; self.minutes = minutes; self.description = description; self.tags = tags
    }
}
