import Network
import XCTest
@testable import AtolyemKit

/// Gerçek yazıcıya bağlanmaz; loopback'teki sahte kamera sunucusunu kullanır.
final class PrinterCameraTests: XCTestCase {
    private let canary = "CANARY01"
    private var server: FakeCameraServer!
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9])

    override func setUpWithError() throws {
        server = try FakeCameraServer()
    }

    override func tearDown() {
        server?.stop()
    }

    private func camera(pin: String? = nil, stall: TimeInterval = 5) -> PrinterCamera {
        var camera = PrinterCamera(host: "127.0.0.1", port: server.port, code: canary, pin: pin ?? server.certificateSHA256)
        camera.stallTimeout = stall
        return camera
    }

    private func collect(_ camera: PrinterCamera, count: Int) async throws -> [Data] {
        var frames: [Data] = []
        for try await frame in camera.frames() {
            frames.append(frame)
            if frames.count == count { break }
        }
        return frames
    }

    private func assertFails(_ expected: PrinterError, _ camera: PrinterCamera, line: UInt = #line) async {
        do {
            _ = try await collect(camera, count: 10)
            XCTFail("Akış hatasız bitti.", line: line)
        } catch {
            XCTAssertEqual(error as? PrinterError, expected, line: line)
        }
    }

    func testSendsAuthPacketAndYieldsOnlyJPEGFrames() async throws {
        let second = Data([0xFF, 0xD8, 9, 0xFF, 0xD9])
        server.frames = [jpeg, Data([1, 2, 3, 4]), second]
        let frames = try await collect(camera(), count: 2)
        XCTAssertEqual(frames, [jpeg, second])

        let auth = server.receivedBytes()
        XCTAssertEqual(auth.count, 80)
        XCTAssertEqual(Array(auth.prefix(16)), [0x40, 0, 0, 0, 0, 0x30, 0, 0] + Array(repeating: 0, count: 8))
        XCTAssertEqual(auth[16..<48], Data("bblp".utf8) + Data(count: 28))
        XCTAssertEqual(auth[48..<80], Data(canary.utf8) + Data(count: 24))
    }

    func testWrongPinFailsBeforeCodeIsSent() async {
        server.frames = [jpeg]
        await assertFails(.pinMismatch, camera(pin: String(repeating: "0", count: 64)))
        XCTAssertTrue(server.receivedBytes().isEmpty)
    }

    func testClosingRightAfterAuthIsReportedAsRefused() async {
        server.closeAfterFrames = true
        await assertFails(.cameraRefused, camera())
    }

    func testClosingAfterFramesIsUnreachable() async {
        server.frames = [jpeg]
        server.closeAfterFrames = true
        await assertFails(.unreachable, camera())
    }

    func testOversizedHeaderEndsStream() async {
        server.frames = [jpeg]
        server.declaredSize = UInt32(PrinterCamera.maxFrameSize + 1)
        await assertFails(.cameraStreamInvalid, camera())
    }

    func testSilentStreamTimesOut() async {
        await assertFails(.timeout, camera(stall: 0.5))
    }

    func testStoppingConsumerClosesConnection() async throws {
        server.frames = [jpeg]
        _ = try await collect(camera(), count: 1)
        for _ in 0..<50 where !server.connectionClosed() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(server.connectionClosed())
    }

    func testInitRejectsPublicAddressAndLongCode() {
        let pin = String(repeating: "a", count: 64)
        XCTAssertThrowsError(try PrinterCamera(ip: "8.8.8.8", code: canary, pin: pin)) { XCTAssertEqual($0 as? PrinterError, .invalidAddress) }
        XCTAssertThrowsError(try PrinterCamera(ip: "192.168.1.5", code: String(repeating: "x", count: 33), pin: pin)) {
            XCTAssertEqual($0 as? PrinterError, .missingCode)
        }
        XCTAssertNoThrow(try PrinterCamera(ip: "192.168.1.5", code: canary, pin: pin))
    }

    func testFrameSizeReadsLittleEndianAndRejectsZero() throws {
        XCTAssertEqual(try PrinterCamera.frameSize(FakeCameraServer.header(size: 0x01_02_03)), 0x01_02_03)
        XCTAssertThrowsError(try PrinterCamera.frameSize(FakeCameraServer.header(size: 0)))
        XCTAssertThrowsError(try PrinterCamera.frameSize(Data(count: 15)))
    }
}
