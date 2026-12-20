import Foundation

/// İçe aktarılan 3MF'in güvenlik ve bütünlük denetimi; geçerse dosyanın SHA-256'sını döndürür.
public enum ThreeMF {
    static let maxFileSize: UInt64 = 512 * 1024 * 1024
    static let maxEntries = 10_000
    static let maxExpandedSize: UInt64 = 2 * 1024 * 1024 * 1024

    public static func validate(_ path: String, sliced: Bool = false) throws -> String {
        let attributes = try? FileManager.default.attributesOfItem(atPath: ArchiveFiles.resolve(path))
        guard (path as NSString).pathExtension.lowercased() == "3mf", ArchiveFiles.isFile(path),
              let size = (attributes?[.size] as? NSNumber)?.uint64Value, size <= maxFileSize else {
            throw ArchiveError("Okunabilir, en çok 512 MB bir 3MF seçin.")
        }
        do {
            let zip = try ZipArchive(contentsOf: URL(fileURLWithPath: path))
            guard zip.entries.count <= maxEntries else { throw ArchiveError("3MF içinde çok fazla dosya var.") }
            var total: UInt64 = 0
            var names = Set<String>()
            for entry in zip.entries {
                let sum = total.addingReportingOverflow(entry.size)
                total = sum.overflow ? .max : sum.partialValue
                let parts = entry.name.split(separator: "/")
                if entry.name.hasPrefix("/") || parts.contains("..") || entry.name.contains("\\") || entry.isSymlink || entry.isEncrypted {
                    throw ArchiveError("3MF güvenli olmayan dosya yolları veya şifreli içerik taşıyor.")
                }
                guard names.insert(entry.name).inserted else { throw ArchiveError("3MF içinde yinelenen dosya adı var.") }
                if total > maxExpandedSize || (entry.size > 20 * 1024 * 1024 && Double(entry.size) / Double(max(entry.compressedSize, 1)) > 500) {
                    throw ArchiveError("3MF açılım boyutu güvenlik sınırını aşıyor.")
                }
            }
            if sliced {
                guard names.contains(where: { $0.lowercased().hasSuffix(".gcode") }) else {
                    throw ArchiveError("Dilimlenmiş dosyada .gcode bulunamadı. Studio’dan dilimlenmiş tabla dışa aktarın.")
                }
            } else if !names.contains(where: { $0.lowercased().hasSuffix(".model") }) {
                throw ArchiveError("Düzenlenebilir 3MF içinde model bulunamadı.")
            }
            do {
                try zip.verify()
            } catch ZipArchive.Failure.corrupt {
                throw ArchiveError("3MF bütünlük kontrolü başarısız; dosyayı Studio’dan yeniden kaydedip seçin.")
            }
        } catch ZipArchive.Failure.invalid {
            throw ArchiveError("Geçerli bir 3MF arşivi değil; Studio’nun kaydettiği .3mf dosyasını seçin.")
        }
        return try ArchiveFiles.sha256(path)
    }

    // Çok tabla seçimi gerekçesi: docs/memory-bank/version-previews.md.
    /// Güvenlik denetiminden geçen dosyadan sınırlı önizleme okur; çok tablada ilk tablayı varsaymaz.
    public static func preview(_ path: String, sliced: Bool = false) throws -> Data? {
        _ = try validate(path, sliced: sliced)
        let zip = try ZipArchive(contentsOf: URL(fileURLWithPath: path))
        var candidates = ["Auxiliaries/.thumbnails/thumbnail_3mf.png", "Metadata/thumbnail.png"]
        let plates = zip.entries.filter { ArchiveFiles.fullMatch("Metadata/plate_(\\d+)\\.png", $0.name) != nil }
        if plates.count == 1 { candidates.append(plates[0].name) }
        for name in candidates {
            guard let entry = zip.entries.first(where: { $0.name == name }), entry.size <= 2 * 1024 * 1024 else { continue }
            if let data = try zip.contents(of: name, limit: 2 * 1024 * 1024),
               data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { return data }
        }
        return nil
    }

    /// Dilimlenmiş dosyadaki plakalar, numara sırasıyla. Dosya önceden `validate` ile denetlenmiş olmalıdır.
    public static func plates(_ path: String) throws -> [SlicedPlate] {
        let zip: ZipArchive
        let info: Data?
        do {
            zip = try ZipArchive(contentsOf: URL(fileURLWithPath: path))
            info = try zip.contents(of: "Metadata/slice_info.config", limit: 1024 * 1024)
        } catch {
            throw ArchiveError("Dilimlenmiş dosyanın plaka bilgisi okunamadı.")
        }
        let predictions = info.map(SliceInfo.predictions) ?? [:]
        let slots = info.map(PlateFilaments.slots) ?? [:]
        return zip.entries.compactMap { entry in
            ArchiveFiles.fullMatch("Metadata/plate_(\\d+)\\.gcode", entry.name).flatMap { Int($0[1]) }
        }
        .sorted()
        .map { SlicedPlate(number: $0, seconds: predictions[$0], filamentSlots: slots[$0]) }
    }
}

