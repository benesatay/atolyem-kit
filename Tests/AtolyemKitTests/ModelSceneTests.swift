import XCTest
@testable import AtolyemKit

/// Studio proje 3MF'i düzeni: kök `3dmodel.model` nesneleri `3D/Objects/*.model` ağlarına bileşenle bağlanır,
/// tablalar `model_settings.config`'teki `model_instance`'lardan, renkler `project_settings.config`'ten okunur.
final class ModelSceneTests: XCTestCase {
    private static let triangle = """
    <mesh><vertices><vertex x="0" y="0" z="0"/><vertex x="10" y="0" z="0"/><vertex x="0" y="5" z="2"/></vertices>\
    <triangles><triangle v1="0" v2="1" v3="2"/></triangles></mesh>
    """

    private static let root = """
    <?xml version="1.0"?><!-- <item objectid="9"/> --><model unit="millimeter" xmlns:p="x"><resources>\
    <object id="2" type="model"><components><component p:path="/3D/Objects/object_1.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0"/>\
    </components></object>\
    <object id="4" type="model"><components>\
    <component p:path="/3D/Objects/object_1.model" objectid="1" transform="0 1 0 -1 0 0 0 0 1 5 0 0"/>\
    <component p:path="/3D/Objects/object_1.model" objectid="7" transform="1 0 0 0 1 0 0 0 1 0 0 3"/>\
    </components></object></resources>\
    <build><item objectid="2" transform="1 0 0 0 1 0 0 0 1 100 90 0"/><item objectid="4" transform="1 0 0 0 1 0 0 0 1 20 30 0"/>\
    <item objectid="2" printable="0" transform="1 0 0 0 1 0 0 0 1 290 60 0"/></build></model>
    """

    private func project(plates: String, root: String = ModelSceneTests.root) throws -> String {
        let objects = """
        <model unit="millimeter"><resources>\
        <object id="1" type="model">\(Self.triangle)</object>\
        <object id="7" type="model"><mesh><vertices><vertex x="0" y="0" z="0"/><vertex x="1e1" y="0" z="0"/>\
        <vertex x="0" y="10" z="0"/></vertices><triangles><triangle v1="0" v2="1" v3="2"/><triangle v1="0" v2="1" v3="9"/></triangles>\
        </mesh></object></resources></model>
        """
        let settings = """
        <config><object id="2"><metadata key="name" value="govde"/><metadata key="extruder" value="2"/>\
        <part id="1"><metadata key="name" value="govde parca"/></part></object>\
        <object id="4"><metadata key="name" value="kapak"/><metadata key="extruder" value="0"/>\
        <part id="1"><metadata key="name" value="alt"/></part><part id="7" subtype="support_enforcer"><metadata key="name" value="ust"/>\
        <metadata key="extruder" value="2"/></part></object>\(plates)</config>
        """
        let project = try JSONSerialization.data(withJSONObject: ["printable_area": ["0x0", "200x0", "200x180", "0x180"],
                                                                  "filament_colour": ["#ff0000", "#00AE42"]])
        return try Fixture.zip(data: ["3D/3dmodel.model": Data(root.utf8), "3D/Objects/object_1.model": Data(objects.utf8),
                                      "Metadata/model_settings.config": Data(settings.utf8), "Metadata/project_settings.config": project],
                               suffix: ".3mf")
    }

    private func plate(_ number: Int, _ instances: [(object: Int, instance: Int)]) -> String {
        let items = instances.map {
            "<model_instance><metadata key=\"object_id\" value=\"\($0.object)\"/><metadata key=\"instance_id\" value=\"\($0.instance)\"/></model_instance>"
        }
        return "<plate><metadata key=\"plater_id\" value=\"\(number)\"/>\(items.joined())</plate>"
    }

    func testPartsArePlacedOnTheirPlatesWithFilamentSlots() throws {
        let scene = try ThreeMF.modelScene(try project(plates: plate(1, [(2, 0), (4, 0)]) + plate(2, [(2, 1)])))
        XCTAssertEqual(scene.bed, SIMD2(200, 180))
        XCTAssertEqual(scene.colors, ["#FF0000", "#00AE42"])
        XCTAssertEqual(scene.plates.map(\.number), [1, 2])

        let first = scene.plates[0].parts
        XCTAssertEqual(first.map(\.name), ["govde parca", "alt", "ust"])
        XCTAssertEqual(first.map(\.slot), [2, 1, 2])
        XCTAssertEqual(first.map(\.isModelVolume), [true, true, false])
        XCTAssertEqual(first[0].vertices, [SIMD3(100, 90, 0), SIMD3(110, 90, 0), SIMD3(100, 95, 2)])
        XCTAssertEqual(first[1].vertices, [SIMD3(25, 30, 0), SIMD3(25, 40, 0), SIMD3(20, 30, 2)], "bileşen dönüşümü öğeninkinden önce")
        XCTAssertEqual(first[2].vertices[1], SIMD3(30, 30, 3))
        XCTAssertEqual(first[2].indices, [0, 1, 2], "köşe sayısını aşan üçgen atlanır")
        XCTAssertEqual(scene.color(slot: first[0].slot), "#00AE42")

        let second = scene.plates[1].parts
        XCTAssertEqual(second.map(\.name), ["govde parca"])
        XCTAssertEqual(second[0].vertices[0], SIMD3(50, 60, 0), "ikinci tabla 240 mm sağda; koordinat tablanın köşesine göre")
    }

