import Foundation

/// Yazıcının SD kartıyla dosya alışverişi. Uygulama kullanılacak uygulamayı `PrinterProtocolValues.fileTransfer`'dan alır.
public protocol PrinterFileTransfer: Sendable {
    /// `file`'ı yazıcının kök dizinine `name` adıyla yazar; sunucu aktarımı onaylayınca döner.
    /// `progress` her parçadan sonra o ana kadar gönderilen toplam baytla çağrılır.
    func upload(_ file: URL, as name: String, progress: (@Sendable (UInt64) -> Void)?) async throws

    /// Adayları sırayla dener; ilk bulunanı `destination`'a yazar ve onun yolunu döndürür. Hiçbiri yoksa `nil`.
    /// `progress` her parçadan sonra o ana kadar alınan toplam baytla çağrılır.
    func download(_ candidates: [String], to destination: URL, progress: (@Sendable (UInt64) -> Void)?) async throws -> String?
}

extension PrinterFileTransfer {
    public func upload(_ file: URL, as name: String) async throws {
        try await upload(file, as: name, progress: nil)
    }

    public func download(_ candidates: [String], to destination: URL) async throws -> String? {
        try await download(candidates, to: destination, progress: nil)
    }
}
