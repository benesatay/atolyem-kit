import Foundation

/// Baskıda kullanılan makara ve baskı sonrası kontrolün yanıtı; `result` yanıtlanana kadar `pending`.
public struct JobFilament: Codable, Equatable, Sendable {
    public let filament_id: String
    public let plate: Int
    public let color: String
    public let result: String
    /// Baskı bitince makaradan düşülen gram; düşülmediyse ya da alan eklenmeden önce yazıldıysa `nil` (FI-07).
    public let grams: Double?

    public init(filament_id: String, plate: Int, color: String = "", result: String = FilamentStatus.pending.rawValue, grams: Double? = nil) {
        self.filament_id = filament_id; self.plate = plate; self.color = color; self.result = result; self.grams = grams
    }

    /// Kullanıcı makaranın durumunu hatırlamadığı için kontrolü kapattı; makaraya Bitti/Bitmedi yazılmadı (FI-06).
    public static let unknownResult = "unknown"

    public var isAnswered: Bool { result != FilamentStatus.pending.rawValue }
    public var check: FilamentCheck { FilamentCheck(filamentID: filament_id, empty: result == FilamentStatus.empty.rawValue, color: color) }
}
