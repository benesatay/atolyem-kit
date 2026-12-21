import Foundation

/// Studio anahtar adıyla verilen ayarlar; katmanı çağıran seçer: işlem profili, yuvanın filament profili, nesne ya da nesnenin
/// yükseklik aralığı.
public struct StudioOverrides: Codable, Equatable, Sendable {
    public struct Slot: Codable, Equatable, Sendable {
        public let slot: Int
        public let values: [String: String]
        public init(slot: Int, values: [String: String]) { self.slot = slot; self.values = values }
    }

    /// `object` kaynağın `model_settings.config`'indeki nesne kimliğidir.
    public struct Object: Codable, Equatable, Sendable {
        public let object: Int
        public let values: [String: String]
        public init(object: Int, values: [String: String]) { self.object = object; self.values = values }
    }

    public struct HeightRange: Codable, Equatable, Sendable {
        public let object: Int
        public let minZ: Double
        public let maxZ: Double
        public let values: [String: String]
        public init(object: Int, minZ: Double, maxZ: Double, values: [String: String]) {
            self.object = object; self.minZ = minZ; self.maxZ = maxZ; self.values = values
        }
    }

    public static let maxValueLength = 256
    /// A1'in yapı yüksekliği (mm).
    public static let maxHeight = 256.0

    public var process: [String: String]
    public var filaments: [Slot]
    public var objects: [Object]
    public var heightRanges: [HeightRange]

    public init(process: [String: String] = [:], filaments: [Slot] = [], objects: [Object] = [], heightRanges: [HeightRange] = []) {
        self.process = process; self.filaments = filaments; self.objects = objects; self.heightRanges = heightRanges
    }

    public var isEmpty: Bool { process.isEmpty && filaments.isEmpty && objects.isEmpty && heightRanges.isEmpty }
    /// Nesne ve aralık ayarları Studio'ya kaynağın değiştirilmiş kopyasıyla gider.
    public var editsModel: Bool { !objects.isEmpty || !heightRanges.isEmpty }
    public var count: Int {
        let filamentValues: Int = filaments.reduce(0) { $0 + $1.values.count }
        let objectValues: Int = objects.reduce(0) { $0 + $1.values.count }
        return process.count + filamentValues + objectValues + heightRanges.count
    }

    /// Dilim sonrası betik çalıştıran (`post_process`), ham G-code taşıyan, profil kimliğini ya da yuva eşleşmesini değiştiren
    /// anahtarlar; dilim sonrası profil ve makara denetimleri bu kimliklere dayanır.
    public static let forbiddenKeys: Set<String> = [
        "post_process", "filename_format", "name", "from", "inherits", "include", "type", "setting_id", "instantiation", "version",
        "filament_type", "filament_id", "filament_vendor", "extruder", "different_settings_to_system", "printer_model", "printer_variant",
    ]

    public static func isForbidden(_ key: String) -> Bool {
        forbiddenKeys.contains(key) || key.hasSuffix("_gcode") || key.hasSuffix("_settings_id") || key.hasPrefix("compatible_")
    }

