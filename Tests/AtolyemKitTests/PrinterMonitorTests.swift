import Network
import XCTest
@testable import AtolyemKit

/// Gerçek yazıcıya bağlanmaz; loopback'teki sahte TLS MQTT sunucusunu kullanır.
final class PrinterMonitorTests: XCTestCase {
    private let serial = "TESTSERIAL01"
    private let canary = "CANARY-SECRET"
    private var server: FakeMQTTServer!
    private let events = EventRecorder()

    override func setUpWithError() throws {
        server = try FakeMQTTServer()
    }

    override func tearDown() {
        server?.stop()
    }

    private func monitor(pin: String? = nil) -> PrinterMonitor {
        let events = events
        let monitor = PrinterMonitor(host: "127.0.0.1", port: server.port, serial: serial, code: canary, pin: pin ?? server.certificateSHA256) { events.record($0) }
        monitor.reconnectDelay = { _ in 0.05 }
        return monitor
    }

    /// CONNECT'e onay, SUBSCRIBE'a SUBACK ve ardından verilen paketler.
    private func acceptAndSend(_ packets: [Data]) {
        server.script = { session, type, _ in
            switch type {
            case 0x10: session.send(FakeMQTTServer.connackAccepted)
            case 0x82:
                session.send(FakeMQTTServer.suback)
                packets.forEach(session.send)
            default: break
            }
        }
    }

