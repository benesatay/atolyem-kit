import Foundation

/// İşlemler kayıt dosyasındaki güncel kaydı (iş, sürüm) alıp yazılacak kaydı döndürür. Makineye özel durum `state`'tedir: `observer:<seri>`
/// (izlenen iş), `sent:<seri>` (gönderim rezervasyonu), `jobfile:<iş>` (yazıcıdaki dosya adı).
extension ArchiveStore {
    /// Studio'ya gönderilmeden önceki hazırlık kaydı; gözlenen baskı değildir.
    public func prepared(_ version: ArchiveVersion) throws -> PrintJob {
        try locked {
            var job = PrintJob(id: ArchiveFiles.uuidHex(), state: PrintJob.preparedState, started: ArchiveFiles.now(), link_evidence: "prepared_local")
            job.link(try verified(version), evidence: "prepared_local")
            return job
        }
    }

    /// Uygulamanın yazıcıya göndermek üzere olduğu sürüm: makaraları ayrılmış `sent` kaydı. Yazıcıda bu dosyayla başlayan ilk iş
    /// `observe` içinde bu kayda dönüşür; rezervasyon `sendWindow` sonra düşer. İş, `intent`'e göre işe ve tablasına bağlanır
    /// (`linkBuild`). Dönen iş, makaralar ve iş kaydı kayıt dosyasına yazılmalıdır.
    public func reserveSend(version: ArchiveVersion, serial: String, fileName: String, filamentIDs: [String] = [], plate: Int = 1,
                            inventory: [Filament], jobs: [PrintJob], builds: [PrintBuild] = [], intent: BuildIntent = .automatic) throws
        -> (job: PrintJob, filaments: [Filament], build: PrintBuild) {
        guard ArchiveFiles.fullMatch("[A-Za-z0-9]{8,32}", serial) != nil else { throw ArchiveError("Geçersiz yazıcı seri numarası.") }
        return try locked {
            try validateSend(version: version, filamentIDs: filamentIDs, plate: plate, inventory: inventory)
            if try pendingSend(serial) != nil { throw ArchiveError("Önceki gönderimin sonucu bekleniyor; yeni baskı başlatılmadı.") }
            var job = PrintJob(id: ArchiveFiles.uuidHex(), state: PrintJob.sentState, started: ArchiveFiles.now(), link_evidence: "sent_from_app")
            job.link(try verified(version), evidence: "sent_from_app")
            var spools: [Filament] = []
            if !filamentIDs.isEmpty { (job, spools) = try FilamentRules.assign(filamentIDs, plate: plate, to: job, inventory: inventory, jobs: jobs) }
            let build: PrintBuild
            (job, build) = try linkBuild(job: job, version: version, plate: plate, builds: builds, jobs: jobs, intent: intent)
            try setSetting("sent:" + serial, JSONText.object([("job", job.id), ("file", fileName), ("at", String(Date().timeIntervalSince1970))]))
            return (job, spools, build)
        }
    }

    /// Yükleme ya da komut başarısız olduysa rezervasyon düşer; dönen kayıt uygulamanın kayıt dosyasından silinir, makaraları serbest bırakılır.
    public func cancelSend(serial: String) throws -> String? {
        try locked {
            let job = try reservation(serial)?["job"]
            try setSetting("sent:" + serial, nil)
            return job
        }
    }

    /// Yazıcının ısınma ve kalibrasyonu dahil gönderimden ilk RUNNING/PREPARE raporuna kadar beklenen en uzun süre.
    static let sendWindow: TimeInterval = 30 * 60

    func reservation(_ serial: String) throws -> [String: String]? {
        try JSONSerialization.jsonObject(with: Data(setting("sent:" + serial, default: "{}").utf8)) as? [String: String]
    }

    func pendingSend(_ serial: String) throws -> [String: String]? {
        guard let saved = try reservation(serial), let at = saved["at"].flatMap(Double.init),
              Date().timeIntervalSince1970 - at < Self.sendWindow else { return nil }
        return saved
    }

    /// Yazıcının işi arşivde bu adla görünür; kayıt dosyasına girmez.
    public func jobFile(_ id: String) -> String { setting("jobfile:" + id) }

    /// Bütün işlerin yazıcıdaki dosya adları, iş kimliğine göre.
    public func jobFiles() -> [String: String] {
        locked {
            Dictionary(uniqueKeysWithValues: state.compactMap { $0.key.hasPrefix("jobfile:") ? (String($0.key.dropFirst(8)), $0.value) : nil })
        }
    }

