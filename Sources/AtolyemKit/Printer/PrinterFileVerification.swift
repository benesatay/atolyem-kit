import Foundation

public struct PrinterFileVerification: Equatable, Sendable {
    public let localBytes: UInt64
    public let remoteBytes: UInt64
    public let localSHA256: String
    public let remoteSHA256: String
    public var matches: Bool { localBytes == remoteBytes && localSHA256 == remoteSHA256 }

    public init(local: URL, remote: URL) throws {
        func size(_ url: URL) throws -> UInt64 {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let size = attributes[.size] as? NSNumber, size.uint64Value <= ThreeMF.maxFileSize else {
                throw ArchiveError("Karşılaştırılacak dosya boyutu geçersiz.")
            }
            return size.uint64Value
        }
        localBytes = try size(local); remoteBytes = try size(remote)
        localSHA256 = try ArchiveFiles.sha256(local.path)
        remoteSHA256 = try ArchiveFiles.sha256(remote.path)
    }
}
