import Foundation

/// 3MF model dosyasının etiket tarayıcısı: başlangıç ve bitiş etiketlerini öznitelikleriyle verir, metin içeriğini atlar.
/// Ağ dosyasında köşe başına nesne ayırmamak için baytlar doğrudan taranır; DTD ve varlık tanımı çözülmez.
struct ModelXML {
    struct Tag {
        /// Ad alanı öneki atılmış etiket adı.
        let name: UnsafeBufferPointer<UInt8>
        let attributes: UnsafeBufferPointer<UInt8>
        let isEnd: Bool
        let isEmpty: Bool

        func `is`(_ literal: StaticString) -> Bool { ModelXML.equals(name, literal) }

        func int(_ key: StaticString) -> Int? {
            guard let value = value(key), let number = ModelXML.number(value), number == number.rounded(),
                  abs(number) < Double(Int32.max) else { return nil }
            return Int(number)
        }

        func double(_ key: StaticString) -> Double? { value(key).flatMap(ModelXML.number) }

        func string(_ key: StaticString) -> String? { value(key).map(ModelXML.decode) }

        /// Anahtar ad alanı önekinden bağımsız eşleşir (`p:path` → `path`).
        func value(_ key: StaticString) -> UnsafeBufferPointer<UInt8>? {
            var cursor = 0
            let text = attributes
            while cursor < text.count {
                while cursor < text.count, ModelXML.isSpace(text[cursor]) { cursor += 1 }
                let keyStart = cursor
                var local = cursor
                while cursor < text.count, text[cursor] != UInt8(ascii: "="), !ModelXML.isSpace(text[cursor]) {
                    if text[cursor] == UInt8(ascii: ":") { local = cursor + 1 }
                    cursor += 1
                }
                let keyEnd = cursor
                while cursor < text.count, text[cursor] != UInt8(ascii: "\""), text[cursor] != UInt8(ascii: "'") { cursor += 1 }
                guard cursor < text.count else { return nil }
                let quote = text[cursor]
                cursor += 1
                let valueStart = cursor
                while cursor < text.count, text[cursor] != quote { cursor += 1 }
                let found = keyEnd > keyStart && ModelXML.equals(UnsafeBufferPointer(rebasing: text[local..<keyEnd]), key)
                if found { return UnsafeBufferPointer(rebasing: text[valueStart..<min(cursor, text.count)]) }
                cursor += 1
            }
            return nil
        }
    }