    /// İlk rapordaki bitiş yeni baskı sayılmaz; önce aktif dönem gözlenmelidir. `jobs` kayıt dosyasındaki güncel kayıtlardır.
    /// Bitiş ve iptal `ended` döndürür; iptal model değerlendirmesi değil, filament kontrolü bekler.
    public func observe(serial: String, report: PrinterReport, jobs: [PrintJob]) throws -> JobObservation {
        guard ArchiveFiles.fullMatch("[A-Za-z0-9]{8,32}", serial) != nil else { throw ArchiveError("Geçersiz yazıcı raporu.") }
        let active = ["RUNNING", "PREPARE", "PAUSE"], terminal = ["FINISH", "FAILED"]
        guard let state = report.gcode_state, (active + terminal + ["IDLE"]).contains(state) else { return JobObservation() }
        let first = { (values: [String?]) in values.compactMap { $0 }.first { !$0.isEmpty } ?? "" }
        let filename = ArchiveFiles.prefix(first([report.gcode_file, report.subtask_name]), 500)
        let deviceKey = ArchiveFiles.prefix(first([report.subtask_id, report.task_id, filename]), 500)
        let key = "observer:" + serial
        return try locked {
            try transaction {
                var result = JobObservation()
                let saved = try JSONSerialization.jsonObject(with: Data(setting(key, default: "{}").utf8)) as? [String: String] ?? [:]
                let current = jobs.first { $0.id == saved["job"] }
                let jobState = saved["state"] ?? "", jobKey = saved["key"] ?? ""
                let sameJob = deviceKey.isEmpty || jobKey.isEmpty || deviceKey == jobKey
                var next = saved
                if active.contains(state) {
                    var job: PrintJob
                    if var current, !(terminal + [PrintJob.cancelledState]).contains(jobState), !current.isEnded, sameJob {
                        current.state = state
                        job = current
                    } else {
                        job = PrintJob(id: ArchiveFiles.uuidHex(), state: state, started: ArchiveFiles.now(), link_evidence: "unmatched", filamentCheckPending: true)
                    }
                    if !job.isLinked, let (reserved, merged) = try claimReservation(serial: serial, report: report, jobs: jobs, into: job) {
                        if merged.id != reserved.id { result.removed = reserved }
                        job = merged
                    }
                    if job.spool == nil, let spool = report.vt_tray, [spool.tray_type, spool.tray_info_idx].contains(where: { !($0 ?? "").isEmpty }) {
                        job.spool = spool
                    }
                    if job != current { result.job = job }
                    next = ["job": job.id, "state": state, "key": deviceKey.isEmpty ? jobKey : deviceKey]
                    // Bitişte düşülecek gram son ilerlemeye ve makaranın bitip bitmediğine bağlıdır (FI-07, FI-08).
                    let sameRun = job.id == saved["job"]
                    if state != "PREPARE", let progress = report.progress { next["progress"] = String(progress) } else if sameRun, let last = saved["progress"] { next["progress"] = last }
                    if report.isFilamentRunout || (sameRun && saved["runout"] == "1") { next["runout"] = "1" }
                    if !filename.isEmpty { try setSetting("jobfile:" + job.id, filename) }
                } else if var current, active.contains(jobState), terminal.contains(state), sameJob {
                    let cancelled = state == "FAILED" && report.print_error == PrinterReport.userCancelledError
                    let ended = cancelled ? PrintJob.cancelledState : state, now = ArchiveFiles.now()
                    current.state = ended; current.ended = now
                    current.events.append(JobEvent(kind: ended, created: now))
                    result.job = current; result.ended = true
                    result.progress = saved["progress"].flatMap(Double.init)
                    result.runout = saved["runout"] == "1" || report.isFilamentRunout
                    next = ["job": current.id, "state": state]
                } else if state == "IDLE" {
                    next = ["state": "IDLE"]
                }
                if let saved = try reservation(serial), let at = saved["at"].flatMap(Double.init), Date().timeIntervalSince1970 - at >= Self.sendWindow {
                    self.state["sent:" + serial] = nil
                    if let expired = jobs.first(where: { $0.id == saved["job"] && $0.state == PrintJob.sentState }) { result.removed = expired }
                }
                try setSetting(key, JSONText.object(next.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }))
                return result
            }
        }
    }

    /// Bu dosyayla gönderilmiş rezervasyon varsa gözlenen iş onun kimliğini, sürümünü ve makaralarını alır; rezervasyon düşer.
    private func claimReservation(serial: String, report: PrinterReport, jobs: [PrintJob], into job: PrintJob) throws -> (PrintJob, PrintJob)? {
        guard let saved = try pendingSend(serial), let file = saved["file"],
              let reserved = jobs.first(where: { $0.id == saved["job"] && $0.state == PrintJob.sentState }) else { return nil }
        let stem = file.hasSuffix(".gcode.3mf") ? String(file.dropLast(10)) : file
        guard [report.gcode_file, report.subtask_name].contains(where: { $0?.contains(stem) == true }) else { return nil }
        state["sent:" + serial] = nil
        var merged = reserved
        merged.state = job.state; merged.started = ArchiveFiles.now(); merged.spool = job.spool
        merged.filamentCheckPending = true
        // İş ilk raporda dosya adı olmadan açıldıysa kaydı kalır, rezervasyonun sürümü ve makaraları ona geçer.
        if job.id != reserved.id, jobs.contains(where: { $0.id == job.id }) {
            var linked = job
            linked.version_id = reserved.version_id; linked.project = reserved.project; linked.variant = reserved.variant
            linked.number = reserved.number; linked.link_evidence = "sent_from_app"; linked.filaments = reserved.filaments
            linked.build_id = reserved.build_id; linked.build_plate = reserved.build_plate; linked.plate_parts = reserved.plate_parts
            return (reserved, linked)
        }
        return (reserved, merged)
    }

    public func linkJob(_ job: PrintJob, version: ArchiveVersion) throws -> PrintJob {
        try locked {
            guard !job.isReviewed else { throw ArchiveError("İş bulunamadı veya değerlendirilmiş.") }
            guard !job.isPrepared, job.state != PrintJob.sentState else { throw ArchiveError("Hazırlık kaydı gözlenen baskı değildir.") }
            var job = job
            job.link(try verified(version), evidence: "user_confirmed")
            return job
        }
    }

    /// Nihai onayda sürüm projenin bu varyantındaki tek nihai sürüm olur; değişen sürüm kayıtları ve MakerWorld modelinin `printed`
    /// geri bildirimi kayıt dosyasına yazılmalıdır; tekrar çağrı aynı sonucu verir. `versions` kayıt dosyasındaki güncel sürümlerdir.
    public func review(_ job: PrintJob, verdict: String, note: String = "", versions: [ArchiveVersion]) throws
        -> (job: PrintJob, versions: [ArchiveVersion], feedback: CatalogFeedback?) {
        guard ["final", "revise", "failed"].contains(verdict) else { throw ArchiveError("Geçersiz sonuç.") }
        guard job.awaitsReview else { throw ArchiveError("Yalnız bitmiş ve değerlendirilmemiş iş değerlendirilebilir.") }
        return try locked {
            var changed: [ArchiveVersion] = []
            var printed: CatalogFeedback?
            if verdict == "final" {
                guard let versionID = job.version_id, !versionID.isEmpty else {
                    throw ArchiveError("Nihai onay için gerçekten bastığınız kayıtlı sürümü önce bağlayın.")
                }
                guard let found = versions.first(where: { $0.id == versionID }) else { throw ArchiveError("Sürüm bulunamadı; liste yenilendikten sonra yeniden deneyin.") }
                let version = try verified(found)
                for var other in versions where other.project == version.project && other.variant == version.variant && other.final != (other.id == versionID) {
                    other.final = other.id == versionID
                    changed.append(other)
                }
                printed = CatalogRules.printed(job: job, version: version)
            }
            var job = job
            job.verdict = verdict; job.note = ArchiveFiles.prefix(note, 4000)
            return (job, changed, printed)
        }
    }

    /// Dosyaları arşivde duran ve özeti değişmemiş sürüm.
    func verified(_ version: ArchiveVersion) throws -> ArchiveVersion {
        _ = try verifiedFile(version.id)
        _ = try verifiedFile(version.id, sliced: true)
        return version
    }
}

/// `observe` sonucu: yazılacak kayıt, işin bu raporla bitip bitmediği ve kayıt dosyasından silinecek rezervasyon.
public struct JobObservation: Equatable, Sendable {
    public var job: PrintJob?
    public var ended = false
    /// Biten işin son bilinen ilerlemesi (0…1) ve baskı sırasında makaranın bitip bitmediği.
    public var progress: Double?
    public var runout = false
    /// Süresi dolan ya da gözlenen işe katılan `sent` kaydı; silinir, başka işe geçmeyen makaraları serbest bırakılır (`FilamentRules.release`).
    public var removed: PrintJob?
    public init() {}
}
