import XCTest
@testable import AtolyemKit

final class PreparationTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func spool(_ id: String, _ material: String, status: FilamentStatus = .available) -> Filament {
        Filament(id: id, brand: "Porima", material: material, color: "", hex: "", profile: "", created: "", status: status)
    }
    func testOnlyExactMakerWorldModelAndNumericProfileAreAccepted() throws {
        XCTAssertNoThrow(try Preparation.validateLink("https://makerworld.com/en/models/123456-example#profileId-654321", profileID: "654321"))
        for link in ["http://makerworld.com/en/models/1", "https://makerworld.com.evil.test/en/models/1", "https://user@makerworld.com/en/models/1", "https://makerworld.com:8883/en/models/1", "https://makerworld.com/api/test"] {
            XCTAssertThrowsError(try Preparation.validateLink(link, profileID: "1"))
        }
        XCTAssertThrowsError(try Preparation.validateLink("https://makerworld.com/en/models/1", profileID: "1/../../2"))
    }
    func testEveryMaterialSlotRequiresAvailableMatchingSpool() throws {
        let slots = [MaterialSlot(id: 1, material: "PLA"), MaterialSlot(id: 2, material: "PETG")]
        let assignments = [MaterialAssignment(slot: 1, filamentID: "pla", profileName: "Porima PLA"), .init(slot: 2, filamentID: "petg", profileName: "Porima PETG")]
        XCTAssertNoThrow(try Preparation.validateAssignments(slots: slots, assignments: assignments, inventory: [spool("pla", "PLA"), spool("petg", "PETG")]))
        for status in [FilamentStatus.empty, .pending] {
            XCTAssertThrowsError(try Preparation.validateAssignments(slots: slots, assignments: assignments, inventory: [spool("pla", "PLA", status: status), spool("petg", "PETG")]))
        }
        XCTAssertThrowsError(try Preparation.validateAssignments(slots: slots, assignments: Array(assignments.prefix(1)), inventory: [spool("pla", "PLA")]))
        XCTAssertThrowsError(try Preparation.validateAssignments(slots: slots, assignments: assignments, inventory: [spool("pla", "PETG"), spool("petg", "PLA")]))
    }
    func testProductNamesResolveToMaterialFamilyAndOtherBrandsProfileIsRejected() throws {
        let smart = Filament(id: "smart", brand: "Porima", material: "Smart PLA", color: "", hex: "", profile: "", created: "")
        XCTAssertEqual(smart.materialFamily, "PLA")
        XCTAssertEqual(Filament.materialFamily("xPLA"), "PLA")
        XCTAssertEqual(Filament.materialFamily("Silk PLA"), "PLA")
        let slots = [MaterialSlot(id: 1, material: "PLA")]
        XCTAssertNoThrow(try Preparation.validateAssignments(slots: slots, assignments: [.init(slot: 1, filamentID: smart.id, profileName: "Porima Smart PLA @BBL A1")], inventory: [smart]))
        XCTAssertThrowsError(try Preparation.validateAssignments(slots: slots, assignments: [.init(slot: 1, filamentID: smart.id, profileName: "Bambu PLA Basic @BBL A1")], inventory: [smart]))
    }

    func testProfileInheritanceResolvesOverridesAndRejectsCyclesAndWrongPrinter() throws {
        func write(_ name: String, _ values: [String: Any]) throws {
            var values = values; values["name"] = name
            try JSONSerialization.data(withJSONObject: values).write(to: root.appendingPathComponent(name + ".json"))
        }
        try write("base", ["filament_type": ["PLA"], "nozzle_temperature": ["220"], "compatible_printers": ["Bambu Lab A1 0.4 nozzle"]])
        try write("Porima Smart PLA", ["inherits": "base", "nozzle_temperature": ["230"]])
        try write("cycle", ["inherits": "cycle"])
        try write("missing", ["inherits": "absent"])
        let resolver = FilamentProfileResolver(directories: [root])
        let result = try JSONSerialization.jsonObject(with: resolver.resolved(name: "Porima Smart PLA", material: "PLA")) as! [String: Any]
        XCTAssertEqual(result["nozzle_temperature"] as? [String], ["230"])
        XCTAssertEqual(result["type"] as? String, "filament")
        XCTAssertNil(result["inherits"])
        XCTAssertThrowsError(try resolver.resolved(name: "Porima Smart PLA", material: "PETG"))
        XCTAssertThrowsError(try resolver.resolved(name: "cycle", material: "PLA"))
        XCTAssertThrowsError(try resolver.resolved(name: "missing", material: "PLA"))
    }
    func testMockMultiPlateSlicePreservesSourceAndProducesVerifiedArchiveRecipe() async throws {
        let source = URL(fileURLWithPath: Fixture.file("preparation.3mf"))
        let before = try Data(contentsOf: source)
        let slots = try Preparation.slots(source: source.path)
        XCTAssertEqual(slots.map(\.material), ["PLA", "PETG"])
        let recipe = PreparationRecipe(source: "https://makerworld.com/en/models/123456", profileID: "654321", assignments: [
            .init(slot: 1, filamentID: "pla", profileName: "Porima PLA"), .init(slot: 2, filamentID: "petg", profileName: "Porima PETG")])
        let output = try await Preparation.run(source: source, slots: slots, recipe: recipe, inventory: [spool("pla", "PLA"), spool("petg", "PETG")], profiles: [root.appendingPathComponent("1.json"), root.appendingPathComponent("2.json")], directory: root, slicer: MockSlicer())
        XCTAssertEqual(try ThreeMF.plates(output.path).map(\.number), [1,2])
        XCTAssertEqual(try Data(contentsOf: source), before)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects"), withIntermediateDirectories: true)
        let store = try ArchiveStore(root: root.path)
        _ = try store.createProject(id: "mock_cable", title: "Mock kablo")
        let v = try store.importVersion(project: "mock_cable", variant: "a1", modelPath: source.path, slicedPath: output.path, source: recipe.source)
        XCTAssertEqual(try store.saveRecipe(v, recipe: recipe).recipe, recipe)
        XCTAssertNoThrow(try store.verifiedFile(v.id, sliced: true))
    }

    func testLocalFileRecipeSlicesOnlyTheChosenPlateAndIsArchived() async throws {
        let source = URL(fileURLWithPath: Fixture.file("preparation-plates.3mf"))
        let slots = try Preparation.slots(source: source.path)
        let assignments: [MaterialAssignment] = [.init(slot: 1, filamentID: "pla", profileName: "Porima PLA"), .init(slot: 2, filamentID: "petg", profileName: "Porima PETG")]
        let recipe = PreparationRecipe(source: "", profileID: "", assignments: assignments, plate: 3)
        XCTAssertTrue(recipe.isLocal)
        XCTAssertNoThrow(try Preparation.validateSource(recipe))
        XCTAssertThrowsError(try Preparation.validateSource(PreparationRecipe(source: "", profileID: "1", assignments: assignments)))
        let inventory = [spool("pla", "PLA"), spool("petg", "PETG")], profiles = [root.appendingPathComponent("1.json"), root.appendingPathComponent("2.json")]
        let slicer = MockSlicer(fixture: "single-plate.gcode.3mf")
        let output = try await Preparation.run(source: source, slots: slots, recipe: recipe, inventory: inventory, profiles: profiles,
                                               directory: root.appendingPathComponent("one"), slicer: slicer)
        XCTAssertEqual(try ThreeMF.plates(output.path).map(\.number), [3])
        XCTAssertEqual(slicer.plates.values, [3])
        // Studio istenen plaka yerine bütün plakaları üretirse sürüm yazılmaz.
        let wrong = PreparationRecipe(source: "", profileID: "", assignments: assignments, plate: 2)
        do {
            _ = try await Preparation.run(source: source, slots: slots, recipe: wrong, inventory: inventory, profiles: profiles,
                                          directory: root.appendingPathComponent("two"), slicer: MockSlicer())
            XCTFail("Seçilmeyen plakalar kabul edilmemeli")
        } catch { XCTAssertEqual((error as? ArchiveError)?.message, "Dilimleyici yalnız istenen plakayı (2) üretmedi.") }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects"), withIntermediateDirectories: true)
        let store = try ArchiveStore(root: root.path)
        _ = try store.createProject(id: "yerel", title: "Yerel")
        let version = try store.importVersion(project: "yerel", variant: "a1", modelPath: source.path, slicedPath: output.path, source: recipe.source)
        XCTAssertEqual(try store.saveRecipe(version, recipe: recipe).recipe?.plate, 3)
        XCTAssertEqual(ArchiveStore.preparedNote(recipe), "A1 0.4 mm; yerel dosya, plaka 3; filament yuvaları korundu.")
    }

    func testRecordsStoredBeforeSeamSettingsStillDecode() throws {
        let old = #"{"layerHeight":0.2,"wallLoops":3,"infillPercent":15,"support":false,"brim":"auto_brim"}"#
        let settings = try JSONDecoder().decode(SliceSettings.self, from: Data(old.utf8))
        XCTAssertEqual(settings.wallLoops, 3)
        XCTAssertEqual(settings.seamSlope, .none)
        XCTAssertFalse(settings.avoidCrossingWalls)
        let current = SliceSettings(seamSlope: .all, avoidCrossingWalls: true)
        XCTAssertEqual(try JSONDecoder().decode(SliceSettings.self, from: JSONEncoder().encode(current)), current)
    }

    func testSeamSlopeAndCrossingWallsAreReadAndOnlyChangesAreSent() {
        let embedded = SliceSettings(config: ["seam_slope_type": "external", "override_filament_scarf_seam_setting": "1", "reduce_crossing_wall": "1"])
        XCTAssertEqual(embedded.seamSlope, .external)
        // Ezme kapalıyken Studio process'teki eğimi uygulamaz; gömülü değer etkin olanı gösterir.
        XCTAssertEqual(SliceSettings(config: ["seam_slope_type": "external", "override_filament_scarf_seam_setting": "0"]).seamSlope, .none)
        XCTAssertEqual(SliceSettings(config: ["seam_slope_type": "external"]).seamSlope, .none)
        XCTAssertTrue(embedded.avoidCrossingWalls)
        XCTAssertEqual(SliceSettings(config: [:]).seamSlope, .none)
        XCTAssertFalse(SliceSettings(config: [:]).avoidCrossingWalls)
        var edited = embedded
        XCTAssertTrue(edited.changes(from: embedded).isEmpty)
        edited.seamSlope = .all; edited.avoidCrossingWalls = false
        XCTAssertEqual(edited.changes(from: embedded), ["seam_slope_type": "all", "override_filament_scarf_seam_setting": "1", "reduce_crossing_wall": "0"])
        var crossingOnly = embedded; crossingOnly.avoidCrossingWalls = false
        XCTAssertEqual(crossingOnly.changes(from: embedded), ["reduce_crossing_wall": "0"])
        var unapplied = SliceSettings(config: ["seam_slope_type": "external", "override_filament_scarf_seam_setting": "0"])
        let base = unapplied
        unapplied.seamSlope = .external
        XCTAssertEqual(unapplied.changes(from: base), ["seam_slope_type": "external", "override_filament_scarf_seam_setting": "1"])
    }

    func testEmbeddedSettingsAreReadAndOnlyChangesReachTheProcessProfile() throws {
        let source = Fixture.file("preparation.3mf")
        let embedded = try SliceSettings.embedded(in: source)
        var edited = embedded
        XCTAssertTrue(edited.changes(from: embedded).isEmpty)
        edited.wallLoops = embedded.wallLoops + 1; edited.brim = .noBrim
        XCTAssertEqual(edited.changes(from: embedded), ["wall_loops": String(embedded.wallLoops + 1), "brim_type": "no_brim"])
        let system: [String: Any] = ["name": "0.20mm Standard @BBL A1", "from": "system", "wall_loops": "2", "sparse_infill_density": "15%", "top_shell_layers": "5"]
        let config: [String: Any] = ["name": "proje", "from": "project", "wall_loops": "3", "sparse_infill_density": "25%", "filament_type": ["PLA"]]
        // Değişiklik yokken de profil üretilir (Studio'nun varsayılan dosyayı aramasını önler) ve kaynağın gömülü değerleri korunur.
        let unchanged = try XCTUnwrap(JSONSerialization.jsonObject(with: Preparation.processProfile(system: system, source: config, changes: [:])) as? [String: Any])
        XCTAssertEqual(unchanged["wall_loops"] as? String, "3")
        XCTAssertEqual(unchanged["sparse_infill_density"] as? String, "25%")
        XCTAssertEqual(unchanged["from"] as? String, "system")
        XCTAssertEqual(unchanged["type"] as? String, "process")
        let data = try Preparation.processProfile(system: system, source: config, changes: ["wall_loops": "4"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        // Sistem profili yalnız gömülü değerle güncellenir; filament ve yazıcı anahtarları işlem profiline taşınmaz.
        XCTAssertEqual(json["wall_loops"] as? String, "4")
        XCTAssertEqual(json["sparse_infill_density"] as? String, "25%")
        XCTAssertEqual(json["top_shell_layers"] as? String, "5")
        XCTAssertEqual(json["from"] as? String, "system")
        XCTAssertEqual(json["name"] as? String, "0.20mm Standard @BBL A1")
        XCTAssertEqual(json["type"] as? String, "process")
        XCTAssertNil(json["filament_type"])
        var user = system; user["from"] = "User"
        XCTAssertThrowsError(try Preparation.processProfile(system: user, source: config, changes: ["wall_loops": "4"]))
        edited.layerHeight = 0.32
        XCTAssertThrowsError(try edited.validate())
    }
    func testChangedSettingsNeedAProcessProfileAndAreKeptInTheRecipe() async throws {
        let source = URL(fileURLWithPath: Fixture.file("preparation.3mf"))
        let slots = try Preparation.slots(source: source.path)
        var settings = try SliceSettings.embedded(in: source.path); settings.support.toggle()
        let recipe = PreparationRecipe(source: "https://makerworld.com/en/models/123456", profileID: "654321", assignments: [
            .init(slot: 1, filamentID: "pla", profileName: "Porima PLA"), .init(slot: 2, filamentID: "petg", profileName: "Porima PETG")],
            settings: settings, processName: FilamentProfileResolver.defaultProcess)
        let profiles = [root.appendingPathComponent("1.json"), root.appendingPathComponent("2.json")]
        do {
            _ = try await Preparation.run(source: source, slots: slots, recipe: recipe, inventory: [spool("pla", "PLA"), spool("petg", "PETG")], profiles: profiles, directory: root, slicer: MockSlicer())
            XCTFail("İşlem profili olmadan değiştirilmiş ayar dilimlenmemeli")
        } catch {}
        let decoded = try JSONDecoder().decode(PreparationRecipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertEqual(decoded.settings, settings)
        let old = try JSONDecoder().decode(PreparationRecipe.self, from: Data(#"{"source":"s","profileID":"1","assignments":[]}"#.utf8))
        XCTAssertNil(old.settings)
        XCTAssertNil(old.plate)
    }
}
private final class PlateLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [Int?] = []
    var values: [Int?] { lock.lock(); defer { lock.unlock() }; return log }
    func append(_ value: Int?) { lock.lock(); defer { lock.unlock() }; log.append(value) }
}

private struct MockSlicer: PreparationSlicer {
    var fixture = "prepared.gcode.3mf"
    var settings = Fixture.filamentSettings([("Porima PLA", "", "PLA", 230), ("Porima PETG", "", "PETG", 250)])
    let plates = PlateLog()
    func slice(source: URL, profiles: [URL], process: URL?, plate: Int?, outputDirectory: URL) async throws -> URL {
        plates.append(plate)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let output = outputDirectory.appendingPathComponent("mock.gcode.3mf")
        try FileManager.default.copyItem(atPath: Fixture.file(fixture), toPath: output.path)
        try Fixture.addProjectSettings(settings, to: output.path)
        return output
    }
}
