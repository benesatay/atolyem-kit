import Foundation

/// Sürüm klasörünün `version.json`'ından okunan dosyalar ve SHA-256 özetleri. Makinede kalır, kayıt dosyasına girmez.
public struct VersionFiles: Decodable, Equatable, Sendable {
    public let id: String
    public let path: String
    public let sliced: String
    public let sha: String
    public let sliced_sha: String
}
