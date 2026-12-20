import Foundation
import Network

/// Implicit TLS FTPS (990) ile yükleme ve indirme; iki kanal da aynı pin'e bakar, kimlik bilgisi pin tuttuktan sonra gider.
/// Veri kanalı kontrol kanalının adresine açılır ve TLS oturumunu yeniden kullanmaz (A1 istemiyor).
public struct FTPSClient: PrinterFileTransfer {
    public static let defaultPort: NWEndpoint.Port = 990

    let host: NWEndpoint.Host
    let port: NWEndpoint.Port
    let code: String
    let pin: String
    /// Bağlantı ve komut yanıtları için süre; aktarımın kendisine dosya boyutuyla orantılı süre eklenir.
    var timeout: TimeInterval = 20
    /// İndirmede boyut önceden bilinmediği için aktarıma tanınan ek süre.
    var downloadAllowance: TimeInterval = 600

    public init(ip: String, code: String, pin: String) throws {
        let host = try PrinterAddress.validate(ip)
        try PrinterAddress.validateCode(code)
        self.init(host: NWEndpoint.Host(host), port: Self.defaultPort, code: code, pin: try PrinterAddress.fingerprint(pin))
    }

    /// Adres doğrulamasız giriş; testler loopback'teki sahte sunucuya bununla bağlanır.
    init(host: NWEndpoint.Host, port: NWEndpoint.Port, code: String, pin: String) {
        self.host = host
        self.port = port
        self.code = code
        self.pin = pin
    }

    public func upload(_ file: URL, as name: String, progress: (@Sendable (UInt64) -> Void)?) async throws {
        try PrinterAddress.validateFileName(name)
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value ?? 0
        guard size <= ThreeMF.maxFileSize else { throw PrinterError.invalidFileName }
        // Yazıcının SD kartı yavaş; 100 KB/s altını kopma sayar.
        try await session(deadline: timeout + Double(size) / 100_000) { session in
            try await session.login(code: code, port: port)
            try await session.store(file: file, name: name, progress: progress)
        }
    }

    public func download(_ candidates: [String], to destination: URL, progress: (@Sendable (UInt64) -> Void)?) async throws -> String? {
        for path in candidates { try PrinterAddress.validateRemotePath(path) }
        guard !candidates.isEmpty else { return nil }
        return try await session(deadline: timeout + downloadAllowance) { session in
            try await session.login(code: code, port: port)
            for path in candidates where try await session.retrieve(path, to: destination, progress: progress) {
                return path
            }
            return nil
        }
    }

    private func session<T>(deadline: TimeInterval, _ work: (FTPSSession) async throws -> T) async throws -> T {
        let session = FTPSSession(host: host, pin: pin)
        session.arm(deadline: deadline)
        defer { session.close() }
        do {
            let result = try await work(session)
            try? await session.quit()
            return result
        } catch {
            throw session.map(error)
        }
    }
}

/// Bir aktarımın bağlantıları. Bütün durum `queue` üzerinde değişir; süre dolunca iki bağlantı da kapatılır
/// ve bekleyen okuma/yazma hata ile döner.
private final class FTPSSession: @unchecked Sendable {
    private let host: NWEndpoint.Host
    private let pin: String
    private let queue = DispatchQueue(label: "atolyem.printer-ftps")
    private var control: Channel?
    private var data: Channel?
    private var pinRejected = false
    private var timedOut = false

    init(host: NWEndpoint.Host, pin: String) {
        self.host = host
        self.pin = pin
    }

    func login(code: String, port: NWEndpoint.Port) async throws {
        let control = open(port)
        self.control = control
        try await control.ready()
        try await control.expect(220)
        try await control.command("USER bblp")
        if try await control.reply().code == 331 {
            try await control.command("PASS " + code)
            let login = try await control.reply().code
            guard login != 530 else { throw PrinterError.credentialsRejected }
            guard login == 230 else { throw PrinterError.transferFailed(code: login) }
        }
        for line in ["TYPE I", "PBSZ 0", "PROT P"] {
            try await control.command(line)
            try await control.expect(200)
        }
    }

