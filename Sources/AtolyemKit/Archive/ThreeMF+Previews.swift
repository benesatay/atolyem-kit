import Foundation

extension ThreeMF {
    static let maxPlateImage: UInt64 = 2 * 1024 * 1024

    // Görsel seçimi: docs/memory-bank/version-previews.md (Plaka önizlemesi).
    /// Dilimlenmiş plakaların görüntüsü, adı, süresi, gramı ve yuvaları; G-code açılmaz. Dosya önceden `validate(sliced: true)` ile denetlenmiş olmalıdır.
    public static func platePreviews(_ path: String) throws -> [PlatePreview] {
        let plates = try plates(path)
        let names = Dictionary(try sourcePlates(path).map { ($0.number, $0.name) }) { first, _ in first }
        let zip: ZipArchive, info: Data?
        do {
            zip = try ZipArchive(contentsOf: URL(fileURLWithPath: path))
            info = try zip.contents(of: "Metadata/slice_info.config", limit: 1024 * 1024)
        } catch {
            throw ArchiveError("Dilimlenmiş dosyanın plaka bilgisi okunamadı.")
        }
        let metadata = info.map(SliceInfo.metadata) ?? [:]
        let filaments = info.map(SlicedPlateFilaments.plates) ?? [:]
        return plates.map { plate in
            PlatePreview(number: plate.number, name: names[plate.number] ?? "", seconds: plate.seconds,
                         grams: metadata[plate.number]?["weight"].flatMap { Double($0) }, filaments: filaments[plate.number] ?? [],
                         image: plateImage(zip, number: plate.number))
        }
    }

    /// Bozuk ya da sınırı aşan görsel plakayı düşürmez; görüntüsüz gösterilir.
    private static func plateImage(_ zip: ZipArchive, number: Int) -> Data? {
        guard let data = try? zip.contents(of: "Metadata/plate_\(number).png", limit: maxPlateImage),
              data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return nil }
        return data
    }
}

/// `slice_info.config`'teki `<plate>` bloklarının `<filament>` satırları, `index` ile.
private final class SlicedPlateFilaments: NSObject, XMLParserDelegate {
    private var result: [Int: [PlatePreview.Filament]] = [:]
    private var index: Int?
    private var current: [PlatePreview.Filament] = []

    static func plates(_ data: Data) -> [Int: [PlatePreview.Filament]] {
        let reader = SlicedPlateFilaments(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader.result
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "plate": index = nil; current = []
        case "metadata" where attributes["key"] == "index": index = attributes["value"].flatMap { Int($0) }
        case "filament":
            guard let slot = attributes["id"].flatMap({ Int($0) }), (1...16).contains(slot) else { return }
            let color = attributes["color"].flatMap { ArchiveFiles.fullMatch("#[0-9A-Fa-f]{6}", $0)?[0] } ?? ""
            current.append(PlatePreview.Filament(slot: slot, type: ArchiveFiles.prefix(attributes["type"] ?? "", 40), color: color,
                                                 grams: attributes["used_g"].flatMap { Double($0) }))
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard name == "plate", let index else { return }
        result[index] = current.sorted { $0.slot < $1.slot }
    }
}
