import Foundation

/// Dilimlenmiş 3MF'teki bir plaka: `Metadata/plate_<number>.gcode` ve Studio'nun `slice_info.config`'e yazdığı süre tahmini.
public struct SlicedPlate: Equatable, Hashable, Sendable {
    public let number: Int
    /// `prediction` alanı (saniye); dosya taşımıyorsa `nil`.
    public let seconds: Int?

    /// Studio'nun bu plakada gerçekten kullandığı 1 tabanlı filament yuvaları; eski dosyalarda bilinmeyebilir.
    public let filamentSlots: [Int]?

    public init(number: Int, seconds: Int?, filamentSlots: [Int]? = nil) {
        self.number = number
        self.seconds = seconds
        self.filamentSlots = filamentSlots
    }
}
