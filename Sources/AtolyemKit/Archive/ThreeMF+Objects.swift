import Foundation

extension ThreeMF {
    static let modelSettingsEntry = "Metadata/model_settings.config"
    static let layerRangesEntry = "Metadata/layer_config_ranges.xml"

    public static func sourceObjects(_ path: String) throws -> [SourceObject] {
        guard let data = try entry(path, modelSettingsEntry, limit: 16 * 1024 * 1024) else { return [] }
        return SourceObjects.read(data)
    }

    /// `3D/3dmodel.model` `<build>` öğelerinin nesne kimlikleri, sırasıyla; Studio yükseklik aralığı dosyasında nesneyi bu sıranın
    /// 1 tabanlı numarasıyla tanır.
    public static func buildOrder(_ path: String) throws -> [Int] {
        guard let data = try entry(path, "3D/3dmodel.model", limit: 512 * 1024 * 1024) else { throw ArchiveError("3MF model dosyası yok.") }
        return BuildItems.read(data)
    }

    public static func modelSettings(_ path: String) throws -> Data? { try entry(path, modelSettingsEntry, limit: 16 * 1024 * 1024) }

    public static func hasLayerRanges(_ path: String) throws -> Bool { try entry(path, layerRangesEntry, limit: 16 * 1024 * 1024) != nil }

    private static func entry(_ path: String, _ name: String, limit: UInt64) throws -> Data? {
        do { return try ZipArchive(contentsOf: URL(fileURLWithPath: path)).contents(of: name, limit: limit) }
        catch { throw ArchiveError("3MF'in \(name) girdisi okunamadı.") }
    }
}

/// Nesnenin kendi metadata'sı (`<part>` dışı) ve plakaların `model_instance` → `object_id` eşleşmesi. Ayarlar ajana döndüğü için
/// nesne başına anahtar sayısı ve değer uzunluğu sınırlıdır; sınırı aşan anahtar alınmaz, uzun değer kesilir.
private final class SourceObjects: NSObject, XMLParserDelegate {
    static let settingsLimit = 200
    static let keyLimit = 100
    static let valueLimit = 1024

    private var objects: [(id: Int, name: String, settings: [String: String])] = []
    private var plates: [Int: [Int]] = [:]
    private var stack: [String] = []
    private var current: (id: Int, name: String, settings: [String: String])?
    private var plate: Int?
    private var plateObjects: [Int] = []

    static func read(_ data: Data) -> [SourceObject] {
        let reader = SourceObjects(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader.objects.map { object in
            SourceObject(id: object.id, name: object.name, plates: reader.plates.filter { $0.value.contains(object.id) }.map(\.key).sorted(),
                         settings: object.settings)
        }
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        defer { stack.append(element) }
        switch (stack.last, element) {
        case ("config", "object"): current = attributes["id"].flatMap(Int.init).map { ($0, "", [:]) }
        case ("object", "metadata"):
            guard let key = attributes["key"], let value = attributes["value"] else { return }
            if key == "name" { current?.name = ArchiveFiles.prefix(value, 200); return }
            guard key.count <= Self.keyLimit, let count = current?.settings.count, count < Self.settingsLimit else { return }
            current?.settings[key] = ArchiveFiles.prefix(value, Self.valueLimit)
        case ("config", "plate"): plate = nil; plateObjects = []
        case ("plate", "metadata") where attributes["key"] == "plater_id": plate = attributes["value"].flatMap(Int.init)
        case ("model_instance", "metadata") where attributes["key"] == "object_id":
            if let id = attributes["value"].flatMap(Int.init) { plateObjects.append(id) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        stack.removeLast()
        guard stack.last == "config" else { return }
        if element == "object", let current { objects.append(current); self.current = nil }
        if element == "plate", let plate { plates[plate, default: []] += plateObjects }
    }
}

private final class BuildItems: NSObject, XMLParserDelegate {
    private var items: [Int] = []
    private var inBuild = false

    static func read(_ data: Data) -> [Int] {
        let reader = BuildItems(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader.items
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if element == "build" { inBuild = true }
        if inBuild, element == "item", let id = attributes["objectid"].flatMap(Int.init) { items.append(id) }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if element == "build" { inBuild = false; parser.abortParsing() }
    }
}
