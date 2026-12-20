import XCTest
@testable import AtolyemKit

/// docs/memory-bank/filament-settings.md (FS-01 – FS-04).
final class SlicedFilamentsTests: XCTestCase {
    func testPorimaFlexRequiresExactA1ProfileAndID() {
        let name = "Generic TPU @BBL A1"
        func spool(_ brand: String = "Porima", profile: String = "GFU99") -> Filament {
            Filament(id: "flex", brand: brand, material: "TPU Flex 98A", color: "Natural", hex: "", profile: profile, created: "")
        }
        XCTAssertEqual(spool().materialFamily, "TPU")
        XCTAssertTrue(SlicedFilaments.profileMatches(name: name, filamentID: "GFU99", filament: spool()))
        for id in ["", "GFL99"] {
            XCTAssertFalse(SlicedFilaments.profileMatches(name: name, filamentID: id, filament: spool()))
            XCTAssertFalse(SlicedFilaments.profileMatches(name: name, filamentID: id, filament: spool(profile: id)))
        }
        XCTAssertFalse(SlicedFilaments.profileMatches(name: name, filamentID: "GFU99", filament: spool("Başka")))
        XCTAssertFalse(SlicedFilaments.profileMatches(name: "Generic TPU @BBL A1 mini", filamentID: "GFU99", filament: spool()))
    }

    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private let porima = FilamentLimits(nozzleMin: 210, nozzleMax: 240, bedMin: 0, bedMax: 60)
    private func smart(_ limits: FilamentLimits? = nil, profile: String = "GFL99") -> Filament {
        Filament(id: "smart", brand: "Porima", material: "Smart PLA", color: "", hex: "", profile: profile, created: "", limits: limits ?? porima)
    }
    /// `single-plate.gcode.3mf`: plaka 3, yuva 1, nozul 230 °C, Textured PEI, ilk `M140` 55 °C.
    private func sliced(profile: String = "Porima Smart PLA @BBL A1", id: String = "GFL99", type: String = "PLA", nozzle: Int = 230) throws -> String {
        let path = root.appendingPathComponent(UUID().uuidString + ".gcode.3mf").path
        try FileManager.default.copyItem(atPath: Fixture.file("single-plate.gcode.3mf"), toPath: path)
        try Fixture.addProjectSettings(Fixture.filamentSettings([(profile, id, type, nozzle)]), to: path)
        return path
    }

    func testMatchingProfileAndTemperaturesInsideMakerRangePass() throws {
        let file = try SlicedFilaments(path: sliced())
        XCTAssertEqual(file.plates.first?.bedType, "Textured PEI Plate")
        XCTAssertEqual(file.findings(assignments: [1: smart()]), [])
    }

    func testSmartPLASpoolRejectsGenericPLAAndPETGProfiles() throws {
        let generic = try SlicedFilaments(path: sliced(profile: "Generic PLA @BBL A1")).findings(assignments: [1: smart()])
        XCTAssertEqual(generic.blocking.map(\.message), ["Plaka 3, yuva 1: Generic PLA @BBL A1 profili Porima Smart PLA makarasına ait değil."])
        let petg = try SlicedFilaments(path: sliced(profile: "Generic PETG @BBL A1", id: "GFG99", type: "PETG", nozzle: 250)).findings(assignments: [1: smart()])
        XCTAssertEqual(petg.blocking.count, 3, "profil, malzeme ve nozul aralığı")
        XCTAssertThrowsError(try petg.throwIfBlocked())
        for profile in ["Generic PLA @BBL A1", "Generic PETG @BBL A1"] {
            XCTAssertThrowsError(try Preparation.validateAssignments(slots: [MaterialSlot(id: 1, material: "PLA")],
                                                                    assignments: [.init(slot: 1, filamentID: "smart", profileName: profile)], inventory: [smart()]))
        }
    }

