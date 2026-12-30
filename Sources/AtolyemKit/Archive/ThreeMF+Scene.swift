import Foundation

extension ThreeMF {
    static let maxSceneTriangles = 8_000_000
    static let projectSettingsEntry = "Metadata/project_settings.config"

    // İş kuralı: docs/memory-bank/version-previews.md (Model önizlemesi).
    /// Tablalara yerleşmiş ağlar, diske açılmadan; ağsız dosyada (dışa aktarılan dilimlenmiş dosya) `plates` boş, 8 milyon üçgen üstü reddedilir.
    public static func modelScene(_ path: String) throws -> ModelScene {
        let zip: ZipArchive
        do { zip = try ZipArchive(contentsOf: URL(fileURLWithPath: path)) } catch { throw ArchiveError("3MF açılamadı.") }
        let project = try sceneEntry(zip, projectSettingsEntry, limit: 8 * 1024 * 1024)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let settings = try sceneEntry(zip, modelSettingsEntry, limit: 16 * 1024 * 1024).map(SceneSettings.read)
        let bed = bedSize(project["printable_area"] as? [String])
        let colors = (project["filament_colour"] as? [String] ?? []).map(normalizedColor)
        var meshes = MeshFiles(zip: zip)
        guard let root = try meshes.file("3D/3dmodel.model") else { throw ArchiveError("3MF model dosyası yok.") }
        let layout = PlateLayout(bed: bed, count: settings?.plates.map(\.number).max() ?? 1)

        var parts: [Int: [ModelScene.Part]] = [:]
        var instances: [Int: Int] = [:]
        var triangles = 0
        for item in root.items {
            let instance = instances[item.objectID, default: 0]
            instances[item.objectID] = instance + 1
            var pieces: [MeshPiece] = []
            try meshes.collect("3D/3dmodel.model", item.objectID, transform: item.transform, part: nil, depth: 0, into: &pieces, triangles: &triangles)
            guard !pieces.isEmpty else { continue }
            let object = settings?.objects[item.objectID]
            let plate = settings.map { $0.plate(object: item.objectID, instance: instance) ?? layout.plate(containing: pieces) } ?? 1
            let origin = layout.origin(plate)
            for piece in pieces {
                let part = settings?.parts[PartKey(object: item.objectID, part: piece.part)]
                let slot = [part?.extruder, object?.extruder].compactMap { $0 }.first { $0 > 0 } ?? 1
                let name = part?.name ?? object?.name ?? "Nesne \(item.objectID)"
                let isModelVolume = piece.isModelVolume && (part?.isModelVolume ?? true)
                parts[plate, default: []].append(ModelScene.Part(name: name, slot: slot, vertices: piece.vertices.map { $0 - origin },
                                                                 indices: piece.indices, isModelVolume: isModelVolume))
            }
        }
        if settings == nil, let loose = parts[1] { parts[1] = placeOnBed(loose, bed: bed) }
        return ModelScene(bed: bed, colors: colors, plates: parts.keys.sorted().map { ModelScene.Plate(number: $0, parts: parts[$0] ?? []) })
    }

    static func sceneEntry(_ zip: ZipArchive, _ name: String, limit: UInt64) throws -> Data? {
        do { return try zip.contents(of: name, limit: limit) } catch { throw ArchiveError("3MF'in \(name) girdisi okunamadı.") }
    }

    /// `printable_area` köşeleri (`"256x0"`); okunamazsa A1 tablası.
    static func bedSize(_ points: [String]?) -> SIMD2<Float> {
        let corners = (points ?? []).compactMap { point -> SIMD2<Float>? in
            let values = point.split(separator: "x").compactMap { Float($0) }
            return values.count == 2 ? SIMD2(values[0], values[1]) : nil
        }
        guard let first = corners.first else { return SIMD2(256, 256) }
        let low = corners.reduce(first) { pointwiseMin($0, $1) }, high = corners.reduce(first) { pointwiseMax($0, $1) }
        let size = high - low
        return size.x >= 10 && size.y >= 10 && size.x <= 2000 && size.y <= 2000 ? size : SIMD2(256, 256)
    }

