import Foundation

/// İşlerin ilerlemesi ve değerlendirmesi; dosya okumaz. İşe bağlanma dosya ister ve `ArchiveStore.linkBuild`'dedir.
// İş kuralı: docs/memory-bank/print-builds.md (PB-01…PB-07).
public enum BuildRules {
    /// İşin denemeleri: gözlenen baskılar, en eskisi önce. Hazırlık ve gönderim kaydı deneme değildir.
    public static func attempts(_ build: PrintBuild, jobs: [PrintJob]) -> [PrintJob] {
        jobs.filter { $0.build_id == build.id && $0.isAttempt }.sorted { ($0.started, $0.id) < ($1.started, $1.id) }
    }

    /// Tabla yalnız aynı parçalarla bitmiş bir denemeyle tamamlanır; tablanın içeriği değiştiyse eski denemeler saymaz.
    public static func status(of plate: BuildPlate, attempts: [PrintJob]) -> PlateStatus {
        let own = attempts.filter { $0.build_plate == plate.number }
        if own.contains(where: { $0.state == "FINISH" && (plate.parts.isEmpty || $0.plate_parts == plate.parts) }) { return .done }
        guard let latest = own.last(where: { plate.parts.isEmpty || $0.plate_parts == plate.parts || !$0.isEnded }) else { return .waiting }
        switch latest.state {
        case "RUNNING", "PREPARE": return .printing
        case "PAUSE": return .paused
        case PrintJob.cancelledState: return .cancelled
        case "FAILED": return .failed
        default: return .waiting
        }
    }

    public static func progress(_ build: PrintBuild, jobs: [PrintJob]) -> BuildProgress {
        let attempts = attempts(build, jobs: jobs)
        let plates = build.plates.map { plate in
            PlateProgress(plate: plate, status: status(of: plate, attempts: attempts), attempts: attempts.filter { $0.build_plate == plate.number })
        }
        return BuildProgress(build: build, plates: plates, attempts: attempts, unmatched: attempts.filter { $0.build_plate == nil })
    }

    /// Aynı projenin aynı modeline ait en yeni iş; model kimliği bilinmeyen taraf her modelle uyuşur.
    public static func candidate(project: String, design: String, builds: [PrintBuild]) -> PrintBuild? {
        builds.filter { $0.project == project && ($0.design.isEmpty || design.isEmpty || $0.design == design) }
            .max { ($0.created, $0.id) < ($1.created, $1.id) }
    }

