import Foundation

/// `PrinterCertificate.inspect` sonucu: yazıcının yaprak sertifikasının SHA-256 özeti.
public struct CertificateResult: Equatable, Sendable {
    public let ip: String
    public let sha256: String
}
