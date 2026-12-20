import XCTest
@testable import AtolyemKit

/// ZIP64 alanları 64 bit boyut ve konum taşır; dışarıdan gelen 3MF'te bu değerler uç değerlerle sahte olabilir.
/// Arşivler testte üretilir: tek girdili, tek baytlık bir ZIP ve üzerine yazılan merkez dizin alanları.
final class ZipArchiveTests: XCTestCase {
    private struct Central {
        var name = "3D/3dmodel.model"
        var compressedSize: UInt32 = 1
        var size: UInt32 = 1
        var headerOffset: UInt32 = 0
        var zip64: [UInt64] = []
    }

    private func archive(_ entries: [Central], directory64: (size: UInt64, offset: UInt64)? = nil) -> Data {
        var data = Data()
        func u16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func u64(_ value: UInt64) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let body = Data("x".utf8)
        var crc = CRC32()
        crc.update(body)
        let first = Data(entries[0].name.utf8)
        u32(0x0403_4b50); u16(20); u16(0); u16(0); u16(0); u16(0); u32(crc.value); u32(1); u32(1); u16(UInt16(first.count)); u16(0)
        data.append(first); data.append(body)
        let start = data.count
        for entry in entries {
            let name = Data(entry.name.utf8)
            let extra = entry.zip64.isEmpty ? 0 : 4 + 8 * entry.zip64.count
            u32(0x0201_4b50); u16(45); u16(45); u16(0); u16(0); u16(0); u16(0); u32(crc.value)
            u32(entry.compressedSize); u32(entry.size); u16(UInt16(name.count)); u16(UInt16(extra)); u16(0); u16(0); u16(0); u32(0)
            u32(entry.headerOffset); data.append(name)
            if !entry.zip64.isEmpty {
                u16(1); u16(UInt16(8 * entry.zip64.count))
                entry.zip64.forEach(u64)
            }
        }
        let size = data.count - start
        if let directory64 {
            let record = data.count
            u32(0x0606_4b50); u64(44); u16(45); u16(45); u32(0); u32(0); u64(UInt64(entries.count)); u64(UInt64(entries.count))
            u64(directory64.size); u64(directory64.offset)
            u32(0x0706_4b50); u32(0); u64(UInt64(record)); u32(1)
        }
        u32(0x0605_4b50); u16(0); u16(0); u16(UInt16(entries.count)); u16(UInt16(entries.count)); u32(UInt32(size)); u32(UInt32(start)); u16(0)
        return data
    }

    private func assertInvalid(_ data: Data, line: UInt = #line) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("crafted.3mf").path
        try data.write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try ThreeMF.validate(path), line: line)
    }

    func testBuilderProducesAValidArchive() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("plain.3mf").path
        try archive([Central()]).write(to: URL(fileURLWithPath: path))
        XCTAssertNoThrow(try ThreeMF.validate(path))
    }

    func testOversizedZip64HeaderOffsetIsRejected() throws {
        try assertInvalid(archive([Central(headerOffset: 0xFFFF_FFFF, zip64: [UInt64.max])]))
    }

    func testOversizedZip64CompressedSizeIsRejected() throws {
        try assertInvalid(archive([Central(compressedSize: 0xFFFF_FFFF, zip64: [UInt64.max])]))
    }

    func testExpandedSizeSumCannotOverflow() throws {
        try assertInvalid(archive([Central(), Central(name: "Metadata/a", size: 0xFFFF_FFFF, zip64: [UInt64.max])]))
    }

    func testOversizedZip64DirectoryIsRejected() throws {
        try assertInvalid(archive([Central()], directory64: (size: UInt64.max, offset: 0)))
        try assertInvalid(archive([Central()], directory64: (size: 0, offset: UInt64.max)))
    }
}
