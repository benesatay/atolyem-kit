import Foundation

/// Baskıların işe (`PrintBuild`) ve işin tablasına bağlanması; tablalar sürümün dosyalarından okunur. Dönen kayıtlar kayıt dosyasına yazılmalıdır.
// İş kuralı: docs/memory-bank/print-builds.md (PB-01…PB-05).
extension ArchiveStore {
    /// Baskıyı işe ve parçalarıyla bulunan tablasına bağlar; kaynak planı işe katılır (PB-01…PB-03).
    /// `plate` dilimde birden çok tabla varken basılanın numarasıdır.
    public func linkBuild(job: PrintJob, version: ArchiveVersion, plate: Int? = nil, builds: [PrintBuild], jobs: [PrintJob],
                          intent: BuildIntent = .automatic) throws -> (job: PrintJob, build: PrintBuild) {
        guard job.version_id == version.id else { throw ArchiveError("Baskı bu sürüme bağlı değil.") }
        return try locked {
            let id = try verified(version).id
            let plan = try sourcePlan(id)
            let printed = try PlateParts.sliced(verifiedFile(id, sliced: true))
            let number = printed.count == 1 ? printed.keys.first : plate
            let parts = number.flatMap { printed[$0] } ?? ""
            var build = try target(intent, version: version, builds: builds, jobs: jobs, created: job.started, parts: plan.map(\.parts) + [parts],
                                   slicedPlates: printed.count)
            let planned = merge(plan, into: &build)
            var match = build.plates.filter { !parts.isEmpty && $0.parts == parts }
                .min { (score($0, planned: planned, number: number), $0.number) < (score($1, planned: planned, number: number), $1.number) }
            if match == nil, let number, let mapped = planned[number] { match = build.plate(mapped) }
            if match == nil, !build.planned {
                let free = number.flatMap { build.plate($0) == nil ? $0 : nil }
                let added = BuildPlate(number: free ?? (build.plates.map(\.number).max() ?? 0) + 1, name: "", parts: parts)
                build.plates.append(added)
                match = added
            }
            var job = job
            job.build_id = build.id; job.build_plate = match?.number
            job.plate_parts = match.map { parts.isEmpty ? $0.parts : parts }
            return (job, build)
        }
    }

    /// İşe bağlanmamış eski baskılar sırayla bağlanır; tekrar çağrı bir şey değiştirmez. Dosyası bu makinede olmayan sürümün baskısı
    /// atlanır. Önceden tek tek değerlendirilmiş baskılar aynı sonucu verdiyse tamamlanan işin beğenisi odur.
    public func reconcileBuilds(versions: [ArchiveVersion], builds: [PrintBuild], jobs: [PrintJob]) -> (builds: [PrintBuild], jobs: [PrintJob]) {
        var builds = builds, jobs = jobs
        var changedBuilds = Set<String>(), changedJobs = Set<String>()
        for job in jobs.filter({ $0.build_id == nil && $0.isAttempt && $0.isLinked }).sorted(by: { ($0.started, $0.id) < ($1.started, $1.id) }) {
            guard let version = versions.first(where: { $0.id == job.version_id }),
                  let linked = try? linkBuild(job: job, version: version, plate: job.filaments.first?.plate, builds: builds, jobs: jobs) else { continue }
            Self.replace(linked.job, in: &jobs); Self.replace(linked.build, in: &builds)
            changedJobs.insert(linked.job.id); changedBuilds.insert(linked.build.id)
        }
        for index in builds.indices {
            if let verdict = BuildRules.inheritedVerdict(builds[index], jobs: jobs) {
                builds[index].verdict = verdict
                changedBuilds.insert(builds[index].id)
            }
        }
        return (builds.filter { changedBuilds.contains($0.id) }, jobs.filter { changedJobs.contains($0.id) })
    }

    /// Hiç basılmamış sürümü dosyalarıyla siler. Dönen hazırlık kayıtları ve sürüm kayıt dosyasından silinmelidir.
    public func removeVersion(_ version: ArchiveVersion, jobs: [PrintJob]) throws -> [String] {
        guard !jobs.contains(where: { $0.version_id == version.id && !$0.isPrepared }) else {
            throw ArchiveError("Basılmış ya da gönderilmiş sürüm silinmez.")
        }
        return try locked {
            let directory = try deletableDirectory(of: version)
            if FileManager.default.fileExists(atPath: directory) { try FileManager.default.removeItem(atPath: directory) }
            fileIndex?[version.id] = nil
            return jobs.filter { $0.version_id == version.id && $0.isPrepared }.map(\.id)
        }
    }

