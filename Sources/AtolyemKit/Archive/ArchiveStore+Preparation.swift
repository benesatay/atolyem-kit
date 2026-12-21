import Foundation

extension ArchiveStore {
    /// Arşive yalnız dilimlenmiş dosya yazılır; kaynak model kopyalanmaz. `source` verilmezse reçetenin MakerWorld bağlantısı kullanılır;
    /// bağlantısız (yerel) reçetede sürüme elle verilen model bağlantısı yazılabilir.
    public func importPreparedVersion(project: String, variant: String, slicedPath: String, source: String? = nil,
                                      recipe: PreparationRecipe, profiles: [URL], machine: URL, process: URL? = nil, requestKey: String? = nil,
                                      versions: [ArchiveVersion] = []) throws -> ArchiveVersion {
        try locked {
            if let requestKey, let existing = try preparedRequest(requestKey, versions: versions) { return existing }
            guard profiles.count == recipe.assignments.count, !profiles.isEmpty else { throw ArchiveError("Çözülmüş profiller eksik.") }
            var created: ArchiveVersion?
            do {
                return try transaction {
                    let added = try addVersion(project: project, variant: variant, modelPath: nil, slicedPath: slicedPath,
                        source: source ?? recipe.source, note: Self.preparedNote(recipe))
                    created = added
                    let version = try saveRecipe(added, recipe: recipe, profiles: profiles, machine: machine, process: process)
                    if let requestKey { try setSetting("preparation-request:" + requestKey, version.id) }
                    return version
                }
            } catch {
                if let created {
                    try? FileManager.default.removeItem(atPath: directory(of: created))
                    fileIndex?[created.id] = nil
                }
                throw error
            }
        }
    }

    /// İsteğin daha önce hazırlanmış sürümü; `versions` kayıt dosyasındaki güncel sürümlerdir.
    public func preparedRequest(_ key: String, versions: [ArchiveVersion]) throws -> ArchiveVersion? {
        try locked {
            let id = setting("preparation-request:" + key)
            guard !id.isEmpty else { return nil }
            guard let version = versions.first(where: { $0.id == id }) else { throw ArchiveError("Hazırlanmış istek sürümü bulunamadı.") }
            _ = try verifiedFile(version.id, sliced: true)
            return version
        }
    }

    /// Profil dosyaları ilk kayıtta sürüm klasörüne dondurulur; reçete dönen sürümle kayıt dosyasına yazılmalıdır. Var olan reçete değişmez.
    public func saveRecipe(_ version: ArchiveVersion, recipe: PreparationRecipe, profiles: [URL] = [], machine: URL? = nil, process: URL? = nil) throws -> ArchiveVersion {
        try locked {
            try Preparation.validateSource(recipe)
            guard version.recipe == nil else { throw ArchiveError("Bu sürümün hazırlık reçetesi zaten kayıtlı.") }
            let output = try verifiedFile(version.id, sliced: true)
            let parent = URL(fileURLWithPath: output).deletingLastPathComponent()
            let directory = parent.appendingPathComponent("preparation")
            guard ArchiveFiles.isInside(ArchiveFiles.resolve(directory.path), parent.path),
                  !FileManager.default.fileExists(atPath: directory.path) else { throw ArchiveError("Güvenli olmayan hazırlık klasörü.") }
            let stage = parent.appendingPathComponent(".preparation_" + ArchiveFiles.uuidHex())
            try ArchiveFiles.makeDirectory(stage.path)
            defer { try? FileManager.default.removeItem(at: stage) }
            func write(_ data: Data, name: String) throws {
                guard data.count <= 8 * 1024 * 1024 else { throw ArchiveError("Profil dosyası çok büyük.") }
                let target = stage.appendingPathComponent(name)
                try data.write(to: target, options: .atomic)
                guard chmod(target.path, 0o600) == 0 else { throw ArchiveFiles.posixError() }
            }
            for (index, file) in profiles.enumerated() { try write(Data(contentsOf: file), name: "filament_\(index + 1).json") }
            if let machine { try write(Data(contentsOf: machine), name: "A1.json") }
            if let process { try write(Data(contentsOf: process), name: "process.json") }
            try FileManager.default.moveItem(at: stage, to: directory)
            var updated = version
            updated.recipe = recipe
            return updated
        }
    }

    static func preparedNote(_ recipe: PreparationRecipe) -> String {
        let origin = (recipe.isLocal ? "yerel dosya" : "profil \(recipe.profileID)") + (recipe.plate.map { ", plaka \($0)" } ?? "")
        let extra = recipe.overrides.map { " \($0.count) ek ayar." } ?? ""
        guard let settings = recipe.settings else { return "A1 0.4 mm; \(origin); filament yuvaları korundu." + extra }
        let support = settings.support ? "destekli" : "desteksiz"
        return "A1 0.4 mm; \(origin); \(String(format: "%g", settings.layerHeight)) mm, \(settings.wallLoops) duvar, %\(settings.infillPercent) dolgu, \(support), brim \(settings.brim.rawValue)." + extra
    }
}
