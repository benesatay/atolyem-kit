import Foundation
import Network

/// A1'in yerel MQTT raporlarını pin'li TLS üzerinden izler. Yalnız `device/<seri>/report`'a abone olur;
/// yazıcıya yalnız `PrinterCommand` kümesini `send` ile gönderir. Bütün durum `queue` üzerinde değişir, olaylar da orada yayımlanır.
public final class PrinterMonitor: @unchecked Sendable {
    public enum Event: Sendable {
        case changed(MonitorState)
        /// Rapor `gcode_state` taşıdığında birleşik veri; iş gözlemi (`observe`) buna bakar.
        case printState(PrinterReport)
    }

    private let host: NWEndpoint.Host
    private let port: NWEndpoint.Port
    private let serial: String
    private let code: String
    private let pin: String
    private let handler: @Sendable (Event) -> Void
    private let queue = DispatchQueue(label: "atolyem.printer-monitor")

    var keepAlive: UInt16 = 60
    var staleAfter: TimeInterval = 45
    var reconnectDelay: (Int) -> TimeInterval = { min(30, pow(2, Double($0))) }
    var acknowledgementTimeout: TimeInterval = 10

    private var state = MonitorState.disconnected
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    /// Her bağlantı denemesinde artar; eski bağlantının geç gelen geri çağrıları yok sayılır.
    private var generation = 0
    private var running = false
    private var attempts = 0
    private var pinRejected = false
    private var lastInbound = Date()
    /// Onay bekleyen komutlar, `sequence_id`'leriyle; bağlantı kapanınca hepsi hata ile biter, yeniden gönderilmez.
    private var pendingAcks: [String: (command: PrinterCommand, continuation: CheckedContinuation<Void, Error>)] = [:]
    private var lastSequence = 0

    private var topic: String { "device/\(serial)/report" }
    /// Konu ve paket kimliği için yük sınırının üstünde pay; daha büyük paket okunmadan atlanır.
    private static let packetLimit = PrinterReport.maxMessage + 70_000

    public convenience init(ip: String, serial: String, code: String, pin: String, handler: @escaping @Sendable (Event) -> Void) throws {
        let host = try PrinterAddress.validate(ip)
        try PrinterAddress.validateSerial(serial)
        try PrinterAddress.validateCode(code)
        self.init(host: NWEndpoint.Host(host), port: PrinterAddress.mqttPort, serial: serial, code: code, pin: try PrinterAddress.fingerprint(pin), handler: handler)
    }

    /// Adres doğrulamasız giriş; testler loopback'teki sahte sunucuya bununla bağlanır.
    init(host: NWEndpoint.Host, port: NWEndpoint.Port, serial: String, code: String, pin: String, handler: @escaping @Sendable (Event) -> Void) {
        self.host = host
        self.port = port
        self.serial = serial
        self.code = code
        self.pin = pin
        self.handler = handler
    }

    public func start() {
        queue.async { [self] in
            running = true
            attempts = 0
            state = .disconnected
            state.error = ""
            connect()
        }
    }

    /// DISCONNECT gönderip bağlantıyı kapatır; yeniden bağlanma durur.
    public func stop() {
        queue.async { [self] in
            running = false
            let closing = connection
            connection = nil
            teardown()
            closing?.stateUpdateHandler = nil
            closing?.send(content: MQTTPacket.disconnect, completion: .contentProcessed { _ in closing?.cancel() })
            state.status = .disconnected
            emit()
        }
    }

