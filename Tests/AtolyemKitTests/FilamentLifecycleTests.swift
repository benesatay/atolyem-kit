import XCTest
@testable import AtolyemKit

final class FilamentLifecycleTests: XCTestCase {
    private var root: String!
    private var store: ArchiveStore!
    private var cloud: MemoryCloud!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: root + "/projects", withIntermediateDirectories: true)
        store = try ArchiveStore(root: root)
        cloud = MemoryCloud(store: store)
    }
    override func tearDownWithError() throws {
        store = nil; cloud = nil
        try FileManager.default.removeItem(atPath: root)
    }
    private func job(task: String = UUID().uuidString) throws -> String {
        var report = PrinterReport(); report.gcode_state = "RUNNING"; report.task_id = task
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        return try XCTUnwrap(cloud.jobs.first?.id)
    }
    private func finish(_ id: String) throws {
        var report = PrinterReport(); report.gcode_state = "FINISH"
        XCTAssertEqual(try cloud.observe(serial: "MOCKSERIAL01", report: report), id)
    }
    private func spool(_ profile: String, color: String) -> PrinterSpool {
        var spool = PrinterSpool(); spool.tray_type = "PLA"; spool.tray_info_idx = profile; spool.tray_color = color
        return spool
    }
    func testJobKeepsTheSpoolReportedAtStart() throws {
        var report = PrinterReport(); report.gcode_state = "PREPARE"; report.task_id = "t1"
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        let id = try XCTUnwrap(cloud.jobs.first?.id)
        XCTAssertNil(try cloud.job(id).spool)
        report.gcode_state = "RUNNING"; report.vt_tray = spool("GFL99", color: "FF0000FF")
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        report.vt_tray = spool("GFG99", color: "000000FF")
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        XCTAssertEqual(try cloud.job(id).spool, spool("GFL99", color: "FF0000FF"))
        XCTAssertEqual(cloud.jobs.count, 1)
    }
    func testUnassignedJobAnswerBindsSpoolAndCheckInOneStep() throws {
        let spool = try cloud.addFilament(brand: "Porima", material: "PLA", color: "", hex: "", profile: "GFL99")
        let id = try job()
        try finish(id)
        XCTAssertThrowsError(try cloud.answerFilamentCheck(jobID: id, checks: [.init(filamentID: spool.id, empty: false, color: " ")]))
        XCTAssertTrue(try cloud.job(id).filaments.isEmpty)
        XCTAssertEqual(cloud.spool(spool.id)?.status, .available)
        try cloud.answerFilamentCheck(jobID: id, checks: [.init(filamentID: spool.id, empty: true, color: "Kırmızı")])
        XCTAssertEqual(try cloud.job(id).filaments, [JobFilament(filament_id: spool.id, plate: 1, color: "Kırmızı", result: "empty")])
        XCTAssertEqual(cloud.spool(spool.id)?.status, .empty)
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
    }
    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-05).
    func testReportedSpoolProfileSelectsCandidatesAndColorNarrowsThem() throws {
        let porima = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Kırmızı", hex: "FF0000", profile: "GFL99")
        let smart = try cloud.addFilament(brand: "Porima", material: "Smart PLA", color: "Beyaz", hex: "FFFFFF", profile: "GFL99")
        try cloud.addFilament(brand: "eSUN", material: "PETG", color: "Siyah", hex: "000000", profile: "GFG99")
        let empty = try cloud.addFilament(brand: "Porima", material: "xPLA", color: "Kırmızı", hex: "FF0000", profile: "GFL99", status: .empty)
        let inventory = cloud.filaments
        XCTAssertEqual(spool("GFL99", color: "FF0000FF").candidates(in: inventory).map(\.id), [porima.id])
        XCTAssertEqual(Set(spool("GFL99", color: "00FF00FF").candidates(in: inventory).map(\.id)), [porima.id, smart.id])
        XCTAssertFalse(spool("GFL99", color: "FF0000FF").candidates(in: inventory).contains { $0.id == empty.id })
        XCTAssertTrue(spool("GFA00", color: "FF0000FF").candidates(in: inventory).isEmpty)
        XCTAssertTrue(PrinterSpool().candidates(in: inventory).isEmpty)
    }
    func testMissingColorIsRequiredEvenWhenSpoolIsEmptyAndNothingIsWrittenPartially() throws {
        let a = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Siyah", hex: "000000")
        let b = try cloud.addFilament(brand: "Porima", material: "PLA", color: "", hex: "")
        let id = try job()
        try cloud.assignFilaments(jobID: id, filamentIDs: [a.id, b.id], plate: 1)
        XCTAssertEqual(cloud.filaments.map(\.status), [.pending, .pending])
        XCTAssertThrowsError(try cloud.answerFilamentCheck(jobID: id, checks: [.init(filamentID: a.id, empty: true, color: "Siyah")]))
        try finish(id)
        XCTAssertThrowsError(try cloud.answerFilamentCheck(jobID: id, checks: [.init(filamentID: a.id, empty: true, color: "Siyah")]))
        XCTAssertThrowsError(try cloud.answerFilamentCheck(jobID: id, checks: [
            .init(filamentID: a.id, empty: true, color: "Siyah"), .init(filamentID: b.id, empty: true, color: "  ")]))
        XCTAssertEqual(cloud.filaments.map(\.status), [.pending, .pending])
        try cloud.answerFilamentCheck(jobID: id, checks: [
            .init(filamentID: a.id, empty: true, color: "Siyah"), .init(filamentID: b.id, empty: false, color: "Mavi")])
        XCTAssertEqual(cloud.filaments.map(\.status), [.empty, .available])
        XCTAssertEqual(cloud.spool(b.id)?.color, "Mavi")
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
        XCTAssertThrowsError(try cloud.deleteFilament(a.id))
    }
    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-02).
    func testBusySpoolCannotBeReusedOrChangedAndSeparateSpoolsOfSameProfileStayIndependent() throws {
        let a = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Siyah", hex: "000000", profile: "GFL99")
        let b = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Siyah", hex: "000000", profile: "GFL99")
        let id = try job(task: "first")
        try cloud.assignFilaments(jobID: id, filamentIDs: [a.id], plate: 2)
        let busy = try XCTUnwrap(cloud.spool(a.id))
        XCTAssertThrowsError(try cloud.updateFilament(Filament(id: busy.id, brand: busy.brand, material: busy.material, color: busy.color, hex: busy.hex,
                                                               profile: busy.profile, created: "", status: .available)))
        XCTAssertThrowsError(try cloud.updateFilament(Filament(id: busy.id, brand: "eSUN", material: busy.material, color: busy.color, hex: busy.hex,
                                                               profile: busy.profile, created: "", status: busy.status)))
        try finish(id)
        let other = try job(task: "other")
        XCTAssertThrowsError(try cloud.assignFilaments(jobID: other, filamentIDs: [a.id], plate: 1), "teyit bekleyen makara kullanılamaz")
        try cloud.assignFilaments(jobID: other, filamentIDs: [b.id], plate: 1)
        XCTAssertEqual(try cloud.job(id).filaments.map(\.plate), [2])
        XCTAssertEqual(cloud.spool(a.id)?.hex, "000000")
    }
    func testCancelledUnassignedPrintStillWaitsForFilamentCheckAfterRestart() throws {
        let spool = try cloud.addFilament(brand: "Porima", material: "Smart PLA", color: "", hex: "")
        let id = try job()
        var report = PrinterReport(); report.gcode_state = "FAILED"; report.print_error = PrinterReport.userCancelledError
        XCTAssertEqual(try cloud.observe(serial: "MOCKSERIAL01", report: report), id)
        XCTAssertEqual(try cloud.job(id).state, "CANCELLED")
        store = try ArchiveStore(root: root)
        XCTAssertTrue(try cloud.job(id).awaitsFilamentCheck)
        try cloud.answerFilamentCheck(jobID: id, checks: [.init(filamentID: spool.id, empty: true, color: "Sarı")], plate: 2)
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
        XCTAssertEqual(cloud.spool(spool.id)?.status, .empty)
        XCTAssertEqual(try cloud.job(id).filaments.map(\.plate), [2])
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-06).
    func testDismissedUnassignedCheckBindsNoSpoolAndIsNotAskedAgain() throws {
        let spool = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Sarı", hex: "FFFF00", profile: "GFL99")
        let id = try job()
        XCTAssertThrowsError(try cloud.dismissFilamentCheck(jobID: id), "süren baskı kapatılamaz")
        try finish(id)
        try cloud.dismissFilamentCheck(jobID: id)
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
        XCTAssertTrue(try cloud.job(id).filaments.isEmpty)
        XCTAssertEqual(cloud.spool(spool.id)?.status, .available)
        XCTAssertThrowsError(try cloud.dismissFilamentCheck(jobID: id))
        XCTAssertThrowsError(try cloud.answerFilamentCheck(jobID: id, checks: [.init(filamentID: spool.id, empty: true, color: "Sarı")]))
        store = try ArchiveStore(root: root)
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
    }

    func testDismissedSentSpoolIsReleasedWithoutAnAnswer() throws {
        let spool = try cloud.addFilament(brand: "eSUN", material: "PETG", color: "Siyah", hex: "000000")
        let shared = try cloud.addFilament(brand: "eSUN", material: "PETG", color: "Beyaz", hex: "FFFFFF")
        let id = try job(task: "first")
        try cloud.assignFilaments(jobID: id, filamentIDs: [spool.id, shared.id], plate: 2)
        try finish(id)
        let other = try job(task: "other")
        var job = try cloud.job(other)
        job.filaments = [JobFilament(filament_id: shared.id, plate: 1)]
        cloud.write(job)
        try cloud.dismissFilamentCheck(jobID: id)
        XCTAssertEqual(try cloud.job(id).filaments.map(\.result), [JobFilament.unknownResult, JobFilament.unknownResult])
        XCTAssertEqual(try cloud.job(id).filaments.map(\.color), ["", ""])
        XCTAssertEqual(cloud.spool(spool.id)?.status, .available)
        XCTAssertEqual(cloud.spool(shared.id)?.status, .pending, "başka baskının beklediği makara kalır")
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
    }

    func testInventoryCanBeMaintainedWithoutPrintOrColor() throws {
        let spool = try cloud.addFilament(brand: "eSUN", material: "PETG", color: "", hex: "", status: .empty)
        XCTAssertTrue(cloud.jobs.isEmpty)
        try cloud.updateFilament(Filament(id: spool.id, brand: spool.brand, material: spool.material, color: "", hex: "", profile: "", created: "", status: .available))
        XCTAssertEqual(cloud.spool(spool.id)?.status, .available)
        XCTAssertEqual(cloud.spool(spool.id)?.color, "")
        XCTAssertEqual(cloud.spool(spool.id)?.limits, FilamentLimits())
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-03).
    func testAnsweredCheckIsNotAnsweredAgainAndLaterStockCorrectionStays() throws {
        let spool = try cloud.addFilament(brand: "eSUN", material: "PETG", color: "", hex: "")
        let id = try job()
        try cloud.assignFilaments(jobID: id, filamentIDs: [spool.id], plate: 1)
        try finish(id)
        let checks = [FilamentCheck(filamentID: spool.id, empty: true, color: " Siyah ")]
        try cloud.answerFilamentCheck(jobID: id, checks: checks)
        XCTAssertEqual(cloud.spool(spool.id)?.status, .empty)
        XCTAssertNil(try cloud.job(id).verdict)
        let answered = try XCTUnwrap(cloud.spool(spool.id))
        try cloud.updateFilament(Filament(id: answered.id, brand: answered.brand, material: answered.material, color: answered.color, hex: "",
                                          profile: "", created: "", status: .available))
        XCTAssertThrowsError(try cloud.answerFilamentCheck(jobID: id, checks: checks))
        XCTAssertEqual(cloud.spool(spool.id)?.status, .available)
        XCTAssertEqual(try cloud.job(id).filaments.map(\.result), ["empty"])
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-07).
    func testFinishedPrintDeductsSlicedGramsOnceAndClosesTheCheck() throws {
        let spool = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Siyah", hex: "000000", profile: "GFL99", remaining: 1000)
        let id = try job()
        try cloud.assignFilaments(jobID: id, filamentIDs: [spool.id], plate: 1)
        try finish(id)
        XCTAssertTrue(try cloud.consume(jobID: id, grams: 120))
        XCTAssertEqual(cloud.spool(spool.id)?.remaining, 880)
        XCTAssertEqual(cloud.spool(spool.id)?.status, .available)
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
        XCTAssertEqual(try cloud.job(id).filaments.map(\.grams), [120])
        XCTAssertFalse(try cloud.consume(jobID: id, grams: 120), "aynı baskı ikinci kez düşülmez")
        store = try ArchiveStore(root: root)
        XCTAssertFalse(try cloud.consume(jobID: id, grams: 120))
        XCTAssertEqual(cloud.spool(spool.id)?.remaining, 880)
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-05, FI-07).
    func testReportedSpoolIsBoundWithoutAQuestionWhenOnlyOneMatches() throws {
        let spool = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Kırmızı", hex: "FF0000", profile: "GFL99", remaining: 500)
        var report = PrinterReport(); report.gcode_state = "RUNNING"; report.task_id = "t1"; report.vt_tray = self.spool("GFL99", color: "FF0000FF")
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        let id = try XCTUnwrap(cloud.jobs.first?.id)
        try finish(id)
        try cloud.consume(jobID: id, grams: 40)
        XCTAssertEqual(try cloud.job(id).filamentIDs, [spool.id])
        XCTAssertEqual(cloud.spool(spool.id)?.remaining, 460)
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-05, FI-07).
    func testUnknownOrAmbiguousSpoolStillAsksAndLaterAnswerMarksRemainingApproximate() throws {
        let a = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Kırmızı", hex: "FF0000", profile: "GFL99", remaining: 500)
        try cloud.addFilament(brand: "Porima", material: "PLA", color: "Kırmızı", hex: "FF0000", profile: "GFL99", remaining: 700)
        var report = PrinterReport(); report.gcode_state = "RUNNING"; report.task_id = "t1"; report.vt_tray = spool("GFL99", color: "FF0000FF")
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        let id = try XCTUnwrap(cloud.jobs.first?.id)
        try finish(id)
        XCTAssertTrue(try cloud.consume(jobID: id, grams: 40))
        XCTAssertTrue(try cloud.job(id).awaitsFilamentCheck, "iki aday varsa sorulur")
        XCTAssertEqual(cloud.spool(a.id)?.remaining, 500)
        try cloud.answerFilamentCheck(jobID: id, checks: [.init(filamentID: a.id, empty: false, color: "Kırmızı")])
        XCTAssertEqual(cloud.spool(a.id)?.remaining, 500)
        XCTAssertEqual(cloud.spool(a.id)?.remainingApprox, true)
        XCTAssertFalse(try cloud.consume(jobID: id, grams: 40))
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-07); atolyem filament-feedback.md (FB-04).
    func testLowOrNegativeRemainingKeepsTheCheckOpenAndEmptyAnswerZeroesIt() throws {
        let spool = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Siyah", hex: "000000", remaining: 100)
        let id = try job()
        try cloud.assignFilaments(jobID: id, filamentIDs: [spool.id], plate: 1)
        try finish(id)
        try cloud.consume(jobID: id, grams: 130)
        XCTAssertTrue(try cloud.job(id).awaitsFilamentCheck)
        XCTAssertEqual(cloud.spool(spool.id)?.remaining, 0)
        XCTAssertEqual(cloud.spool(spool.id)?.remainingApprox, true, "hesap eksiye düştü")
        XCTAssertEqual(cloud.spool(spool.id)?.status, .pending)
        try cloud.answerFilamentCheck(jobID: id, checks: [.init(filamentID: spool.id, empty: true, color: "Siyah")])
        XCTAssertEqual(cloud.spool(spool.id)?.status, .empty)
        XCTAssertEqual(cloud.spool(spool.id)?.remaining, 0)
        XCTAssertEqual(try cloud.job(id).filaments.map(\.grams), [130])
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-07).
    func testStoppedPrintIsProratedByProgressOrLeftApproximate() throws {
        let measured = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Siyah", hex: "000000", remaining: 1000)
        let id = try job(task: "first")
        try cloud.assignFilaments(jobID: id, filamentIDs: [measured.id], plate: 1)
        var report = PrinterReport(); report.gcode_state = "RUNNING"; report.task_id = "first"; report.layer_num = 25; report.total_layer_num = 100
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        report = PrinterReport(); report.gcode_state = "FAILED"; report.print_error = PrinterReport.userCancelledError
        XCTAssertEqual(try cloud.observe(serial: "MOCKSERIAL01", report: report), id)
        try cloud.consume(jobID: id, grams: 200)
        XCTAssertEqual(cloud.spool(measured.id)?.remaining, 950)
        XCTAssertEqual(cloud.spool(measured.id)?.remainingApprox, false)

        let unknown = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Beyaz", hex: "FFFFFF", remaining: 1000)
        let other = try job(task: "second")
        try cloud.assignFilaments(jobID: other, filamentIDs: [unknown.id], plate: 1)
        report = PrinterReport(); report.gcode_state = "FAILED"; report.print_error = PrinterReport.userCancelledError
        XCTAssertEqual(try cloud.observe(serial: "MOCKSERIAL01", report: report), other)
        try cloud.consume(jobID: other, grams: 200)
        XCTAssertEqual(cloud.spool(unknown.id)?.remaining, 1000)
        XCTAssertEqual(cloud.spool(unknown.id)?.remainingApprox, true)
        XCTAssertFalse(try cloud.job(other).awaitsFilamentCheck)
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-08).
    func testRunoutDuringPrintMarksTheSpoolEmptyWithoutAQuestion() throws {
        let spool = try cloud.addFilament(brand: "Porima", material: "PLA", color: "Siyah", hex: "000000", remaining: 600)
        let id = try job(task: "t1")
        try cloud.assignFilaments(jobID: id, filamentIDs: [spool.id], plate: 1)
        var report = PrinterReport(); report.gcode_state = "PAUSE"; report.task_id = "t1"; report.print_error = Double(0x0300_8015)
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        report.gcode_state = "RUNNING"; report.print_error = 0
        try cloud.observe(serial: "MOCKSERIAL01", report: report)
        try finish(id)
        try cloud.consume(jobID: id, grams: 300)
        XCTAssertEqual(cloud.spool(spool.id)?.status, .empty)
        XCTAssertEqual(cloud.spool(spool.id)?.remaining, 0)
        XCTAssertFalse(try cloud.job(id).awaitsFilamentCheck)
        XCTAssertTrue(PrinterReport.runoutErrors.contains(Double(0x07FF_8011)))
    }

    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-07).
    func testRecordsWrittenBeforeGramTrackingStillDecode() throws {
        let spool = try JSONDecoder().decode(Filament.self, from: Data(#"{"id":"s1","brand":"Porima","material":"PLA","color":"","hex":"","profile":"","created":""}"#.utf8))
        XCTAssertNil(spool.remaining)
        XCTAssertFalse(spool.remainingApprox)
        let job = try JSONDecoder().decode(PrintJob.self, from: Data(#"{"id":"j1","state":"FINISH","started":"","filaments":[{"filament_id":"s1","plate":1,"color":"","result":"pending"}]}"#.utf8))
        XCTAssertFalse(job.filamentConsumed)
        XCTAssertNil(job.filaments.first?.grams)
        let draft = try JSONDecoder().decode(FilamentDraft.self, from: Data(#"{"id":"s1","brand":"Porima","material":"PLA","color":"","hex":"","profile":"","status":"available","label":"","colorStyle":"solid"}"#.utf8))
        XCTAssertNil(draft.remaining)
        XCTAssertEqual(FilamentDraft().remaining, Filament.netGrams)
        XCTAssertThrowsError(try cloud.addFilament(brand: "Porima", material: "PLA", color: "", hex: "", remaining: -1))
    }

    func testSlicedGramsComeFromThePlateSlotsOrThePlateTotal() {
        let slots = [PlatePreview.Filament(slot: 1, type: "PLA", color: "", grams: 10), PlatePreview.Filament(slot: 2, type: "PLA", color: "", grams: 5)]
        let plates = [PlatePreview(number: 1, name: "", seconds: nil, grams: 99, filaments: slots, image: nil),
                      PlatePreview(number: 2, name: "", seconds: nil, grams: 42, filaments: [.init(slot: 1, type: "PLA", color: "", grams: nil)], image: nil)]
        XCTAssertEqual(FilamentRules.slicedGrams(plates, plate: 1), 15)
        XCTAssertEqual(FilamentRules.slicedGrams(plates, plate: 2), 42)
        XCTAssertNil(FilamentRules.slicedGrams(plates, plate: nil), "plaka bilinmiyorsa çok plakalı dilim kesin değil")
        XCTAssertEqual(FilamentRules.slicedGrams([plates[1]], plate: nil), 42)
    }

    func testJobEventsRecordTheEnd() throws {
        let id = try job()
        XCTAssertTrue(try cloud.job(id).events.isEmpty)
        try finish(id)
        XCTAssertEqual(try cloud.job(id).events.map(\.kind), ["FINISH"])
        XCTAssertNotNil(try cloud.job(id).ended)
    }
}
