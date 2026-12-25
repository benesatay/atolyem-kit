import Foundation

/// `device/<seri>/report` mesajının `print` nesnesinden izin verilen alanlar; yazıcı göndermediği alanı taşımaz.
/// Alan adları yazıcının gönderdiği anahtarlarla aynıdır; `ArchiveStore.observe` da bu adları okur.
public struct PrinterReport: Codable, Equatable, Sendable {
    public var gcode_state: String?
    public var gcode_file: String?
    public var subtask_name: String?
    public var task_id: String?
    public var subtask_id: String?
    public var mc_percent: Double?
    public var mc_remaining_time: Double?
    public var nozzle_temper: Double?
    public var bed_temper: Double?
    public var layer_num: Double?
    public var total_layer_num: Double?
    public var print_error: Double?
    public var vt_tray: PrinterSpool?
    public enum ChamberLight: String, Codable, Sendable {
        case on, off, unknown
    }
    public var chamberLight: ChamberLight?

    public init() {}

    public static let maxMessage = 1024 * 1024

    public enum FilterError: Error, Equatable {
        case oversized, invalidJSON, invalidField(String)
    }

    private static let textFields: [(String, WritableKeyPath<PrinterReport, String?>)] = [
        ("gcode_state", \.gcode_state), ("gcode_file", \.gcode_file), ("subtask_name", \.subtask_name),
        ("task_id", \.task_id), ("subtask_id", \.subtask_id),
    ]
    private static let numberFields: [(String, WritableKeyPath<PrinterReport, Double?>)] = [
        ("mc_percent", \.mc_percent), ("mc_remaining_time", \.mc_remaining_time), ("nozzle_temper", \.nozzle_temper),
        ("bed_temper", \.bed_temper), ("layer_num", \.layer_num), ("total_layer_num", \.total_layer_num), ("print_error", \.print_error),
    ]

    /// Rapor değilse `nil`; izin verilen bir alan beklenmeyen tipte ya da aralık dışındaysa hata. Diğer anahtarlar atılır.
    public static func filter(_ raw: Data) throws -> PrinterReport? {
        guard raw.count <= maxMessage else { throw FilterError.oversized }
        guard let object = try? JSONSerialization.jsonObject(with: raw) else { throw FilterError.invalidJSON }
        guard let print = (object as? [String: Any])?["print"] as? [String: Any] else { return nil }
        var report = PrinterReport()
        for (key, path) in textFields {
            guard let value = print[key] else { continue }
            if let text = value as? String {
                report[keyPath: path] = String(String.UnicodeScalarView(text.unicodeScalars.prefix(500)))
            } else if let number = value as? NSNumber, !isBool(number), !CFNumberIsFloatType(number) {
                report[keyPath: path] = number.stringValue
            } else {
                throw FilterError.invalidField(key)
            }
        }
        for (key, path) in numberFields {
            guard let value = print[key] else { continue }
            guard let number = value as? NSNumber, !isBool(number), (-1...9_007_199_254_740_992).contains(number.doubleValue) else { throw FilterError.invalidField(key) }
            if key == "mc_percent", !(0...100).contains(number.doubleValue) { throw FilterError.invalidField(key) }
            report[keyPath: path] = number.doubleValue
        }
        if let tray = print["vt_tray"] as? [String: Any] { report.vt_tray = PrinterSpool.filter(tray) }
        if let lights = print["lights_report"] as? [Any],
           let light = lights.lazy.compactMap({ $0 as? [String: Any] }).first(where: { $0["node"] as? String == "chamber_light" }) {
            report.chamberLight = (light["mode"] as? String).flatMap(ChamberLight.init(rawValue:)) ?? .unknown
        }
        return report
    }

    /// Yeni rapordaki alanlar eskilerin üstüne yazılır; göndermediği alan önceki değerini korur.
    public mutating func merge(_ delta: PrinterReport) {
        if let light = delta.chamberLight { chamberLight = light }
        for (_, path) in Self.textFields where delta[keyPath: path] != nil { self[keyPath: path] = delta[keyPath: path] }
        for (_, path) in Self.numberFields where delta[keyPath: path] != nil { self[keyPath: path] = delta[keyPath: path] }
        if let tray = delta.vt_tray { vt_tray = vt_tray.map { var merged = $0; merged.merge(tray); return merged } ?? tray }
    }

    public var isEmpty: Bool { self == PrinterReport() }

    /// `stop` sonrası yazıcının bıraktığı kod (0x0300400C): kullanıcı iptali, giderilecek bir arıza değil.
    public static let userCancelledError: Double = 50_348_044

    public static let fileParseError: Double = Double(0x05004003)

    /// Dış makaranın bittiğini bildiren kodlar (Bambu HMS metin tablosu; FI-08).
    public static let runoutErrors: Set<Double> = [Double(0x0300_8015), Double(0x07FF_8011)]

    public var isFilamentRunout: Bool { print_error.map(Self.runoutErrors.contains) ?? false }

    /// Baskının 0…1 ilerlemesi: katman sayısı, yoksa yüzde.
    public var progress: Double? {
        if let layer = layer_num, let total = total_layer_num, total > 0 { return min(max(layer / total, 0), 1) }
        return mc_percent.map { $0 / 100 }
    }

    public var requiresFileRetryAcknowledgement: Bool {
        ["FAILED", "IDLE"].contains(gcode_state ?? "") && print_error == Self.fileParseError
    }

    // İş kuralı: docs/memory-bank/print-delivery.md (PD-01).
    /// Dosya reddi yalnız ayrı kullanıcı teyidiyle yeniden denenebilir.
    public var hasActiveError: Bool {
        guard let print_error, print_error != 0 else { return false }
        return !requiresFileRetryAcknowledgement && !(gcode_state == "FAILED" && print_error == Self.userCancelledError)
    }

    private static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}