    func testFilamentIDMustMatchTheSpoolProfile() throws {
        let findings = try SlicedFilaments(path: sliced(id: "GFL96")).findings(assignments: [1: smart()])
        XCTAssertEqual(findings.blocking.map(\.message), ["Plaka 3, yuva 1: profilin filament kimliği GFL96, makaranınki GFL99."])
        XCTAssertEqual(try SlicedFilaments(path: sliced(id: "GFL96")).findings(assignments: [1: smart(profile: "")]), [], "makarada kimlik yoksa yalnız ad denetlenir")
    }

    func testTemperaturesOutsideMakerRangeBlockAndMissingRangeWarns() throws {
        let file = try SlicedFilaments(path: sliced())
        XCTAssertEqual(file.findings(assignments: [1: smart(FilamentLimits(nozzleMin: 200, nozzleMax: 220, bedMin: 0, bedMax: 60))]).blocking.map(\.message),
                       ["Plaka 3, yuva 1: nozul 230 °C, Porima Smart PLA için üretici aralığı 200–220 °C.",
                        "Plaka 3, yuva 1: ilk katman nozulu 230 °C, Porima Smart PLA için üretici aralığı 200–220 °C."])
        XCTAssertEqual(file.findings(assignments: [1: smart(FilamentLimits(nozzleMin: 210, nozzleMax: 240, bedMin: 60, bedMax: 80))]).blocking.map(\.message),
                       ["Plaka 3, yuva 1: tabla 55 °C, Porima Smart PLA için üretici aralığı 60–80 °C."])
        let missing = file.findings(assignments: [1: smart(FilamentLimits())])
        XCTAssertEqual(missing.blocking, [])
        XCTAssertEqual(missing.warnings.count, 2)
    }

    /// D-1: maker aralığı geniş yazılsa da A1'in nozul tavanını aşan dilim engeldir.
    func testNozzleCeilingBlocksEvenWhenTheMakerRangeAllowsIt() throws {
        let wide = FilamentLimits(nozzleMin: 150, nozzleMax: 350, bedMin: 0, bedMax: 120)
        let hot = try SlicedFilaments(path: sliced(nozzle: 320))
        let findings = hot.temperatureFindings(plate: 3, slot: 1, spool: smart(wide))
        XCTAssertFalse(findings.blocking.isEmpty)
        XCTAssertTrue(findings.blocking.allSatisfy { $0.message.contains("300 °C") })
        XCTAssertEqual(try SlicedFilaments(path: sliced(nozzle: 300)).temperatureFindings(plate: 3, slot: 1, spool: smart(wide)).blocking, [])
    }

    func testUnassignedFileNeedsASpoolThatPassesEveryUsedSlot() throws {
        let file = try SlicedFilaments(path: sliced())
        let petg = Filament(id: "petg", brand: "Porima", material: "PETG", color: "", hex: "", profile: "GFG99", created: "", limits: porima)
        XCTAssertEqual(file.findings(inventory: [smart(), petg]), [])
        XCTAssertEqual(file.matchingSpools(plate: 3, slot: 1, inventory: [smart(), petg]).map(\.id), ["smart"])
        XCTAssertEqual(file.findings(inventory: [petg]).blocking.map(\.message), ["Plaka 3, yuva 1: Porima Smart PLA @BBL A1 ayarına uyan kullanılabilir makara yok."])
        let cold = smart(FilamentLimits(nozzleMin: 190, nozzleMax: 220, bedMin: 0, bedMax: 60))
        XCTAssertEqual(file.findings(inventory: [cold]).blocking.count, 2, "profili tutan makaranın sıcaklık engelleri döner")
        let empty = Filament(id: "smart", brand: "Porima", material: "Smart PLA", color: "", hex: "", profile: "GFL99", created: "", status: .empty, limits: porima)
        XCTAssertEqual(file.findings(inventory: [empty]).blocking.count, 1)
    }

