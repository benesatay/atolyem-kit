import Foundation

// İş kuralı: docs/memory-bank/print-builds.md (PB-11).
public struct PrintLesson: Codable, Equatable, Sendable {
    public let job: String
    public let version: String
    public let plate: Int
    public let confirmed: [String]
    public let observations: [String]
    public let experiments: [String]
    public let unknown: [String]
    public let material: String?
    public let brand: String?
    public let color: String?
    public let calibration: PrintCalibration?

    func validate(for printJob: PrintJob) throws {
        guard job == printJob.id, version == printJob.version_id, plate > 0,
              printJob.sentPlate.map({ $0 == plate }) ?? true else {
            throw ArchiveError("Baskı sonucu deneme, sürüm veya tabla ile eşleşmiyor.")
        }
        let filament = [brand, material, color].compactMap { $0 }
        var text = confirmed + observations + experiments + unknown + filament
        if let calibration {
            guard filament.count == 3, calibration.hasValidMeasurement else {
                throw ArchiveError("Kalibrasyon ölçümü veya filament bilgileri eksik ya da geçersiz.")
            }
            text += [calibration.printer, calibration.profile]
        }
        let path = try NSRegularExpression(pattern: #"(?i)\bfile:/|(?:^|[\s"'(=:])(?:~|\.{1,2}|[a-z]:)?[/\\]\S"#)
        for value in text {
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  path.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) == nil else {
                throw ArchiveError("Baskı sonucu boş metin veya dosya yolu içeriyor.")
            }
        }
    }
}

public struct PrintCalibration: Codable, Equatable, Sendable {
    public let flowRatio: Double?
    public let k: Double?
    public let maxVolumetricSpeed: Double?
    public let nozzleDiameter: Double
    public let printer: String
    public let profile: String

    fileprivate var hasValidMeasurement: Bool {
        let positive = [flowRatio, maxVolumetricSpeed].compactMap { $0 }
        return nozzleDiameter.isFinite && nozzleDiameter > 0 && (!positive.isEmpty || k != nil)
            && positive.allSatisfy { $0.isFinite && $0 > 0 } && (k.map { $0.isFinite && $0 >= 0 } ?? true)
    }
}
