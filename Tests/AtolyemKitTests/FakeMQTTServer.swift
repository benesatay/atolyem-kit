import Foundation
import Network
import Security
import XCTest
@testable import AtolyemKit

/// Loopback'te TLS'li sahte MQTT sunucusu. Kimlik her koşuda openssl ile üretilir ve yalnız bellekte tutulur.
final class FakeMQTTServer: @unchecked Sendable {
    final class Session: @unchecked Sendable {
        let connection: NWConnection
        /// Yalnız sunucu kuyruğunda değişir.
        var bytes = Data()
        var packets: [(type: UInt8, body: Data)] = []
        private var buffer = Data()

        init(_ connection: NWConnection) { self.connection = connection }

        func send(_ data: Data) { connection.send(content: data, completion: .idempotent) }
        func close() { connection.cancel() }

        func consume(_ data: Data) -> [(UInt8, Data)] {
            bytes += data
            buffer += data
            var out: [(UInt8, Data)] = []
            while let packet = nextPacket() { out.append(packet) }
            packets += out
            return out
        }

        private func nextPacket() -> (UInt8, Data)? {
            let b = [UInt8](buffer)
            var length = 0, multiplier = 1, index = 1
            while true {
                guard index < b.count else { return nil }
                length += Int(b[index] & 0x7F) * multiplier
                multiplier *= 128
                index += 1
                if b[index - 1] & 0x80 == 0 { break }
            }
            guard b.count >= index + length else { return nil }
            buffer = Data(b[(index + length)...])
            return (b[0], Data(b[index..<(index + length)]))
        }
    }

    let queue = DispatchQueue(label: "fake-mqtt-server")
    let certificateSHA256: String
    private let listener: NWListener
    private(set) var sessions: [Session] = []
    /// Gelen her paket için çağrılır; sunucu kuyruğunda koşar.
    var script: (Session, UInt8, Data) -> Void = { _, _, _ in }

    init() throws {
        let (parameters, sha256) = try Self.loopbackTLS()
        certificateSHA256 = sha256
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [unowned self] connection in
            let session = Session(connection)
            sessions.append(session)
            connection.start(queue: queue)
            read(session)
        }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw XCTSkip("Loopback dinleyicisi açılamadı.") }
    }

    var port: NWEndpoint.Port { listener.port! }

    func snapshot() -> [Session] { queue.sync { sessions } }

    func receivedBytes() -> Data { queue.sync { sessions.reduce(Data()) { $0 + $1.bytes } } }

    func packetTypes() -> [UInt8] { queue.sync { sessions.flatMap { $0.packets.map(\.type) } } }

    func stop() { listener.cancel() }

    private func read(_ session: Session) {
        session.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                for (type, body) in session.consume(data) { script(session, type, body) }
            }
            if !complete, error == nil { read(session) }
        }
    }

    // MARK: - Paketler

    static let connackAccepted = Data([0x20, 2, 0, 0])
    static let suback = Data([0x90, 3, 0, 1, 0])

    static func publish(topic: String, payload: Data) -> Data {
        let name = Data(topic.utf8)
        let body = Data([UInt8(name.count >> 8), UInt8(name.count & 0xFF)]) + name + payload
        return Data([0x30]) + MQTTPacket.remainingLength(body.count) + body
    }

    static func report(_ json: String, serial: String) -> Data {
        publish(topic: "device/\(serial)/report", payload: Data(json.utf8))
    }

    // MARK: - Test kimliği

    /// Loopback'e bağlı, test kimliğiyle TLS sunan dinleyici parametreleri; sahte FTPS sunucusu da kullanır.
    static func loopbackTLS() throws -> (NWParameters, sha256: String) {
        let identity = try identity()
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity.identity)!)
        let parameters = NWParameters(tls: tls)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 0)
        return (parameters, identity.sha256)
    }

    /// Test yaprağını imzalayan kök; eşleme testlerinde Bambu köklerinin yerine geçer.
    static func testRoot() throws -> SecCertificate { try identity().root }

    /// Test yaprağının CN'i; eşleme seri numarasını CN ile karşılaştırır.
    static let leafSerial = "TESTSERIAL01"

    private struct Identity: @unchecked Sendable {
        let identity: SecIdentity
        let sha256: String
        let root: SecCertificate
    }

    private static let cached = Result { try makeIdentity() }

    private static func identity() throws -> Identity {
        guard #available(macOS 15.0, *) else { throw XCTSkip("Bellek içi PKCS#12 içe aktarma macOS 15 ister.") }
        return try cached.get()
    }

    private static func makeIdentity() throws -> Identity {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("atolyem-tls-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = { folder.appendingPathComponent($0).path }
        let key = path("key.pem"), cert = path("cert.pem"), caKey = path("ca-key.pem"), ca = path("ca.pem"), request = path("leaf.csr")
        let bundle = folder.appendingPathComponent("identity.p12")
        try "basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n".write(toFile: path("ca.ext"), atomically: true, encoding: .utf8)
        try openssl(["req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", caKey, "-out", path("ca.csr"), "-subj", "/CN=Atolyem Test CA"])
        try openssl(["x509", "-req", "-in", path("ca.csr"), "-signkey", caKey, "-out", ca, "-days", "1", "-extfile", path("ca.ext")])
        try openssl(["req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", request, "-subj", "/CN=\(leafSerial)"])
        try openssl(["x509", "-req", "-in", request, "-CA", ca, "-CAkey", caKey, "-CAcreateserial", "-out", cert, "-days", "1"])
        try openssl(["pkcs12", "-export", "-inkey", key, "-in", cert, "-out", bundle.path, "-passout", "pass:test",
                     "-certpbe", "PBE-SHA1-3DES", "-keypbe", "PBE-SHA1-3DES", "-macalg", "sha1"])
        var items: CFArray?
        var options: [String: Any] = [kSecImportExportPassphrase as String: "test"]
        if #available(macOS 15.0, *) { options[kSecImportToMemoryOnly as String] = true }
        let status = SecPKCS12Import(try Data(contentsOf: bundle) as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first, let value = first[kSecImportItemIdentity as String] else {
            throw XCTSkip("Test kimliği içe aktarılamadı (\(status)).")
        }
        let identity = value as! SecIdentity
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        let root = try SecCertificateCreateWithData(nil, Data(base64Encoded: String(contentsOfFile: ca, encoding: .utf8)
            .split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined())! as CFData)!
        return Identity(identity: identity, sha256: PinnedTLS.sha256(SecCertificateCopyData(certificate!) as Data), root: root)
    }

    private static func openssl(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw XCTSkip("openssl \(arguments[0]) başarısız.") }
    }
}

/// `PrinterMonitor` olaylarını toplar; testler koşul sağlanana kadar bekler.
final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [PrinterMonitor.Event] = []

    func record(_ event: PrinterMonitor.Event) { lock.withLock { events.append(event) } }

    var states: [MonitorState] {
        lock.withLock { events.compactMap { if case .changed(let state) = $0 { state } else { nil } } }
    }

    var printStates: [PrinterReport] {
        lock.withLock { events.compactMap { if case .printState(let report) = $0 { report } else { nil } } }
    }

    var last: MonitorState? { states.last }

    func wait(timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line, until condition: (EventRecorder) -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(self) {
            guard Date() < deadline else { return XCTFail("Beklenen izleme durumu gelmedi: \(String(describing: last))", file: file, line: line) }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }
}