    func testPreparationRejectsAFileSlicedWithAnotherProfile() async throws {
        let source = URL(fileURLWithPath: Fixture.file("preparation-plates.3mf"))
        let slots = try Preparation.slots(source: source.path)
        let petg = Filament(id: "petg", brand: "Porima", material: "PETG", color: "", hex: "", profile: "GFG99", created: "")
        let recipe = PreparationRecipe(source: "", profileID: "", assignments: [.init(slot: 1, filamentID: "smart", profileName: "Porima Smart PLA @BBL A1"),
                                                                              .init(slot: 2, filamentID: "petg", profileName: "Porima PETG @BBL A1")], plate: 3)
        let profiles = [root.appendingPathComponent("1.json"), root.appendingPathComponent("2.json")]
        let generic = Fixture.filamentSettings([("Generic PLA @BBL A1", "GFL99", "PLA", 230), ("Porima PETG @BBL A1", "GFG99", "PETG", 250)])
        do {
            _ = try await Preparation.run(source: source, slots: slots, recipe: recipe, inventory: [smart(), petg], profiles: profiles,
                                          directory: root.appendingPathComponent("a"), slicer: SettingsSlicer(settings: generic))
            XCTFail("Atanandan başka profille dilimlenen dosya kabul edilmemeli")
        } catch {
            XCTAssertEqual((error as? ArchiveError)?.message, "Yuva 1 Generic PLA @BBL A1 profiliyle dilimlendi; atanan profil Porima Smart PLA @BBL A1.")
        }
        let hot = Fixture.filamentSettings([("Porima Smart PLA @BBL A1", "GFL99", "PLA", 250), ("Porima PETG @BBL A1", "GFG99", "PETG", 250)])
        do {
            _ = try await Preparation.run(source: source, slots: slots, recipe: recipe, inventory: [smart(), petg], profiles: profiles,
                                          directory: root.appendingPathComponent("b"), slicer: SettingsSlicer(settings: hot))
            XCTFail("Üretici aralığı dışındaki nozul kabul edilmemeli")
        } catch {
            // G-code 230 °C ile başlar; ilk katmanın 250 °C'si proje ayarından okunur.
            XCTAssertEqual((error as? ArchiveError)?.message, "Plaka 3, yuva 1: ilk katman nozulu 250 °C, Porima Smart PLA için üretici aralığı 210–240 °C.")
        }
    }

    func testLimitsAreValidatedAndStoredOnTheSpool() throws {
        XCTAssertThrowsError(try FilamentLimits(nozzleMin: 210).validate())
        XCTAssertThrowsError(try FilamentLimits(nozzleMin: 240, nozzleMax: 210).validate())
        XCTAssertThrowsError(try FilamentLimits(bedMin: 0, bedMax: 600).validate())
        XCTAssertNoThrow(try FilamentLimits(nozzleMin: 200, nozzleMax: FilamentLimits.a1NozzleCeiling).validate())
        XCTAssertThrowsError(try FilamentLimits(nozzleMin: 200, nozzleMax: FilamentLimits.a1NozzleCeiling + 1).validate(), "A1 nozul sınırı aşılamaz")
        let spool = Filament(id: "s1", brand: "Porima", material: "Smart PLA", color: "", hex: "", profile: "GFL99", created: "", limits: porima)
        XCTAssertEqual(try FilamentRules.validated(spool).limits, porima)
        XCTAssertThrowsError(try FilamentRules.validated(Filament(id: "s2", brand: "Porima", material: "PLA", color: "", hex: "", profile: "", created: "",
                                                                  limits: FilamentLimits(bedMin: 70, bedMax: 60))))
    }
}

private struct SettingsSlicer: PreparationSlicer {
    let settings: [String: [String]]
    func slice(source: URL, profiles: [URL], process: URL?, plate: Int?, outputDirectory: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let output = outputDirectory.appendingPathComponent("mock.gcode.3mf")
        try FileManager.default.copyItem(atPath: Fixture.file("single-plate.gcode.3mf"), toPath: output.path)
        try Fixture.addProjectSettings(settings, to: output.path)
        return output
    }
}
