import Foundation
import Network

/// A1'in 6000 portundaki kamera akışı; pinlenmiş TLS üzerinden JPEG kareleri verir (`docs/a1-protokol.md`).
public struct PrinterCamera: Sendable {
    public static let defaultPort: NWEndpoint.Port = 6000
    // A1 karesi 1536×1080 JPEG ~130 KB; sınır bozuk başlığın belleği şişirmesini önler.
    static let maxFrameSize = 4 * 1024 * 1024
    static let fieldSize = 32

    let host: NWEndpoint.Host
    let port: NWEndpoint.Port
    let code: String
    let pin: String
    // A1 kareleri ~2 sn arayla gönderir; bu süre boyunca kare gelmezse akış `timeout` ile biter.
    var stallTimeout: TimeInterval = 30

    public init(ip: String, code: String, pin: String) throws {
        let host = try PrinterAddress.validate(ip)
        try PrinterAddress.validateCode(code)
        guard code.utf8.count <= Self.fieldSize else { throw PrinterError.missingCode }
        self.init(host: NWEndpoint.Host(host), port: Self.defaultPort, code: code, pin: try PrinterAddress.fingerprint(pin))
    }

    // Adres doğrulamasız giriş; testler loopback'teki sahte sunucuya bununla bağlanır.
    init(host: NWEndpoint.Host, port: NWEndpoint.Port, code: String, pin: String) {
        self.host = host
        self.port = port
        self.code = code
        self.pin = pin
    }

    /// Her eleman bir JPEG karesidir; akışı tüketen görev iptal edilince bağlantı kapanır.
    public func frames() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let session = CameraSession(camera: self, continuation: continuation)
            continuation.onTermination = { _ in session.close() }
            session.start()
        }
    }

    func authPacket() -> Data {
        var packet = Data()
        for value: UInt32 in [0x40, 0x3000, 0, 0] { withUnsafeBytes(of: value.littleEndian) { packet.append(contentsOf: $0) } }
        for field in ["bblp", code] {
            let bytes = Array(field.utf8)
            packet.append(contentsOf: bytes + Array(repeating: 0, count: Self.fieldSize - bytes.count))
        }
        return packet
    }

    static func frameSize(_ header: Data) throws -> Int {
        let size = header.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard header.count == 16, size > 0, size <= maxFrameSize else { throw PrinterError.cameraStreamInvalid }
        return size
    }

    static func isJPEG(_ frame: Data) -> Bool {
        frame.starts(with: [0xFF, 0xD8]) && frame.suffix(2).elementsEqual([0xFF, 0xD9])
    }
}

// Tek bağlantı; bütün durum `queue` üzerinde değişir, okuma zinciri bir kare bitince sonrakini ister.
private final class CameraSession: @unchecked Sendable {
    private let camera: PrinterCamera
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private let queue = DispatchQueue(label: "atolyem.printer-camera")
    private var connection: NWConnection?
    private var stall: DispatchWorkItem?
    private var pinRejected = false
    private var timedOut = false
    private var receivedFrame = false
    private var finished = false

    init(camera: PrinterCamera, continuation: AsyncThrowingStream<Data, Error>.Continuation) {
        self.camera = camera
        self.continuation = continuation
    }

    func start() {
        queue.async { [self] in
            guard !finished else { return }
            let tls = PinnedTLS.options(queue: queue) { [weak self] sha, _ in
                guard let self else { return false }
                let accepted = PinnedTLS.matches(sha, camera.pin)
                if !accepted { pinRejected = true }
                return accepted
            }
            let connection = NWConnection(host: camera.host, port: camera.port, using: PinnedTLS.parameters(tls, timeout: 7))
            self.connection = connection
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: authenticate(connection)
                case .waiting(let error), .failed(let error): finish(PrinterMonitor.describe(error, path: connection.currentPath))
                case .cancelled: finish(PrinterError.unreachable)
                default: break
                }
            }
            armStall()
            connection.start(queue: queue)
        }
    }

    func close() {
        queue.async { [self] in
            finished = true
            stall?.cancel()
            connection?.cancel()
        }
    }

    // Kimlik bilgisi yalnız pin tutup bağlantı hazır olduktan sonra gider.
    private func authenticate(_ connection: NWConnection) {
        connection.send(content: camera.authPacket(), completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            error == nil ? readHeader() : finish(PrinterError.unreachable)
        })
    }

    private func armStall() {
        stall?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            timedOut = true
            finish(PrinterError.timeout)
        }
        stall = item
        queue.asyncAfter(deadline: .now() + camera.stallTimeout, execute: item)
    }

    private func readHeader() {
        read(16) { [weak self] header in
            guard let self else { return }
            do {
                let size = try PrinterCamera.frameSize(header)
                read(size) { [weak self] frame in
                    guard let self else { return }
                    // Bozuk kare atlanır, akış sürer; kaynak istemci de aynısını yapar.
                    if PrinterCamera.isJPEG(frame) {
                        receivedFrame = true
                        armStall()
                        continuation.yield(frame)
                    }
                    readHeader()
                }
            } catch {
                finish(error)
            }
        }
    }

    private func read(_ count: Int, _ next: @escaping (Data) -> Void) {
        connection?.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, complete, error in
            guard let self, !finished else { return }
            if let data, data.count == count { next(data); return }
            // Giriş paketinden hemen sonra kapanan bağlantı kodun reddi ya da izleyici sınırıdır; ikisi ayırt edilemez.
            finish(!receivedFrame && complete && error == nil ? PrinterError.cameraRefused : PrinterError.unreachable)
        }
    }

    private func finish(_ error: Error) {
        guard !finished else { return }
        finished = true
        stall?.cancel()
        connection?.cancel()
        // Pin reddi ve zaman aşımı, bağlantının kapanmasından doğan genel hatanın önüne geçer.
        continuation.finish(throwing: pinRejected ? PrinterError.pinMismatch : timedOut ? PrinterError.timeout : error)
    }
}
