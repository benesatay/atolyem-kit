import Foundation

/// Dilimlenmiş plakanın baskı öncesi özeti. Değerler Studio'nun yazdığı dosyadan okunur; bulunamayan alan `nil`dır.
public struct SlicedPlateSummary: Equatable, Sendable {
    public let number: Int
    /// `plater_name`; verilmemişse boştur.
    public let name: String
    /// `slice_info.config` `prediction` (saniye).
    public let seconds: Int?
    /// `slice_info.config` `weight` (gram).
    public let grams: Double?
    public let layerHeight: Double?
    /// Plakada kullanılan yuva → nozul sıcaklığı (°C).
    public let nozzleTemperatures: [Int: Int]
    /// `curr_bed_type`, Studio'nun adıyla (ör. `Textured PEI Plate`).
    public let bedType: String?
    /// G-code'un ilk `M140` komutundaki tabla sıcaklığı (°C); ilk katman içindir.
    public let bedTemperature: Int?
    /// `printer_model_id`; A1 için `N2S`.
    public let printerModel: String?

    public init(number: Int, name: String, seconds: Int?, grams: Double?, layerHeight: Double?, nozzleTemperatures: [Int: Int],
                bedType: String?, bedTemperature: Int?, printerModel: String?) {
        self.number = number; self.name = name; self.seconds = seconds; self.grams = grams; self.layerHeight = layerHeight
        self.nozzleTemperatures = nozzleTemperatures; self.bedType = bedType; self.bedTemperature = bedTemperature; self.printerModel = printerModel
    }
}