    /// Işık için yeni durum raporu, baskı için komut yankısı veya beklenen durum gerekir.
    /// CONNACK'ten önce komut gitmez; onay gelmezse komut tekrarlanmaz.
    public func send(_ command: PrinterCommand) async throws {
        if case .projectFile(let fileName, let plate) = command {
            try PrinterAddress.validateFileName(fileName)
            guard (1...999).contains(plate) else { throw PrinterError.invalidFileName }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard state.status == .connected, let connection else { return continuation.resume(throwing: PrinterError.notConnected) }
                lastSequence += 1
                let id = "atolyem-\(lastSequence)"
                pendingAcks[id] = (command, continuation)
                connection.send(content: MQTTPacket.publish(command, serial: serial, sequence: id), completion: .contentProcessed { [weak self] error in
                    if error != nil { self?.acknowledge(id, .failure(PrinterError.unreachable)) }
                })
                queue.asyncAfter(deadline: .now() + acknowledgementTimeout) { [weak self] in
                    self?.acknowledge(id, .failure(PrinterError.noAcknowledgement))
                }
            }
        }
    }

    private func acknowledge(_ id: String, _ result: Result<Void, Error>) {
        pendingAcks.removeValue(forKey: id)?.continuation.resume(with: result)
    }

    private func acknowledgeEcho(_ payload: Data) {
        guard !pendingAcks.isEmpty, let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return }
        for section in ["print", "system"] {
            guard let echo = object[section] as? [String: Any],
                  let id = echo["sequence_id"] as? String, let pending = pendingAcks[id],
                  echo["command"] as? String == pending.command.name,
                  let result = (echo["result"] as? String)?.lowercased() else { continue }
            if case .chamberLight = pending.command {
                if section == "system", result != "success" { acknowledge(id, .failure(PrinterError.commandRejected)) }
            } else if section == "print" {
                acknowledge(id, result == "success" ? .success(()) : .failure(PrinterError.commandRejected))
            }
        }
    }

    // MARK: - Bağlantı

    private func connect() {
        teardown()
        let current = generation
        pinRejected = false
        state.status = .connecting
        emit()
        let tls = PinnedTLS.options(queue: queue) { [weak self] sha, _ in
            guard let self else { return false }
            let accepted = PinnedTLS.matches(sha, pin)
            if !accepted { pinRejected = true }
            return accepted
        }
        let connection = NWConnection(host: host, port: port, using: PinnedTLS.parameters(tls, timeout: 7))
        connection.stateUpdateHandler = { [weak self] update in
            guard let self, current == generation else { return }
            switch update {
            case .ready: didOpen()
            case .waiting(let error), .failed(let error): fail(Self.describe(error, path: connection.currentPath))
            default: break
            }
        }
        self.connection = connection
        connection.start(queue: queue)
    }

    private func didOpen() {
        lastInbound = Date()
        let clientID = "atolyem-" + UUID().uuidString.prefix(8).lowercased()
        connection?.send(content: MQTTPacket.connect(clientID: clientID, username: "bblp", password: code, keepAlive: keepAlive), completion: .idempotent)
        startTimer()
        readPacket()
    }

    private func teardown() {
        state.data.chamberLight = nil
        generation += 1
        for id in pendingAcks.keys { acknowledge(id, .failure(PrinterError.unreachable)) }
        timer?.cancel()
        timer = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    /// Pin reddi ya da kimlik reddi kalıcıdır; diğer hatalarda artan beklemeyle yeniden denenir.
    private func fail(_ error: PrinterError) {
        let final = pinRejected || error == .credentialsRejected
        teardown()
        state.status = final ? .error : .disconnected
        state.error = (pinRejected ? PrinterError.pinMismatch : error).errorDescription ?? ""
        emit()
        guard running, !final else { running = false; return }
        let current = generation
        queue.asyncAfter(deadline: .now() + reconnectDelay(attempts)) { [weak self] in
            guard let self, running, current == generation else { return }
            connect()
        }
        attempts += 1
    }

    private func connectionLost() {
        fail(.unreachable)
    }

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = Double(keepAlive) / 2
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        if Date().timeIntervalSince(lastInbound) > Double(keepAlive) * 1.5 { return connectionLost() }
        if state.status == .connected { connection?.send(content: MQTTPacket.pingRequest, completion: .idempotent) }
        refreshStale()
    }

    private func refreshStale() {
        let stale = state.lastMessage.map { Date().timeIntervalSince($0) > staleAfter } ?? true
        guard stale != state.stale else { return }
        state.stale = stale
        emit()
    }

    // MARK: - Okuma

    private func receive(_ count: Int, _ done: @escaping (Data) -> Void) {
        guard count > 0 else { return done(Data()) }
        let current = generation
        connection?.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, _ in
            guard let self, current == generation else { return }
            guard let data, data.count == count else { return connectionLost() }
            lastInbound = Date()
            done(data)
        }
    }

    private func readPacket() {
        receive(1) { [self] header in readLength(header[0], value: 0, multiplier: 1, bytes: 0) }
    }

    private func readLength(_ header: UInt8, value: Int, multiplier: Int, bytes: Int) {
        receive(1) { [self] next in
            let value = value + Int(next[0] & 0x7F) * multiplier
            if next[0] & 0x80 == 0 { return readBody(header, length: value) }
            guard bytes < 3 else { return connectionLost() }
            readLength(header, value: value, multiplier: multiplier * 128, bytes: bytes + 1)
        }
    }

    private func readBody(_ header: UInt8, length: Int) {
        guard length <= Self.packetLimit else {
            rejectMessage()
            return skip(length)
        }
        receive(length) { [self] body in
            handle(header, body)
            if connection != nil { readPacket() }
        }
    }

    /// Sınırı aşan paketi belleğe almadan parça parça okuyup atar; bağlantı sürer.
    private func skip(_ remaining: Int) {
        guard remaining > 0 else { return readPacket() }
        let chunk = min(remaining, 65_536)
        let current = generation
        connection?.receive(minimumIncompleteLength: 1, maximumLength: chunk) { [weak self] data, _, _, _ in
            guard let self, current == generation else { return }
            guard let data, !data.isEmpty else { return connectionLost() }
            lastInbound = Date()
            skip(remaining - data.count)
        }
    }

    private func handle(_ header: UInt8, _ body: Data) {
        switch MQTTPacket.Kind(rawValue: header & 0xF0) {
        case .connack:
            guard body.count == 2, body[body.startIndex + 1] == 0 else { return fail(.credentialsRejected) }
            attempts = 0
            state.status = .connected
            state.error = ""
            emit()
            connection?.send(content: MQTTPacket.subscribe(topic: topic, packetID: 1), completion: .idempotent)
        case .publish:
            guard let message = MQTTPacket.publish(flags: header & 0x0F, body: body), message.topic == topic else { return }
            accept(message.payload)
        case .suback:
            connection?.send(content: MQTTPacket.pushAll(serial: serial), completion: .idempotent)
        case .pingresp, nil:
            break
        }
    }

    private func accept(_ payload: Data) {
        let delta: PrinterReport?
        do {
            delta = try PrinterReport.filter(payload)
        } catch {
            return rejectMessage()
        }
        acknowledgeEcho(payload)
        guard let delta else { return }
        state.data.merge(delta)
        if let light = delta.chamberLight, light != .unknown {
            for (id, pending) in pendingAcks where pending.command == .chamberLight(on: light == .on) {
                acknowledge(id, .success(()))
            }
        }
        if let current = delta.gcode_state {
            for (id, pending) in pendingAcks where pending.command.confirmingStates.contains(current) { acknowledge(id, .success(())) }
        }
        state.lastMessage = Date()
        state.stale = false
        emit()
        if delta.gcode_state != nil { handler(.printState(state.data)) }
    }

    private func rejectMessage() {
        state.error = "Bir durum mesajı işlenemedi; cihazdan yeni veri bekleniyor."
        emit()
    }

    private func emit() {
        handler(.changed(state))
    }

    static func describe(_ error: NWError, path: NWPath?) -> PrinterError {
        if #available(macOS 15.0, iOS 18.0, *), path?.unsatisfiedReason == .localNetworkDenied { return .localNetworkDenied }
        if case .posix(.ETIMEDOUT) = error { return .timeout }
        return .unreachable
    }
}