    func testThirdPlateSitsOnTheSecondRowAndUnlistedObjectsFollowTheirPosition() throws {
        let root = Self.root.replacingOccurrences(of: "290 60 0", with: "50 -150 0")
        let scene = try ThreeMF.modelScene(try project(plates: plate(1, [(2, 0)]) + plate(2, []) + plate(3, [(2, 1)]), root: root))
        XCTAssertEqual(scene.plates.map(\.number), [1, 3])
        XCTAssertEqual(scene.plates[1].parts[0].vertices[0], SIMD3(50, 66, 0), "üçüncü tabla ikinci satırda, 216 mm geride")
        XCTAssertEqual(scene.plates[0].parts.map(\.name), ["govde parca", "alt", "ust"], "tablası yazılmayan kapak konumundaki tablaya düşer")
    }

    func testPlainModelIsCenteredOnTheBed() throws {
        let model = """
        <model unit="centimeter"><resources><object id="3" type="model"><mesh><vertices>\
        <vertex x="-1" y="-2" z="-0.5"/><vertex x="1" y="-2" z="-0.5"/><vertex x="0" y="2" z="1.5"/></vertices>\
        <triangles><triangle v1="0" v2="1" v3="2"/></triangles></mesh></object></resources>\
        <build><item objectid="3"/></build></model>
        """
        let scene = try ThreeMF.modelScene(try Fixture.zip(["3D/3dmodel.model": model], suffix: ".3mf"))
        XCTAssertEqual(scene.bed, SIMD2(256, 256))
        XCTAssertEqual(scene.plates.map(\.number), [1])
        let part = scene.plates[0].parts[0]
        XCTAssertEqual(part.slot, 1)
        XCTAssertEqual(part.name, "Nesne 3")
        XCTAssertEqual(part.vertices, [SIMD3(118, 108, 0), SIMD3(138, 108, 0), SIMD3(128, 148, 20)])
        XCTAssertNil(scene.color(slot: 1))
    }

    func testPlainSupportMeshIsMarkedAfterPlacement() throws {
        let model = """
        <model><resources><object id="3" type="solidsupport">\(Self.triangle)</object></resources>
        <build><item objectid="3"/></build></model>
        """
        let scene = try ThreeMF.modelScene(try Fixture.zip(["3D/3dmodel.model": model], suffix: ".3mf"))
        let part = try XCTUnwrap(scene.plates.first?.parts.first)
        XCTAssertFalse(part.isModelVolume)
    }

    func testSlicedExportWithoutMeshHasNoPlates() throws {
        XCTAssertEqual(try ThreeMF.modelScene(Fixture.file("sliced.gcode.3mf")).plates, [])
        XCTAssertThrowsError(try ThreeMF.modelScene(Fixture.file("not_a_zip.3mf")))
    }

    func testInvalidColorsAndBedFallBack() {
        XCTAssertEqual(["#00ae42ff", "kirmizi", "#12345"].map(ThreeMF.normalizedColor), ["#00AE42", "", ""])
        XCTAssertEqual(ThreeMF.bedSize(["0x0", "1x1"]), SIMD2(256, 256))
        XCTAssertEqual(ThreeMF.bedSize(nil), SIMD2(256, 256))
    }

    func testTransformsComposeChildFirst() {
        let rotate = ModelTransform(m: [0, 1, 0, -1, 0, 0, 0, 0, 1, 0, 0, 0])
        let move = ModelTransform(m: [1, 0, 0, 0, 1, 0, 0, 0, 1, 10, 0, 0])
        XCTAssertEqual(rotate.then(move).apply(SIMD3(1, 0, 0)), SIMD3(10, 1, 0))
        XCTAssertEqual(move.then(rotate).apply(SIMD3(1, 0, 0)), SIMD3(0, 11, 0))
        XCTAssertNil(ModelTransform("1 0 0", unit: 1))
    }
}
