import Foundation

/// Sürümün kaydı (kayıt dosyasının `versions` koleksiyonu). Dosya yolları ve özetleri makinede, sürüm klasörünün `version.json`'ındadır (`ArchiveStore.files`).
public struct ArchiveVersion: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let project: String
    public let variant: String
    public let number: Int
    /// Boş ya da HTTPS MakerWorld bağlantısı (`ArchiveStore.validateSource`).
    public internal(set) var source: String
    public let note: String
    public let created: String
    /// Projenin bu varyantında nihai onaylanan sürüm; `ArchiveStore.review` tek sürümde açar.
    public internal(set) var final: Bool
    /// Aynı modelin kimliği: dosyadaki MakerWorld model numarası, yoksa yazıcıdan alınan baskıda `title:<ad>`; bilinmiyorsa boş.
    /// Yazıcıdan gelen baskı bununla önceki projesini ve kaynak bağlantısını bulur (`ArchiveStore.archivePrinted`).
    public internal(set) var design: String
    /// Hazırlıkla oluşan sürümün reçetesi; gönderimde plakanın makaraları bundan denetlenir.
    public internal(set) var recipe: PreparationRecipe?
    /// Kullanıcının Sakla işareti; yerini yeni baskı alsa da sürüm silinmez (`RetentionRules`).
    public internal(set) var keep: Bool

    public init(id: String, project: String, variant: String, number: Int, source: String = "", note: String = "", created: String, final: Bool = false,
                design: String = "", recipe: PreparationRecipe? = nil, keep: Bool = false) {
        self.id = id; self.project = project; self.variant = variant; self.number = number
        self.source = source; self.note = note; self.created = created; self.final = final; self.design = design; self.recipe = recipe
        self.keep = keep
    }

    private enum CodingKeys: String, CodingKey { case id, project, variant, number, source, note, created, final, design, recipe, keep }

    /// Eşitlemenin yazdığı özet belgelerde kaynak ve not, şema 10 öncesi kayıtlarda model kimliği ve reçete yoktu.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), project: try c.decode(String.self, forKey: .project),
                  variant: try c.decode(String.self, forKey: .variant), number: try c.decode(Int.self, forKey: .number),
                  source: try c.decodeIfPresent(String.self, forKey: .source) ?? "", note: try c.decodeIfPresent(String.self, forKey: .note) ?? "",
                  created: try c.decode(String.self, forKey: .created), final: try c.decodeIfPresent(Bool.self, forKey: .final) ?? false,
                  design: try c.decodeIfPresent(String.self, forKey: .design) ?? "", recipe: try c.decodeIfPresent(PreparationRecipe.self, forKey: .recipe),
                  keep: try c.decodeIfPresent(Bool.self, forKey: .keep) ?? false)
    }

    public var isFinal: Bool { final }
    public var label: String { "\(variant) · V\(number)" }
    /// Arşivdeki klasör adı; dosyaların kökü de budur.
    var stem: String { variant + "_v" + String(format: "%02d", number) }
    /// Yazıcıya yüklenen ad; kimlik öneki aynı varyant adlı başka projelerin dosyasıyla çakışmayı önler.
    /// `ArchiveStore.observe` gönderilen işi bu adın `.gcode.3mf`'siz kökünden tanır.
    public var printerFileName: String { stem + "_" + id.prefix(6) + ".gcode.3mf" }
}
