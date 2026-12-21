import Foundation

/// Bir projeden ürün ya da takım üretme işi (kayıt dosyasının `builds` koleksiyonu): basılması gereken tablalar ve işin genel değerlendirmesi.
/// Denemeler işin kimliğini taşıyan baskı kayıtlarıdır (`PrintJob.build_id`); ilerleme onlardan `BuildRules` ile hesaplanır.
public struct PrintBuild: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let project: String
    /// Aynı modelin kimliği (`ArchiveVersion.design`); aynı projede başka modelin baskısı bu işe katılmaz.
    public internal(set) var design: String
    public let created: String
    /// Kaynak sırasıyla tablalar; kaynak planı gelen tablalar ve plan dışında basılıp eklenenler.
    public internal(set) var plates: [BuildPlate]
    /// Tablalar kaynak plandan kuruldu; plansız yazıcı dosyası artık yeni tabla açmaz, tablası sorulur.
    public internal(set) var planned: Bool
    /// `liked` ya da `disliked`; tamamlanmadan yazılmaz. Nihai sürüm ayrıdır (`ArchiveVersion.final`).
    public internal(set) var verdict: String?

    public init(id: String, project: String, design: String = "", created: String, plates: [BuildPlate] = [],
                planned: Bool = false, verdict: String? = nil) {
        self.id = id; self.project = project; self.design = design; self.created = created
        self.plates = plates; self.planned = planned; self.verdict = verdict
    }

    private enum CodingKeys: String, CodingKey { case id, project, design, created, plates, planned, verdict }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), project: try c.decode(String.self, forKey: .project),
                  design: try c.decodeIfPresent(String.self, forKey: .design) ?? "", created: try c.decode(String.self, forKey: .created),
                  plates: try c.decodeIfPresent([BuildPlate].self, forKey: .plates) ?? [],
                  planned: try c.decodeIfPresent(Bool.self, forKey: .planned) ?? false, verdict: try c.decodeIfPresent(String.self, forKey: .verdict))
    }

    public static let liked = "liked"
    public static let disliked = "disliked"
    public var isLiked: Bool? { verdict.map { $0 == Self.liked } }

    public func plate(_ number: Int) -> BuildPlate? { plates.first { $0.number == number } }
}

/// İşin bir tablası: numarası, kaynaktaki adı ve parça listesinin özeti. Parça adları kayda girmez, yalnız özeti girer.
public struct BuildPlate: Codable, Equatable, Identifiable, Sendable {
    public let number: Int
    public internal(set) var name: String
    /// `PlateParts.fingerprint`; aynı parçaları taşıyan tablanın her dilimlemesinde aynıdır, boşsa parça listesi bilinmiyor.
    public internal(set) var parts: String

    public var id: Int { number }
    public var title: String { name.isEmpty ? "Tabla \(number)" : name }

    public init(number: Int, name: String, parts: String) {
        self.number = number; self.name = name; self.parts = parts
    }
}
