import CryptoKit
import Foundation

/// Tablaların parça listesi: nesne adı ve adedi. Adlar makinede kalır; işe (`BuildPlate.parts`) ve baskıya yalnız özeti yazılır.
/// Studio aynı nesne adlarını kaynağın `model_settings.config`'ine ve dilimin `slice_info.config`'ine yazar; özet ikisinde aynıdır.
enum PlateParts {
    /// Sıralı `ad×adet` listesinin SHA-256'sından 16 karakter; parça yoksa boş.
    static func fingerprint(_ names: [String]) -> String {
        guard !names.isEmpty else { return "" }
        let lines = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +).sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }
        return SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Kaynaktaki tablaların planı, numara sırasıyla; tabla bilgisi yoksa boş. Dosya önceden `validate` ile denetlenmiş olmalıdır.
    static func planned(_ path: String) throws -> [BuildPlate] {
        let data: Data?
        do {
            data = try ZipArchive(contentsOf: URL(fileURLWithPath: path)).contents(of: "Metadata/model_settings.config", limit: 16 * 1024 * 1024)
        } catch {
            throw ArchiveError("3MF plaka bilgisi okunamadı.")
        }
        return data.map(PlannedParts.plates) ?? []
    }

    /// Dilimdeki tablaların parça özeti, numaraya göre; atlanan nesneler sayılmaz. Dosya önceden `validate(sliced: true)` ile denetlenmiş olmalıdır.
    static func sliced(_ path: String) throws -> [Int: String] {
        let data: Data?
        do {
            data = try ZipArchive(contentsOf: URL(fileURLWithPath: path)).contents(of: "Metadata/slice_info.config", limit: 1024 * 1024)
        } catch {
            throw ArchiveError("Dilimlenmiş dosyanın plaka bilgisi okunamadı.")
        }
        return data.map(SlicedParts.plates) ?? [:]
    }
}

/// `model_settings.config`: `<plate>` bloklarının numarası, adı ve `model_instance`'ların `object_id`'si; `<object>`'in kendi `name`'i.
private final class PlannedParts: NSObject, XMLParserDelegate {
    private var plates: [(number: Int, name: String, objects: [String])] = []
    private var names: [String: String] = [:]
    private var plate: (number: Int?, name: String, objects: [String])?
    private var object: String?
    private var depth = 0

    static func plates(_ data: Data) -> [BuildPlate] {
        let reader = PlannedParts(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader.plates.map { BuildPlate(number: $0.number, name: $0.name, parts: PlateParts.fingerprint($0.objects.map { reader.names[$0] ?? $0 })) }
            .sorted { $0.number < $1.number }
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        depth += 1
        switch element {
        case "plate" where depth == 2: plate = (nil, "", [])
        case "object" where depth == 2: object = attributes["id"]
        case "metadata":
            let value = attributes["value"] ?? ""
            if plate != nil {
                switch attributes["key"] {
                case "plater_id" where depth == 3: plate?.number = Int(value)
                case "plater_name" where depth == 3: plate?.name = ArchiveFiles.prefix(value, 200)
                case "object_id" where depth == 4: plate?.objects.append(value)
                default: break
                }
            } else if let object, depth == 3, attributes["key"] == "name" {
                names[object] = value
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if depth == 2, element == "plate", let plate, let number = plate.number, number > 0 { plates.append((number, plate.name, plate.objects)) }
        if depth == 2 { plate = nil; object = nil }
        depth -= 1
    }
}

/// `slice_info.config`: `<plate>` bloklarının `index`'i ve atlanmayan `<object name>`'leri.
private final class SlicedParts: NSObject, XMLParserDelegate {
    private var result: [Int: String] = [:]
    private var index: Int?
    private var objects: [String]?

    static func plates(_ data: Data) -> [Int: String] {
        let reader = SlicedParts(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader.result
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch element {
        case "plate": index = nil; objects = []
        case "metadata" where attributes["key"] == "index": index = attributes["value"].flatMap { Int($0) }
        case "object" where attributes["skipped"] != "true": objects?.append(attributes["name"] ?? "")
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        guard element == "plate" else { return }
        if let index, let objects { result[index] = PlateParts.fingerprint(objects) }
        objects = nil
    }
}
