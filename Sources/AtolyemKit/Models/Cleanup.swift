import Foundation

/// Ajanın onaysız temizliğinin kaydı (kayıt dosyasının `cleanups` koleksiyonu); silinen kayıtları taşır ki geri alınabilsin, dosyalar `ArchiveStore.trash`'te bekler.
// İş kuralı: docs/memory-bank/print-builds.md (PB-10).
public struct Cleanup: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let created: String
    public let projects: [Project]
    public let versions: [ArchiveVersion]
    /// Silinen sürümlerin hazırlık kayıtları; geri alınınca onlar da döner.
    public let jobs: [PrintJob]

    public init(id: String, created: String, projects: [Project], versions: [ArchiveVersion], jobs: [PrintJob]) {
        self.id = id; self.created = created; self.projects = projects; self.versions = versions; self.jobs = jobs
    }

    public var createdDate: Date? { ISO8601DateFormatter().date(from: created) }
}
