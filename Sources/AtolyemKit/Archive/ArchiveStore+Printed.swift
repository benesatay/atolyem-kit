import Foundation

/// Yazıcının bastığı dosyanın kendiliğinden arşivlenmesi. Dosyayı yazıcıdan uygulama indirir; arşiv yalnız
/// `incomingFile`'a düşen yerel dosyayı denetleyip sürüm yapar.
extension ArchiveStore {
    /// İndirmenin yazılacağı geçici yol: `.atolyem` altında (0700), `archivePrinted` dosyayı işledikten sonra siler.
    public func incomingFile() -> String {
        privatePath + "/incoming_" + ArchiveFiles.uuidHex() + ".gcode.3mf"
    }

    /// İş henüz bir sürüme bağlı değilse dosyası yazıcıdan alınmalıdır; uygulamadan gönderilen iş zaten bağlıdır.
    public static func needsPrintedFile(_ job: PrintJob) -> Bool {
        !job.isLinked && !job.isPrepared && job.state != PrintJob.sentState
    }

    /// İndirilen dosyayı sürüm yapıp işi `printer_file` kanıtıyla bağlar; aynı dosya `versions`'taki önceki sürümü kullanır, yeni
    /// sürüm ve proje kayıt dosyasına yazılmalıdır. `name` SD karttaki yoldur; nota ve yedek proje adına yalnız dosya adı girer, `file`
    /// her durumda silinir.
    public func archivePrinted(job: PrintJob, file: String, name: String, versions: [ArchiveVersion]) throws -> PrintedVersion? {
        defer { unlink(file) }
        guard ArchiveFiles.isInside(ArchiveFiles.resolve(file), privatePath) else { throw ArchiveError("Güvenli olmayan geçici dosya.") }
        return try locked {
            guard Self.needsPrintedFile(job) else { return nil }
            let sha = try ThreeMF.validate(file, sliced: true)
            var result: PrintedVersion
            let stored = Set(try indexFiles().values.filter { $0.sliced_sha == sha }.map(\.id))
            if let existing = versions.filter({ stored.contains($0.id) }).min(by: { ($0.created, $0.id) < ($1.created, $1.id) }) {
                result = PrintedVersion(job: job, version: existing)
            } else {
                let info = try ThreeMF.printInfo(file)
                let (project, design, created) = try project(for: info, name: name, versions: versions)
                let variant = ProjectName.slug(info.profileTitle, limit: 64)
                let source = versions.filter { $0.design == design && !$0.source.isEmpty }.max { ($0.created, $0.id) < ($1.created, $1.id) }?.source ?? ""
                var version = try addVersion(project: project, variant: variant.isEmpty ? "standart" : variant, modelPath: nil, slicedPath: file,
                                             source: source, note: "Yazıcıdan alındı: " + ArchiveFiles.prefix((name as NSString).lastPathComponent, 200))
                version.design = design
                result = PrintedVersion(job: job, version: version, isNew: true, project: created)
            }
            result.job.link(result.version, evidence: "printer_file")
            return result
        }
    }

    /// MakerWorld bağlantısı sürüme girer; aynı modelin (`design`) sonraki baskıları onu kendiliğinden alır. Dönen sürüm kayıt
    /// dosyasına yazılmalıdır; bağlantı boşsa `nil`.
    public func setSource(_ version: ArchiveVersion, url: String) throws -> ArchiveVersion? {
        try Self.validateSource(url)
        guard !url.isEmpty else { return nil }
        return try locked {
            _ = try verifiedFile(version.id, sliced: true)
            var updated = version
            updated.source = url
            return updated
        }
    }

    /// Aynı modelin (`design`) sürümü olan proje hâlâ duruyorsa o; yoksa model adından yeni proje (üçüncü değer).
    private func project(for info: PrintInfo, name: String, versions: [ArchiveVersion]) throws -> (String, String, Project?) {
        let base = (name as NSString).lastPathComponent
        let stem = base.hasSuffix(".gcode.3mf") ? String(base.dropLast(10)) : (base as NSString).deletingPathExtension
        let title = ArchiveFiles.prefix((info.title.isEmpty ? stem : info.title).replacingOccurrences(of: "\n", with: " "), 200)
        let design = Self.design(info, title: title)
        let existing = Set(try projects().map(\.id))
        if let saved = versions.filter({ $0.design == design && existing.contains($0.project) }).max(by: { ($0.created, $0.id) < ($1.created, $1.id) }) {
            return (saved.project, design, nil)
        }
        let id = ProjectName.uniqueID(for: title, taken: existing)
        let project = try createProject(id: id.isEmpty ? ProjectName.uniqueID(for: "baski", taken: existing) : id,
                                        title: title.trimmingCharacters(in: .whitespaces).isEmpty ? "Baskı" : title)
        return (project.id, design, project)
    }

    /// Dosyadaki MakerWorld model numarası; yoksa model adı.
    static func design(_ info: PrintInfo, title: String) -> String {
        info.designID ?? "title:" + ProjectName.slug(title)
    }
}

/// `archivePrinted` sonucu: sürüme bağlanan iş, sürüm ve yeni açıldıysa proje.
public struct PrintedVersion: Equatable, Sendable {
    public internal(set) var job: PrintJob
    public let version: ArchiveVersion
    /// Sürüm bu dosyayla açıldı; kayıt dosyasına yazılmalıdır.
    public var isNew = false
    public var project: Project?
}
