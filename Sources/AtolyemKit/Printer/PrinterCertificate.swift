import Foundation
import Network
import Security

/// İlk eşleme: sertifika Bambu Lab köküne bağlanıyor ve CN'i seri numarasıysa özetini okur; MQTT'ye geçmez, veri göndermez.
public enum PrinterCertificate {
    public static func inspect(_ ip: String, serial: String) async throws -> CertificateResult {
        let host = try PrinterAddress.validate(ip)
        try PrinterAddress.validateSerial(serial)
        return try await inspect(host: NWEndpoint.Host(host), port: PrinterAddress.mqttPort, ip: host, serial: serial)
    }

    static func inspect(host: NWEndpoint.Host, port: NWEndpoint.Port, ip: String, serial: String,
                        anchors: [SecCertificate] = PrinterTrust.bambuRoots, timeout: TimeInterval = 6) async throws -> CertificateResult {
        let queue = DispatchQueue(label: "atolyem.printer-certificate")
        let once = Once()
        return try await withCheckedThrowingContinuation { continuation in
            let fingerprint = Fingerprint()
            let tls = PinnedTLS.options(queue: queue) { sha, chain in
                fingerprint.untrusted = !PrinterTrust.verify(chain, serial: serial, anchors: anchors)
                fingerprint.value = sha
                return !fingerprint.untrusted
            }
            let connection = NWConnection(host: host, port: port, using: PinnedTLS.parameters(tls, timeout: Int(timeout)))
            let finish: (Result<CertificateResult, Error>) -> Void = { result in
                guard once.claim() else { return }
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(with: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.success(CertificateResult(ip: ip, sha256: fingerprint.value)))
                case .waiting(let error), .failed(let error):
                    finish(.failure(fingerprint.untrusted ? PrinterError.untrustedCertificate : PrinterMonitor.describe(error, path: connection.currentPath)))
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(.failure(PrinterError.timeout)) }
        }
    }
}

/// Bir kez `true` döner; tamamlanan devamın ikinci kez sürdürülmesini önler.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.withLock {
            defer { done = true }
            return !done
        }
    }
}

/// Doğrulama bloğunda okunan özet; blok ve durum geri çağrısı aynı seri kuyrukta koşar.
private final class Fingerprint: @unchecked Sendable {
    var value = ""
    var untrusted = false
}
