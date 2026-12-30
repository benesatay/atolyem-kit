import Foundation

/// 3MF'in Studio "Hazırla" görünümündeki hali: tablalara yerleşmiş parçaların ağları, filament yuvaları ve renkleri.
/// Koordinatlar milimetredir ve her tablanın sol ön köşesine göredir (tabla yüzeyi z = 0).
public struct ModelScene: Sendable, Equatable {
    public struct Part: Sendable, Equatable {
        public let name: String
        /// 1 tabanlı filament yuvası; rengi `ModelScene.color(slot:)` verir.
        public let slot: Int
        public let vertices: [SIMD3<Float>]
        /// Üçgen başına üç köşe indeksi.
        public let indices: [UInt32]
        public let isModelVolume: Bool

        public init(name: String, slot: Int, vertices: [SIMD3<Float>], indices: [UInt32], isModelVolume: Bool = true) {
            self.name = name
            self.slot = slot
            self.vertices = vertices
            self.indices = indices
            self.isModelVolume = isModelVolume
        }

        public var triangleCount: Int { indices.count / 3 }
    }

    public struct Plate: Sendable, Equatable, Identifiable {
        public let number: Int
        public let parts: [Part]

        public init(number: Int, parts: [Part]) {
            self.number = number
            self.parts = parts
        }

        public var id: Int { number }
        public var triangleCount: Int { parts.reduce(0) { $0 + $1.triangleCount } }
    }

    /// Tablanın genişliği ve derinliği (mm), `printable_area`'dan.
    public let bed: SIMD2<Float>
    /// Yuva sırasıyla `#RRGGBB` renkleri (`filament_colour`); dosyada yoksa boştur.
    public let colors: [String]
    /// Ağ taşıyan tablalar, numara sırasıyla.
    public let plates: [Plate]

    public init(bed: SIMD2<Float>, colors: [String], plates: [Plate]) {
        self.bed = bed
        self.colors = colors
        self.plates = plates
    }

    public func color(slot: Int) -> String? { colors.indices.contains(slot - 1) && !colors[slot - 1].isEmpty ? colors[slot - 1] : nil }
}
