import Foundation

/// Kaynak 3MF'in `Metadata/custom_gcode_per_layer.xml` girdisi: Studio'da bir katmana eklenmiş duraklatma, renk değişimi
/// ya da serbest G-code.
public struct LayerCode: Equatable, Sendable {
    /// Studio'nun `CustomGCode::Type` değerleri.
    public enum Kind: Equatable, Sendable {
        case colorChange, pause, template, custom, unknown(Int)

        init(_ raw: Int) {
            switch raw {
            case 0: self = .colorChange
            case 1: self = .pause
            case 3: self = .template
            case 4: self = .custom
            default: self = .unknown(raw)
            }
        }
    }

    public let plate: Int?
    /// Kodun çalışacağı katmanın üst yüksekliği (mm).
    public let height: Double
    public let kind: Kind
    /// Girdinin kendi G-code'u; serbest kodda yazıcıya olduğu gibi gider.
    public let gcode: String

    public init(plate: Int?, height: Double, kind: Kind, gcode: String) {
        self.plate = plate; self.height = height; self.kind = kind; self.gcode = gcode
    }

    /// Duraklatma ve renk değişimi yalnız A1'in kendi komutunu ya da boş kodu taşıyabilir; geri kalan her şey reddedilir.
    // İş kuralı: docs/memory-bank/print-delivery.md (PD-07).
    public var isAllowed: Bool {
        switch kind {
        case .pause: gcode.isEmpty || gcode == "M400 U1"
        case .colorChange: gcode.isEmpty || gcode == "M600"
        case .template, .custom, .unknown: false
        }
    }
}
