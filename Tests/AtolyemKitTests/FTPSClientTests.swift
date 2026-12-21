import Network
import XCTest
@testable import AtolyemKit

/// Gerçek yazıcıya bağlanmaz; loopback'teki sahte FTPS sunucusunu kullanır.
final class FTPSClientTests: XCTestCase {
    private let canary = "CANARY-SECRET"
    private var server: FakeFTPSServer!
    private var file: URL!

    override func setUpWithError() throws {
        server = try FakeFTPSServer(code: canary)
        file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gcode.3mf")
        try Data((0..<600_000).map { UInt8($0 % 251) }).write(to: file)
    }

    override func tearDown() {
        server?.stop()
        try? FileManager.default.removeItem(at: file)
    }

    private func uploader(code: String? = nil, pin: String? = nil) -> FTPSClient {
        var uploader = FTPSClient(host: "127.0.0.1", port: server.port, code: code ?? canary, pin: pin ?? server.certificateSHA256)
        uploader.timeout = 5
        uploader.downloadAllowance = 5
        return uploader
    }

    private func assertFails(_ expected: PrinterError, _ uploader: FTPSClient, name: String = "standart_v01_abcdef.gcode.3mf", line: UInt = #line) async {
        do {
            try await uploader.upload(file, as: name)
            XCTFail("Yükleme başarılı sayıldı.", line: line)
        } catch {
            XCTAssertEqual(error as? PrinterError, expected, line: line)
        }
    }

    func testUploadsFileOverPinnedImplicitTLS() async throws {
        try await uploader().upload(file, as: "standart_v01_abcdef.gcode.3mf")
        XCTAssertEqual(server.uploads(), ["standart_v01_abcdef.gcode.3mf": try Data(contentsOf: file)])
        // PASV yanıtındaki 10.0.0.1 yok sayıldı; veri kanalı loopback'e açıldı.
        XCTAssertEqual(server.commands(), ["USER bblp", "PASS " + canary, "TYPE I", "PBSZ 0", "PROT P", "PASV", "STOR standart_v01_abcdef.gcode.3mf", "QUIT"])
    }

    func testUploadReportsGrowingByteCountEndingAtFileSize() async throws {
        let reports = Reports()
        try await uploader().upload(file, as: "progress.gcode.3mf") { reports.add($0) }
        let values = reports.values
        XCTAssertGreaterThan(values.count, 1)
        XCTAssertEqual(values, values.sorted())
        XCTAssertEqual(values.last, 600_000)
    }

    func testDownloadReportsGrowingByteCountEndingAtFileSize() async throws {
        server.files["/progress.gcode.3mf"] = try Data(contentsOf: file)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let reports = Reports()
        _ = try await uploader().download(["/progress.gcode.3mf"], to: destination) { reports.add($0) }
        let values = reports.values
        XCTAssertFalse(values.isEmpty)
        XCTAssertEqual(values, values.sorted())
        XCTAssertEqual(values.last, 600_000)
    }

    func testFinalPartialAndExactChunksReachServerBeforeCompletion() async throws {
        for size in [0, 262_144, 262_145, 2 * 262_144 + 55_919] {
            let bytes = Data((0..<size).map { UInt8($0 % 251) })
            try bytes.write(to: file)
            try await uploader().upload(file, as: "chunk_\(size).gcode.3mf")
            XCTAssertEqual(server.uploads()["chunk_\(size).gcode.3mf"], bytes)
        }
    }

    func testSlowReaderReceivesTailBeforeCompletion() async throws {
        server.readDelay = 0.005
        let length: Int = 12 * 262_144 + 55_919
        let bytes = Data((0..<length).map { UInt8($0 % 251) })
        try bytes.write(to: file)
        try await uploader().upload(file, as: "slow.gcode.3mf")
        XCTAssertEqual(server.uploads()["slow.gcode.3mf"], bytes)
    }

    func testWrongPinSendsNoCredentials() async {
        await assertFails(.pinMismatch, uploader(pin: String(repeating: "a", count: 64)))
        XCTAssertEqual(server.commands(), [])
    }

    func testRejectedCodeIsReported() async {
        await assertFails(.credentialsRejected, uploader(code: "WRONG"))
        XCTAssertFalse(server.commands().contains { $0.hasPrefix("STOR") })
    }

    func testRejectedStoreIsReportedWithCode() async {
        server.overrides["STOR"] = "550 Yazılamadı"
        await assertFails(.transferFailed(code: 550), uploader())
        XCTAssertEqual(server.uploads(), [:])
    }

    func testUnsafeNameIsRejectedBeforeConnecting() async {
        await assertFails(.invalidFileName, uploader(), name: "../x.3mf")
        await assertFails(.invalidFileName, uploader(), name: "x.3mf\r\nDELE y.3mf")
        XCTAssertEqual(server.connectionCount(), 0)
    }

    func testSilentServerTimesOut() async throws {
        try Data("x".utf8).write(to: file)
        server.overrides["PASV"] = ""
        var slow = uploader()
        slow.timeout = 0.5
        await assertFails(.timeout, slow)
    }

    func testDownloadTriesCandidatesUntilOneExists() async throws {
        let content = Data((0..<300_000).map { UInt8($0 % 239) })
        server.files["/cache/baski.gcode.3mf"] = content
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gcode.3mf")
        defer { try? FileManager.default.removeItem(at: target) }
        let found = try await uploader().download(["/baski.gcode.3mf", "/cache/baski.gcode.3mf"], to: target)
        XCTAssertEqual(found, "/cache/baski.gcode.3mf")
        XCTAssertEqual(try Data(contentsOf: target), content)
        XCTAssertEqual(server.commands().filter { $0.hasPrefix("RETR") }, ["RETR /baski.gcode.3mf", "RETR /cache/baski.gcode.3mf"])
    }

    func testDownloadReturnsNilWhenNoCandidateExists() async throws {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gcode.3mf")
        let found = try await uploader().download(["/yok.gcode.3mf"], to: target)
        XCTAssertNil(found)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testUnsafeDownloadPathIsRejectedBeforeConnecting() async {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("x.3mf")
        for path in ["/a/../b.3mf", "/x.3mf\r\nDELE /y.3mf", "x.3mf", "/x.gcode"] {
            do {
                _ = try await uploader().download([path], to: target)
                XCTFail("Güvensiz yol kabul edildi: \(path)")
            } catch {
                XCTAssertEqual(error as? PrinterError, .invalidFileName)
            }
        }
        XCTAssertEqual(server.connectionCount(), 0)
    }

    func testPrintedFileCandidatesCoverRootAndCache() {
        XCTAssertEqual(PrinterProtocolValues.printedFileCandidates(gcodeFile: "file:///sdcard/Kapı kolu.gcode.3mf", subtaskName: "Kapı kolu"),
                       ["/Kapı kolu.gcode.3mf", "/cache/Kapı kolu.gcode.3mf", "/Kapı kolu.3mf", "/cache/Kapı kolu.3mf"])
        XCTAssertEqual(PrinterProtocolValues.printedFileCandidates(gcodeFile: "Metadata/plate_1.gcode", subtaskName: "../x"), [])
        XCTAssertEqual(PrinterProtocolValues.printedFileCandidates(gcodeFile: "", subtaskName: nil), [])
    }
}

private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [UInt64] = []
    var values: [UInt64] { lock.withLock { stored } }
    func add(_ value: UInt64) { lock.withLock { stored.append(value) } }
}
