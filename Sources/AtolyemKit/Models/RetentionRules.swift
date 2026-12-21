import Foundation

/// Hangi sürümün arşivde ve Git'te kalacağı: varyantın son biten baskısının sürümü kalır, ondan önce açılanlar silinir.
// İş kuralı: docs/memory-bank/print-builds.md (PB-12).
public enum RetentionRules {
    /// Kayıtlardan saklama planı; dosyaya ve Git'e dokunmaz.
    public static func plan(versions: [ArchiveVersion], jobs: [PrintJob]) -> RetentionPlan {
        let byID = Dictionary(versions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var latest: [VariantKey: (version: ArchiveVersion, job: PrintJob)] = [:]
        for job in jobs where job.state == finishedState {
            guard let version = job.version_id.flatMap({ byID[$0] }) else { continue }
            let key = VariantKey(version)
            if let current = latest[key], (current.job.ended ?? "", current.job.id) >= (job.ended ?? "", job.id) { continue }
            latest[key] = (version, job)
        }
        var plan = RetentionPlan()
        for version in versions.sorted(by: order) {
            let newest = latest[VariantKey(version)]?.version
            if version.id == newest?.id || version.keep || version.final {
                plan.tracked.append(version)
            } else if let newest, version.number < newest.number,
                      !jobs.contains(where: { $0.version_id == version.id && $0.holdsFilaments }) {
                plan.superseded.append(Supersession(version: version, by: newest))
            }
        }
        return plan
    }

    /// Sakla işaretini değiştirilmiş sürüm; kayıt dosyasına yazılmalıdır.
    public static func keeping(_ version: ArchiveVersion, _ keep: Bool) -> ArchiveVersion {
        var version = version
        version.keep = keep
        return version
    }

    /// Yerini yeni baskı alan sürümlerin temizliği; tek temizlik `CleanupRules` sınırlarını aşmaz, kalanı sonraki çalışmaya kalır.
    /// Sürümler temizliğe Sakla işaretiyle girer: geri alınan sürümü sonraki çalışma yeniden silmez.
    public static func cleanup(_ superseded: [Supersession], jobs: [PrintJob], id: String? = nil, created: String? = nil) -> Cleanup? {
        var versions: [ArchiveVersion] = [], prepared: [PrintJob] = [], supersededBy: [String: String] = [:]
        for item in superseded {
            let own = jobs.filter { $0.version_id == item.version.id && $0.isPrepared }
            guard versions.count < CleanupRules.itemLimit, versions.count + prepared.count + own.count + 1 < CleanupRules.changeLimit else { break }
            versions.append(keeping(item.version, true))
            prepared += own
            supersededBy[item.version.id] = item.by.id
        }
        guard !versions.isEmpty else { return nil }
        return Cleanup(id: id ?? ArchiveFiles.uuidHex(), created: created ?? ArchiveFiles.now(), projects: [], versions: versions, jobs: prepared,
                       supersededBy: supersededBy)
    }

    static let finishedState = "FINISH"

    private static func order(_ lhs: ArchiveVersion, _ rhs: ArchiveVersion) -> Bool {
        (lhs.project, lhs.variant, lhs.number, lhs.id) < (rhs.project, rhs.variant, rhs.number, rhs.id)
    }

    private struct VariantKey: Hashable {
        let project: String
        let variant: String

        init(_ version: ArchiveVersion) { project = version.project; variant = version.variant }
    }
}

/// `RetentionRules.plan` sonucu. Listede olmayan sürüm Mac'te taslak olarak kalır, Git'e girmez.
public struct RetentionPlan: Equatable, Sendable {
    /// Git'e giren sürümler: her varyantın son basılanı, Sakla işaretli ve nihai sürümler.
    public var tracked: [ArchiveVersion] = []
    /// Yerini daha yeni biten baskının sürümü alan, silinecek sürümler.
    public var superseded: [Supersession] = []
}

public struct Supersession: Equatable, Sendable {
    public let version: ArchiveVersion
    /// Varyantın son biten baskısının sürümü; silme ancak onun dosyaları Git'e gönderildiyse yapılır.
    public let by: ArchiveVersion
}