    static func scan(_ data: Data, _ visit: (Tag) throws -> Void) throws {
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            var cursor = 0
            while cursor < count {
                guard let open = find(bytes, UInt8(ascii: "<"), from: cursor) else { return }
                cursor = open + 1
                guard cursor < count else { return }
                switch bytes[cursor] {
                case UInt8(ascii: "!"):
                    if startsWith(bytes, "!--", at: cursor) { cursor = skip(bytes, past: "-->", from: cursor + 3) }
                    else if startsWith(bytes, "![CDATA[", at: cursor) { cursor = skip(bytes, past: "]]>", from: cursor + 8) }
                    else { cursor = skipDeclaration(bytes, from: cursor) }
                    continue
                case UInt8(ascii: "?"):
                    cursor = skip(bytes, past: "?>", from: cursor + 1)
                    continue
                default: break
                }
                let isEnd = bytes[cursor] == UInt8(ascii: "/")
                if isEnd { cursor += 1 }
                let nameStart = cursor
                var local = cursor
                while cursor < count, !isSpace(bytes[cursor]), bytes[cursor] != UInt8(ascii: ">"), bytes[cursor] != UInt8(ascii: "/") {
                    if bytes[cursor] == UInt8(ascii: ":") { local = cursor + 1 }
                    cursor += 1
                }
                let nameEnd = cursor
                var quote: UInt8 = 0
                while cursor < count {
                    let byte = bytes[cursor]
                    if quote != 0 { if byte == quote { quote = 0 } }
                    else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") { quote = byte }
                    else if byte == UInt8(ascii: ">") { break }
                    cursor += 1
                }
                guard cursor < count else { return }
                var attributesEnd = cursor
                let isEmpty = attributesEnd > nameEnd && bytes[attributesEnd - 1] == UInt8(ascii: "/")
                if isEmpty { attributesEnd -= 1 }
                cursor += 1
                guard nameEnd > nameStart else { continue }
                try visit(Tag(name: UnsafeBufferPointer(rebasing: bytes[local..<nameEnd]),
                              attributes: UnsafeBufferPointer(rebasing: bytes[nameEnd..<attributesEnd]), isEnd: isEnd, isEmpty: isEmpty))
            }
        }
    }

    // MARK: - Baytlar

    static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }

    static func equals(_ text: UnsafeBufferPointer<UInt8>, _ literal: StaticString) -> Bool {
        guard text.count == literal.utf8CodeUnitCount else { return false }
        let bytes = literal.utf8Start
        for index in 0..<text.count where text[index] != bytes[index] { return false }
        return true
    }

    private static func find(_ bytes: UnsafeBufferPointer<UInt8>, _ byte: UInt8, from start: Int) -> Int? {
        guard start < bytes.count, let base = bytes.baseAddress,
              let hit = memchr(base + start, Int32(byte), bytes.count - start) else { return nil }
        return base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
    }

    private static func startsWith(_ bytes: UnsafeBufferPointer<UInt8>, _ literal: StaticString, at start: Int) -> Bool {
        let length = literal.utf8CodeUnitCount
        guard start + length <= bytes.count else { return false }
        return equals(UnsafeBufferPointer(rebasing: bytes[start..<start + length]), literal)
    }

    private static func skip(_ bytes: UnsafeBufferPointer<UInt8>, past literal: StaticString, from start: Int) -> Int {
        var cursor = start
        while let hit = find(bytes, literal.utf8Start.pointee, from: cursor) {
            if startsWith(bytes, literal, at: hit) { return hit + literal.utf8CodeUnitCount }
            cursor = hit + 1
        }
        return bytes.count
    }

    /// `<!DOCTYPE …>` iç alt kümesi (`[ … ]`) dahil atlanır.
    private static func skipDeclaration(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var cursor = start, depth = 0
        while cursor < bytes.count {
            switch bytes[cursor] {
            case UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "]"): depth -= 1
            case UInt8(ascii: ">") where depth <= 0: return cursor + 1
            default: break
            }
            cursor += 1
        }
        return cursor
    }

    // MARK: - Değerler

    /// Ondalık ve üslü sayı (`-1.5e-3`); başta ve sonda boşluk olabilir, başka karakter varsa `nil`.
    static func number(_ text: UnsafeBufferPointer<UInt8>) -> Double? {
        var cursor = 0
        while cursor < text.count, isSpace(text[cursor]) { cursor += 1 }
        var negative = false
        if cursor < text.count, text[cursor] == UInt8(ascii: "-") || text[cursor] == UInt8(ascii: "+") {
            negative = text[cursor] == UInt8(ascii: "-"); cursor += 1
        }
        var mantissa: Double = 0, exponent = 0, digits = 0
        while cursor < text.count, text[cursor] >= 48, text[cursor] <= 57 {
            mantissa = mantissa * 10 + Double(text[cursor] - 48); digits += 1; cursor += 1
        }
        if cursor < text.count, text[cursor] == UInt8(ascii: ".") {
            cursor += 1
            while cursor < text.count, text[cursor] >= 48, text[cursor] <= 57 {
                mantissa = mantissa * 10 + Double(text[cursor] - 48); exponent -= 1; digits += 1; cursor += 1
            }
        }
        guard digits > 0 else { return nil }
        if cursor < text.count, text[cursor] | 0x20 == UInt8(ascii: "e") {
            cursor += 1
            var negativeExponent = false, value = 0, exponentDigits = 0
            if cursor < text.count, text[cursor] == UInt8(ascii: "-") || text[cursor] == UInt8(ascii: "+") {
                negativeExponent = text[cursor] == UInt8(ascii: "-"); cursor += 1
            }
            while cursor < text.count, text[cursor] >= 48, text[cursor] <= 57 {
                if value < 10_000 { value = value * 10 + Int(text[cursor] - 48) }
                exponentDigits += 1; cursor += 1
            }
            guard exponentDigits > 0 else { return nil }
            exponent += negativeExponent ? -value : value
        }
        while cursor < text.count, isSpace(text[cursor]) { cursor += 1 }
        guard cursor == text.count else { return nil }
        let value = mantissa * pow(10, Double(exponent))
        guard value.isFinite else { return nil }
        return negative ? -value : value
    }

    /// Öznitelik metni; XML'in beş adlı varlığı ve sayısal karakter başvuruları çözülür.
    static func decode(_ text: UnsafeBufferPointer<UInt8>) -> String {
        let raw = String(decoding: text, as: UTF8.self)
        guard raw.contains("&") else { return raw }
        var result = "", rest = Substring(raw)
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            guard let semicolon = rest[amp...].firstIndex(of: ";"), rest.distance(from: amp, to: semicolon) <= 10 else {
                result += rest[amp...]; return result
            }
            let entity = rest[rest.index(after: amp)..<semicolon]
            switch entity {
            case "amp": result += "&"
            case "lt": result += "<"
            case "gt": result += ">"
            case "quot": result += "\""
            case "apos": result += "'"
            default:
                let code = entity.hasPrefix("#x") ? UInt32(entity.dropFirst(2), radix: 16) : entity.hasPrefix("#") ? UInt32(entity.dropFirst()) : nil
                if let code, let scalar = Unicode.Scalar(code) { result.unicodeScalars.append(scalar) } else { result += rest[amp...semicolon] }
            }
            rest = rest[rest.index(after: semicolon)...]
        }
        return result + rest
    }
}
