import Foundation

// `slice_info.config` içindeki gerçek plaka/filament ilişkisi. Eksik veya bozuk bilgi tahmin edilmez.
// Studio tek plaka dilimlediğinde (`--slice <n>`) `<filament>` yazmaz; o zaman katman listesindeki 0 tabanlı yuvalar okunur.
final class PlateFilaments: NSObject, XMLParserDelegate {
    private var result: [Int: [Int]] = [:]
    private var index: Int?
    private var current = Set<Int>()
    private var layers = Set<Int>()
    private var valid = true

    static func slots(_ data: Data) -> [Int: [Int]] {
        let reader = PlateFilaments(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse() else { return [:] }
        return reader.result
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "plate": index = nil; current = []; layers = []; valid = true
        case "metadata" where attributes["key"] == "index": index = attributes["value"].flatMap(Int.init)
        case "filament":
            guard let id = attributes["id"].flatMap(Int.init), (1...16).contains(id) else { valid = false; return }
            current.insert(id)
        case "layer_filament_list":
            let tokens = (attributes["filament_list"] ?? "").split(separator: " ")
            // Studio 2.09 son katman için boş liste yazar: filament kullanılmayan katmandır, plakayı geçersiz kılmaz.
            if tokens.isEmpty { return }
            let ids = tokens.map { Int($0).map { $0 + 1 } }
            guard ids.allSatisfy({ $0.map { (1...16).contains($0) } == true }) else { valid = false; return }
            layers.formUnion(ids.compactMap { $0 })
        default: break
        }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard name == "plate", let index, valid else { return }
        let used = current.isEmpty ? layers : current
        if !used.isEmpty { result[index] = used.sorted() }
    }
}
