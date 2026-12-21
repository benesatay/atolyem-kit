import Foundation

/// Saklama kuralının arşivdeki karşılığı: hangi sürüm klasörünün Git'e gireceği kök `.gitignore`'daki yönetilen bloktadır.
// İş kuralı: docs/memory-bank/print-builds.md (PB-12).
extension ArchiveStore {
    static let gitRulesBegin = "# >>> Atölyem saklama kuralı: uygulama yazar, elle değiştirmeyin"
    static let gitRulesEnd = "# <<< Atölyem saklama kuralı"

    /// Sürüm klasörlerini varsayılan olarak Git dışında bırakan, `tracked` sürümleri geri alan bloğu yazar; blok dışındaki satırlara
    /// dokunmaz, içerik aynıysa dosyayı yazmaz. Dosya değiştiyse `true` döner.
    @discardableResult
    public func writeGitRules(tracked: [ArchiveVersion]) throws -> Bool {
        try locked {
            let lines = try tracked.map { "!/" + Self.gitPattern(try gitPath(of: $0)) + "/" }
            let block = ([Self.gitRulesBegin, "/projects/**/outputs/atolyem/*/"] + Array(Set(lines)).sorted() + [Self.gitRulesEnd])
                .joined(separator: "\n") + "\n"
            let path = root + "/.gitignore"
            let current = FileManager.default.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) } ?? ""
            let updated = Self.replacingBlock(in: current, with: block)
            guard updated != current else { return false }
            try Data(updated.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        }
    }

    /// Sürüm klasörünün arşiv köküne göre yolu; Git denetimi bu yolla yapılır. Klasör `deletableDirectory`'nin sınırlarından geçer.
    public func gitPath(of version: ArchiveVersion) throws -> String {
        try locked {
            let directory = try deletableDirectory(of: version)
            guard ArchiveFiles.isInside(directory, root), !directory.contains("\n") else { throw ArchiveError("Güvenli olmayan sürüm klasörü.") }
            return String(directory.dropFirst(root.count + 1))
        }
    }

    /// Eski blok yerinde değiştirilir, yoksa dosyanın sonuna eklenir.
    static func replacingBlock(in text: String, with block: String) -> String {
        if let start = text.range(of: gitRulesBegin), let end = text.range(of: gitRulesEnd, range: start.upperBound..<text.endIndex) {
            let lineEnd = text[end.upperBound...].firstIndex(of: "\n").map { text.index(after: $0) } ?? text.endIndex
            return text.replacingCharacters(in: start.lowerBound..<lineEnd, with: block)
        }
        let separator = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
        return text + separator + block
    }

    /// Git desen karakterleri ve sondaki boşluk ters bölüyle kaçırılır; yol bire bir eşleşir.
    static func gitPattern(_ path: String) -> String {
        var escaped = ""
        for character in path {
            if "\\*?[]!#".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        if escaped.hasSuffix(" ") { escaped = String(escaped.dropLast()) + "\\ " }
        return escaped
    }
}