    func testConnectsWithCredentialsSubscribesAndFiltersReports() throws {
        acceptAndSend([
            FakeMQTTServer.publish(topic: "device/OTHER/report", payload: Data(#"{"print":{"gcode_state":"FAILED"}}"#.utf8)),
            FakeMQTTServer.report(#"{"print":{"gcode_state":"RUNNING","mc_percent":64,"access_code":"x"}}"#, serial: serial),
        ])
        let monitor = monitor()
        monitor.start()
        events.wait { $0.last?.data.gcode_state == "RUNNING" }
        let state = try XCTUnwrap(events.last)
        XCTAssertEqual(state.status, .connected)
        XCTAssertFalse(state.stale)
        XCTAssertEqual(state.data.mc_percent, 64)
        XCTAssertEqual(events.printStates.map(\.gcode_state), ["RUNNING"])

        let subscribe = try XCTUnwrap(server.snapshot().first?.packets.first { $0.type == 0x82 })
        XCTAssertNotNil(subscribe.body.range(of: Data("device/\(serial)/report".utf8)))
        XCTAssertNotNil(server.receivedBytes().range(of: Data(canary.utf8)))

        monitor.stop()
        events.wait { $0.last?.status == .disconnected }
        let deadline = Date().addingTimeInterval(2)
        while !server.packetTypes().contains(0xE0), Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        // Yalnız CONNECT, SUBSCRIBE, PINGREQ, DISCONNECT ve tek PUBLISH olarak tam durum isteği; komut gönderilmez.
        XCTAssertEqual(Set(server.packetTypes()).subtracting([0x10, 0x82, 0xC0, 0xE0, 0x30]), [])
        XCTAssertEqual(server.packetTypes().filter { $0 == 0x30 }.count, 1)
        XCTAssertNil(server.receivedBytes().range(of: Data(#""print""#.utf8)))
        XCTAssertTrue(server.packetTypes().contains(0xE0))
    }

    func testWrongPinFailsBeforeCredentialsAndDoesNotRetry() {
        let monitor = monitor(pin: String(repeating: "a", count: 64))
        monitor.start()
        events.wait { $0.last?.status == .error }
        XCTAssertEqual(events.last?.error, PrinterError.pinMismatch.errorDescription)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertNil(server.receivedBytes().range(of: Data(canary.utf8)))
        XCTAssertEqual(server.packetTypes(), [])
        XCTAssertLessThanOrEqual(server.snapshot().count, 1)
        monitor.stop()
    }

    func testOversizedMessagesAreDroppedAndConnectionContinues() throws {
        let tooLarge = Data(repeating: 0x20, count: PrinterReport.maxMessage + 1)
        let farTooLarge = Data(repeating: 0x20, count: 2 * PrinterReport.maxMessage)
        acceptAndSend([
            FakeMQTTServer.publish(topic: "device/\(serial)/report", payload: tooLarge),
            FakeMQTTServer.publish(topic: "device/\(serial)/report", payload: farTooLarge),
            FakeMQTTServer.report(#"{"print":{"gcode_state":"PREPARE"}}"#, serial: serial),
        ])
        let monitor = monitor()
        monitor.start()
        events.wait(timeout: 10) { $0.last?.data.gcode_state == "PREPARE" }
        XCTAssertEqual(events.states.filter { $0.error.contains("işlenemedi") && $0.data.isEmpty }.count, 2)
        XCTAssertEqual(events.last?.status, .connected)
        XCTAssertEqual(server.snapshot().count, 1)
        monitor.stop()
    }

    func testReconnectClearsPriorConnectionError() {
        var connects = 0
        server.script = { session, type, _ in
            guard type == 0x10 else {
                if type == 0x82 { session.send(FakeMQTTServer.suback) }
                return
            }
            connects += 1
            if connects == 1 { return session.close() }
            session.send(FakeMQTTServer.connackAccepted)
        }
        let monitor = monitor()
        monitor.start()
        events.wait { $0.states.contains { !$0.error.isEmpty } && $0.last?.status == .connected }
        XCTAssertEqual(events.last?.error, "")
        XCTAssertEqual(server.snapshot().count, 2)
        monitor.stop()
    }

    func testRejectedCredentialsStopReconnecting() {
        server.script = { session, type, _ in
            if type == 0x10 { session.send(Data([0x20, 2, 0, 5])) }
        }
        let monitor = monitor()
        monitor.start()
        events.wait { $0.last?.status == .error }
        XCTAssertEqual(events.last?.error, PrinterError.credentialsRejected.errorDescription)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(server.snapshot().count, 1)
        monitor.stop()
    }

    func testCertificateInspectionReadsPinWithoutSendingData() async throws {
        let result = try await inspect(serial: FakeMQTTServer.leafSerial, anchors: [FakeMQTTServer.testRoot()])
        XCTAssertEqual(result, CertificateResult(ip: "127.0.0.1", sha256: server.certificateSHA256))
        XCTAssertEqual(server.receivedBytes(), Data())
    }

    func testCertificateInspectionRejectsCertificateOutsideBambuRoots() async throws {
        await assertUntrusted { try await self.inspect(serial: FakeMQTTServer.leafSerial, anchors: PrinterTrust.bambuRoots) }
    }

    func testCertificateInspectionRejectsOtherSerial() async throws {
        let root = try FakeMQTTServer.testRoot()
        await assertUntrusted { try await self.inspect(serial: "OTHERSERIAL1", anchors: [root]) }
    }

    func testBambuRootsLoad() {
        XCTAssertEqual(PrinterTrust.bambuRoots.count, 3)
    }

    private func inspect(serial: String, anchors: [SecCertificate]) async throws -> CertificateResult {
        try await PrinterCertificate.inspect(host: "127.0.0.1", port: server.port, ip: "127.0.0.1", serial: serial, anchors: anchors)
    }

    private func assertUntrusted(_ work: @escaping () async throws -> CertificateResult) async {
        do {
            _ = try await work()
            XCTFail("Güvenilmeyen sertifika kabul edildi.")
        } catch {
            XCTAssertEqual(error as? PrinterError, .untrustedCertificate)
        }
        XCTAssertEqual(server.receivedBytes(), Data())
    }

    // MARK: - Komutlar

    /// Yazıcının `device/<seri>/report`'a bıraktığı yanıtı kurar; komutun `sequence_id`'si yükten okunur.
    private func echo(_ body: Data, result: String) -> Data {
        let topicLength = 2 + "device/\(serial)/request".utf8.count
        let request = try? JSONSerialization.jsonObject(with: body.dropFirst(topicLength)) as? [String: [String: Any]]
        let print = request?["print"] ?? [:]
        let json = #"{"print":{"command":"\#(print["command"] as? String ?? "")","sequence_id":"\#(print["sequence_id"] as? String ?? "")","result":"\#(result)"}}"#
        return FakeMQTTServer.report(json, serial: serial)
    }

    private func respond(_ reply: @escaping (FakeMQTTServer.Session, Data) -> Void) {
        server.script = { session, type, body in
            switch type {
            case 0x10: session.send(FakeMQTTServer.connackAccepted)
            case 0x82: session.send(FakeMQTTServer.suback)
            case 0x30: reply(session, body)
            default: break
            }
        }
    }

    func testCommandIsPublishedAtQoS0AndConfirmedByEcho() async throws {
        respond { session, body in session.send(self.echo(body, result: "success")) }
        let monitor = monitor()
        monitor.start()
        events.wait { $0.last?.status == .connected }
        try await monitor.send(.pause)
        try await monitor.send(.projectFile(fileName: "standart_v01_abcdef.gcode.3mf", plate: 1))
        let publishes = server.snapshot().flatMap(\.packets).filter { $0.type == 0x30 }
        let decoded = publishes.compactMap { MQTTPacket.publish(flags: 0, body: $0.body) }
            .filter { !String(decoding: $0.payload, as: UTF8.self).contains("pushall") }
        XCTAssertEqual(decoded.map(\.topic), Array(repeating: "device/\(serial)/request", count: 2))
        XCTAssertEqual(decoded.map(\.payload), [PrinterCommand.pause.payload(sequence: "atolyem-1"),
                                                PrinterCommand.projectFile(fileName: "standart_v01_abcdef.gcode.3mf", plate: 1).payload(sequence: "atolyem-2")])
        monitor.stop()
    }

    func testCommandIsConfirmedByExpectedStateWithoutEcho() async throws {
        respond { session, _ in session.send(FakeMQTTServer.report(#"{"print":{"gcode_state":"PAUSE"}}"#, serial: self.serial)) }
        let monitor = monitor()
        monitor.start()
        events.wait { $0.last?.status == .connected }
        try await monitor.send(.pause)
        monitor.stop()
    }

    func testFreshLightReportConfirmsAndDisconnectClearsState() async throws {
        respond { [serial] session, body in
            guard body.range(of: Data("ledctrl".utf8)) != nil else { return }
            session.send(FakeMQTTServer.report(#"{"print":{"lights_report":[{"node":"chamber_light","mode":"on"}]}}"#, serial: serial))
        }
        let monitor = monitor()
        monitor.start()
        events.wait { $0.last?.status == .connected }
        try await monitor.send(.chamberLight(on: true))
        events.wait { $0.last?.data.chamberLight == .on }
        XCTAssertTrue(events.printStates.isEmpty)
        monitor.stop()
        events.wait { $0.last?.status == .disconnected }
        XCTAssertNil(events.last?.data.chamberLight)
    }

    func testLightEchoAndWrongModeCannotConfirmLight() async {
        respond { [serial] session, body in
            guard body.range(of: Data("ledctrl".utf8)) != nil else { return }
            session.send(FakeMQTTServer.report(#"{"system":{"command":"ledctrl","sequence_id":"atolyem-1","result":"success"}}"#, serial: serial))
            session.send(FakeMQTTServer.report(#"{"print":{"gcode_state":"IDLE","lights_report":[{"node":"chamber_light","mode":"off"}]}}"#, serial: serial))
        }
        let monitor = monitor()
        monitor.acknowledgementTimeout = 0.5
        monitor.start()
        events.wait { $0.last?.status == .connected }
        do {
            try await monitor.send(.chamberLight(on: true))
            XCTFail("Işık açılmadığı halde komut onaylandı.")
        } catch {
            XCTAssertEqual(error as? PrinterError, .noAcknowledgement)
        }
        XCTAssertEqual(events.last?.data.chamberLight, .off)
        monitor.stop()
    }

    func testRejectedEchoFailsCommand() async throws {
        respond { session, body in session.send(self.echo(body, result: "fail")) }
        let monitor = monitor()
        monitor.start()
        events.wait { $0.last?.status == .connected }
        do {
            try await monitor.send(.resume)
            XCTFail("Reddedilen komut başarılı sayıldı.")
        } catch {
            XCTAssertEqual(error as? PrinterError, .commandRejected)
        }
        monitor.stop()
    }

    func testCommandWithoutConfirmationFails() async throws {
        acceptAndSend([])
        let monitor = monitor()
        monitor.acknowledgementTimeout = 0.2
        monitor.start()
        events.wait { $0.last?.status == .connected }
        do {
            try await monitor.send(.stop)
            XCTFail("Onay gelmeden komut başarılı sayıldı.")
        } catch {
            XCTAssertEqual(error as? PrinterError, .noAcknowledgement)
        }
        monitor.stop()
    }

    func testCommandIsNotSentBeforeConnectionOrWithWrongPin() async throws {
        let idle = monitor()
        await assertNotConnected(idle)
        let pinned = monitor(pin: String(repeating: "a", count: 64))
        pinned.start()
        events.wait { $0.last?.status == .error }
        await assertNotConnected(pinned)
        XCTAssertEqual(server.packetTypes(), [])
        XCTAssertNil(server.receivedBytes().range(of: Data("request".utf8)))
    }

    func testInvalidProjectFileIsRejectedLocally() async {
        let monitor = monitor()
        do {
            try await monitor.send(.projectFile(fileName: "../x.3mf", plate: 1))
            XCTFail("Geçersiz dosya adı kabul edildi.")
        } catch {
            XCTAssertEqual(error as? PrinterError, .invalidFileName)
        }
    }

    private func assertNotConnected(_ monitor: PrinterMonitor, line: UInt = #line) async {
        do {
            try await monitor.send(.stop)
            XCTFail("Bağlı değilken komut gönderildi.", line: line)
        } catch {
            XCTAssertEqual(error as? PrinterError, .notConnected, line: line)
        }
    }

    func testFullStatusIsRequestedOnceAfterSubscribing() throws {
        acceptAndSend([])
        let monitor = monitor()
        monitor.start()
        events.wait { $0.last?.status == .connected }
        Thread.sleep(forTimeInterval: 0.3)
        let publishes = server.snapshot().flatMap(\.packets).filter { $0.type == 0x30 }.compactMap { MQTTPacket.publish(flags: 0, body: $0.body) }
        XCTAssertEqual(publishes.map(\.topic), ["device/\(serial)/request"])
        XCTAssertEqual(String(decoding: publishes.first?.payload ?? Data(), as: UTF8.self), #"{"pushing":{"command":"pushall","sequence_id":"0"}}"#)
        monitor.stop()
    }
}