    func store(file: URL, name: String, progress: (@Sendable (UInt64) -> Void)?) async throws {
        guard let control else { throw PrinterError.notConnected }
        // Veri kanalının el sıkışması STOR ile eşzamanlı ilerler; bazı sunucular TLS'i ancak STOR'dan sonra kabul eder.
        let data = try await passive()
        try await control.command("STOR " + name)
        let start = try await control.reply().code
        guard start == 150 || start == 125 else { throw PrinterError.transferFailed(code: start) }
        try await data.ready()
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
        var sent: UInt64 = 0
        while !chunk.isEmpty {
            let next = try handle.read(upToCount: 256 * 1024) ?? Data()
            try await data.send(chunk, final: next.isEmpty)
            sent += UInt64(chunk.count)
            progress?(sent)
            chunk = next
        }
        if try handle.offset() == 0 { try await data.send(Data(), final: true) }
        await data.closeAfterAcknowledgement()
        let done = try await control.reply().code
        guard done == 226 || done == 250 else { throw PrinterError.transferFailed(code: done) }
    }

    /// Dosya yoksa (550) `false`; varsa `destination`'ı baştan yazar. `ThreeMF.maxFileSize`'ı aşan aktarım kesilir.
    func retrieve(_ path: String, to destination: URL, progress: (@Sendable (UInt64) -> Void)?) async throws -> Bool {
        guard let control else { throw PrinterError.notConnected }
        let data = try await passive()
        try await control.command("RETR " + path)
        let start = try await control.reply().code
        guard start == 150 || start == 125 else {
            data.connection.cancel()
            if start == 550 { return false }
            throw PrinterError.transferFailed(code: start)
        }
        try await data.ready()
        guard FileManager.default.createFile(atPath: destination.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw PrinterError.transferFailed(code: 0)
        }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        try await data.drain(into: handle, limit: ThreeMF.maxFileSize, progress: progress)
        let done = try await control.reply().code
        guard done == 226 || done == 250 else { throw PrinterError.transferFailed(code: done) }
        return true
    }

    func quit() async throws {
        try await control?.command("QUIT")
    }

    private func passive() async throws -> Channel {
        guard let control else { throw PrinterError.notConnected }
        try await control.command("PASV")
        let passive = try await control.expect(227)
        guard let numbers = passive.firstMatch(of: #/(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)/#), let high = UInt16(numbers.5), let low = UInt16(numbers.6),
              high < 256, low < 256, let dataPort = NWEndpoint.Port(rawValue: high << 8 | low), dataPort != 0 else {
            throw PrinterError.transferFailed(code: 227)
        }
        let data = open(dataPort)
        self.data = data
        return data
    }

    func arm(deadline seconds: TimeInterval) {
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            timedOut = true
            control?.connection.cancel()
            data?.connection.cancel()
        }
    }

    func close() {
        queue.async { [self] in
            control?.connection.cancel()
            data?.connection.cancel()
        }
    }

    /// Pin reddi ve zaman aşımı, bağlantının kapanmasından doğan genel hatanın önüne geçer.
    func map(_ error: Error) -> Error {
        queue.sync {
            if pinRejected { return PrinterError.pinMismatch }
            if timedOut { return PrinterError.timeout }
            return error
        }
    }

    private func open(_ port: NWEndpoint.Port) -> Channel {
        let tls = PinnedTLS.options(queue: queue) { [weak self] sha, _ in
            guard let self else { return false }
            let accepted = PinnedTLS.matches(sha, pin)
            if !accepted { pinRejected = true }
            return accepted
        }
        return Channel(NWConnection(host: host, port: port, using: PinnedTLS.parameters(tls, timeout: 7)), queue: queue)
    }

    /// Tek bağlantı: hazır olmayı bekleme, satır okuma ve yazma. Bir anda tek okuma ve tek yazma bekler.
    final class Channel: @unchecked Sendable {
        let connection: NWConnection
        private let queue: DispatchQueue
        private var readyResult: Result<Void, Error>?
        private var readyWaiter: CheckedContinuation<Void, Error>?
        private var buffer = Data()

