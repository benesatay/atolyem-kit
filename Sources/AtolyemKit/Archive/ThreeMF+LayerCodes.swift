import Foundation

extension ThreeMF {
    static let layerCodesEntry = "Metadata/custom_gcode_per_layer.xml"
    static let layerCodeLimit = 1000

    /// Kaynak dosyanın katman kodları; girdi yoksa boş. Girdi bozuksa, 1 MB'ı ya da 1.000 kodu aşarsa dosya reddedilir.
    public static func layerCodes(_ path: String) throws -> [LayerCode] {
        let data: Data?
        do { data = try ZipArchive(contentsOf: URL(fileURLWithPath: path)).contents(of: layerCodesEntry, limit: 1024 * 1024) }
        catch { throw ArchiveError("3MF'in katman kodları okunamadı.") }
        guard let data else { return [] }
        return try LayerCodes.read(data)
    }
}

private final class LayerCodes: NSObject, XMLParserDelegate {
    private var codes: [LayerCode] = []
    private var plate: Int?
    private var overflow = false

    // Yarıda kalan okuma kabul edilmez: bozuk noktadan sonraki serbest kod görülmeden dosya geçerdi.
    static func read(_ data: Data) throws -> [LayerCode] {
        let reader = LayerCodes(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let parsed = parser.parse()
        if reader.overflow { throw ArchiveError("3MF'te çok fazla katman kodu var.") }
        guard parsed else { throw ArchiveError("3MF'in katman kodları okunamadı.") }
        return reader.codes
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch element {
        case "plate": plate = nil
        case "plate_info": plate = attributes["id"].flatMap(Int.init)
        case "layer":
            guard codes.count < ThreeMF.layerCodeLimit else { overflow = true; parser.abortParsing(); return }
            // Türü okunamayan girdi tanınmayan tür sayılır, böylece reddedilir.
            let kind = LayerCode.Kind(attributes["type"].flatMap(Int.init) ?? -1)
            codes.append(LayerCode(plate: plate, height: attributes["top_z"].flatMap(Double.init) ?? 0, kind: kind,
                                   gcode: ArchiveFiles.prefix(attributes["gcode"] ?? "", 1024)))
        default: break
        }
    }
}
