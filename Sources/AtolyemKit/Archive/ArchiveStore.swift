import Foundation

/// Yerel arşiv: `projects/` ve makine durumunu tutan `.atolyem/machine.json`. Kayıtlar uygulamanın kayıt dosyasındadır; arşiv onları parametre alır,
/// yazılacak kaydı döndürür. Ağ, gizli bilgi ve yazıcı komutu yoktur; her genel işlem `lock` altında sırayla çalışır.
public final class ArchiveStore: @unchecked Sendable {
    public let root: String
    let projectsPath: String
    let privatePath: String
    let statePath: String
    let lock = NSRecursiveLock()
    /// Makineye özel durum; anahtarlar `ArchiveStore+Jobs` ve `+Preparation`'dadır, kayıt dosyasına girmez.
    var state: [String: String]
    private var transactionDepth = 0
    /// Sürüm kimliğine göre `version.json` dizini; ilk kullanımda klasörlerden kurulur, sürüm klasörlerini yalnız uygulama ekler.
    var fileIndex: [String: VersionFiles]?

    public init(root: String) throws {
        self.root = ArchiveFiles.resolve((root as NSString).expandingTildeInPath)
        projectsPath = self.root + "/projects"
        guard ArchiveFiles.isDirectory(projectsPath) else { throw ArchiveError("Arşiv kökü projects klasörünü içermeli.") }
        privatePath = self.root + "/.atolyem"
        try ArchiveFiles.makeDirectory(privatePath, mode: 0o700, existOK: true)
        try "*\n".write(toFile: privatePath + "/.gitignore", atomically: false, encoding: .utf8)
        statePath = privatePath + "/machine.json"
        if let data = FileManager.default.contents(atPath: statePath) {
            guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
                throw ArchiveError("Makine durumu okunamadı: .atolyem/machine.json.")
            }
            state = saved
        } else {
            state = [:]
        }
    }

    /// Kurulu arşive dokunmaz, yalnız boş klasörde `projects/`'i kurar ve `true` döner; kullanıcının dolu bir klasörü
    /// yanlışlıkla seçmesi onu arşive çevirmez.
    public static func prepare(root: String) throws -> Bool {
        let root = ArchiveFiles.resolve((root as NSString).expandingTildeInPath)
        if ArchiveFiles.isDirectory(root + "/projects") { return false }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        guard entries.allSatisfy({ $0.hasPrefix(".") }) else { throw ArchiveError("Boş bir klasör ya da mevcut bir arşiv seçin.") }
        try FileManager.default.createDirectory(atPath: root + "/projects", withIntermediateDirectories: true)
        return true
    }

    // MARK: - Ortak

    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    func setting(_ key: String, default value: String = "") -> String {
        locked { state[key] ?? value }
    }

    func setSetting(_ key: String, _ value: String?) throws {
        try transaction { state[key] = value }
    }

    /// Hata atılırsa durum geri alınır; iç içe çağrı dıştakine katılır, dosya bir kez yazılır.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try locked {
            if transactionDepth > 0 { return try body() }
            let saved = state
            transactionDepth = 1
            defer { transactionDepth = 0 }
            do {
                let result = try body()
                try saveState()
                return result
            } catch {
                state = saved
                throw error
            }
        }
    }

    private func saveState() throws {
        let data = try JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys])
        let pending = privatePath + "/.machine_" + ArchiveFiles.uuidHex()
        defer { unlink(pending) }
        guard FileManager.default.createFile(atPath: pending, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(pending, statePath) == 0 else { throw ArchiveFiles.posixError() }
    }

    // MARK: - Projeler

    /// Arşivde klasörü ve manifesti duran projeler; listenin kaynağı kayıt dosyasıdır, bu yalnız klasör denetimi içindir.
    public func projects() throws -> [Project] {
        try locked {
            let manifests = (FileManager.default.enumerator(atPath: projectsPath)?.allObjects as? [String] ?? [])
                .filter { ($0 as NSString).lastPathComponent == "manifest.yaml" }
                .sorted { $0.split(separator: "/").map { Array($0.unicodeScalars.map(\.value)) }
                    .lexicographicallyPrecedes($1.split(separator: "/").map { Array($0.unicodeScalars.map(\.value)) }) { $0.lexicographicallyPrecedes($1) } }
            var result: [Project] = []
            for relative in manifests {
                let path = projectsPath + "/" + relative
                let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
                if isLink || !ArchiveFiles.isInside(ArchiveFiles.resolve(path), projectsPath) { continue }
                let text = String(decoding: try Data(contentsOf: URL(fileURLWithPath: path)), as: UTF8.self)
                func field(_ key: String) -> String {
                    guard let value = ArchiveFiles.firstMatch("^" + key + ":\\s*(.+)$", text, options: .anchorsMatchLines)?[1] else { return "" }
                    return value.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                }
                let folder = (relative as NSString).deletingLastPathComponent
                let id = folder.isEmpty ? "." : folder
                let name = field("title_tr")
                result.append(Project(id: id, name: name.isEmpty ? (folder.isEmpty ? "projects" : (folder as NSString).lastPathComponent) : name,
                                      status: field("status")))
            }
            return result
        }
    }

    public func createProject(id: String, title: String) throws -> Project {
        try locked {
            guard ArchiveFiles.fullMatch("[a-z0-9][a-z0-9_]{0,79}", id) != nil else {
                throw ArchiveError("Proje kimliği küçük ASCII harf, rakam ve alt çizgiden oluşmalı.")
            }
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.unicodeScalars.count <= 200, !title.contains("\n") else {
                throw ArchiveError("Kısa bir proje adı girin.")
            }
            let path = projectsPath + "/" + id
            guard !FileManager.default.fileExists(atPath: path) else { throw ArchiveError("Bu proje kimliği zaten kullanılıyor.") }
            try ArchiveFiles.makeDirectory(path)
            for name in ["references", "work", "diagnostics", "outputs"] { try ArchiveFiles.makeDirectory(path + "/" + name) }
            // Adın tek kaynağı proje kaydıdır; manifest yalnız klasörü proje olarak işaretler.
            let manifest = "schema_version: 1\nid: \(id)\nstatus: prototype\nprinter: Bambu Lab A1\n"
            try manifest.write(toFile: path + "/manifest.yaml", atomically: false, encoding: .utf8)
            return Project(id: id, name: title, status: "prototype")
        }
    }

    // MARK: - Sürümler

    public func importVersion(project: String, variant: String, modelPath: String, slicedPath: String, source: String = "", note: String = "") throws -> ArchiveVersion {
        try locked { try addVersion(project: project, variant: variant, modelPath: modelPath, slicedPath: slicedPath, source: source, note: note) }
    }

    static func validateSource(_ source: String) throws {
        if !source.isEmpty && ArchiveFiles.fullMatch("https://makerworld\\.com/[A-Za-z0-9_/@?=&%#.+\\-]*", source) == nil {
            throw ArchiveError("Kaynak boş veya bir HTTPS MakerWorld bağlantısı olmalı.")
        }
    }

    /// `modelPath` yoksa dilimlenmiş dosya iki rolü de taşır: `path` ve `sliced` aynı kopyayı gösterir, Studio onu proje olarak da açar.
    /// Numara projenin klasöründeki sürümlerden çıkar; dönen kayıt uygulamanın kayıt dosyasına yazılmalıdır.
    func addVersion(project: String, variant: String, modelPath: String?, slicedPath: String, source: String, note: String) throws -> ArchiveVersion {
        guard ArchiveFiles.fullMatch("[a-z0-9][a-z0-9_]{0,63}", variant) != nil else {
            throw ArchiveError("Varyant adı küçük ASCII harf, rakam ve alt çizgiden oluşmalı.")
        }
        guard try projects().contains(where: { $0.id == project }) else { throw ArchiveError("Katalogdan bir proje seçin.") }
        try Self.validateSource(source)
        let note = ArchiveFiles.prefix(note, 4000)
        let original = modelPath.map(ArchiveFiles.resolve), sliced = ArchiveFiles.resolve(slicedPath)
        let slicedHash = try ThreeMF.validate(sliced, sliced: true)
        let hash = try original.map { try ThreeMF.validate($0) } ?? slicedHash
        let projectPath = projectsPath + "/" + project
        let parent = ArchiveFiles.resolve(projectPath + "/outputs/atolyem")
        guard ArchiveFiles.isInside(parent, projectPath) else { throw ArchiveError("Güvenli olmayan hedef klasör.") }
        try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        var numbers: [Int] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: parent) {
            if let digits = ArchiveFiles.fullMatch(NSRegularExpression.escapedPattern(for: variant) + "_v(\\d+)", name)?[1], let number = Int(digits) {
                numbers.append(number)
            }
        }
        let id = ArchiveFiles.uuidHex(), created = ArchiveFiles.now()
        let design = (try? ThreeMF.printInfo(sliced).designID) ?? nil
        let version = ArchiveVersion(id: id, project: project, variant: variant, number: (numbers.max() ?? 0) + 1, source: source, note: note,
                                     created: created, design: design ?? "")
        let stem = version.stem
        let destination = parent + "/" + stem
        let stage = parent + "/.staging_" + ArchiveFiles.uuidHex()
        try ArchiveFiles.makeDirectory(stage)
        defer { if FileManager.default.fileExists(atPath: stage) { try? FileManager.default.removeItem(atPath: stage) } }
        let modelName = original == nil ? "\(stem).gcode.3mf" : "\(stem).3mf"
        let model = stage + "/" + modelName
        if let original { try place(original, sha: hash, at: model) }
        try place(sliced, sha: slicedHash, at: stage + "/\(stem).gcode.3mf", twins: original != nil && hash == slicedHash ? [model] : [])
        let metadata = JSONText.object([("id", id), ("sha256", hash), ("sliced_sha256", slicedHash), ("source", source), ("note", note), ("created", created)], indent: true)
        try metadata.write(toFile: stage + "/version.json", atomically: false, encoding: .utf8)
        guard rename(stage, destination) == 0 else { throw ArchiveFiles.posixError() }
        fileIndex?[id] = VersionFiles(id: id, path: destination + "/" + modelName, sliced: destination + "/\(stem).gcode.3mf", sha: hash, sliced_sha: slicedHash)
        return version
    }

    /// Aynı özetli arşiv dosyasından klonlar (APFS blokları paylaşır, kopya yer kaplamaz); bozuksa kaynaktan kopyalar.
    private func place(_ file: String, sha: String, at target: String, twins: [String] = []) throws {
        let stored = try (fileIndex ?? indexFiles()).values.flatMap { [($0.path, $0.sha), ($0.sliced, $0.sliced_sha)] }
        for twin in twins + stored.filter({ $0.1 == sha }).map(\.0) {
            if (try? ArchiveFiles.copy(twin, to: target)) != nil, (try? ArchiveFiles.sha256(target)) == sha { return }
            unlink(target)
        }
        try ArchiveFiles.copy(file, to: target)
        guard try ArchiveFiles.sha256(target) == sha else { throw ArchiveError("Dosya arşive kopyalanırken doğrulanamadı; yeniden deneyin.") }
    }

    /// Sürümün arşivdeki dosyaları; bu makinede değilse `nil`.
    public func files(_ id: String) throws -> VersionFiles? {
        try locked {
            try (fileIndex ?? indexFiles())[id]
        }
    }

    /// `projects/**/outputs/atolyem/<sürüm>/version.json` dosyalarından dizin; sürüm dosyası `<sürüm>.3mf` yoksa dilimlenmiş dosyadır.
    @discardableResult
    func indexFiles() throws -> [String: VersionFiles] {
        try locked {
            var index: [String: VersionFiles] = [:]
            let found = (FileManager.default.enumerator(atPath: projectsPath)?.allObjects as? [String] ?? [])
                .filter { $0.hasSuffix("/version.json") && ($0 as NSString).deletingLastPathComponent.contains("outputs/atolyem/") }.sorted()
            for relative in found {
                let directory = projectsPath + "/" + (relative as NSString).deletingLastPathComponent
                let stem = (directory as NSString).lastPathComponent
                guard ArchiveFiles.isInside(ArchiveFiles.resolve(directory), projectsPath),
                      ((directory as NSString).deletingLastPathComponent as NSString).lastPathComponent == "atolyem",
                      let data = FileManager.default.contents(atPath: directory + "/version.json"),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = json["id"] as? String, let sha = json["sha256"] as? String, let slicedSha = json["sliced_sha256"] as? String,
                      index[id] == nil else { continue }
                let sliced = directory + "/\(stem).gcode.3mf", model = directory + "/\(stem).3mf"
                index[id] = VersionFiles(id: id, path: ArchiveFiles.isFile(model) ? model : sliced, sliced: sliced, sha: sha, sliced_sha: slicedSha)
            }
            fileIndex = index
            return index
        }
    }

    /// Projenin sürüm klasörü; dosyalar silinmiş olsa da yolu sürümden çıkar.
    func directory(of version: ArchiveVersion) -> String {
        projectsPath + "/" + version.project + "/outputs/atolyem/" + version.stem
    }

    /// Kayıtlı dosyanın arşiv içinde durduğunu ve özetinin değişmediğini doğrulayıp yolunu döndürür.
    public func verifiedFile(_ id: String, sliced: Bool = false) throws -> String {
        try locked {
            let file = try storedFile(id, sliced: sliced)
            guard try ArchiveFiles.sha256(file.path) == file.sha else {
                throw ArchiveError("Dosya kayıttan sonra değişmiş; yeni sürüm olarak içe aktarın.")
            }
            return file.path
        }
    }

    /// Sürüm kaydındaki arşiv içi dosya ve özeti; dosyanın kendisi doğrulanmaz.
    private func storedFile(_ id: String, sliced: Bool) throws -> (path: String, sha: String) {
        try locked {
            guard let files = try files(id) else { throw ArchiveError("Sürümün dosyaları bu arşivde yok; dosyayı sürüm olarak yeniden içe aktarın.") }
            let path = sliced ? files.sliced : files.path
            guard ArchiveFiles.isInside(ArchiveFiles.resolve(path), projectsPath), ArchiveFiles.isFile(path) else {
                throw ArchiveError("Arşiv dosyası bulunamıyor; dosyayı sürüm olarak yeniden içe aktarın.")
            }
            return (path, sliced ? files.sliced_sha : files.sha)
        }
    }

    /// Sürümün doğrulanmış dosyalarını kullanır; hata ya da önizleme yokluğunda diğer dosyayı dener. Liste her satır
    /// için çağırdığından özet ve okuma kilit dışında yapılır; kayıt bu arada değiştiyse önizleme verilmez.
    public func versionPreview(_ id: String) -> Data? {
        for sliced in [false, true] {
            guard let file = try? storedFile(id, sliced: sliced), (try? ArchiveFiles.sha256(file.path)) == file.sha,
                  let data = try? ThreeMF.preview(file.path, sliced: sliced),
                  let current = try? storedFile(id, sliced: sliced), current == file else { continue }
            return data
        }
        return nil
    }
}
