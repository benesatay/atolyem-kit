import XCTest
@testable import AtolyemKit

final class PreparationReviewTests: XCTestCase {
    private var root: URL!
    private var store: ArchiveStore!
    private var cloud: MemoryCloud!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects"), withIntermediateDirectories: true)
        store = try ArchiveStore(root: root.path)
        cloud = MemoryCloud(store: store)
        _ = try store.createProject(id: "mock", title: "Mock")
    }
    override func tearDownWithError() throws { store = nil; try FileManager.default.removeItem(at: root) }
    private func version() throws -> ArchiveVersion {
        try cloud.importVersion(project: "mock", variant: "a1", modelPath: Fixture.file("preparation.3mf"), slicedPath: Fixture.file("prepared.gcode.3mf"))
    }
    private func spool(_ material: String) throws -> Filament {
        try cloud.addFilament(brand: "Porima", material: material, color: "Siyah", hex: "000000")
    }
    private func recipe(_ pla: Filament, _ petg: Filament) -> PreparationRecipe {
        .init(source: "https://makerworld.com/en/models/123456", profileID: "654321", assignments: [
            .init(slot: 1, filamentID: pla.id, profileName: "Porima PLA"),
            .init(slot: 2, filamentID: petg.id, profileName: "Porima PETG")])
    }
    func testPlateSelectionUsesOnlyItsActualSlotsAndRequiresExactSpoolSet() throws {
        let pla = try spool("PLA"), petg = try spool("PETG"), imported = try version()
        try cloud.saveRecipe(versionID: imported.id, recipe: recipe(pla,petg))
        let version = try cloud.version(imported.id)
        XCTAssertEqual(try store.requiredFilamentIDs(version: version, plate: 1, inventory: cloud.filaments), [pla.id])
        XCTAssertEqual(try store.requiredFilamentIDs(version: version, plate: 2, inventory: cloud.filaments), [petg.id])
        XCTAssertThrowsError(try store.validateSend(version: version, filamentIDs: [pla.id,petg.id], plate: 1, inventory: cloud.filaments))
        XCTAssertThrowsError(try store.validateSend(version: version, filamentIDs: [pla.id], plate: 2, inventory: cloud.filaments))
        let used = try XCTUnwrap(cloud.spool(pla.id))
        try cloud.updateFilament(Filament(id: used.id, brand: used.brand, material: used.material, color: used.color, hex: used.hex, profile: used.profile, created: "", status: .empty))
        XCTAssertNoThrow(try store.validateSend(version: version, filamentIDs: [petg.id], plate: 2, inventory: cloud.filaments))
        XCTAssertThrowsError(try store.validateSend(version: version, filamentIDs: [pla.id], plate: 1, inventory: cloud.filaments))
    }
    func testSavedRecipeCannotBeOverwrittenOrWrittenThroughSymlink() throws {
        let pla = try spool("PLA"), petg = try spool("PETG"), version = try version()
        let parent = URL(fileURLWithPath: try XCTUnwrap(try store.files(version.id)).sliced).deletingLastPathComponent()
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: parent.appendingPathComponent("preparation"), withDestinationURL: outside)
        XCTAssertThrowsError(try store.saveRecipe(version, recipe: recipe(pla,petg)))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        try FileManager.default.removeItem(at: parent.appendingPathComponent("preparation"))
        let saved = try store.saveRecipe(version, recipe: recipe(pla,petg))
        XCTAssertThrowsError(try store.saveRecipe(saved, recipe: recipe(pla,petg)), "reçete zaten kayıtlı")
        XCTAssertThrowsError(try store.saveRecipe(version, recipe: recipe(pla,petg)), "profil klasörü zaten var")
    }
    func testPreparedImportFailureDoesNotLeaveAnArchiveVersion() throws {
        let pla = try spool("PLA"), petg = try spool("PETG")
        let missing = root.appendingPathComponent("absent.json")
        XCTAssertThrowsError(try store.importPreparedVersion(project: "mock", variant: "a1", slicedPath: Fixture.file("prepared.gcode.3mf"), recipe: recipe(pla,petg), profiles: [missing,missing], machine: missing))
        XCTAssertTrue(try store.indexFiles().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + "/projects/mock/outputs/atolyem/a1_v01"))
    }
    func testPendingSendCannotBeRepeatedOrItsSpoolDeletedAndIsConsumedByObservation() throws {
        let pla = try spool("PLA"), version = try version()
        try cloud.reserveSend(versionID: version.id, serial: "MOCKSERIAL01", fileName: version.printerFileName, filamentIDs: [pla.id])
        let sent = try XCTUnwrap(cloud.jobs.first)
        XCTAssertEqual(sent.state, PrintJob.sentState)
        XCTAssertEqual(cloud.spool(pla.id)?.status, .pending)
        XCTAssertThrowsError(try cloud.reserveSend(versionID: version.id, serial: "MOCKSERIAL01", fileName: version.printerFileName, filamentIDs: [pla.id]))
        XCTAssertThrowsError(try cloud.deleteFilament(pla.id))
        let reserved = try XCTUnwrap(cloud.spool(pla.id))
        XCTAssertThrowsError(try cloud.updateFilament(Filament(id: reserved.id, brand: reserved.brand, material: reserved.material, color: reserved.color,
                                                               hex: reserved.hex, profile: reserved.profile, created: "", status: .empty)))
        var report = PrinterReport(); report.gcode_state = "RUNNING"; report.gcode_file = version.printerFileName
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        XCTAssertEqual(cloud.jobs.count, 1)
        let job = try XCTUnwrap(cloud.jobs.first)
        XCTAssertEqual(job.id, sent.id)
        XCTAssertEqual([job.state, job.link_evidence, job.version_id], ["RUNNING", "sent_from_app", version.id])
        XCTAssertEqual(job.filamentIDs, [pla.id])
        XCTAssertEqual(cloud.spool(pla.id)?.status, .pending)
    }
    func testCancelledSendReleasesItsSpools() throws {
        let pla = try spool("PLA"), version = try version()
        try cloud.reserveSend(versionID: version.id, serial: "MOCKSERIAL01", fileName: version.printerFileName, filamentIDs: [pla.id])
        try cloud.cancelSend(serial: "MOCKSERIAL01")
        XCTAssertTrue(cloud.jobs.isEmpty)
        XCTAssertEqual(cloud.spool(pla.id)?.status, .available)
        try cloud.reserveSend(versionID: version.id, serial: "MOCKSERIAL01", fileName: version.printerFileName, filamentIDs: [pla.id])
    }
    func testCancelledJobDoesNotAbsorbNextPrintWithSameTaskKey() throws {
        var report = PrinterReport(); report.gcode_state = "RUNNING"; report.task_id = "1"
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        report.gcode_state = "FAILED"; report.print_error = PrinterReport.userCancelledError
        let cancelled = try cloud.observe(serial: "MOCKSERIAL01", report: report)
        report.gcode_state = "RUNNING"; report.print_error = 0
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        XCTAssertEqual(cloud.jobs.count, 2)
        XCTAssertEqual(cloud.jobs.first { $0.id == cancelled }?.state, "CANCELLED")
    }
    func testAcknowledgmentRetryReusesPreviouslyPreparedVersion() throws {
        let pla = try spool("PLA"), petg = try spool("PETG")
        let json = root.appendingPathComponent("mock-profile.json")
        try Data("{}".utf8).write(to: json)
        let first = try store.importPreparedVersion(project: "mock", variant: "a1", slicedPath: Fixture.file("prepared.gcode.3mf"), recipe: recipe(pla,petg), profiles: [json,json], machine: json, requestKey: "uid:request")
        let second = try store.importPreparedVersion(project: "mock", variant: "a1", slicedPath: "missing.3mf", recipe: recipe(pla,petg), profiles: [], machine: json, requestKey: "uid:request", versions: [first])
        XCTAssertEqual(first, second)
        XCTAssertNotNil(first.recipe)
        XCTAssertEqual(try store.indexFiles().count, 1)
        XCTAssertThrowsError(try store.preparedRequest("uid:request", versions: []), "bulutta olmayan sürüm açılmaz")
    }
    func testPreparedImportKeepsOnlyTheSlicedFileAndRecordsTheModelLink() throws {
        let pla = try spool("PLA"), petg = try spool("PETG")
        let json = root.appendingPathComponent("mock-profile.json")
        try Data("{}".utf8).write(to: json)
        let link = "https://makerworld.com/en/models/126743"
        XCTAssertThrowsError(try store.importPreparedVersion(project: "mock", variant: "a1", slicedPath: Fixture.file("prepared.gcode.3mf"), source: "https://example.com/x",
                                                             recipe: recipe(pla,petg), profiles: [json,json], machine: json))
        XCTAssertTrue(try store.indexFiles().isEmpty)
        let version = try store.importPreparedVersion(project: "mock", variant: "a1", slicedPath: Fixture.file("prepared.gcode.3mf"), source: link,
                                                      recipe: recipe(pla,petg), profiles: [json,json], machine: json)
        XCTAssertEqual(version.source, link)
        let files = try XCTUnwrap(try store.files(version.id))
        XCTAssertEqual(files.path, files.sliced)
        XCTAssertEqual(files.sha, files.sliced_sha)
        let names = try FileManager.default.contentsOfDirectory(atPath: URL(fileURLWithPath: files.sliced).deletingLastPathComponent().path).sorted()
        XCTAssertEqual(names, ["a1_v01.gcode.3mf", "preparation", "version.json"])
    }
    func testConflictingSameNameProfilesWithinUserRootAreNotChosenArbitrarily() throws {
        let first = root.appendingPathComponent("account1"), second = root.appendingPathComponent("account2")
        for (folder, temperature) in [(first,"220"),(second,"240")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let values: [String: Any] = ["name":"Porima PLA", "filament_type":["PLA"], "compatible_printers":["Bambu Lab A1 0.4 nozzle"], "nozzle_temperature":[temperature]]
            try JSONSerialization.data(withJSONObject: values).write(to: folder.appendingPathComponent("preset.json"))
        }
        let resolver = FilamentProfileResolver(directories: [root])
        XCTAssertFalse(resolver.names.contains("Porima PLA"))
        XCTAssertThrowsError(try resolver.resolved(name: "Porima PLA", material: "PLA"))
    }

}
