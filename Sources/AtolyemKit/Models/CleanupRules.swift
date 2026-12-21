import Foundation

/// Ajanın onaysız silebileceği kayıtlar ve temizliğin geri alınması.
// İş kuralı: docs/memory-bank/print-builds.md (PB-10).
public enum CleanupRules {
    /// Tek temizlikte verilebilecek kayıt sayısı.
    public static let itemLimit = 100
    /// Silinen kayıtlarla temizlik kaydının toplamı; sınır kayıtlar Firebase'deyken tek toplu yazımın 450 belge olmasından kalır.
    public static let changeLimit = 400
    /// Geri alma süresi.
    public static let retention: TimeInterval = 30 * 24 * 60 * 60
    /// Mac çöpü süre dolduktan bu kadar sonra boşaltır.
    public static let purgeGrace: TimeInterval = 7 * 24 * 60 * 60

    /// Hepsi ya da hiçbiri: izin verilmeyen tek kayıt bütün temizliği durdurur, hata nedenleri sayar.
    public static func plan(versionIDs: [String], projectIDs: [String], versions: [ArchiveVersion], projects: [Project],
                            jobs: [PrintJob], builds: [PrintBuild], id: String? = nil, created: String? = nil) throws -> Cleanup {
        let versionIDs = unique(versionIDs), projectIDs = unique(projectIDs)
        guard !versionIDs.isEmpty || !projectIDs.isEmpty else { throw ArchiveError("Silinecek kayıt verilmedi.") }
        guard versionIDs.count + projectIDs.count <= itemLimit else {
            throw ArchiveError("Bir temizlikte en fazla \(itemLimit) kayıt silinir.")
        }
        var reasons: [String] = []
        var chosen: [ArchiveVersion] = []
        for versionID in versionIDs {
            guard let version = versions.first(where: { $0.id == versionID }) else { reasons.append("Sürüm bulunamadı: \(versionID)."); continue }
            if jobs.contains(where: { $0.version_id == versionID && !$0.isPrepared }) {
                reasons.append("\(version.project) \(version.label) basıldı ya da gönderildi; onaysız silinmez.")
                continue
            }
            chosen.append(version)
        }
        let batch = Set(versionIDs), projectBatch = Set(projectIDs)
        var chosenProjects: [Project] = []
        for projectID in projectIDs {
            guard let project = projects.first(where: { $0.id == projectID }) else { reasons.append("Proje bulunamadı: \(projectID)."); continue }
            let kept = versions.filter { $0.project == projectID && !batch.contains($0.id) }
            let printed = jobs.contains { job in
                (job.project == projectID || kept.contains { $0.id == job.version_id })
                    && !(job.isPrepared && batch.contains(job.version_id ?? ""))
            }
            let child = projects.contains { $0.id.hasPrefix(projectID + "/") && !projectBatch.contains($0.id) }
            if !kept.isEmpty { reasons.append("\(project.name) projesinde silinmeyen sürüm var.") }
            else if printed || builds.contains(where: { $0.project == projectID }) { reasons.append("\(project.name) projesinin baskısı var; onaysız silinmez.") }
            else if child { reasons.append("\(project.name) projesinin içinde başka proje var.") }
            else { chosenProjects.append(project) }
        }
        guard reasons.isEmpty else { throw ArchiveError(reasons.joined(separator: " ")) }
        let preparedJobs = jobs.filter { $0.isPrepared && batch.contains($0.version_id ?? "") }
        guard chosen.count + chosenProjects.count + preparedJobs.count < changeLimit else {
            throw ArchiveError("Temizlik çok fazla kayıt siliyor; daha az sürümle yeniden deneyin.")
        }
        return Cleanup(id: id ?? ArchiveFiles.uuidHex(), created: created ?? ArchiveFiles.now(), projects: chosenProjects, versions: chosen, jobs: preparedJobs)
    }

    /// Temizlikten sonra aynı numarayla açılan sürüm ya da yeniden açılan proje geri almayı durdurur; klasörler çakışırdı.
    public static func validateRestore(_ cleanup: Cleanup, versions: [ArchiveVersion], projects: [Project], now: Date = Date()) throws {
        guard !isExpired(cleanup, now: now) else { throw ArchiveError("Temizliğin geri alma süresi doldu.") }
        let projectIDs = Set(projects.map(\.id))
        if let project = cleanup.projects.first(where: { projectIDs.contains($0.id) }) {
            throw ArchiveError("\(project.name) projesi yeniden açıldı; temizlik geri alınamaz.")
        }
        let restored = projectIDs.union(cleanup.projects.map(\.id))
        for version in cleanup.versions {
            if versions.contains(where: { $0.id == version.id || ($0.project == version.project && $0.variant == version.variant && $0.number == version.number) }) {
                throw ArchiveError("\(version.project) \(version.label) yerine yeni bir sürüm açıldı; temizlik geri alınamaz.")
            }
            guard restored.contains(version.project) else {
                throw ArchiveError("\(version.project) projesi silindi; temizlik geri alınamaz.")
            }
        }
    }

    public static func isExpired(_ cleanup: Cleanup, now: Date = Date()) -> Bool {
        guard let created = cleanup.createdDate else { return true }
        return now.timeIntervalSince(created) > retention
    }

    /// Temizlik kaydı kalmayan girdi, bütün kayıtları listedeyse geri konur; süre ve `purgeGrace` dolduysa aynı adla açılan proje
    /// olsa da silinir. Süresi dolan temizlik kaydı silinir. `cloud` kayıt dosyasındaki temizliklerdir. Liste gelmeden çağrılmaz.
    public static func reconcile(trash: [Cleanup], cloud: [Cleanup], versions: [ArchiveVersion], projects: [Project],
                                 now: Date = Date()) -> CleanupReconciliation {
        let cloudIDs = Set(cloud.map(\.id)), versionIDs = Set(versions.map(\.id)), projectIDs = Set(projects.map(\.id))
        var result = CleanupReconciliation()
        for entry in trash where !cloudIDs.contains(entry.id) {
            let listed = entry.versions.allSatisfy { versionIDs.contains($0.id) } && entry.projects.allSatisfy { projectIDs.contains($0.id) }
            if isExpired(entry, now: now.addingTimeInterval(-purgeGrace)) {
                result.purge.append(entry.id)
            } else if listed {
                result.restore.append(entry.id)
            }
        }
        result.expire = cloud.filter { isExpired($0, now: now) }.map(\.id)
        return result
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

/// `CleanupRules.reconcile` sonucu: temizlik kimlikleri.
public struct CleanupReconciliation: Equatable, Sendable {
    public var restore: [String] = []
    public var purge: [String] = []
    public var expire: [String] = []
}
