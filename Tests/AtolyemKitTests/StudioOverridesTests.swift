import XCTest
@testable import AtolyemKit

final class StudioOverridesTests: XCTestCase {
    /// Studio'nun yazdığı biçimde iki nesne: 6 plaka 3'te (kendi brim ayarıyla), 8 plaka 1'de; yapı sırası 8, 6.
    private let modelSettings = """
    <?xml version="1.0" encoding="UTF-8"?>
    <config>
      <object id="6">
        <metadata key="name" value="taban"/>
        <metadata key="brim_type" value="brim_ears"/>
        <metadata key="extruder" value="2"/>
        <part id="5" subtype="normal_part">
          <metadata key="name" value="taban"/>
          <metadata key="layer_height" value="0.28"/>
        </part>
      </object>
      <object id="8">
        <metadata key="name" value="boyun"/>
        <part id="7" subtype="normal_part">
          <metadata key="name" value="boyun"/>
        </part>
      </object>
      <plate>
        <metadata key="plater_id" value="1"/>
        <model_instance>
          <metadata key="object_id" value="8"/>
          <metadata key="instance_id" value="0"/>
        </model_instance>
      </plate>
      <plate>
        <metadata key="plater_id" value="3"/>
        <model_instance>
          <metadata key="object_id" value="6"/>
        </model_instance>
      </plate>
    </config>
    """
    private let model = #"<model><resources><object id="6"/><object id="8"/></resources><build><item objectid="8"/><item objectid="6"/></build></model>"#

    private func source(settings: String? = nil) throws -> String {
        try Fixture.zip(["3D/3dmodel.model": model, "Metadata/model_settings.config": settings ?? modelSettings], suffix: ".3mf")
    }

    private let processKeys: Set<String> = ["layer_height", "brim_width", "brim_type", "outer_wall_speed", "elefant_foot_compensation", "textured_plate_temp", "printable_height"]
    private let machineKeys: Set<String> = ["printable_height"]
    private let filamentKeys: [Int: Set<String>] = [1: ["textured_plate_temp", "nozzle_temperature"], 2: ["textured_plate_temp"]]

    private func validate(_ overrides: StudioOverrides) throws {
        try overrides.validate(processKeys: processKeys, machineKeys: machineKeys, filamentKeys: filamentKeys, objectIDs: [6, 8])
    }

    func testSourceObjectsCarryTheirPlatesAndOwnSettingsButNotPartSettings() throws {
        let path = try source()
        XCTAssertEqual(try ThreeMF.sourceObjects(path), [SourceObject(id: 6, name: "taban", plates: [3], settings: ["brim_type": "brim_ears", "extruder": "2"]),
                                                         SourceObject(id: 8, name: "boyun", plates: [1], settings: [:])])
        XCTAssertEqual(try ThreeMF.buildOrder(path), [8, 6])
    }

    func testEachLayerAcceptsOnlyItsOwnKeysAndNamesTheRightLayer() throws {
        XCTAssertNoThrow(try validate(StudioOverrides(process: ["elefant_foot_compensation": "0.075"], filaments: [.init(slot: 1, values: ["textured_plate_temp": "60"])],
                                                     objects: [.init(object: 6, values: ["layer_height": "0.12", "brim_width": "6"])],
                                                     heightRanges: [.init(object: 8, minZ: 5, maxZ: 10, values: ["outer_wall_speed": "20"])])))
        XCTAssertThrowsError(try validate(StudioOverrides(process: ["textured_plate_temp": "60"]))) { XCTAssertTrue("\($0)".contains("filament")) }
        XCTAssertThrowsError(try validate(StudioOverrides(process: ["printable_height": "300"]))) { XCTAssertTrue("\($0)".contains("makine")) }
        XCTAssertThrowsError(try validate(StudioOverrides(process: ["made_up_key": "1"])))
        XCTAssertThrowsError(try validate(StudioOverrides(filaments: [.init(slot: 2, values: ["nozzle_temperature": "220"])])))
        XCTAssertThrowsError(try validate(StudioOverrides(filaments: [.init(slot: 3, values: ["textured_plate_temp": "60"])])))
        XCTAssertThrowsError(try validate(StudioOverrides(objects: [.init(object: 99, values: ["brim_width": "5"])])))
        XCTAssertThrowsError(try validate(StudioOverrides(objects: [.init(object: 6, values: ["brim_width": "5"]), .init(object: 6, values: ["brim_type": "outer_only"])])))
    }