    static func normalizedColor(_ text: String) -> String {
        let hex = text.hasPrefix("#") ? text.dropFirst() : Substring(text)
        guard hex.count == 6 || hex.count == 8, hex.allSatisfy(\.isHexDigit) else { return "" }
        return "#" + hex.prefix(6).uppercased()
    }

    /// Studio'nun düz 3MF'i açarken yaptığı gibi: nesneler tablanın ortasına, en alt nokta tabla yüzeyine.
    static func placeOnBed(_ parts: [ModelScene.Part], bed: SIMD2<Float>) -> [ModelScene.Part] {
        let all = parts.flatMap(\.vertices)
        guard let first = all.first else { return parts }
        let low = all.reduce(first) { pointwiseMin($0, $1) }, high = all.reduce(first) { pointwiseMax($0, $1) }
        let center = (low + high) / 2
        let shift = SIMD3<Float>(bed.x / 2 - center.x, bed.y / 2 - center.y, -low.z)
        return parts.map {
            ModelScene.Part(name: $0.name, slot: $0.slot, vertices: $0.vertices.map { $0 + shift },
                            indices: $0.indices, isModelVolume: $0.isModelVolume)
        }
    }
}

// MARK: - Yerleşim

/// Studio tablaları tek koordinat düzleminde ızgaraya dizer: aralık tabla boyunun 1,2 katı, sütun sayısı ⌈√tabla sayısı⌉.
struct PlateLayout {
    let stride: SIMD2<Float>
    let columns: Int

    init(bed: SIMD2<Float>, count: Int) {
        stride = bed * 6 / 5
        columns = max(1, Int(Double(max(count, 1)).squareRoot().rounded(.up)))
    }

    func origin(_ plate: Int) -> SIMD3<Float> {
        let index = max(plate - 1, 0)
        return SIMD3(Float(index % columns) * stride.x, -Float(index / columns) * stride.y, 0)
    }

    /// `model_settings.config`'te tablası yazılmayan nesne, sınır kutusunun ortasının düştüğü tablaya konur.
    func plate(containing pieces: [MeshPiece]) -> Int {
        let all = pieces.flatMap(\.vertices)
        guard let first = all.first else { return 1 }
        let center = (all.reduce(first) { pointwiseMin($0, $1) } + all.reduce(first) { pointwiseMax($0, $1) }) / 2
        let column = max(0, min(columns - 1, Int((center.x / stride.x).rounded(.down))))
        let row = max(0, Int(((stride.y - center.y) / stride.y).rounded(.down)))
        return row * columns + column + 1
    }
}

// MARK: - Ağ dosyaları

/// 3MF dönüşümü: 12 sayı, satır vektörü düzeni (x' = x·m00 + y·m10 + z·m20 + m30).
struct ModelTransform {
    var m: [Double]

    static let identity = ModelTransform(m: [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])

    init(m: [Double]) { self.m = m }

    init?(_ text: String?, unit: Double) {
        guard let text else { return nil }
        let values = text.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard values.count == 12, values.allSatisfy(\.isFinite) else { return nil }
        m = values
        for index in 9..<12 { m[index] *= unit }
    }

    func apply(_ p: SIMD3<Double>) -> SIMD3<Float> {
        SIMD3(Float(p.x * m[0] + p.y * m[3] + p.z * m[6] + m[9]),
              Float(p.x * m[1] + p.y * m[4] + p.z * m[7] + m[10]),
              Float(p.x * m[2] + p.y * m[5] + p.z * m[8] + m[11]))
    }

    /// Önce `self`, sonra `outer` uygulanır.
    func then(_ outer: ModelTransform) -> ModelTransform {
        let a = m, b = outer.m
        var r = [Double](repeating: 0, count: 12)
        for row in 0..<4 {
            for column in 0..<3 {
                var value = row == 3 ? b[9 + column] : 0
                for k in 0..<3 { value += a[row * 3 + k] * b[k * 3 + column] }
                r[row * 3 + column] = value
            }
        }
        return ModelTransform(m: r)
    }
}

