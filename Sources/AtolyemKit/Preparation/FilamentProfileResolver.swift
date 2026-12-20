import Foundation

/// Studio profilinin tüm `inherits` zincirini çözer. Profil kimliği aynı olan iki özel preset birleştirilmez.
public struct FilamentProfileResolver: Sendable {
    private let files: [String: URL]
    private let ambiguousNames: Set<String>
    public var names: [String] { files.keys.filter { !ambiguousNames.contains($0) }.sorted() }
    public init(directories: [URL]) {
        var files: [String: URL] = [:]
        var ambiguous = Set<String>()
        for directory in directories {
            guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            var local: [String: (url: URL, data: Data)] = [:]
            var conflicts = Set<String>()
            for case let url as URL in enumerator where url.pathExtension == "json" {
                guard let data = try? Data(contentsOf: url),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let name = json["name"] as? String,
                      let canonical = try? JSONSerialization.data(withJSONObject: json, options: .sortedKeys) else { continue }
                if let previous = local[name], previous.data != canonical { conflicts.insert(name) }
                local[name] = (url, canonical)
            }
            // Sonraki kök (kullanıcı profilleri) sistem kökünü geçersiz kılabilir;
            // aynı kökteki farklı hesapların aynı isimli farklı profilleri tahmin edilmez.
            for (name, entry) in local {
                files[name] = entry.url
                if conflicts.contains(name) { ambiguous.insert(name) } else { ambiguous.remove(name) }
            }
        }
        self.files = files; ambiguousNames = ambiguous
    }

    private func settings(name: String) throws -> [String: Any] {
        var visiting = Set<String>()
        func load(_ name: String) throws -> [String: Any] {
            guard !ambiguousNames.contains(name) else { throw ArchiveError("Aynı adlı farklı profiller var: \(name). Studio profil adlarını ayırın.") }
            guard visiting.insert(name).inserted, visiting.count <= 32, let url = files[name],
                  let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
                throw ArchiveError("Filament profilinin miras zinciri eksik veya döngü içeriyor: \(name)")
            }
            defer { visiting.remove(name) }
            var merged: [String: Any] = [:]
            if let parent = json["inherits"] as? String, !parent.isEmpty { merged = try load(parent) }
            if let includes = json["include"] as? [String] {
                for include in includes { merged.merge(try load(include)) { _, child in child } }
            }
            merged.merge(json) { _, child in child }
            merged.removeValue(forKey: "inherits")
            merged.removeValue(forKey: "include")
            return merged
        }
        return try load(name)
    }
    public func resolved(name: String, material: String) throws -> Data {
        var json = try settings(name: name)
        guard let types = json["filament_type"] as? [String], types.count == 1,
              types[0].caseInsensitiveCompare(material) == .orderedSame,
              let printers = json["compatible_printers"] as? [String],
              printers.contains(where: { $0 == "Bambu Lab A1 0.4 nozzle" }) else {
            throw ArchiveError("\(name) profili \(material) ve A1 0.4 mm için doğrulanamadı.")
        }
        json["type"] = "filament"
        return try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted])
    }
    /// Profilin miras zincirinden gelen `filament_id`'si; okunamazsa `nil`.
    public func filamentID(name: String) -> String? { (try? settings(name: name))?["filament_id"] as? String }

    public static let defaultProcess = "0.20mm Standard @BBL A1"

    /// A1 0.4 mm sistem işlem profili; kaynağın profili sistemde yoksa ya da kullanıcı profiliyse varsayılan kullanılır.
    public func process(preferring name: String?) throws -> (name: String, settings: [String: Any]) {
        for candidate in [name, Self.defaultProcess].compactMap({ $0 }) {
            guard let json = try? settings(name: candidate), json["from"] as? String == "system",
                  (json["compatible_printers"] as? [String])?.contains("Bambu Lab A1 0.4 nozzle") == true else { continue }
            return (candidate, json)
        }
        throw ArchiveError("A1 0.4 mm işlem profili bulunamadı; Bambu Studio kurulumunu kontrol edin.")
    }

    public func machine() throws -> Data {
        var json = try settings(name: "Bambu Lab A1 0.4 nozzle")
        guard json["printer_model"] as? String == "Bambu Lab A1" else { throw ArchiveError("A1 yazıcı profili bulunamadı.") }
        json["type"] = "machine"
        return try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted])
    }
}
