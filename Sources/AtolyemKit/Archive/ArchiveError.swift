import Foundation

/// Kullanıcıya olduğu gibi gösterilen arşiv hatası.
public struct ArchiveError: LocalizedError, Equatable, Sendable {
    public let message: String

    public init(_ message: String) { self.message = message }

    public var errorDescription: String? { message }

    /// Arşiv hatası metniyle; dosya sistemi hatası izin uyarısıyla; geri kalanı tipiyle anlatılır.
    public static func describe(_ error: Error) -> String {
        switch error {
        case let error as ArchiveError: error.message
        case is CocoaError, is POSIXError: "Dosya erişimi reddedildi. Arşiv klasörü izinlerini kontrol edin."
        default: "İşlem tamamlanamadı (\(type(of: error))). Dosyaları, bağlantıyı ve uygulama izinlerini kontrol edin."
        }
    }
}
