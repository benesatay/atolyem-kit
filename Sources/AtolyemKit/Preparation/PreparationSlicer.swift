import Foundation

public protocol PreparationSlicer: Sendable {
    /// Kaynak dosya değiştirilmez; Process argümanları shell üzerinden geçirilmez. `process` `nil` ise kaynağın
    /// gömülü işlem ayarları kullanılır. `plate` `nil` ise bütün plakalar, değilse yalnız o plaka dilimlenir.
    func slice(source: URL, profiles: [URL], process: URL?, plate: Int?, outputDirectory: URL) async throws -> URL
}
