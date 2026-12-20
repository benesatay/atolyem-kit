import XCTest
@testable import AtolyemKit

final class PrinterFileVerificationTests: XCTestCase {
    func testDetectsTruncationAndSameSizeCorruption() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appendingPathComponent("local"), remote = root.appendingPathComponent("remote")
        try Data("abcdef".utf8).write(to: local)
        try Data("abcdef".utf8).write(to: remote)
        XCTAssertTrue(try PrinterFileVerification(local: local, remote: remote).matches)
        try Data("abc".utf8).write(to: remote)
        let truncated = try PrinterFileVerification(local: local, remote: remote)
        XCTAssertEqual(truncated.localBytes, 6)
        XCTAssertEqual(truncated.remoteBytes, 3)
        XCTAssertFalse(truncated.matches)
        try Data("abcdeg".utf8).write(to: remote)
        XCTAssertFalse(try PrinterFileVerification(local: local, remote: remote).matches)
    }
}