        init(_ connection: NWConnection, queue: DispatchQueue) {
            self.connection = connection
            self.queue = queue
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: self?.settle(.success(()))
                case .waiting(let error), .failed(let error): self?.settle(.failure(PrinterMonitor.describe(error, path: connection.currentPath)))
                case .cancelled: self?.settle(.failure(PrinterError.unreachable))
                default: break
                }
            }
            connection.start(queue: queue)
        }

        private func settle(_ result: Result<Void, Error>) {
            guard readyResult == nil else { return }
            readyResult = result
            readyWaiter?.resume(with: result)
            readyWaiter = nil
        }

        func ready() async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    if let readyResult { continuation.resume(with: readyResult) } else { readyWaiter = continuation }
                }
            }
        }

        // İş kuralı: docs/memory-bank/print-delivery.md (PD-06).
        /// Gönderilen baytların hepsi karşı TCP'den onay alınca kapatır; TLS'te yarım kapatma karşıya ulaşmaz.
        func closeAfterAcknowledgement() async {
            while !Task.isCancelled, case .ready = connection.state,
                  let tcp = connection.metadata(definition: NWProtocolTCP.definition) as? NWProtocolTCP.Metadata,
                  tcp.availableSendBuffer > 0 {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            queue.async { self.connection.cancel() }
        }

        func command(_ line: String) async throws {
            try await send(Data((line + "\r\n").utf8))
        }

        func send(_ data: Data, final: Bool = false) async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: data, contentContext: final ? .finalMessage : .defaultMessage, isComplete: true, completion: .contentProcessed { error in
                    continuation.resume(with: error == nil ? .success(()) : .failure(PrinterError.transferFailed(code: 0)))
                })
            }
        }

        /// Karşı taraf kapatana kadar okur ve `handle`'a yazar.
        func drain(into handle: FileHandle, limit: UInt64, progress: (@Sendable (UInt64) -> Void)?) async throws {
            var total: UInt64 = 0
            while true {
                let (chunk, complete) = await withCheckedContinuation { (continuation: CheckedContinuation<(Data, Bool), Never>) in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, complete, error in
                        // TLS kapanışı close_notify'sız gelirse hata olarak düşer; aktarımın bütünlüğünü kontrol kanalının 226'sı söyler.
                        continuation.resume(returning: (data ?? Data(), complete || error != nil))
                    }
                }
                total += UInt64(chunk.count)
                guard total <= limit else { throw PrinterError.fileTooLarge }
                if !chunk.isEmpty { try handle.write(contentsOf: chunk); progress?(total) }
                if complete { return }
            }
        }

        @discardableResult
        func expect(_ code: Int) async throws -> String {
            let reply = try await reply()
            guard reply.code == code else { throw PrinterError.transferFailed(code: reply.code) }
            return reply.text
        }

        /// Tek ya da çok satırlı (`123-` … `123 `) yanıtı okur.
        func reply() async throws -> (code: Int, text: String) {
            let first = try await line()
            guard first.count >= 3, let code = Int(first.prefix(3)) else { throw PrinterError.transferFailed(code: 0) }
            var text = first
            if first.dropFirst(3).first == "-" {
                var next = ""
                repeat {
                    next = try await line()
                    text += "\n" + next
                } while !next.hasPrefix("\(code) ")
            }
            return (code, text)
        }

        private func line() async throws -> String {
            while true {
                if let end = buffer.firstRange(of: Data("\r\n".utf8)) {
                    let line = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                    buffer = Data(buffer[end.upperBound...])
                    return line
                }
                guard buffer.count < 64 * 1024 else { throw PrinterError.transferFailed(code: 0) }
                buffer += try await receive()
            }
        }

        private func receive() async throws -> Data {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                    if let data, !data.isEmpty { continuation.resume(returning: data) } else { continuation.resume(throwing: PrinterError.transferFailed(code: 0)) }
                }
            }
        }
    }
}
