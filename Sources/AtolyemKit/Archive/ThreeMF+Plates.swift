import Foundation

extension ThreeMF {
    /// Kaynaktaki plakalar, numara sırasıyla; plaka bilgisi yoksa boş. Dosya önceden `validate` ile denetlenmiş olmalıdır.
    public static func sourcePlates(_ path: String) throws -> [SourcePlate] {
        let data: Data?
        do {
            data = try ZipArchive(contentsOf: URL(fileURLWithPath: path)).contents(of: "Metadata/model_settings.config", limit: 16 * 1024 * 1024)
        } catch {
            throw ArchiveError("3MF plaka bilgisi okunamadı.")
        }
        return data.map(PlateNames.plates) ?? []
    }

    /// Dilimlenmiş plakaların süre, ağırlık, katman ve sıcaklık özeti. Dosya önceden `validate(sliced: true)` ile denetlenmiş olmalıdır.
    public static func plateSummaries(_ path: String) throws -> [SlicedPlateSummary] {
        let plates = try plates(path)
        let names = Dictionary(try sourcePlates(path).map { ($0.number, $0.name) }) { first, _ in first }
        let zip: ZipArchive, info: [Int: [String: String]]
        do {
            zip = try ZipArchive(contentsOf: URL(fileURLWithPath: path))
            info = try zip.contents(of: "Metadata/slice_info.config", limit: 1024 * 1024).map(SliceInfo.metadata) ?? [:]
        } catch {
            throw ArchiveError("Dilimlenmiş dosyanın plaka bilgisi okunamadı.")
        }
        return try plates.map { plate in
            let header: Data?
            do { header = try zip.prefix(of: "Metadata/plate_\(plate.number).gcode", length: 1024 * 1024) }
            catch { throw ArchiveError("Plaka \(plate.number) G-code'u okunamadı.") }
            let gcode = header.map(PlateGcode.init) ?? PlateGcode()
            let temperatures = gcode.config["nozzle_temperature"]?.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) } ?? []
            var nozzle: [Int: Int] = [:]
            for slot in plate.filamentSlots ?? [] where slot <= temperatures.count { nozzle[slot] = temperatures[slot - 1] }
            let metadata = info[plate.number] ?? [:]
            return SlicedPlateSummary(number: plate.number, name: names[plate.number] ?? "", seconds: plate.seconds,
                                      grams: metadata["weight"].flatMap { Double($0) }, layerHeight: gcode.config["layer_height"].flatMap { Double($0) },
                                      nozzleTemperatures: nozzle, bedType: gcode.config["curr_bed_type"].flatMap { $0.isEmpty ? nil : $0 },
                                      bedTemperature: gcode.bedTemperature, printerModel: metadata["printer_model_id"].flatMap { $0.isEmpty ? nil : $0 })
        }
    }
}

/// `model_settings.config`'teki `<plate>` bloklarının `plater_id` ve `plater_name` değerleri.
private final class PlateNames: NSObject, XMLParserDelegate {
    private var result: [SourcePlate] = []
    private var number: Int?
    private var name = ""
    private var depth = 0

    static func plates(_ data: Data) -> [SourcePlate] {
        let reader = PlateNames(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader.result.sorted { $0.number < $1.number }
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if element == "plate" { number = nil; name = ""; depth = 1; return }
        guard depth > 0 else { return }
        depth += 1
        // Plaka bloğunun kendi metadata'sı; `model_instance` içindekiler alınmaz.
        guard element == "metadata", depth == 2 else { return }
        switch attributes["key"] {
        case "plater_id": number = attributes["value"].flatMap { Int($0) }
        case "plater_name": name = ArchiveFiles.prefix(attributes["value"] ?? "", 200)
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        guard depth > 0 else { return }
        depth -= 1
        if depth == 0, let number, number > 0 { result.append(SourcePlate(number: number, name: name)) }
    }
}

/// Plaka G-code'unun başı: `CONFIG_BLOCK` ayarları ve ondan sonraki ilk tabla sıcaklığı komutu.
private struct PlateGcode {
    var config: [String: String] = [:]
    var bedTemperature: Int?

    init() {}

    init(_ data: Data) {
        var inConfig = false, afterConfig = false
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("; CONFIG_BLOCK_START") { inConfig = true; continue }
            if line.hasPrefix("; CONFIG_BLOCK_END") { inConfig = false; afterConfig = true; continue }
            if inConfig, line.hasPrefix("; "), let separator = line.range(of: " = ") {
                config[String(line[line.index(line.startIndex, offsetBy: 2)..<separator.lowerBound])] = String(line[separator.upperBound...])
            } else if afterConfig, line.hasPrefix("M140 S") {
                bedTemperature = Int(line.dropFirst(6).prefix { $0.isNumber })
                return
            }
        }
    }
}
