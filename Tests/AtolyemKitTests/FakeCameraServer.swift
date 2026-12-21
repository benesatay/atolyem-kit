import Foundation
import Network
import XCTest
@testable import AtolyemKit

/// Loopback'te TLS'li sahte A1 kamera sunucusu: 80 baytlık giriş paketini okur, sonra `frames`'i başlıklarıyla gönderir.
final class FakeCameraServer: @unchecked Sendable {
    let queue = DispatchQueue(label: "fake-camera-server")
    let certificateSHA256: String
    private let listener: NWListener
    // Yalnız sunucu kuyruğunda değişir.
    private var received = Data()
    private var closed = false
    var frames: [Data] = []
    // `false` ise kareler bitince bağlantı açık kalır ve sunucu susar.
    var closeAfterFrames = false
    // Verilirse başlıktaki boyut yerine bu yazılır.
    var declaredSize: UInt32?

    init() throws {
        let (parameters, sha256) = try FakeMQTTServer.loopbackTLS()
        certificateSHA256 = sha256
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .cancelled, .failed: self?.closed = true
                default: break
                }
            }
            connection.start(queue: queue)
            readAuth(connection)
        }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw XCTSkip("Loopback dinleyicisi açılamadı.") }
    }

    var port: NWEndpoint.Port { listener.port! }

    func receivedBytes() -> Data { queue.sync { received } }
    func connectionClosed() -> Bool { queue.sync { closed } }

    func stop() { listener.cancel() }

    static func header(size: UInt32) -> Data {
        var data = Data()
        for value: UInt32 in [size, 0, 1, 0] { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    private func readAuth(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 80, maximumLength: 80) { [weak self] data, _, complete, _ in
            guard let self, let data else { return }
            received += data
            for frame in frames {
                connection.send(content: Self.header(size: declaredSize ?? UInt32(frame.count)) + frame, completion: .idempotent)
            }
            if closeAfterFrames {
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            } else if !complete {
                watchClose(connection)
            }
        }
    }

    private func watchClose(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, complete, error in
            guard let self else { return }
            if complete || error != nil { closed = true } else { watchClose(connection) }
        }
    }
}