extension ThreeMF {
    /// Model adı, tasarımcı ve MakerWorld kimliği. Dosya önceden `validate` ile denetlenmiş olmalıdır.
    public static func printInfo(_ path: String) throws -> PrintInfo {
        let data: Data?
        do {
            data = try ZipArchive(contentsOf: URL(fileURLWithPath: path)).contents(of: "3D/3dmodel.model", limit: 64 * 1024 * 1024)
        } catch {
            throw ArchiveError("3MF model bilgisi okunamadı.")
        }
        let fields = data.map(ModelMetadata.fields) ?? [:]
        var info = PrintInfo()
        info.title = fields["Title"] ?? ""
        info.designer = fields["Designer"] ?? ""
        info.profileTitle = fields["ProfileTitle"] ?? ""
        info.designID = fields["DesignModelId"].flatMap { ArchiveFiles.fullMatch("[A-Za-z0-9]{1,64}", $0)?[0] }
        let description = fields["Description"] ?? ""
        info.makerWorldModelIDs = ModelMetadata.makerWorldModelIDs(in: description)
        info.description = ModelMetadata.plainText(description)
        info.profileDescription = ModelMetadata.plainText(fields["ProfileDescription"] ?? "")
        return info
    }
}

/// `3dmodel.model` kökündeki `<metadata name="…">` değerleri. Studio metni iki kez kaçışlıyor (`&amp;amp;`);
/// ikinci kat burada çözülür. Açıklamalar 256 KB'a, diğer alanlar 500 karaktere kadar okunur.
private final class ModelMetadata: NSObject, XMLParserDelegate {
    private var fields: [String: String] = [:]
    private var name: String?
    private var text = ""

    static func fields(_ data: Data) -> [String: String] {
        let delegate = ModelMetadata()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        parser.parse()
        return delegate.fields
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if element == "metadata" {
            name = attributes["name"]
            text = ""
        } else if element == "resources" {
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if let name, text.utf8.count < (Self.longFields.contains(name) ? 256 * 1024 : 4000) { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        guard element == "metadata", let name else { return }
        var value = text
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")] {
            value = value.replacingOccurrences(of: entity, with: character)
        }
        fields[name] = Self.longFields.contains(name) ? value : ArchiveFiles.prefix(value.trimmingCharacters(in: .whitespacesAndNewlines), 500)
        self.name = nil
    }

    private static let longFields: Set<String> = ["Description", "ProfileDescription"]

    static func makerWorldModelIDs(in html: String) -> Set<String> {
        let pattern = try! NSRegularExpression(pattern: "makerworld\\.bblmw\\.com/makerworld/model/DSM0*([1-9][0-9]{0,11})/")
        return Set(pattern.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match in
            Range(match.range(at: 1), in: html).map { String(html[$0]) }
        })
    }

    /// Paragraf ve satır sonu yeni satır olur, diğer etiketler ve boş satırlar atılır; görsel adresleri metne girmez.
    static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<(br|/p|/li|/h[1-6])[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        for (entity, character) in [("&nbsp;", " "), ("&#34;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        text = text.replacingOccurrences(of: "\u{a0}", with: " ")
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return ArchiveFiles.prefix(lines.joined(separator: "\n"), 4000)
    }
}

/// `slice_info.config`'teki `<plate>` bloklarının `<metadata>` değerleri, `index` ile.
final class SliceInfo: NSObject, XMLParserDelegate {
    private var plates: [Int: [String: String]] = [:]
    private var current: [String: String]?

    static func metadata(_ data: Data) -> [Int: [String: String]] {
        let delegate = SliceInfo()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        parser.parse()
        return delegate.plates
    }

    static func predictions(_ data: Data) -> [Int: Int] {
        metadata(data).compactMapValues { $0["prediction"].flatMap { Int($0) } }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "plate":
            current = [:]
        case "metadata":
            if let key = attributes["key"], let value = attributes["value"] { current?[key] = value }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard name == "plate" else { return }
        if let index = current?["index"].flatMap({ Int($0) }) { plates[index] = current }
        current = nil
    }
}