    /// Sürüm kaydı güvenilmez girdidir: silinecek klasör yalnız `projects/<proje yolu>/outputs/atolyem/<varyant>_vNN` olabilir ve
    /// içindeki `version.json` aynı sürüm kimliğini taşımalıdır; klasör yoksa (dosyaları silinmiş kayıt) silinecek bir şey yoktur.
    func deletableDirectory(of version: ArchiveVersion) throws -> String {
        // Proje kimliği iç içe projede `ust/alt` biçimindedir (`projects()` klasör yolunu kimlik yapar); varyant tek bileşendir.
        guard ArchiveFiles.isRelativePath(version.project), ArchiveFiles.isSingleComponent(version.variant) else {
            throw ArchiveError("Güvenli olmayan sürüm klasörü.")
        }
        let projects = ArchiveFiles.resolve(projectsPath)
        let parent = ArchiveFiles.resolve(projectsPath + "/" + version.project)
        let directory = ArchiveFiles.resolve(directory(of: version))
        guard parent != projects, ArchiveFiles.isInside(parent, projects), ArchiveFiles.isInside(directory, parent + "/outputs/atolyem"),
              directory != parent + "/outputs/atolyem" else { throw ArchiveError("Güvenli olmayan sürüm klasörü.") }
        guard FileManager.default.fileExists(atPath: directory) else { return directory }
        let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: directory)) != nil
        guard !isLink, let data = FileManager.default.contents(atPath: directory + "/version.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["id"] as? String == version.id else {
            throw ArchiveError("Klasör bu sürüme ait değil; silinmedi.")
        }
        return directory
    }

    /// Sürüm projenin bu varyantındaki tek nihai sürüm olur; işin beğenisinden ayrıdır. Değişen sürümler ve MakerWorld modelinin
    /// `printed` geri bildirimi (sürümün son biten baskısıyla) kayıt dosyasına yazılmalıdır.
    public func setFinal(_ version: ArchiveVersion, versions: [ArchiveVersion], jobs: [PrintJob]) throws -> (versions: [ArchiveVersion], feedback: CatalogFeedback?) {
        guard let printed = jobs.filter({ $0.version_id == version.id && $0.state == "FINISH" }).max(by: { ($0.ended ?? "", $0.id) < ($1.ended ?? "", $1.id) }) else {
            throw ArchiveError("Nihai sürüm yalnız basılıp biten sürümden seçilir.")
        }
        return try locked {
            let version = try verified(version)
            let changed = versions.filter { $0.project == version.project && $0.variant == version.variant && $0.final != ($0.id == version.id) }
                .map { other -> ArchiveVersion in var other = other; other.final = other.id == version.id; return other }
            return (changed, CatalogRules.printed(job: printed, version: version))
        }
    }

    /// Sürümün ayrı kaynak dosyası varsa onun tabla planı; dilim kendi kaynağıysa plan yoktur.
    private func sourcePlan(_ id: String) throws -> [BuildPlate] {
        guard let files = try files(id), files.path != files.sliced else { return [] }
        return try PlateParts.planned(verifiedFile(id))
    }

    /// Tamamlanmış işe yeni parçalar (yeni ya da güncellenen tabla) katılır; aynı tablaların baskısı yeni kopya açar. İşte henüz
    /// basılmamış ve işin bütün tablalarını taşıyan çok tablalı sürüm, parçası değişse de yeni kopya açar.
    private func target(_ intent: BuildIntent, version: ArchiveVersion, builds: [PrintBuild], jobs: [PrintJob], created: String,
                        parts: [String], slicedPlates: Int) throws -> PrintBuild {
        let fresh = PrintBuild(id: ArchiveFiles.uuidHex(), project: version.project, design: version.design, created: created.isEmpty ? ArchiveFiles.now() : created)
        switch intent {
        case .build(let id):
            guard let build = builds.first(where: { $0.id == id }), build.project == version.project else {
                throw ArchiveError("İş bulunamadı; liste yenilendikten sonra yeniden deneyin.")
            }
            return build
        case .automatic:
            guard let candidate = BuildRules.candidate(project: version.project, design: version.design, builds: builds) else { return fresh }
            guard BuildRules.progress(candidate, jobs: jobs).isComplete else { return candidate }
            let continues = jobs.contains { $0.build_id == candidate.id && $0.version_id == version.id }
            if !continues, slicedPlates >= max(2, candidate.plates.count) { return fresh }
            let known = Set(candidate.plates.map(\.parts))
            let isNew = parts.contains { !$0.isEmpty && !known.contains($0) }
            return isNew ? candidate : fresh
        }
    }

    /// Planı işe katar; plan tabla numarasından işteki numaraya eşleme döner.
    private func merge(_ plan: [BuildPlate], into build: inout PrintBuild) -> [Int: Int] {
        guard !plan.isEmpty else { return [:] }
        let empty = build.plates.isEmpty
        var mapped: [Int: Int] = [:]
        for source in plan {
            if let index = build.plates.firstIndex(where: { !source.parts.isEmpty && $0.parts == source.parts }) {
                if !source.name.isEmpty { build.plates[index].name = source.name }
                mapped[source.number] = build.plates[index].number
            } else if let index = build.plates.firstIndex(where: { !source.name.isEmpty && $0.name == source.name }) {
                build.plates[index].parts = source.parts
                mapped[source.number] = build.plates[index].number
            } else {
                let number = empty ? source.number : (build.plates.map(\.number).max() ?? 0) + 1
                build.plates.append(BuildPlate(number: number, name: source.name, parts: source.parts))
                mapped[source.number] = number
            }
        }
        build.plates.sort { $0.number < $1.number }
        build.planned = true
        return mapped
    }

    /// Aynı parçalı tablalardan önce planın eşlediği, sonra dilimdeki numarası tutan seçilir.
    private func score(_ plate: BuildPlate, planned: [Int: Int], number: Int?) -> Int {
        guard let number else { return 2 }
        return planned[number] == plate.number ? 0 : plate.number == number ? 1 : 2
    }

    private static func replace<T: Identifiable>(_ item: T, in list: inout [T]) {
        if let index = list.firstIndex(where: { $0.id == item.id }) { list[index] = item } else { list.append(item) }
    }
}

/// Gönderilen baskının hangi işe katılacağı. Kendiliğinden: aynı modelin süren işi, yoksa yeni iş (PB-01).
public enum BuildIntent: Equatable, Sendable {
    case automatic
    /// İş ekranında tablanın satırından seçilen iş; tamamlanmış işin bir tablasını yeniden basmak için.
    case build(String)
}