    func testCountAddsProcessSlotAndObjectValuesAndOnePerHeightRange() {
        let overrides = StudioOverrides(process: ["brim_width": "6"],
                                        filaments: [.init(slot: 1, values: ["textured_plate_temp": "60", "nozzle_temperature": "220"]), .init(slot: 2, values: ["textured_plate_temp": "65"])],
                                        objects: [.init(object: 6, values: ["layer_height": "0.12", "brim_width": "6"])],
                                        heightRanges: [.init(object: 8, minZ: 5, maxZ: 10, values: ["outer_wall_speed": "20", "brim_width": "4"])])
        XCTAssertEqual(overrides.count, 7)
        XCTAssertEqual(StudioOverrides().count, 0)
    }

    func testScriptGcodeIdentityAndOutOfRangeValuesAreRejected() {
        for key in ["post_process", "machine_start_gcode", "filament_settings_id", "inherits", "compatible_printers", "extruder", "filament_type", "Layer_Height", "a;b"] {
            XCTAssertThrowsError(try StudioOverrides(process: [key: "1"]).validateValues(), key)
        }
        XCTAssertThrowsError(try StudioOverrides(objects: [.init(object: 6, values: ["layer_height": "0.04"])]).validateValues())
        XCTAssertThrowsError(try StudioOverrides(process: ["brim_width": "5\n; G28"]).validateValues())
        XCTAssertThrowsError(try StudioOverrides(process: ["brim_width": String(repeating: "1", count: 300)]).validateValues())
        XCTAssertThrowsError(try validate(StudioOverrides(heightRanges: [.init(object: 6, minZ: 10, maxZ: 5, values: ["outer_wall_speed": "20"])])))
        XCTAssertThrowsError(try validate(StudioOverrides(heightRanges: [.init(object: 6, minZ: 0, maxZ: 10, values: ["outer_wall_speed": "20"]),
                                                                       .init(object: 6, minZ: 8, maxZ: 12, values: ["outer_wall_speed": "30"])])))
    }

    func testListValuedKeysKeepTheProfilesLength() throws {
        let json: [String: Any] = ["outer_wall_speed": ["200", "200"], "textured_plate_temp": ["55"], "layer_height": "0.2"]
        let applied = StudioOverrides.applied(["outer_wall_speed": "60", "textured_plate_temp": "60", "layer_height": "0.12", "new_key": "1"], to: json)
        XCTAssertEqual(applied["outer_wall_speed"] as? [String], ["60", "60"])
        XCTAssertEqual(applied["textured_plate_temp"] as? [String], ["60"])
        XCTAssertEqual(applied["layer_height"] as? String, "0.12")
        XCTAssertEqual(applied["new_key"] as? String, "1")
        XCTAssertEqual(StudioOverrides.applied(["outer_wall_speed": "60,40"], to: json)["outer_wall_speed"] as? [String], ["60", "40"])

        let profile = try JSONSerialization.data(withJSONObject: ["name": "Porima PLA @BBL A1", "hot_plate_temp": ["55"]])
        let edited = try XCTUnwrap(JSONSerialization.jsonObject(with: StudioOverrides.filamentProfile(profile, values: ["hot_plate_temp": "60"])) as? [String: Any])
        XCTAssertEqual(edited["hot_plate_temp"] as? [String], ["60"])
        XCTAssertEqual(edited["name"] as? String, "Porima PLA @BBL A1")
    }

