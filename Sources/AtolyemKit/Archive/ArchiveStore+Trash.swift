import Foundation

/// Ajanın temizliği dosyaları silmez, arşivin özel klasöründe bekletir; geri alınınca yerine konur.
// İş kuralı: docs/memory-bank/print-builds.md (PB-10).
extension ArchiveStore {
    private var trashPath: String { privatePath + "/trash" }

    /// Sürüm klasörlerini, sonra boşalan proje klasörlerini çöpe taşır; biri taşınamazsa taşınanlar geri konur.
    public func trash(_ cleanup: Cleanup) throws {
        try locked {
            let entry = try entryPath(cleanup.id)
            guard !FileManager.default.fileExists(atPath: entry) else { throw ArchiveError("Temizlik zaten yapıldı.") }
            try ArchiveFiles.makeDirectory(trashPath, mode: 0o700, existOK: true)
            try ArchiveFiles.makeDirectory(entry, mode: 0o700)
            var moved: [(from: String, to: String)] = []
            do {
                try ArchiveFiles.makeDirectory(entry + "/versions")
                try ArchiveFiles.makeDirectory(entry + "/projects")
                for (index, version) in cleanup.versions.enumerated() {
                    let directory = try deletableDirectory(of: version)
                    guard FileManager.default.fileExists(atPath: directory) else { continue }
                    try move(directory, to: entry + "/versions/\(index)", log: &moved)
                }
                for (index, project) in byDepth(cleanup.projects).reversed() {
                    guard let folder = try emptyProjectFolder(project.id) else { continue }
                    try move(folder, to: entry + "/projects/\(index)", log: &moved)
                }
                try JSONEncoder().encode(cleanup).write(to: URL(fileURLWithPath: entry + "/cleanup.json"))
            } catch {
                for step in moved.reversed() { try? FileManager.default.moveItem(atPath: step.to, toPath: step.from) }
                try? FileManager.default.removeItem(atPath: entry)
                fileIndex = nil
                throw error
            }
            fileIndex = nil
        }
    }

    /// Önce projeleri, sonra sürümleri yerine koyar; çöpte olmayan temizlik için bir şey yapmaz. Yarıda kalırsa yeniden çağrılabilir.
    public func restoreTrash(id: String) throws {
        try locked {
            let entry = try entryPath(id)
            guard let cleanup = try entryCleanup(entry) else { return }
            defer { fileIndex = nil }
            for (index, project) in byDepth(cleanup.projects) {
                let item = entry + "/projects/\(index)"
                guard FileManager.default.fileExists(atPath: item) else { continue }
                guard ArchiveFiles.isRelativePath(project.id) else { throw ArchiveError("Güvenli olmayan proje klasörü.") }
                try place(item, at: projectsPath + "/" + project.id)
            }
            for (index, version) in cleanup.versions.enumerated() {
                let item = entry + "/versions/\(index)"
                guard FileManager.default.fileExists(atPath: item) else { continue }
                try place(item, at: try deletableDirectory(of: version))
            }
            try FileManager.default.removeItem(atPath: entry)
        }
    }

    /// Çöpte bekleyen temizlikler; okunamayan girdi atlanır.
    public func trashEntries() throws -> [Cleanup] {
        try locked {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: trashPath)) ?? []
            return names.sorted().compactMap { name in
                guard let entry = try? entryPath(name) else { return nil }
                return try? entryCleanup(entry)
            }
        }
    }

    public func purgeTrash(id: String) throws {
        try locked {
            let entry = try entryPath(id)
            if FileManager.default.fileExists(atPath: entry) { try FileManager.default.removeItem(atPath: entry) }
        }
    }

    private func entryPath(_ id: String) throws -> String {
        guard ArchiveFiles.fullMatch("[0-9a-f]{32}", id) != nil else { throw ArchiveError("Geçersiz temizlik kimliği.") }
        return trashPath + "/" + id
    }

    private func entryCleanup(_ entry: String) throws -> Cleanup? {
        guard let data = FileManager.default.contents(atPath: entry + "/cleanup.json") else { return nil }
        return try JSONDecoder().decode(Cleanup.self, from: data)
    }

    /// İç içe projede üst proje alttakinden önce gelir; indeks çöpteki klasörün adıdır.
    private func byDepth(_ projects: [Project]) -> [(offset: Int, element: Project)] {
        projects.enumerated().sorted { $0.element.id.split(separator: "/").count < $1.element.id.split(separator: "/").count }
            .map { (offset: $0.offset, element: $0.element) }
    }

    private func move(_ source: String, to target: String, log: inout [(from: String, to: String)]) throws {
        try FileManager.default.moveItem(atPath: source, toPath: target)
        log.append((source, target))
    }

    private func place(_ item: String, at target: String) throws {
        guard !FileManager.default.fileExists(atPath: target) else { throw ArchiveError("Yerine yeni klasör açıldı; geri konmadı.") }
        try FileManager.default.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: item, toPath: target)
    }
}
