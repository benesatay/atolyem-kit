import Foundation
import Compression

/// ZIP merkez dizinini okur; girdileri bellekte parça parça açıp CRC32 ile doğrular, diske yazmaz.
/// Kayıt düzeni PKWARE APPNOTE'tur; EOCD arama, ZIP64 ve başa eklenmiş veri payı CPython `zipfile` ile aynıdır.
struct ZipArchive {
    enum Failure: Error {
        /// Merkez dizin okunamadı: ZIP değil ya da bozuk.
        case invalid
        /// Bir girdinin başlığı, sınırı, açılımı ya da CRC'si tutmuyor.
        case corrupt
    }

    struct Entry {
        /// Merkez dizindeki ad; yerel başlıktaki adla karşılaştırılır.
        var originalName: String
        /// İlk NUL karakterinde kesilmiş ad.
        var name: String
        var flags: UInt16
        var method: UInt16
        var crc: UInt32
        var compressedSize: UInt64
        var size: UInt64
        var externalAttributes: UInt32
        var headerOffset: UInt64
        /// Sonraki girdinin başı ya da merkez dizin; girdi verisi bunu aşamaz.
        var endOffset: UInt64 = 0

        var isEncrypted: Bool { flags & 1 != 0 }
        var isSymlink: Bool { (externalAttributes >> 16) & 0o170000 == 0o120000 }
    }

    let entries: [Entry]
    private let data: Data

    init(contentsOf url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        entries = try Self.readDirectory(data)
    }

    // MARK: - Merkez dizin

    private static func readDirectory(_ data: Data) throws -> [Entry] {
        guard let end = findEnd(data) else { throw Failure.invalid }
        var size = UInt64(data.u32(end + 12) ?? 0), offset = UInt64(data.u32(end + 16) ?? 0)
        var concat = Int64(end) - Int64(size) - Int64(offset)
        if end >= 20, data.u32(end - 20) == 0x0706_4b50 {
            let locator = end - 20
            guard data.u32(locator + 4) == 0, (data.u32(locator + 16) ?? 0) <= 1 else { throw Failure.invalid }
            if locator >= 56, data.u32(locator - 56) == 0x0606_4b50, let size64 = data.u64(locator - 56 + 40), let offset64 = data.u64(locator - 56 + 48) {
                guard size64 <= UInt64(data.count), offset64 <= UInt64(data.count) else { throw Failure.invalid }
                size = size64
                offset = offset64
                concat = Int64(end) - Int64(size) - Int64(offset) - 56 - 20
            }
        }
        let start = Int64(offset) + concat
        guard start >= 0, UInt64(start) + size <= UInt64(data.count) else { throw Failure.invalid }
        var entries: [Entry] = []
        var cursor = Int(start)
        let limit = Int(start) + Int(size)
        while cursor < limit {
            guard entries.count < ThreeMF.maxEntries else { throw Failure.invalid }
            guard cursor + 46 <= limit, data.u32(cursor) == 0x0201_4b50,
                  let flags = data.u16(cursor + 8), let method = data.u16(cursor + 10), let crc = data.u32(cursor + 16),
                  let compressed = data.u32(cursor + 20), let size = data.u32(cursor + 24),
                  let nameLength = data.u16(cursor + 28), let extraLength = data.u16(cursor + 30), let commentLength = data.u16(cursor + 32),
                  let external = data.u32(cursor + 38), let header = data.u32(cursor + 42),
                  let version = data.u16(cursor + 6) else { throw Failure.invalid }
            // zipfile 6.3'ten yeni çıkarma sürümünü açmaz.
            guard version & 0xff <= 63 else { throw Failure.invalid }
            let nameStart = cursor + 46, extraStart = nameStart + Int(nameLength)
            let next = extraStart + Int(extraLength) + Int(commentLength)
            guard next <= limit, let original = decodeName(data[nameStart..<extraStart], flags: flags) else { throw Failure.invalid }
            let name = original.firstIndex(of: "\0").map { String(original[..<$0]) } ?? original
            var entry = Entry(originalName: original, name: name, flags: flags, method: method, crc: crc, compressedSize: UInt64(compressed),
                              size: UInt64(size), externalAttributes: external, headerOffset: UInt64(header))
            try readZip64(&entry, data[extraStart..<(extraStart + Int(extraLength))])
            // ZIP64 değerleri 64 bittir; dosyadan büyük konum ya da sıkıştırılmış boyut aşağıdaki dönüşümlerde taşardı.
            guard entry.headerOffset <= UInt64(data.count), entry.compressedSize <= UInt64(data.count) else { throw Failure.invalid }
            let shifted = Int64(entry.headerOffset) + concat
            guard shifted >= 0 else { throw Failure.invalid }
            entry.headerOffset = UInt64(shifted)
            entries.append(entry)
            cursor = next
        }
        var endOffset = UInt64(start)
        for index in entries.indices.sorted(by: { entries[$0].headerOffset > entries[$1].headerOffset }) {
            entries[index].endOffset = endOffset
            endOffset = entries[index].headerOffset
        }
        return entries
    }