    func testProcessProfileWritesListValuedChangesAsLists() throws {
        let system: [String: Any] = ["from": "system", "name": "0.20mm Standard @BBL A1", "outer_wall_speed": ["200", "200"]]
        let data = try Preparation.processProfile(system: system, source: [:], changes: ["outer_wall_speed": "60", "independent_support_layer_height": "0"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["outer_wall_speed"] as? [String], ["60", "60"])
        XCTAssertEqual(json["independent_support_layer_height"] as? String, "0")
    }

    func testObjectSettingsReplaceOwnMetadataAndLeavePartsAndOtherObjectsUntouched() throws {
        let edited = try ModelSettingsEditor.applying([.init(object: 6, values: ["brim_type": "outer_only", "layer_height": "0.12"]),
                                                       .init(object: 8, values: ["support_top_z_distance": "0.2"])], to: Data(modelSettings.utf8))
        let text = String(decoding: edited, as: UTF8.self)
        let objects = try ThreeMF.sourceObjects(source(settings: text))
        XCTAssertEqual(objects.first { $0.id == 6 }?.settings, ["brim_type": "outer_only", "extruder": "2", "layer_height": "0.12"])
        XCTAssertEqual(objects.first { $0.id == 8 }?.settings, ["support_top_z_distance": "0.2"])
        XCTAssertTrue(text.contains(#"<metadata key="layer_height" value="0.28"/>"#), "parça ayarı korunur")
        XCTAssertEqual(text.components(separatedBy: "<metadata key=\"brim_type\"").count, 2)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.contains("<plate>") || $0.contains("model_instance") }.count, 6)
        XCTAssertThrowsError(try ModelSettingsEditor.applying([.init(object: 7, values: ["brim_width": "5"])], to: Data(modelSettings.utf8)))
    }

    func testObjectValuesAreEscapedInXML() throws {
        let value = #"a"/><x y=""#
        let edited = try ModelSettingsEditor.applying([.init(object: 8, values: ["brim_type": value])], to: Data(modelSettings.utf8))
        XCTAssertEqual(try ThreeMF.sourceObjects(source(settings: String(decoding: edited, as: UTF8.self))).first { $0.id == 8 }?.settings, ["brim_type": value])
    }

    func testLayerRangesUseBuildOrderAndAlwaysCarryALayerHeight() throws {
        let ranges = [StudioOverrides.HeightRange(object: 6, minZ: 5, maxZ: 10, values: ["outer_wall_speed": "20"]),
                      StudioOverrides.HeightRange(object: 6, minZ: 20, maxZ: 30, values: ["layer_height": "0.16"])]
        let text = String(decoding: try ModelSettingsEditor.layerRanges(ranges, objectIndex: [8: 1, 6: 2], layerHeights: [6: "0.2"]), as: UTF8.self)
        XCTAssertTrue(text.contains(#"<object id="2">"#))
        XCTAssertTrue(text.contains("<range min_z=\"5\" max_z=\"10\">\n   <option opt_key=\"layer_height\">0.2</option>\n   <option opt_key=\"outer_wall_speed\">20</option>"))
        XCTAssertTrue(text.contains("<range min_z=\"20\" max_z=\"30\">\n   <option opt_key=\"layer_height\">0.16</option>\n  </range>"))
        XCTAssertThrowsError(try ModelSettingsEditor.layerRanges(ranges, objectIndex: [8: 1], layerHeights: [6: "0.2"]))
        XCTAssertThrowsError(try ModelSettingsEditor.layerRanges(ranges, objectIndex: [6: 2], layerHeights: [:]))
    }

    func testRecipesStoredBeforeOverridesStillDecodeAndNoteCountsThem() throws {
        let old = #"{"source":"","profileID":"","assignments":[]}"#
        XCTAssertNil(try JSONDecoder().decode(PreparationRecipe.self, from: Data(old.utf8)).overrides)
        let recipe = PreparationRecipe(source: "", profileID: "", assignments: [],
                                       overrides: StudioOverrides(process: ["brim_width": "5"], objects: [.init(object: 6, values: ["layer_height": "0.12"])]))
        XCTAssertEqual(try JSONDecoder().decode(PreparationRecipe.self, from: JSONEncoder().encode(recipe)), recipe)
        XCTAssertTrue(ArchiveStore.preparedNote(recipe).hasSuffix("2 ek ayar."))
    }

    func testRunRequiresAProcessProfileWhenOverridesAreGiven() async throws {
        let recipe = PreparationRecipe(source: "", profileID: "", assignments: [MaterialAssignment(slot: 1, filamentID: "f1", profileName: "Porima PLA @BBL A1")],
                                       overrides: StudioOverrides(process: ["brim_width": "5"]))
        let spool = Filament(id: "f1", brand: "Porima", material: "PLA", color: "", hex: "", profile: "", created: "", status: .available)
        do {
            _ = try await Preparation.run(source: URL(fileURLWithPath: Fixture.file("preparation.3mf")), slots: [MaterialSlot(id: 1, material: "PLA")], recipe: recipe,
                                          inventory: [spool], profiles: [URL(fileURLWithPath: "/dev/null")], directory: FileManager.default.temporaryDirectory,
                                          slicer: NeverSlicer())
            XCTFail("işlem profili olmadan dilimlenmemeli")
        } catch { XCTAssertTrue("\(error)".contains("işlem profili")) }
    }
}

private struct NeverSlicer: PreparationSlicer {
    func slice(source: URL, profiles: [URL], process: URL?, plate: Int?, outputDirectory: URL) async throws -> URL { throw ArchiveError("dilimlenmemeli") }
}