/// Dünya koordinatına taşınmış tek ağ; `part` Studio'nun `<part id>`'si, yani kök nesnenin doğrudan bileşeni.
struct MeshPiece {
    let part: Int
    let vertices: [SIMD3<Float>]
    let indices: [UInt32]
    let isModelVolume: Bool
}

private struct ModelFile {
    struct Component {
        let path: String?
        let objectID: Int
        let transform: ModelTransform
    }

    var meshes: [Int: (vertices: [SIMD3<Double>], indices: [UInt32])] = [:]
    var components: [Int: [Component]] = [:]
    var items: [(objectID: Int, transform: ModelTransform)] = []
    var supportObjects: Set<Int> = []

    init(_ data: Data) throws {
        var unit = 1.0, object: Int?, inBuild = false
        var vertices: [SIMD3<Double>] = [], indices: [UInt32] = []
        try ModelXML.scan(data) { tag in
            if tag.isEnd {
                if tag.is("mesh"), let object { meshes[object] = (vertices, Self.valid(indices, count: vertices.count)) }
                else if tag.is("object") { object = nil }
                else if tag.is("build") { inBuild = false }
                return
            }
            if tag.is("vertex") {
                guard let x = tag.double("x"), let y = tag.double("y"), let z = tag.double("z") else { return }
                vertices.append(SIMD3(x, y, z) * unit)
            } else if tag.is("triangle") {
                guard let a = tag.int("v1"), let b = tag.int("v2"), let c = tag.int("v3"), a >= 0, b >= 0, c >= 0 else { return }
                indices += [UInt32(a), UInt32(b), UInt32(c)]
            } else if tag.is("object") {
                object = tag.int("id")
                if let object, let type = tag.string("type"), type == "support" || type == "solidsupport" {
                    supportObjects.insert(object)
                }
            } else if tag.is("mesh") {
                vertices = []; indices = []
            } else if tag.is("component"), let object, let id = tag.int("objectid") {
                let path = tag.string("path").map { $0.hasPrefix("/") ? String($0.dropFirst()) : $0 }
                components[object, default: []].append(Component(path: path, objectID: id,
                                                                 transform: ModelTransform(tag.string("transform"), unit: unit) ?? .identity))
            } else if tag.is("build") {
                inBuild = true
            } else if tag.is("item"), inBuild, let id = tag.int("objectid") {
                items.append((id, ModelTransform(tag.string("transform"), unit: unit) ?? .identity))
            } else if tag.is("model") {
                unit = Self.scale(tag.string("unit"))
            }
        }
    }

    private static func valid(_ indices: [UInt32], count: Int) -> [UInt32] {
        guard indices.contains(where: { $0 >= count }) else { return indices }
        var kept: [UInt32] = []
        for start in Swift.stride(from: 0, to: indices.count - 2, by: 3) where indices[start..<start + 3].allSatisfy({ $0 < count }) {
            kept += indices[start..<start + 3]
        }
        return kept
    }

    private static func scale(_ unit: String?) -> Double {
        switch unit {
        case "micron": 0.001
        case "centimeter": 10
        case "inch": 25.4
        case "foot": 304.8
        case "meter": 1000
        default: 1
        }
    }
}

private struct MeshFiles {
    let zip: ZipArchive
    private var cache: [String: ModelFile?] = [:]

    init(zip: ZipArchive) { self.zip = zip }

    mutating func file(_ path: String) throws -> ModelFile? {
        if let cached = cache[path] { return cached }
        let file = try ThreeMF.sceneEntry(zip, path, limit: 1024 * 1024 * 1024).map(ModelFile.init)
        cache[path] = file
        return file
    }