    /// Yorumsuz EOCD sondadır; değilse son 64 KB içinde son imza aranır.
    private static func findEnd(_ data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let last = data.count - 22
        if data.u32(last) == 0x0605_4b50, data.u16(last + 20) == 0 { return last }
        let floor = max(data.count - 65535 - 22, 0)
        var index = last
        while index >= floor {
            if data.u32(index) == 0x0605_4b50 { return index }
            index -= 1
        }
        return nil
    }

    private static func readZip64(_ entry: inout Entry, _ extra: Data) throws {
        var cursor = extra.startIndex
        while extra.endIndex - cursor >= 4 {
            guard let type = extra.u16(cursor), let length = extra.u16(cursor + 2) else { throw Failure.invalid }
            let body = cursor + 4
            guard body + Int(length) <= extra.endIndex else { throw Failure.invalid }
            if type == 0x0001 {
                var field = body
                func take() throws -> UInt64 {
                    guard field + 8 <= body + Int(length), let value = extra.u64(field) else { throw Failure.invalid }
                    field += 8
                    return value
                }
                if entry.size == 0xFFFF_FFFF { entry.size = try take() }
                if entry.compressedSize == 0xFFFF_FFFF { entry.compressedSize = try take() }
                if entry.headerOffset == 0xFFFF_FFFF { entry.headerOffset = try take() }
            }
            cursor = body + Int(length)
        }
    }

