import Foundation
import CryptoKit

/// Arşivin dosya, yol, zaman ve metin yardımcıları.
enum ArchiveFiles {
    /// Var olan en uzun önek `realpath` ile, kalanı sözcüksel çözülür; yol henüz yokken de çalışır.
    static func resolve(_ path: String) -> String {
        var head = path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path
        var tail: [String] = []
        var base = "/"
        while head != "/" && !head.isEmpty {
            if let real = realpath(head, nil) {
                base = String(cString: real)
                free(real)
                break
            }
            tail.insert((head as NSString).lastPathComponent, at: 0)
            head = (head as NSString).deletingLastPathComponent
        }
        var parts = base.split(separator: "/").map(String.init)
        for part in tail where !part.isEmpty && part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    static func isInside(_ path: String, _ base: String) -> Bool {
        path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// Tek yol bileşeni: boş, `.`/`..`, `/`, `\\` ya da kontrol karakteri taşımaz.
    static func isSingleComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
            && !name.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    /// Arşiv içi göreli yol (iç içe proje kimliği `a/b`): her bileşen tek güvenli bileşendir; mutlak yol ve boş bileşen reddedilir.
    static func isRelativePath(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { isSingleComponent(String($0)) }
    }

    static func isFile(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && !directory.boolValue
    }

    static func isDirectory(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }

    static func sha256(_ path: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Yalnız veriyi kopyalar; hedef varsa düşer. Aynı APFS biriminde klonlar, olmazsa bayt bayt kopyalar.
    static func copy(_ source: String, to target: String) throws {
        if clonefile(source, target, UInt32(CLONE_NOOWNERCOPY)) == 0 { return }
        guard errno == EXDEV || errno == ENOTSUP else { throw posixError() }
        let input = open(source, O_RDONLY)
        guard input >= 0 else { throw posixError() }
        defer { close(input) }
        let output = open(target, O_WRONLY | O_CREAT | O_EXCL, 0o666)
        guard output >= 0 else { throw posixError() }
        defer { close(output) }
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let count = read(input, &buffer, buffer.count)
            guard count >= 0 else { throw posixError() }
            if count == 0 { break }
            var written = 0
            while written < count {
                let n = buffer.withUnsafeBytes { write(output, $0.baseAddress! + written, count - written) }
                guard n > 0 else { throw posixError() }
                written += n
            }
        }
    }

    static func makeDirectory(_ path: String, mode: mode_t = 0o777, existOK: Bool = false) throws {
        if mkdir(path, mode) == 0 { return }
        if existOK && errno == EEXIST && isDirectory(path) { return }
        throw posixError()
    }

    static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    static func uuidHex() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// Yerel saat diliminde saniye hassasiyetli ISO 8601: `2026-10-20T13:12:50+03:00`.
    static func now() -> String { format("yyyy-MM-dd'T'HH:mm:ssxxx") }

    static func format(_ pattern: String, _ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// Bütün metni kapsayan eşleşmenin grupları; eşleşme yoksa `nil`.
    static func fullMatch(_ pattern: String, _ text: String) -> [String]? {
        firstMatch("\\A(?:" + pattern + ")\\z", text)
    }

    static func firstMatch(_ pattern: String, _ text: String, options: NSRegularExpression.Options = []) -> [String]? {
        let regex = try! NSRegularExpression(pattern: pattern, options: options)
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    /// Unicode skaler sayısıyla kırpar; arşivdeki sınırlar bu birimle tanımlıdır.
    static func prefix(_ text: String, _ count: Int) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(count)))
    }
}

/// Arşivin dosyaya yazdığı JSON metni: ASCII dışı karakter kaçırılmaz, ayraçlar `", "` ve `": "`.
enum JSONText {
    static func string(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    static func object(_ pairs: [(String, String)], indent: Bool = false) -> String {
        let items = pairs.map { string($0.0) + ": " + string($0.1) }
        return indent ? "{\n  " + items.joined(separator: ",\n  ") + "\n}" : "{" + items.joined(separator: ", ") + "}"
    }
}
