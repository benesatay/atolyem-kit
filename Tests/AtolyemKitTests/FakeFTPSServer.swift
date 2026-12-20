import Foundation
import Network
import XCTest
@testable import AtolyemKit

/// Loopback'te implicit TLS'li sahte FTPS sunucusu: bir kontrol ve bir pasif veri dinleyicisi.
/// PASV yanıtı bilerek başka bir IP bildirir; istemci veri kanalını kontrol kanalının adresine açmalıdır.
final class FakeFTPSServer: @unchecked Sendable {
    let queue = DispatchQueue(label: "fake-ftps-server")
    let certificateSHA256: String
    private let control: NWListener
    private let data: NWListener
    private let code: String
    /// Yalnız sunucu kuyruğunda değişir.
    private var lines: [String] = []
    private var stored: [String: Data] = [:]
    private var connections = 0
    private var pending: (name: String, control: NWConnection)?
    /// RETR'in yanıtlanmayı bekleyen kontrol bağlantısı ve son açılan veri bağlantısı; ikisi buluşunca dosya gönderilir.
    private var retrieving: (data: Data, control: NWConnection)?
    private var dataConnection: NWConnection?
    /// RETR ile sunulan dosyalar, tam yollarıyla.
    var files: [String: Data] = [:]
    /// Komut fiiline verilecek yanıtı değiştirir (ör. `"STOR": "550 Yazılamadı"`); boş metin yanıt vermez.
    var overrides: [String: String] = [:]
    /// Veri kanalını yavaş okur; istemcinin gönderim tamponu dolar, yazıcının SD'ye yazma hızı taklit edilir.
    var readDelay: TimeInterval = 0

    init(code: String) throws {
        self.code = code
        let (controlParameters, sha256) = try FakeMQTTServer.loopbackTLS()
        certificateSHA256 = sha256
        control = try NWListener(using: controlParameters)
        data = try NWListener(using: try FakeMQTTServer.loopbackTLS().0)
        control.newConnectionHandler = { [unowned self] connection in
            connections += 1
            connection.start(queue: queue)
            reply(connection, "220 Fake A1 FTPS")
            readLines(connection, buffer: Data())
        }
        data.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: queue)
            dataConnection = connection
            serveRetrieve()
            receive(connection, collected: Data())
        }
        for listener in [control, data] {
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
            listener.start(queue: queue)
            guard ready.wait(timeout: .now() + 5) == .success else { throw XCTSkip("Loopback dinleyicisi açılamadı.") }
        }
    }

    var port: NWEndpoint.Port { control.port! }

    func commands() -> [String] { queue.sync { lines } }
    func uploads() -> [String: Data] { queue.sync { stored } }
    func connectionCount() -> Int { queue.sync { connections } }

    func stop() {
        control.cancel()
        data.cancel()
    }

    private func reply(_ connection: NWConnection, _ line: String) {
        connection.send(content: Data((line + "\r\n").utf8), completion: .idempotent)
    }

    private func readLines(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] chunk, _, complete, error in
            guard let self else { return }
            var buffer = buffer + (chunk ?? Data())
            while let end = buffer.firstRange(of: Data("\r\n".utf8)) {
                handle(String(decoding: buffer[..<end.lowerBound], as: UTF8.self), connection)
                buffer = Data(buffer[end.upperBound...])
            }
            if !complete, error == nil { readLines(connection, buffer: buffer) }
        }
    }

    private func handle(_ line: String, _ connection: NWConnection) {
        lines.append(line)
        let verb = String(line.prefix { $0 != " " })
        if let override = overrides[verb] {
            if !override.isEmpty { reply(connection, override) }
            return
        }
        switch verb {
        case "USER": reply(connection, line == "USER bblp" ? "331 Parola" : "530 Kullanıcı")
        case "PASS": reply(connection, line == "PASS " + code ? "230 Giriş" : "530 Giriş reddedildi")
        case "TYPE", "PBSZ", "PROT": reply(connection, "200 Tamam")
        case "PASV":
            // Yeni pasif oturum yeni veri bağlantısı bekler; önceki adayın bağlantısı yeniden kullanılmaz.
            dataConnection = nil
            let port = data.port!.rawValue
            reply(connection, "227 Entering Passive Mode (10,0,0,1,\(port >> 8),\(port & 0xFF)).")
        case "STOR":
            pending = (String(line.dropFirst(5)), connection)
            reply(connection, "150 Veri bekleniyor")
        case "RETR":
            guard let content = files[String(line.dropFirst(5))] else { return reply(connection, "550 Dosya yok") }
            retrieving = (content, connection)
            reply(connection, "150 Gönderiliyor")
            serveRetrieve()
        case "QUIT": reply(connection, "221 Güle güle")
        default: reply(connection, "502 Desteklenmiyor")
        }
    }

    private func serveRetrieve() {
        guard let retrieving, let connection = dataConnection else { return }
        self.retrieving = nil
        dataConnection = nil
        connection.send(content: retrieving.data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            // `.contentProcessed` verinin karşıya ulaştığını söylemez; hemen kapatmak dosyanın sonunu düşürüyordu.
            self?.queue.asyncAfter(deadline: .now() + 0.3) { connection.cancel() }
            self?.reply(retrieving.control, "226 Aktarım tamam")
        })
    }

    private func receive(_ connection: NWConnection, collected: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] chunk, _, complete, error in
            guard let self else { return }
            let collected = collected + (chunk ?? Data())
            guard complete || error != nil else {
                return queue.asyncAfter(deadline: .now() + readDelay) { self.receive(connection, collected: collected) }
            }
            connection.cancel()
            guard let pending else { return }
            self.pending = nil
            stored[pending.name] = collected
            reply(pending.control, "226 Aktarım tamam")
        }
    }
}
