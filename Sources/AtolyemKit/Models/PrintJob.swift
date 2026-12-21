import Foundation

/// Bir baskının kaydı (kayıt dosyasının `jobs` koleksiyonu). Yazıcının seri numarası, iş anahtarı ve dosya adı makinede kalır, kayda girmez.
/// Hazırlık kaydında (`prepared`) ve gönderim rezervasyonunda (`sent`) baskı henüz gözlenmemiştir.
public struct PrintJob: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public internal(set) var version_id: String?
    public internal(set) var project: String?
    public internal(set) var variant: String?
    public internal(set) var number: Int?
    public internal(set) var state: String
    public internal(set) var started: String
    public internal(set) var ended: String?
    public internal(set) var verdict: String?
    public internal(set) var note: String?
    public internal(set) var link_evidence: String
    /// Baskıda kullanılan makaralar ve baskı sonrası kontrolün yanıtları.
    public internal(set) var filaments: [JobFilament]
    /// Baskı gözlendiği an açılır, kontrol yanıtlanınca kapanır.
    public internal(set) var filamentCheckPending: Bool
    /// Bitişte makaradan gram düşüldü ya da düşülemeyeceği işlendi; ikinci düşümü önler (FI-07).
    public internal(set) var filamentConsumed: Bool {
        get { consumed ?? false }
        set { consumed = newValue ? true : nil }
    }
    /// Yalnız `true` yazılır; alanı bilmeyen kayıt ve kural için belge önceki biçiminde kalır.
    private var consumed: Bool?
    /// İş başında yazıcının bildirdiği dış makara (FI-05).
    public internal(set) var spool: PrinterSpool?
    public internal(set) var events: [JobEvent]
    /// Baskının ait olduğu iş (`PrintBuild`), işteki tabla ve basılan tablanın parça özeti; işe bağlanmamışsa `nil`.
    /// Tabla `nil` ise baskı işe ait ama hangi tabla olduğu kanıtlanamadı; kullanıcıya bir kez sorulur.
    public internal(set) var build_id: String?
    public internal(set) var build_plate: Int?
    public internal(set) var plate_parts: String?

    public init(id: String, version_id: String? = nil, project: String? = nil, variant: String? = nil, number: Int? = nil, state: String,
                started: String, ended: String? = nil, verdict: String? = nil, note: String? = nil, link_evidence: String,
                filaments: [JobFilament] = [], filamentCheckPending: Bool = false, spool: PrinterSpool? = nil, events: [JobEvent] = [],
                build_id: String? = nil, build_plate: Int? = nil, plate_parts: String? = nil, filamentConsumed: Bool = false) {
        self.id = id; self.version_id = version_id; self.project = project; self.variant = variant; self.number = number
        self.state = state; self.started = started; self.ended = ended; self.verdict = verdict; self.note = note
        self.link_evidence = link_evidence; self.filaments = filaments; self.filamentCheckPending = filamentCheckPending
        self.consumed = filamentConsumed ? true : nil
        self.spool = spool; self.events = events
        self.build_id = build_id; self.build_plate = build_plate; self.plate_parts = plate_parts
    }

    private enum CodingKeys: String, CodingKey {
        case id, version_id, project, variant, number, state, started, ended, verdict, note, link_evidence, filaments, filamentCheckPending, spool, events, build_id, build_plate, plate_parts
        case consumed = "filamentConsumed"
    }

    /// Eksik liste ve bayraklar boş sayılır; belge alanları sonradan eklendi.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), version_id: try c.decodeIfPresent(String.self, forKey: .version_id),
                  project: try c.decodeIfPresent(String.self, forKey: .project), variant: try c.decodeIfPresent(String.self, forKey: .variant),
                  number: try c.decodeIfPresent(Int.self, forKey: .number), state: try c.decode(String.self, forKey: .state),
                  started: try c.decode(String.self, forKey: .started), ended: try c.decodeIfPresent(String.self, forKey: .ended),
                  verdict: try c.decodeIfPresent(String.self, forKey: .verdict), note: try c.decodeIfPresent(String.self, forKey: .note),
                  link_evidence: try c.decodeIfPresent(String.self, forKey: .link_evidence) ?? "unmatched",
                  filaments: try c.decodeIfPresent([JobFilament].self, forKey: .filaments) ?? [],
                  filamentCheckPending: try c.decodeIfPresent(Bool.self, forKey: .filamentCheckPending) ?? false,
                  spool: try c.decodeIfPresent(PrinterSpool.self, forKey: .spool), events: try c.decodeIfPresent([JobEvent].self, forKey: .events) ?? [],
                  build_id: try c.decodeIfPresent(String.self, forKey: .build_id), build_plate: try c.decodeIfPresent(Int.self, forKey: .build_plate),
                  plate_parts: try c.decodeIfPresent(String.self, forKey: .plate_parts),
                  filamentConsumed: try c.decodeIfPresent(Bool.self, forKey: .consumed) ?? false)
    }

    /// Yazıcının bitirdiği işler; `ArchiveStore.review` yalnız bunları kabul eder.
    public static let reviewableStates: Set<String> = ["FINISH", "FAILED"]

    /// `stop` ile durdurulan iş; değerlendirme beklemez.
    public static let cancelledState = "CANCELLED"
    public static let preparedState = "prepared"
    /// Uygulamanın yazıcıya gönderdiği, yazıcının henüz başlatmadığı iş; makaraları ayrılmıştır.
    public static let sentState = "sent"
    /// Bitmiş işler; makara kontrolü yalnız bunlarda yanıtlanır.
    public static let endedStates: Set<String> = ["FINISH", "FAILED", "CANCELLED"]

    public var isReviewable: Bool { Self.reviewableStates.contains(state) }
    public var isReviewed: Bool { !(verdict ?? "").isEmpty }
    /// İşe bağlı baskı tek başına değerlendirilmez; değerlendirme işin bütün tablaları basılınca işe yazılır (`BuildRules.review`).
    public var awaitsReview: Bool { isReviewable && !isReviewed && build_id == nil }
    public var isPrepared: Bool { state == Self.preparedState }
    public var isEnded: Bool { Self.endedStates.contains(state) }
    /// Yazıcıda gözlenen baskı; hazırlık ve gönderim kaydı değil.
    public var isAttempt: Bool { !isPrepared && state != Self.sentState }
    /// Makaraları kullanımda olan iş: gönderim bekleyen ya da süren baskı.
    public var holdsFilaments: Bool { !isPrepared && !isEnded }
    public var isLinked: Bool { !(version_id ?? "").isEmpty }
    public var outcome: Verdict? { verdict.flatMap(Verdict.init(rawValue:)) }
    public var versionLabel: String { "\(variant ?? "") · V\(number ?? 0)" }
    public var filamentIDs: [String] { filaments.map(\.filament_id) }
    // İş kuralı: docs/memory-bank/print-builds.md (PB-11).
    public var sentPlate: Int? {
        guard isLinked, link_evidence == "sent_from_app", let plate = filaments.first?.plate, plate > 0,
              filaments.allSatisfy({ $0.plate == plate }) else { return nil }
        return plate
    }

    /// Bitmiş ve makara yanıtı bekleyen iş.
    public var awaitsFilamentCheck: Bool { isEnded && (filamentCheckPending || filaments.contains { !$0.isAnswered }) }

    /// İş bu sürüme bağlanır; ad ve numara sürümden kopyalanır.
    mutating func link(_ version: ArchiveVersion, evidence: String) {
        version_id = version.id; project = version.project; variant = version.variant; number = version.number
        link_evidence = evidence
    }
}
