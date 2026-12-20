import Foundation

/// Makaranın üreticisinin verdiği nozul ve tabla aralığı (°C); girilmemiş sınır `nil`.
// İş kuralı: docs/memory-bank/filament-settings.md (FS-03).
public struct FilamentLimits: Codable, Equatable, Hashable, Sendable {
    public var nozzleMin: Int?
    public var nozzleMax: Int?
    public var bedMin: Int?
    public var bedMax: Int?

    public init(nozzleMin: Int? = nil, nozzleMax: Int? = nil, bedMin: Int? = nil, bedMax: Int? = nil) {
        self.nozzleMin = nozzleMin; self.nozzleMax = nozzleMax; self.bedMin = bedMin; self.bedMax = bedMax
    }

    /// Bambu A1'in nozul sıcaklığı üst sınırı (°C); aralık ya da profil bunun üstünü isteyemez.
    public static let a1NozzleCeiling = 300

    public var isEmpty: Bool { [nozzleMin, nozzleMax, bedMin, bedMax].allSatisfy { $0 == nil } }
    public var nozzle: ClosedRange<Int>? { nozzleMin.flatMap { min in nozzleMax.map { min...$0 } } }
    public var bed: ClosedRange<Int>? { bedMin.flatMap { min in bedMax.map { min...$0 } } }

    /// Sınırlar çift olarak girilir; nozul 150–300 (`a1NozzleCeiling`), tabla 0–120 °C dışı yazım hatası sayılır.
    public func validate() throws {
        for (label, min, max, bounds) in [("Nozul", nozzleMin, nozzleMax, 150...Self.a1NozzleCeiling), ("Tabla", bedMin, bedMax, 0...120)] {
            guard (min == nil) == (max == nil) else { throw ArchiveError("\(label) aralığının iki ucunu da girin.") }
            guard let min, let max else { continue }
            guard bounds.contains(min), bounds.contains(max), min <= max else {
                throw ArchiveError("\(label) aralığı \(bounds.lowerBound)–\(bounds.upperBound) °C içinde ve küçükten büyüğe olmalı.")
            }
        }
    }
}
