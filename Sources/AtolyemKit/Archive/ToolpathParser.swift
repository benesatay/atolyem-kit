import Foundation

/// Plaka G-code'unu akış halinde okuyup `Toolpath` kurar; dosya belleğe toplanmaz, satır satır işlenir.
/// Studio'nun yazdığı biçim varsayılır: katman `; CHANGE_LAYER` + `; Z_HEIGHT`, tür `; FEATURE`, genişlik `; LINE_WIDTH`.
struct ToolpathParser {
    /// Yay parçalara bölünürken kirişin yaydan en çok sapması (mm).
    static let arcTolerance: Float = 0.03

    private var points: [Toolpath.Point] = []
    private var layers: [Toolpath.Layer] = []
    private var features = Set<Toolpath.Feature>()
    private var carry: [UInt8] = []

    private var x: Float = 0, y: Float = 0, e: Float = 0
    private var absoluteXY = true, absoluteE = false
    private var inLayers = false, finished = false, penDown = false
    private var layerZ: Float = 0, layerHeight: Float = 0, layerStart = 0
    private var feature = Toolpath.Feature.other
    private var width: UInt8 = 42

    init(expectedBytes: UInt64 = 0) {
        // Ölçüldü (2026-11-22, zürafa lamba V6, 3 plaka): G-code'un ~26 baytına bir nokta düşer; yeniden boyutlandırma kopyalarını azaltır.
        points.reserveCapacity(Int(min(expectedBytes / 26, 32_000_000)))
    }

    mutating func feed(_ bytes: UnsafeRawBufferPointer) {
        guard !finished, let base = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
        var start = 0
        for index in 0..<bytes.count where base[index] == 10 {
            if carry.isEmpty {
                line(UnsafeBufferPointer(start: base + start, count: index - start))
            } else {
                carry.append(contentsOf: UnsafeBufferPointer(start: base + start, count: index - start))
                carry.withUnsafeBufferPointer { line($0) }
                carry.removeAll(keepingCapacity: true)
            }
            start = index + 1
            if finished { return }
        }
        if start < bytes.count { carry.append(contentsOf: UnsafeBufferPointer(start: base + start, count: bytes.count - start)) }
    }

    mutating func finish() -> Toolpath {
        if !carry.isEmpty { carry.withUnsafeBufferPointer { line($0) }; carry = [] }
        closeLayer()
        return Toolpath(points: points, layers: layers, features: features)
    }

    // MARK: - Satır

    private mutating func line(_ text: UnsafeBufferPointer<UInt8>) {
        guard let first = text.first else { return }
        if first == UInt8(ascii: ";") { return comment(text) }
        var cursor = 0
        guard let (letter, number) = Self.word(text, &cursor) else { return }
        switch (letter, Int(number)) {
        case (UInt8(ascii: "G"), 0), (UInt8(ascii: "G"), 1): move(text, cursor, arc: nil)
        case (UInt8(ascii: "G"), 2): move(text, cursor, arc: true)
        case (UInt8(ascii: "G"), 3): move(text, cursor, arc: false)
        case (UInt8(ascii: "G"), 90): absoluteXY = true
        case (UInt8(ascii: "G"), 91): absoluteXY = false
        case (UInt8(ascii: "G"), 92):
            while let (axis, value) = Self.word(text, &cursor) { if axis == UInt8(ascii: "E") { e = value } }
        case (UInt8(ascii: "M"), 82): absoluteE = true
        case (UInt8(ascii: "M"), 83): absoluteE = false
        default: break
        }
    }

    private mutating func comment(_ text: UnsafeBufferPointer<UInt8>) {
        if Self.hasPrefix(text, "; CHANGE_LAYER") {
            closeLayer()
            inLayers = true
            layerStart = points.count
            penDown = false
        } else if let value = Self.value(text, "; Z_HEIGHT:") {
            layerZ = value
        } else if let value = Self.value(text, "; LAYER_HEIGHT:") {
            layerHeight = value
        } else if let value = Self.value(text, "; LINE_WIDTH:") {
            width = UInt8(clamping: Int((value * 100).rounded()))
        } else if Self.hasPrefix(text, "; FEATURE: ") {
            let name = String(decoding: UnsafeBufferPointer(rebasing: text[11...]), as: UTF8.self)
            feature = Toolpath.Feature(studioName: Substring(name.trimmingCharacters(in: .whitespaces)))
        } else if inLayers, Self.hasPrefix(text, "; EXECUTABLE_BLOCK_END") {
            closeLayer()
            inLayers = false
            finished = true
        }
    }

    private mutating func closeLayer() {
        guard inLayers else { return }
        layers.append(Toolpath.Layer(z: layerZ, height: layerHeight, points: layerStart..<points.count))
        inLayers = false
    }

    // MARK: - Hareket

    /// `arc`: `nil` doğru, `true` saat yönü (G2), `false` ters (G3).
    private mutating func move(_ text: UnsafeBufferPointer<UInt8>, _ start: Int, arc: Bool?) {
        var cursor = start
        var nx: Float?, ny: Float?, ne: Float?, i: Float = 0, j: Float = 0
        while let (axis, value) = Self.word(text, &cursor) {
            switch axis {
            case UInt8(ascii: "X"): nx = value
            case UInt8(ascii: "Y"): ny = value
            case UInt8(ascii: "E"): ne = value
            case UInt8(ascii: "I"): i = value
            case UInt8(ascii: "J"): j = value
            default: break
            }
        }
        let tx = nx.map { absoluteXY ? $0 : x + $0 } ?? x
        let ty = ny.map { absoluteXY ? $0 : y + $0 } ?? y
        var extruded: Float = 0
        if let ne {
            extruded = absoluteE ? ne - e : ne
            e = absoluteE ? ne : e + ne
        }
        let moved = tx != x || ty != y
        defer { x = tx; y = ty }
        guard moved else { return }
        guard inLayers, extruded > 0 else { penDown = false; return }
        if !penDown {
            append(x, y, flag: Toolpath.Point.startFlag)
            penDown = true
        }
        if !features.contains(feature) { features.insert(feature) }
        if let clockwise = arc { appendArc(to: tx, ty, center: (x + i, y + j), clockwise: clockwise) } else { append(tx, ty, flag: 0) }
    }

