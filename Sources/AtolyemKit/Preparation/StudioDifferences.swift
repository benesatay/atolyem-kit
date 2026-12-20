import Foundation

/// Studio dilimli projeyi açınca yalnız `different_settings_to_system`'da adı geçen ayarların proje değerini tutar, gerisini sistem
/// profilinden geri yükler. Liste sırası işlem, her yuvanın filamenti, makine; girdinin anahtarları `;` ile ayrılır.
public enum StudioDifferences {
    public static let key = "different_settings_to_system"

    /// İşlem girdisine sistem profilinden farklı her işlem anahtarı, yuva girdisine o yuvaya verilen filament anahtarları eklenir;
    /// Studio'nun yazdıkları korunur. `filaments` yuva numarası → anahtarlar.
    public static func marked(_ config: [String: Any], system: [String: Any], filaments: [Int: Set<String>]) throws -> [String: Any] {
        let slots = (config["filament_settings_id"] as? [Any])?.count ?? 0
        guard slots > 0, var entries = config[key] as? [String], entries.count == slots + 2 else {
            throw ArchiveError("Dilimlenmiş dosyanın değişen ayar listesi Studio'nun biçiminde değil.")
        }
        let process = system.keys.filter { key in
            guard !Preparation.identityKeys.contains(key), !StudioOverrides.isForbidden(key), let value = config[key] else { return false }
            return !(value as AnyObject).isEqual(system[key])
        }
        entries[0] = merged(entries[0], process)
        for (slot, keys) in filaments {
            guard (1...slots).contains(slot) else { throw ArchiveError("Dilimlenmiş dosyada yuva \(slot) yok.") }
            entries[slot] = merged(entries[slot], keys)
        }
        var config = config
        config[key] = entries
        return config
    }

    static func merged(_ entry: String, _ keys: some Sequence<String>) -> String {
        var list = entry.split(separator: ";").map(String.init)
        for key in keys.sorted() where !list.contains(key) { list.append(key) }
        return list.joined(separator: ";")
    }
}