    mutating func collect(_ path: String, _ objectID: Int, transform: ModelTransform, part: Int?, depth: Int, isModelVolume: Bool = true,
                          into pieces: inout [MeshPiece], triangles: inout Int) throws {
        guard depth < 16, let file = try file(path) else { return }
        let isModelVolume = isModelVolume && !file.supportObjects.contains(objectID)
        if let mesh = file.meshes[objectID] {
            triangles += mesh.indices.count / 3
            guard triangles <= ThreeMF.maxSceneTriangles else { throw ArchiveError("Model önizleme için çok büyük (8 milyon üçgenden fazla).") }
            pieces.append(MeshPiece(part: part ?? objectID, vertices: mesh.vertices.map(transform.apply), indices: mesh.indices,
                                    isModelVolume: isModelVolume))
        }
        for component in file.components[objectID] ?? [] {
            try collect(component.path ?? path, component.objectID, transform: component.transform.then(transform), part: part ?? component.objectID,
                        depth: depth + 1, isModelVolume: isModelVolume, into: &pieces, triangles: &triangles)
        }
    }
}

// MARK: - Studio ayarları

private struct PartKey: Hashable {
    let object: Int
    let part: Int
}

/// `model_settings.config`: nesne ve parça adları, filament yuvaları (`extruder`) ve tablaların nesne örnekleri.
private final class SceneSettings: NSObject, XMLParserDelegate {
    struct Entry {
        var name: String?
        var extruder: Int?
        var isModelVolume = true
    }

    private(set) var objects: [Int: Entry] = [:]
    private(set) var parts: [PartKey: Entry] = [:]
    private(set) var plates: [(number: Int, instances: Set<[Int]>)] = []
    private var stack: [String] = []
    private var object: (id: Int, entry: Entry)?
    private var part: (id: Int, entry: Entry)?
    private var plate: (number: Int?, instances: Set<[Int]>)?
    private var instance: (object: Int?, index: Int?)?

    static func read(_ data: Data) -> SceneSettings {
        let reader = SceneSettings(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader
    }

    func plate(object: Int, instance: Int) -> Int? { plates.first { $0.instances.contains([object, instance]) }?.number }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        defer { stack.append(element) }
        switch (stack.last, element) {
        case ("config", "object"): object = attributes["id"].flatMap(Int.init).map { ($0, Entry()) }
        case ("object", "part"):
            part = attributes["id"].flatMap(Int.init).map {
                ($0, Entry(isModelVolume: attributes["subtype"].map { $0 == "normal_part" } ?? true))
            }
        case ("object", "metadata"): Self.apply(attributes, to: &object)
        case ("part", "metadata"): Self.apply(attributes, to: &part)
        case ("config", "plate"): plate = (nil, [])
        case ("plate", "metadata") where attributes["key"] == "plater_id": plate?.number = attributes["value"].flatMap(Int.init)
        case ("plate", "model_instance"): instance = (nil, nil)
        case ("model_instance", "metadata"):
            let value = attributes["value"].flatMap(Int.init)
            if attributes["key"] == "object_id" { instance?.object = value }
            if attributes["key"] == "instance_id" { instance?.index = value }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        stack.removeLast()
        switch (stack.last, element) {
        case ("object", "part"):
            if let part, let object { parts[PartKey(object: object.id, part: part.id)] = part.entry }
            part = nil
        case ("config", "object"):
            if let object { objects[object.id] = object.entry }
            object = nil
        case ("plate", "model_instance"):
            if let id = instance?.object { plate?.instances.insert([id, instance?.index ?? 0]) }
            instance = nil
        case ("config", "plate"):
            if let plate, let number = plate.number, number > 0 { plates.append((number, plate.instances)) }
            plate = nil
        default: break
        }
    }

    private static func apply(_ attributes: [String: String], to target: inout (id: Int, entry: Entry)?) {
        guard let value = attributes["value"] else { return }
        switch attributes["key"] {
        case "name": target?.entry.name = value.isEmpty ? nil : ArchiveFiles.prefix(value, 200)
        case "extruder": target?.entry.extruder = Int(value)
        default: break
        }
    }
}