    /// `processKeys` kaynağın `project_settings.config`'i ile sistem işlem profilinin, `machineKeys` A1 makine profilinin,
    /// `filamentKeys` her yuvanın çözülmüş filament profilinin anahtarlarıdır.
    public func validate(processKeys: Set<String>, machineKeys: Set<String>, filamentKeys: [Int: Set<String>], objectIDs: Set<Int>) throws {
        let allFilament = filamentKeys.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let processOnly = processKeys.subtracting(machineKeys).subtracting(allFilament)
        func checkProcess(_ values: [String: String], _ place: String) throws {
            for (key, value) in values.sorted(by: { $0.key < $1.key }) {
                try Self.check(key, value)
                guard !processOnly.contains(key) else { continue }
                if allFilament.contains(key) { throw ArchiveError("`\(key)` filament ayarı; `filament` altında yuvaya verin (\(place)).") }
                if machineKeys.contains(key) { throw ArchiveError("`\(key)` yazıcı (makine) ayarı; değiştirilemez (\(place)).") }
                throw ArchiveError("`\(key)` Studio işlem ayarı değil (\(place)).")
            }
        }
        try checkProcess(process, "process")
        guard Set(filaments.map(\.slot)).count == filaments.count else { throw ArchiveError("Aynı yuva `filament` altında birden çok kez verildi.") }
        for entry in filaments {
            guard let keys = filamentKeys[entry.slot] else { throw ArchiveError("Kaynakta yuva \(entry.slot) yok.") }
            for (key, value) in entry.values.sorted(by: { $0.key < $1.key }) {
                try Self.check(key, value)
                guard keys.contains(key) else { throw ArchiveError("`\(key)` yuva \(entry.slot)'in filament profilinde yok.") }
            }
        }
        guard Set(objects.map(\.object)).count == objects.count else { throw ArchiveError("Aynı nesne `objects` altında birden çok kez verildi.") }
        for entry in objects {
            guard objectIDs.contains(entry.object) else { throw ArchiveError("Kaynakta \(entry.object) kimlikli nesne yok.") }
            try checkProcess(entry.values, "nesne \(entry.object)")
        }
        for range in heightRanges {
            guard objectIDs.contains(range.object) else { throw ArchiveError("Kaynakta \(range.object) kimlikli nesne yok.") }
            guard range.minZ >= 0, range.minZ < range.maxZ, range.maxZ <= Self.maxHeight else {
                throw ArchiveError("Yükseklik aralığı 0–\(Int(Self.maxHeight)) mm içinde ve alt sınır üstten küçük olmalı.")
            }
            guard !range.values.isEmpty else { throw ArchiveError("Yükseklik aralığında ayar yok.") }
            try checkProcess(range.values, "nesne \(range.object) \(range.minZ)–\(range.maxZ) mm")
        }
        for (object, ranges) in Dictionary(grouping: heightRanges, by: \.object) {
            let sorted = ranges.sorted { $0.minZ < $1.minZ }
            for (lower, upper) in zip(sorted, sorted.dropFirst()) where upper.minZ < lower.maxZ {
                throw ArchiveError("Nesne \(object) için yükseklik aralıkları çakışıyor.")
            }
        }
    }

    /// Dosyalara bakmadan denetlenebilen kısım; reçete Studio'ya gitmeden önce de çağrılır.
    public func validateValues() throws {
        let all = [process] + filaments.map(\.values) + objects.map(\.values) + heightRanges.map(\.values)
        for values in all { for (key, value) in values { try Self.check(key, value) } }
    }

    static func check(_ key: String, _ value: String) throws {
        guard !key.isEmpty, key.count <= 64, key.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }) else {
            throw ArchiveError("Geçersiz ayar adı: \(key)")
        }
        guard !isForbidden(key) else { throw ArchiveError("`\(key)` ayarı değiştirilemez.") }
        guard !value.isEmpty, value.count <= maxValueLength, value.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else {
            throw ArchiveError("`\(key)` değeri boş, çok uzun ya da kontrol karakterli.")
        }
        if key == "layer_height" {
            guard let height = Double(value), SliceSettings.layerHeights.contains(height) else {
                throw ArchiveError("Katman yüksekliği 0,4 mm uç için 0,08–0,28 mm arasında olmalı (\(value)).")
            }
        }
    }

    /// Profilde liste olan anahtara tek değer verilince profilin uzunluğunda çoğaltılır; aynı uzunlukta virgüllü değer bölünür.
    public static func value(_ value: String, like existing: Any?) -> Any {
        guard let list = existing as? [Any], !list.isEmpty else { return value }
        let parts = value.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.count == list.count && parts.count > 1 ? parts : Array(repeating: value, count: list.count)
    }

    public static func applied(_ values: [String: String], to json: [String: Any]) -> [String: Any] {
        var json = json
        for (key, value) in values { json[key] = Self.value(value, like: json[key]) }
        return json
    }

    /// Profil adı ve kimliği değişmez; dilim sonrası profil denetimi aynı kalır.
    public static func filamentProfile(_ data: Data, values: [String: String]) throws -> Data {
        guard !values.isEmpty else { return data }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ArchiveError("Filament profili okunamadı.") }
        return try JSONSerialization.data(withJSONObject: applied(values, to: json), options: [.sortedKeys, .prettyPrinted])
    }
}
