import Foundation

extension ThreeMF {
    public static func sliceMetadata(_ path: String) throws -> Data {
        guard let data = try ZipArchive(contentsOf: URL(fileURLWithPath: path)).contents(of: "Metadata/slice_info.config", limit: 1024 * 1024) else {
            throw ArchiveError("Dilimlenmiş dosyada yazıcı metaverisi eksik.")
        }
        return data
    }

    public static func printerModels(_ path: String) throws -> [Int: String] {
        let reader = PrinterModelMetadata()
        let parser = XMLParser(data: try sliceMetadata(path))
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), !reader.invalid,
              Set(reader.models.keys) == Set(try plates(path).map(\.number)) else {
            throw ArchiveError("Plakaların yazıcı model kimlikleri doğrulanamadı.")
        }
        return reader.models
    }

    public static func validateA1Printer(_ path: String) throws {
        let models = try printerModels(path)
        guard !models.isEmpty, models.values.allSatisfy({ $0 == "N2S" }) else {
            throw ArchiveError("Dilimlenmiş dosyanın A1 model kimliği eksik veya farklı; yeniden hazırlayın.")
        }
    }
}
