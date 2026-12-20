import Foundation

/// Kaynağın Studio girdisi olan kopyasına nesne ve yükseklik aralığı ayarlarını yazar. Studio'nun XML'i yeniden üretilmez:
/// yalnız nesnenin kendi metadata satırları değişir ya da eklenir, geri kalan bayt bayt kalır.
public enum ModelSettingsEditor {
    public static func applying(_ objects: [StudioOverrides.Object], to data: Data) throws -> Data {
        var xml = String(decoding: data, as: UTF8.self)
        for object in objects {
            let opening = try regex(#"<object\s+id="\#(object.object)"[^>]*>"#).matches(in: xml, range: NSRange(xml.startIndex..., in: xml))
            guard opening.count == 1, let start = Range(opening[0].range, in: xml) else {
                throw ArchiveError("Nesne \(object.object) model ayarlarında tek bir blok olarak bulunamadı.")
            }
            // Nesnenin kendi metadata'sı ilk `<part`'tan ya da `</object>`'ten öncedir.
            guard let end = [xml.range(of: "<part", range: start.upperBound..<xml.endIndex), xml.range(of: "</object>", range: start.upperBound..<xml.endIndex)]
                .compactMap({ $0?.lowerBound }).min() else { throw ArchiveError("Nesne \(object.object) bloğu kapanmıyor.") }
            var header = String(xml[start.upperBound..<end])
            for (key, value) in object.values.sorted(by: { $0.key < $1.key }) {
                let line = #"<metadata key="\#(key)" value="\#(escaped(value))"/>"#
                let existing = try regex(#"<metadata\s+key="\#(key)"\s+value="[^"]*"\s*/>"#)
                if let match = existing.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)), let range = Range(match.range, in: header) {
                    header.replaceSubrange(range, with: line)
                } else {
                    header = header.replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression) + "\n    " + line + "\n    "
                }
            }
            xml.replaceSubrange(start.upperBound..<end, with: header)
        }
        return Data(xml.utf8)
    }

    /// `objectIndex` nesne kimliği → `ThreeMF.buildOrder` içindeki 1 tabanlı sıra. Aralıkta `layer_height` yoksa Studio çöker;
    /// `layerHeights` nesnenin o anki katman yüksekliğini verir.
    public static func layerRanges(_ ranges: [StudioOverrides.HeightRange], objectIndex: [Int: Int], layerHeights: [Int: String]) throws -> Data {
        var xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<objects>\n"
        for (object, entries) in Dictionary(grouping: ranges, by: \.object).sorted(by: { $0.key < $1.key }) {
            guard let index = objectIndex[object] else { throw ArchiveError("Nesne \(object) modelin yapı listesinde yok.") }
            xml += " <object id=\"\(index)\">\n"
            for range in entries.sorted(by: { $0.minZ < $1.minZ }) {
                var values = range.values
                if values["layer_height"] == nil {
                    guard let height = layerHeights[object] else { throw ArchiveError("Nesne \(object) için katman yüksekliği bulunamadı.") }
                    values["layer_height"] = height
                }
                xml += "  <range min_z=\"\(format(range.minZ))\" max_z=\"\(format(range.maxZ))\">\n"
                for (key, value) in values.sorted(by: { $0.key < $1.key }) {
                    xml += "   <option opt_key=\"\(key)\">\(escaped(value))</option>\n"
                }
                xml += "  </range>\n"
            }
            xml += " </object>\n"
        }
        return Data((xml + "</objects>\n").utf8)
    }

    private static func regex(_ pattern: String) throws -> NSRegularExpression { try NSRegularExpression(pattern: pattern) }

    private static func format(_ value: Double) -> String { String(format: "%g", value) }

    static func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
