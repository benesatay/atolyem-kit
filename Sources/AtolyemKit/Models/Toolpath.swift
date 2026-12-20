import Foundation

/// Bir plakanın ekstrüzyon yolları, katman katman. Yalnız malzeme basan hareketler tutulur; boş hareket ve başlangıç/bitiş G-code'u yoktur.
public struct Toolpath: Sendable {
    /// Studio'nun G-code'a yazdığı `; FEATURE:` türleri. Ham değer çizicinin renk tablosundaki sıradır.
    public enum Feature: UInt8, CaseIterable, Sendable {
        case outerWall, innerWall, overhangWall, floatingShell, sparseInfill, solidInfill, topSurface, bottomSurface, bridge, gapInfill,
             support, supportInterface, supportTransition, brim, skirt, ironing, primeTower, other

        init(studioName name: Substring) {
            switch name.lowercased() {
            case "outer wall": self = .outerWall
            case "inner wall": self = .innerWall
            case "overhang wall": self = .overhangWall
            case "floating vertical shell": self = .floatingShell
            case "sparse infill": self = .sparseInfill
            case "internal solid infill", "solid infill": self = .solidInfill
            case "top surface": self = .topSurface
            case "bottom surface": self = .bottomSurface
            case "bridge", "internal bridge": self = .bridge
            case "gap infill": self = .gapInfill
            case "support", "support material": self = .support
            case "support interface", "support material interface": self = .supportInterface
            case "support transition": self = .supportTransition
            case "brim": self = .brim
            case "skirt": self = .skirt
            case "ironing": self = .ironing
            case "prime tower", "wipe tower": self = .primeTower
            default: self = .other
            }
        }
    }

    /// Yolun bir noktası. Konum `unit` mm adımlı ve `origin` kaydırmalıdır; `width` ve `feature` bu noktada biten çizgininkidir.
    /// `feature`'ın en üst biti çizginin burada başladığını (önceki noktadan çizgi yok) söyler.
    public struct Point: Equatable, Sendable {
        public var x: UInt16
        public var y: UInt16
        /// Çizgi genişliği, 0,01 mm.
        public var width: UInt8
        public var feature: UInt8

        public static let startFlag: UInt8 = 0x80
        public var startsLine: Bool { feature & Self.startFlag != 0 }
        public var kind: Feature { Feature(rawValue: feature & ~Self.startFlag) ?? .other }
    }

    public struct Layer: Equatable, Sendable {
        /// Katmanın üst yüzeyi (mm), `; Z_HEIGHT`.
        public let z: Float
        /// `; LAYER_HEIGHT` (mm).
        public let height: Float
        /// `points` içindeki aralık; ilk nokta her zaman çizgi başıdır.
        public let points: Range<Int>
    }

    public static let unit: Float = 1.0 / 128
    /// Tabla 0–256 mm; kenara taşan brim negatif olabilir. 1/128 mm adımla -64…448 mm kapsanır.
    public static let origin: Float = -64

    public let points: [Point]
    public let layers: [Layer]
    /// Yolda bulunan türler; açıklama yalnız bunları gösterir.
    public let features: Set<Feature>

    public init(points: [Point], layers: [Layer], features: Set<Feature>) {
        self.points = points; self.layers = layers; self.features = features
    }

    public static func millimetres(_ value: UInt16) -> Float { Float(value) * unit + origin }

    /// Çizgi sayısı (başlangıç noktaları hariç).
    public var segmentCount: Int { points.count - points.lazy.filter(\.startsLine).count }
}
