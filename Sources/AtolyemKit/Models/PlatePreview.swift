import Foundation

/// Gönderilecek plakanın görüntüsü ve özeti. Değerler dilimlenmiş dosyadan okunur; bulunamayan alan `nil` ya da boştur.
public struct PlatePreview: Equatable, Sendable {
    /// Plakada kullanılan yuva; `slice_info.config` `<filament>`.
    public struct Filament: Equatable, Sendable {
        public let slot: Int
        public let type: String
        /// `#RRGGBB`; dosyada geçerli renk yoksa boş.
        public let color: String
        public let grams: Double?

        public init(slot: Int, type: String, color: String, grams: Double?) {
            self.slot = slot; self.type = type; self.color = color; self.grams = grams
        }
    }

    public let number: Int
    /// `plater_name`; verilmemişse boştur.
    public let name: String
    public let seconds: Int?
    public let grams: Double?
    public let filaments: [Filament]
    /// Studio'nun dilim sırasında çizdiği `Metadata/plate_<n>.png`; yoksa ya da PNG değilse `nil`.
    public let image: Data?

    public init(number: Int, name: String, seconds: Int?, grams: Double?, filaments: [Filament], image: Data?) {
        self.number = number; self.name = name; self.seconds = seconds; self.grams = grams; self.filaments = filaments; self.image = image
    }

    public var title: String { name.isEmpty ? "Plaka \(number)" : "Plaka \(number) · \(name)" }
}
