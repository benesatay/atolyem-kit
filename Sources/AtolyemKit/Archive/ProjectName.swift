import Foundation

/// Proje adından arşiv klasör kimliği: `ArchiveStore.createProject`'in kabul ettiği `[a-z0-9_]` biçimi.
public enum ProjectName {
    /// "Kedi Kapısı Tutucu" → "kedi_kapisi_tutucu": Latin harfe çevrilir, aksan atılır, kalan her şey alt çizgi olur.
    public static func slug(_ name: String, limit: Int = 80) -> String {
        let latin = name.replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "İ", with: "i")
            .applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? name
        let words = latin.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return String(words.joined(separator: "_").prefix(limit))
    }

    /// Var olan kimliklerle çakışmayan kimlik; ad harf ya da rakam içermiyorsa boş.
    public static func uniqueID(for name: String, taken: Set<String>) -> String {
        let base = slug(name)
        guard !base.isEmpty else { return "" }
        var candidate = base, suffix = 2
        while taken.contains(candidate) {
            candidate = String(base.prefix(76)) + "_\(suffix)"
            suffix += 1
        }
        return candidate
    }
}
