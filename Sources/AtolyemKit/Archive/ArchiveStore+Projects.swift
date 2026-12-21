import Foundation

/// Projenin ilk sürümüyle açılması ve sürümsüz projenin silinmesi; değişen kayıt uygulamanın kayıt dosyasına yazılmalı ya da oradan silinmelidir.
// İş kuralı: docs/memory-bank/print-builds.md (PB-09).
extension ArchiveStore {
    /// Yeni projeyi ilk sürümüyle açar; `firstVersion` hata atarsa klasör geri alınır, arşivde sürümsüz proje kalmaz.
    public func createProject<T>(id: String, title: String, firstVersion: (Project) throws -> T) throws -> (project: Project, result: T) {
        try locked {
            let project = try createProject(id: id, title: title)
            do {
                return (project, try firstVersion(project))
            } catch {
                try? FileManager.default.removeItem(atPath: projectsPath + "/" + id)
                fileIndex = nil
                throw error
            }
        }
    }

    /// Sürümü olmayan projenin klasörünü siler; klasörde manifest ve boş alt klasörlerden başka dosya varsa silmez.
    /// Klasör bu arşivde yoksa silinecek bir şey yoktur.
    public func removeEmptyProject(_ id: String, versions: [ArchiveVersion]) throws {
        guard !versions.contains(where: { $0.project == id }) else { throw ArchiveError("Sürümü olan proje silinmez.") }
        try locked {
            guard let folder = try emptyProjectFolder(id) else { return }
            try FileManager.default.removeItem(atPath: folder)
        }
    }

    /// Kaydı listeden düşen boş projenin klasörünü kaldırır; dosya taşıyan klasöre dokunmaz. Silinen kimlikler döner.
    public func removeUnlistedEmptyProjects(listed: Set<String>) throws -> [String] {
        try locked {
            var removed: [String] = []
            for project in try projects() where !listed.contains(project.id) {
                guard let folder = try? emptyProjectFolder(project.id) else { continue }
                try FileManager.default.removeItem(atPath: folder)
                removed.append(project.id)
            }
            return removed
        }
    }

    /// Kimlik güvenilmez girdidir: klasör `projects/` içinde bağlantı olmayan bir proje klasörü olmalı ve içinde yalnız üst
    /// düzeydeki `manifest.yaml`, boş klasörler ve Finder'ın `.DS_Store`'u bulunmalıdır.
    func emptyProjectFolder(_ id: String) throws -> String? {
        guard ArchiveFiles.isRelativePath(id) else { throw ArchiveError("Güvenli olmayan proje klasörü.") }
        let folder = projectsPath + "/" + id
        guard FileManager.default.fileExists(atPath: folder) else { return nil }
        let projects = ArchiveFiles.resolve(projectsPath)
        guard ArchiveFiles.resolve(folder) == projects + "/" + id, ArchiveFiles.isFile(folder + "/manifest.yaml") else {
            throw ArchiveError("Güvenli olmayan proje klasörü.")
        }
        for relative in FileManager.default.enumerator(atPath: folder)?.allObjects as? [String] ?? [] {
            let type = try FileManager.default.attributesOfItem(atPath: folder + "/" + relative)[.type] as? FileAttributeType
            if type == .typeDirectory { continue }
            guard type == .typeRegular, relative == "manifest.yaml" || (relative as NSString).lastPathComponent == ".DS_Store" else {
                throw ArchiveError("Proje klasöründe dosya var; silinmedi.")
            }
        }
        return folder
    }
}