    private mutating func appendArc(to tx: Float, _ ty: Float, center: (Float, Float), clockwise: Bool) {
        let radius = hypot(x - center.0, y - center.1)
        let begin = atan2(y - center.1, x - center.0), end = atan2(ty - center.1, tx - center.0)
        var sweep = end - begin
        if clockwise { if sweep >= 0 { sweep -= 2 * .pi } } else if sweep <= 0 { sweep += 2 * .pi }
        let step = radius > Self.arcTolerance ? 2 * acos(1 - Self.arcTolerance / radius) : .pi
        let count = min(max(Int((abs(sweep) / step).rounded(.up)), 1), 64)
        for index in 1..<count {
            let angle = begin + sweep * Float(index) / Float(count)
            append(center.0 + radius * cos(angle), center.1 + radius * sin(angle), flag: 0)
        }
        append(tx, ty, flag: 0)
    }

    private mutating func append(_ px: Float, _ py: Float, flag: UInt8) {
        points.append(Toolpath.Point(x: Self.fixed(px), y: Self.fixed(py), width: width, feature: feature.rawValue | flag))
    }

    private static func fixed(_ value: Float) -> UInt16 {
        UInt16(clamping: Int(((value - Toolpath.origin) / Toolpath.unit).rounded()))
    }

    // MARK: - Sözcükler

    private static func hasPrefix(_ text: UnsafeBufferPointer<UInt8>, _ prefix: StaticString) -> Bool {
        guard text.count >= prefix.utf8CodeUnitCount else { return false }
        let bytes = prefix.utf8Start
        for index in 0..<prefix.utf8CodeUnitCount where text[index] != bytes[index] { return false }
        return true
    }

    private static func value(_ text: UnsafeBufferPointer<UInt8>, _ prefix: StaticString) -> Float? {
        guard hasPrefix(text, prefix) else { return nil }
        var cursor = prefix.utf8CodeUnitCount
        while cursor < text.count, text[cursor] == 32 { cursor += 1 }
        return number(text, &cursor)
    }

    /// Sıradaki `<harf><sayı>` sözcüğü; yorumda (`;`) ya da satır sonunda `nil`.
    private static func word(_ text: UnsafeBufferPointer<UInt8>, _ cursor: inout Int) -> (UInt8, Float)? {
        while cursor < text.count {
            let byte = text[cursor]
            if byte == UInt8(ascii: ";") { return nil }
            cursor += 1
            let upper = byte & 0xDF
            if upper >= UInt8(ascii: "A"), upper <= UInt8(ascii: "Z") {
                guard let value = number(text, &cursor) else { continue }
                return (upper, value)
            }
        }
        return nil
    }

    private static func number(_ text: UnsafeBufferPointer<UInt8>, _ cursor: inout Int) -> Float? {
        var negative = false, integer: Int64 = 0, fraction: Int64 = 0, scale: Int64 = 1, digits = 0, inFraction = false
        if cursor < text.count, text[cursor] == UInt8(ascii: "-") || text[cursor] == UInt8(ascii: "+") {
            negative = text[cursor] == UInt8(ascii: "-"); cursor += 1
        }
        while cursor < text.count {
            let byte = text[cursor]
            if byte >= 48, byte <= 57 {
                if inFraction { if scale < 1_000_000_000 { fraction = fraction * 10 + Int64(byte - 48); scale *= 10 } }
                else if integer < 1_000_000_000_000 { integer = integer * 10 + Int64(byte - 48) }
                digits += 1
            } else if byte == UInt8(ascii: "."), !inFraction {
                inFraction = true
            } else {
                break
            }
            cursor += 1
        }
        guard digits > 0 else { return nil }
        let value = Double(integer) + Double(fraction) / Double(scale)
        return Float(negative ? -value : value)
    }
}

extension ThreeMF {
    /// Plakanın ekstrüzyon yolları. G-code akış halinde açılır, CRC32'si sonda denetlenir. `progress` 0…1 arası çağrılır;
    /// görev iptal edilirse `CancellationError` atar. Dosya önceden `validate(sliced: true)` ile denetlenmiş olmalıdır.
    public static func toolpath(_ path: String, plate: Int, progress: (@Sendable (Double) -> Void)? = nil) throws -> Toolpath {
        let name = "Metadata/plate_\(plate).gcode"
        let zip: ZipArchive
        do { zip = try ZipArchive(contentsOf: URL(fileURLWithPath: path)) } catch { throw ArchiveError("Dilimlenmiş dosya okunamadı.") }
        guard let size = zip.size(of: name) else { throw ArchiveError("Plaka \(plate) dosyada yok.") }
        var parser = ToolpathParser(expectedBytes: size)
        var read: UInt64 = 0, reported: UInt64 = 0
        let completed: Bool
        do {
            completed = try zip.stream(of: name) { bytes in
                parser.feed(bytes)
                read += UInt64(bytes.count)
                if let progress, read - reported >= 4 << 20 { reported = read; progress(Double(read) / Double(max(size, 1))) }
                return !Task.isCancelled
            }
        } catch {
            throw ArchiveError("Plaka \(plate) G-code'u okunamadı.")
        }
        guard completed else { throw CancellationError() }
        progress?(1)
        return parser.finish()
    }
}
