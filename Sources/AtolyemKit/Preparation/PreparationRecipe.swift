import Foundation

public struct PreparationRecipe: Codable, Equatable, Sendable {
    public let source: String
    public let profileID: String
    public let assignments: [MaterialAssignment]
    /// Kaynaktan farklı dilimlenen ayarlar; `nil` ise gömülü ayarlar kullanıldı. Eski reçetelerde alan yoktur.
    public let settings: SliceSettings?
    /// Değişikliklerin üstüne kurulduğu A1 sistem işlem profili.
    public let processName: String?
    /// Yalnız bu plaka dilimlendi; `nil` ise bütün plakalar. Eski reçetelerde alan yoktur.
    public let plate: Int?
    /// Studio anahtar adıyla verilen işlem, filament, nesne ve yükseklik aralığı ayarları. Eski reçetelerde alan yoktur.
    public let overrides: StudioOverrides?
    public init(source: String, profileID: String, assignments: [MaterialAssignment], settings: SliceSettings? = nil, processName: String? = nil, plate: Int? = nil,
                overrides: StudioOverrides? = nil) {
        self.source = source; self.profileID = profileID; self.assignments = assignments; self.settings = settings; self.processName = processName
        self.plate = plate; self.overrides = overrides
    }
    /// Bağlantısız, elle seçilmiş dosyadan hazırlık: kaynak ve profil kimliği boştur.
    public var isLocal: Bool { source.isEmpty && profileID.isEmpty }
}
