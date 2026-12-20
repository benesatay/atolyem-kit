import Foundation
import Network

/// Yazıcı bağlantısına girmeden önce kullanıcı girdisini doğrular; DNS adı, loopback ve genel IP reddedilir.
public enum PrinterAddress {
    public static let mqttPort: NWEndpoint.Port = 8883

    /// Yalnız özel IPv4 (10/8, 172.16/12, 192.168/16) kabul edilir; A1 yerel ağda IPv4 kullanır.
    public static func validate(_ value: String) throws -> String {
        if let v4 = IPv4Address(value), !value.contains("%") {
            let b = [UInt8](v4.rawValue)
            guard b[0] == 10 || (b[0] == 172 && 16...31 ~= b[1]) || (b[0] == 192 && b[1] == 168) else { throw PrinterError.invalidAddress }
            return "\(v4)"
        }
        throw PrinterError.invalidAddress
    }

    /// İki nokta ve büyük harf kabul edilir; 64 haneli küçük harfli hex döner.
    public static func fingerprint(_ value: String) throws -> String {
        let hex = value.replacingOccurrences(of: ":", with: "").lowercased().trimmingCharacters(in: .whitespaces)
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { throw PrinterError.invalidPin }
        return hex
    }

    public static func validateSerial(_ value: String) throws {
        guard (8...32).contains(value.count), value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw PrinterError.invalidSerial }
    }

    /// Yazıcıya yüklenen ad FTP komutuna ve MQTT yüküne girer; dizin, boşluk ve satır sonu taşıyamaz.
    public static func validateFileName(_ value: String) throws {
        guard (5...100).contains(value.count), value.hasSuffix(".3mf"), !value.hasPrefix("."), !value.contains(".."),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) }) else { throw PrinterError.invalidFileName }
    }

    /// Yazıcıdan indirilecek yol FTP komutuna girer; boşluk ve Türkçe harf olabilir, satır sonu ve `..` olamaz.
    public static func validateRemotePath(_ value: String) throws {
        guard (6...300).contains(value.count), value.hasPrefix("/"), value.lowercased().hasSuffix(".3mf"), !value.split(separator: "/").contains(".."),
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw PrinterError.invalidFileName }
    }

    public static func validateCode(_ value: String) throws {
        // Kod FTP'de satır olarak gider; kontrol karakteri komut eklemeye yol açardı.
        guard !value.isEmpty, value.count <= 128, !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw PrinterError.missingCode }
    }
}
