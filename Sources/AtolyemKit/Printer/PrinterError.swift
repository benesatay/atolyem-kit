import Foundation

public enum PrinterError: LocalizedError, Equatable, Sendable {
    case invalidAddress
    case invalidPin
    case invalidSerial
    case missingCode
    case pinMismatch
    case untrustedCertificate
    case credentialsRejected
    case unreachable
    case localNetworkDenied
    case timeout
    case notConnected
    case noAcknowledgement
    case commandRejected
    case invalidFileName
    case fileTooLarge
    /// FTPS sunucusunun beklenmeyen yanıt kodu; bağlantı kopmuşsa 0.
    case transferFailed(code: Int)
    case cameraRefused
    case cameraStreamInvalid

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "Yalnız özel yerel ağ IP adreslerine izin verilir."
        case .invalidPin: "Geçerli SHA-256 sertifika özeti gerekli."
        case .invalidSerial: "Geçerli yazıcı seri numarası gerekli."
        case .missingCode: "Erişim kodunu girin."
        case .pinMismatch: "Yazıcı sertifikası değişti; kimlik bilgisi gönderilmedi."
        case .untrustedCertificate: "Bu cihazın sertifikası Bambu Lab imzalı değil ya da seri numarası uyuşmuyor; eşlenmedi."
        case .credentialsRejected: "Yazıcı erişim kodunu reddetti. Yazıcının ekranındaki erişim kodunu yeniden girin."
        case .unreachable: "Bağlantı kurulamadı veya sertifika uyuşmadı. IP, kod ve eşlemeyi kontrol edin."
        case .localNetworkDenied: Self.localNetworkText
        case .timeout: "A1 bağlantısı zaman aşımına uğradı. Yazıcı açık mı, IP doğru mu ve bu cihaz aynı yerel ağda mı kontrol edin."
        case .notConnected: "Yazıcı bağlı değil; komut gönderilmedi."
        case .noAcknowledgement: "Yazıcı komutu onaylamadı. Durumu izleme ekranından kontrol edin."
        case .commandRejected: "Yazıcı komutu reddetti. Durumu izleme ekranından kontrol edin."
        case .invalidFileName: "Yazıcıya gönderilecek dosya adı geçersiz."
        case .fileTooLarge: "Yazıcıdaki dosya 512 MB sınırını aşıyor; aktarılmadı."
        case .cameraRefused: "Yazıcı kamera bağlantısını kapattı. Erişim kodunu kontrol edin; Bambu Studio'da açık kamera görüntüsü varsa kapatın."
        case .cameraStreamInvalid: "Yazıcının kamera yayını beklenen biçimde değil; firmware değişmiş olabilir."
        case .transferFailed(let code): code == 0 ? "Dosya aktarılırken yazıcı bağlantısı koptu." : "Yazıcıyla dosya aktarımı başarısız (FTP \(code))."
        }
    }

    /// Yerel Ağ izni iki platformda farklı ayar sayfasındadır.
    #if os(iOS)
    static let localNetworkText = "iPhone, Atölyem’in yerel ağa erişimini engelliyor. Ayarlar → Gizlilik ve Güvenlik → Yerel Ağ’da Atölyem’i açın."
    #else
    static let localNetworkText = "macOS, Atölyem’in yerel ağa erişimini engelliyor. Sistem Ayarları → Gizlilik ve Güvenlik → Yerel Ağ’da Atölyem’i açın."
    #endif
}