    /// Bayrak 11 UTF-8 der; yoksa ad CP437'dir.
    private static func decodeName(_ bytes: Data, flags: UInt16) -> String? {
        if flags & 0x800 != 0 { return String(data: bytes, encoding: .utf8) }
        let cp437 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue))
        return String(data: bytes, encoding: String.Encoding(rawValue: cp437))
    }

    // MARK: - Bütünlük

    /// Her girdiyi sırayla açıp CRC32'yi karşılaştırır; ilk bozuk girdide durur.
    func verify() throws {
        for entry in entries { try verify(entry) }
    }

    private func verify(_ entry: Entry) throws {
        var crc = CRC32()
        try read(entry) { crc.update($0) }
        guard crc.value == entry.crc else { throw Failure.corrupt }
    }

    /// Adı verilen girdiyi belleğe açar ve CRC32'sini denetler; `limit`ten büyük girdi okunmaz.
    func contents(of name: String, limit: UInt64) throws -> Data? {
        guard let entry = entries.first(where: { $0.name == name }) else { return nil }
        guard entry.size <= limit else { throw Failure.corrupt }
        var out = Data(), crc = CRC32()
        try read(entry) { bytes in
            crc.update(bytes)
            out.append(contentsOf: bytes)
        }
        guard crc.value == entry.crc else { throw Failure.corrupt }
        return out
    }

    /// Girdinin ilk `length` baytı; girdinin tamamı açılıp CRC32'si denetlenir, yalnız baş kısım bellekte tutulur.
    func prefix(of name: String, length: Int) throws -> Data? {
        guard let entry = entries.first(where: { $0.name == name }) else { return nil }
        var out = Data(), crc = CRC32()
        try read(entry) { bytes in
            crc.update(bytes)
            if out.count < length { out.append(contentsOf: bytes.prefix(length - out.count)) }
        }
        guard crc.value == entry.crc else { throw Failure.corrupt }
        return out
    }

    /// Adı verilen girdiyi parça parça `sink`'e verir, belleğe toplamaz; CRC32 sonda denetlenir, tutmazsa `corrupt` atar.
    /// `sink` `false` dönerse okuma durur ve `false` döner.
    @discardableResult
    func stream(of name: String, into sink: (UnsafeRawBufferPointer) -> Bool) throws -> Bool {
        guard let entry = entries.first(where: { $0.name == name }) else { throw Failure.invalid }
        var crc = CRC32(), stopped = false
        try read(entry) { bytes in
            guard !stopped else { return }
            crc.update(bytes)
            if !sink(bytes) { stopped = true }
        }
        if stopped { return false }
        guard crc.value == entry.crc else { throw Failure.corrupt }
        return true
    }

    /// Girdinin açılmış boyutu; yoksa `nil`.
    func size(of name: String) -> UInt64? { entries.first { $0.name == name }?.size }

    private func read(_ entry: Entry, into sink: (UnsafeRawBufferPointer) -> Void) throws {
        let header = Int(entry.headerOffset)
        guard header + 30 <= data.count, data.u32(header) == 0x0403_4b50,
              let flags = data.u16(header + 6), let nameLength = data.u16(header + 26), let extraLength = data.u16(header + 28),
              header + 30 + Int(nameLength) <= data.count else { throw Failure.corrupt }
        guard entry.flags & 0x60 == 0 else { throw Failure.invalid }
        let local = Self.decodeName(data[(header + 30)..<(header + 30 + Int(nameLength))], flags: flags)
        guard local == entry.originalName else { throw Failure.corrupt }
        let start = UInt64(header + 30) + UInt64(nameLength) + UInt64(extraLength)
        guard start + entry.compressedSize <= entry.endOffset, start + entry.compressedSize <= UInt64(data.count) else {
            throw Failure.corrupt
        }
        let body = data[Int(start)..<Int(start + entry.compressedSize)]
        switch entry.method {
        case 0:
            guard entry.compressedSize == entry.size else { throw Failure.corrupt }
            body.withUnsafeBytes(sink)
        case 8:
            guard try inflate(body, limit: entry.size, into: sink) == entry.size else { throw Failure.corrupt }
        default:
            throw Failure.invalid
        }
    }

    /// Ham DEFLATE akışını parça parça açar; `limit`ten fazla çıktı bozuk sayılır, bellekte tutulmaz.
    private func inflate(_ input: Data, limit: UInt64, into sink: (UnsafeRawBufferPointer) -> Void) throws -> UInt64 {
        let capacity = 1 << 16
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { output.deallocate() }
        let streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPointer.deallocate() }
        guard compression_stream_init(streamPointer, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw Failure.invalid
        }
        defer { compression_stream_destroy(streamPointer) }
        var produced: UInt64 = 0
        try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            streamPointer.pointee.src_ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) ?? UnsafePointer(output)
            streamPointer.pointee.src_size = raw.count
            while true {
                streamPointer.pointee.dst_ptr = output
                streamPointer.pointee.dst_size = capacity
                let status = compression_stream_process(streamPointer, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let count = capacity - streamPointer.pointee.dst_size
                produced += UInt64(count)
                guard status != COMPRESSION_STATUS_ERROR, produced <= limit else { throw Failure.corrupt }
                sink(UnsafeRawBufferPointer(start: output, count: count))
                if status == COMPRESSION_STATUS_END { return }
                if count == 0 && streamPointer.pointee.src_size == 0 { throw Failure.corrupt }
            }
        }
        return produced
    }
}

/// IEEE 802.3 CRC32 (ZIP'in kullandığı).
struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 != 0 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }
    private var state: UInt32 = 0xFFFF_FFFF

    var value: UInt32 { state ^ 0xFFFF_FFFF }

    mutating func update(_ data: Data) {
        data.withUnsafeBytes { update($0) }
    }

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        var crc = state
        Self.table.withUnsafeBufferPointer { table in
            for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8) }
        }
        state = crc
    }
}

private extension Data {
    func u16(_ offset: Int) -> UInt16? {
        guard offset >= startIndex, offset + 2 <= endIndex else { return nil }
        return UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    func u32(_ offset: Int) -> UInt32? {
        guard let low = u16(offset), let high = u16(offset + 2) else { return nil }
        return UInt32(low) | UInt32(high) << 16
    }

    func u64(_ offset: Int) -> UInt64? {
        guard let low = u32(offset), let high = u32(offset + 4) else { return nil }
        return UInt64(low) | UInt64(high) << 32
    }
}