    /// Sürümler işlerine göre gruplanır (PB-07); gruplar sürümlerin geliş sırasıyla, işe bağlanmayanlar en sonda, `progress`'i boş grupta.
    public static func groups(versions: [ArchiveVersion], builds: [PrintBuild], jobs: [PrintJob]) -> [VersionGroup] {
        let known = Dictionary(builds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var members: [String: [GroupedVersion]] = [:], order: [String] = [], loose: [GroupedVersion] = []
        for version in versions {
            let own = jobs.filter { $0.version_id == version.id }
            let linked = own.filter { $0.build_id.flatMap { known[$0] } != nil }.max { ($0.started, $0.id) < ($1.started, $1.id) }
            let build = linked.flatMap { $0.build_id.flatMap { known[$0] } }
                ?? (own.allSatisfy(\.isPrepared) ? candidate(project: version.project, design: version.design, builds: builds) : nil)
            guard let build else { loose.append(GroupedVersion(version: version, plate: nil)); continue }
            let plate = own.filter { $0.build_id == build.id && $0.build_plate != nil }.max { ($0.started, $0.id) < ($1.started, $1.id) }?
                .build_plate.flatMap(build.plate)
            if members[build.id] == nil { order.append(build.id) }
            members[build.id, default: []].append(GroupedVersion(version: version, plate: plate))
        }
        var groups = order.compactMap { id in known[id].map { build in
            VersionGroup(progress: progress(build, jobs: jobs), versions: members[id, default: []].sorted {
                ($0.plate?.number ?? .max, $0.version.created, $0.version.id) < ($1.plate?.number ?? .max, $1.version.created, $1.version.id)
            })
        } }
        if !loose.isEmpty { groups.append(VersionGroup(progress: nil, versions: loose)) }
        return groups
    }

    /// Kullanıcının bir kez seçtiği tabla; parça özeti tablanınkini alır, deneme tablayı tamamlayabilir.
    public static func assign(_ job: PrintJob, plate number: Int, in build: PrintBuild) throws -> PrintJob {
        guard job.build_id == build.id, job.isAttempt else { throw ArchiveError("Baskı bu işe ait değil.") }
        guard let plate = build.plate(number) else { throw ArchiveError("Tabla bulunamadı; liste yenilendikten sonra yeniden deneyin.") }
        var job = job
        job.build_plate = plate.number; job.plate_parts = plate.parts
        return job
    }

    /// İşin genel beğenisi; bütün tablalar basılmadan yazılmaz. Nihai sürüm ayrı işlemdir (`ArchiveStore.setFinal`).
    public static func review(_ build: PrintBuild, liked: Bool, jobs: [PrintJob]) throws -> PrintBuild {
        guard progress(build, jobs: jobs).isComplete else { throw ArchiveError("İş bütün tablaları basılınca değerlendirilir.") }
        var build = build
        build.verdict = liked ? PrintBuild.liked : PrintBuild.disliked
        return build
    }

    /// İşe katılmadan önce tek tek değerlendirilen baskılar aynı sonucu verdiyse işin beğenisi odur; karışıksa kullanıcıya sorulur.
    static func inheritedVerdict(_ build: PrintBuild, jobs: [PrintJob]) -> String? {
        let progress = progress(build, jobs: jobs)
        guard build.verdict == nil, progress.isComplete else { return nil }
        let verdicts = Set(progress.attempts.filter { $0.state == "FINISH" }.map { $0.verdict ?? "" })
        switch verdicts {
        case ["final"]: return PrintBuild.liked
        case ["revise"]: return PrintBuild.disliked
        default: return nil
        }
    }

    public static func metrics(builds: [PrintBuild], jobs: [PrintJob]) -> BuildMetrics {
        let progress = builds.map { self.progress($0, jobs: jobs) }
        return BuildMetrics(ongoing: progress.filter { !$0.isComplete && !$0.attempts.isEmpty }.count,
                            completed: progress.filter(\.isComplete).count, awaitingReview: progress.filter(\.awaitsReview).count,
                            attempts: jobs.filter(\.isAttempt).count)
    }
}

public enum PlateStatus: String, Equatable, Sendable {
    case done, printing, paused, cancelled, failed, waiting

    /// Durum renkle birlikte metinle de gösterilir.
    public var title: String {
        switch self {
        case .done: "Tamamlandı"
        case .printing: "Basılıyor"
        case .paused: "Duraklatıldı"
        case .cancelled: "İptal edildi"
        case .failed: "Başarısız"
        case .waiting: "Bekliyor"
        }
    }
}

public struct PlateProgress: Equatable, Identifiable, Sendable {
    public let plate: BuildPlate
    public let status: PlateStatus
    /// Bu tablanın denemeleri, en eskisi önce.
    public let attempts: [PrintJob]
    public var id: Int { plate.number }
}

public struct BuildProgress: Equatable, Identifiable, Sendable {
    public let build: PrintBuild
    public let plates: [PlateProgress]
    public let attempts: [PrintJob]
    /// İşe ait ama tablası kanıtlanamayan baskılar; kullanıcıya bir kez sorulur (`BuildRules.assign`).
    public let unmatched: [PrintJob]

    public var id: String { build.id }
    public var done: Int { plates.filter { $0.status == .done }.count }
    public var total: Int { plates.count }
    public var isComplete: Bool { total > 0 && done == total }
    public var awaitsReview: Bool { isComplete && build.verdict == nil }
    /// Son biten deneme; iş ekranının başında gösterilir.
    public var latestEnded: PrintJob? { attempts.filter(\.isEnded).max { ($0.ended ?? "", $0.id) < ($1.ended ?? "", $1.id) } }
}

/// Bir işin sürümleri tabla sırasıyla; `progress` boşsa hiçbir işe bağlanmayan sürümlerdir.
public struct VersionGroup: Equatable, Identifiable, Sendable {
    public let progress: BuildProgress?
    public let versions: [GroupedVersion]
    public var id: String { progress?.id ?? "" }
}

public struct GroupedVersion: Equatable, Identifiable, Sendable {
    public let version: ArchiveVersion
    /// Sürümün basıldığı tabla; hiç basılmamış ya da tablası bilinmeyen sürümde boştur.
    public let plate: BuildPlate?
    public var id: String { version.id }
}

public struct BuildMetrics: Equatable, Sendable {
    public let ongoing: Int
    public let completed: Int
    public let awaitingReview: Int
    /// Gözlenen bütün baskılar, işe bağlı olsun olmasın.
    public let attempts: Int
}
