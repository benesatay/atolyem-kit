import XCTest
@testable import AtolyemKit

final class ArchiveStoreTests: XCTestCase {
    private var root: URL!
    private var store: ArchiveStore!
    private var cloud: MemoryCloud!
    private let serial = "TESTSERIAL01"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects/test"), withIntermediateDirectories: true)
        try "title_tr: Test\nstatus: accepted\n".write(to: root.appendingPathComponent("projects/test/manifest.yaml"), atomically: true, encoding: .utf8)
        store = try ArchiveStore(root: root.path)
        cloud = MemoryCloud(store: store)
    }

    override func tearDownWithError() throws {
        store = nil; cloud = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func version() throws -> ArchiveVersion {
        try cloud.importVersion(project: "test", variant: "standart", modelPath: Fixture.file("model.3mf"), slicedPath: Fixture.file("sliced.gcode.3mf"))
    }

    private func observe(_ state: String, task: String? = nil, file: String? = nil) throws -> String? {
        var report = PrinterReport()
        report.gcode_state = state
        report.task_id = task
        report.gcode_file = file
        return try cloud.observe(serial: serial, report: report)
    }

    private func assertUserError(_ message: String? = nil, _ body: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { error in
            XCTAssertTrue(error is ArchiveError, "\(error)", line: line)
            if let message { XCTAssertEqual((error as? ArchiveError)?.message, message, line: line) }
        }
    }

    func testVersionPreviewRejectsChangedAndMissingFiles() throws {
        let version = try store.importVersion(project: "test", variant: "preview", modelPath: Fixture.file("preview-single.3mf"),
                                              slicedPath: Fixture.file("sliced.gcode.3mf"))
        let files = try XCTUnwrap(try store.files(version.id))
        XCTAssertNotNil(store.versionPreview(version.id))
        try Data(contentsOf: URL(fileURLWithPath: Fixture.file("preview-global.3mf"))).write(to: URL(fileURLWithPath: files.path))
        XCTAssertNil(store.versionPreview(version.id))
        try FileManager.default.removeItem(atPath: files.path)
        XCTAssertNil(store.versionPreview(version.id))
        XCTAssertNil(store.versionPreview("missing"))
    }

    func testMachineStateIsPrivateAndSurvivesRestart() throws {
        let attributes = { try FileManager.default.attributesOfItem(atPath: self.root.path + $0)[.posixPermissions] as? Int }
        XCTAssertEqual(try attributes("/.atolyem"), 0o700)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(".atolyem/.gitignore")), "*\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + "/.atolyem/machine.json"), "durum ilk yazımda oluşur")
        let version = try version()
        _ = try observe("RUNNING", task: "a", file: "kapi.gcode.3mf")
        XCTAssertEqual(try attributes("/.atolyem/machine.json"), 0o600)
        let job = try XCTUnwrap(cloud.jobs.first)
        let reopened = try ArchiveStore(root: root.path)
        XCTAssertEqual(reopened.jobFile(job.id), "kapi.gcode.3mf")
        XCTAssertEqual(reopened.setting("observer:" + serial), store.setting("observer:" + serial))
        XCTAssertEqual(try reopened.files(version.id), try store.files(version.id), "dosya eşlemesi version.json'dan okunur")
        try "[]".write(to: root.appendingPathComponent(".atolyem/machine.json"), atomically: true, encoding: .utf8)
        assertUserError("Makine durumu okunamadı: .atolyem/machine.json.") { _ = try ArchiveStore(root: root.path) }
    }

    func testBackupIsWrittenOncePerDayAndOnlyWhenChanged() throws {
        let path = root.path + "/" + ArchiveStore.backupPath
        XCTAssertTrue(try store.backup(Data("a".utf8), day: "2026-10-28"))
        XCTAssertFalse(try store.backup(Data("b".utf8), day: "2026-10-28"), "aynı gün ikinci yedek alınmaz")
        XCTAssertEqual(FileManager.default.contents(atPath: path), Data("a".utf8))
        let written = try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        XCTAssertFalse(try ArchiveStore(root: root.path).backup(Data("a".utf8), day: "2026-10-29"), "değişmeyen içerik dosyaya dokunmaz")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date, written)
        XCTAssertFalse(try ArchiveStore(root: root.path).backup(Data("c".utf8), day: "2026-10-29"), "gün yeniden açılışta da hatırlanır")
        XCTAssertTrue(try store.backup(Data("c".utf8), day: "2026-10-30"))
        XCTAssertEqual(FileManager.default.contents(atPath: path), Data("c".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path + "/backup"), ["cloud.json"])
    }

    func testRootWithoutProjectsIsRejected() {
        assertUserError("Arşiv kökü projects klasörünü içermeli.") { _ = try ArchiveStore(root: root.appendingPathComponent("projects/test/references").path) }
    }

    func testPrepareCreatesArchiveOnlyInEmptyFolder() throws {
        let empty = root.appendingPathComponent("yeni")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try Data().write(to: empty.appendingPathComponent(".DS_Store"))
        XCTAssertTrue(try ArchiveStore.prepare(root: empty.path))
        XCTAssertNoThrow(try ArchiveStore(root: empty.path))
        XCTAssertFalse(try ArchiveStore.prepare(root: empty.path), "kurulu arşive dokunulmaz")
        XCTAssertFalse(try ArchiveStore.prepare(root: root.path))
        let missing = root.appendingPathComponent("olmayan/arsiv")
        XCTAssertTrue(try ArchiveStore.prepare(root: missing.path))
        let full = root.appendingPathComponent("projects/test")
        assertUserError("Boş bir klasör ya da mevcut bir arşiv seçin.") { _ = try ArchiveStore.prepare(root: full.path) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: full.appendingPathComponent("projects").path), "dolu klasör arşive çevrilmez")
    }

    func testVersioningAndTamper() throws {
        let version = try version(), b = try self.version()
        XCTAssertEqual([version.number, b.number], [1, 2])
        let a = try XCTUnwrap(try store.files(version.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertTrue(a.path.hasSuffix("/projects/test/outputs/atolyem/standart_v01/standart_v01.3mf"))
        XCTAssertTrue(a.sliced.hasSuffix("/standart_v01/standart_v01.gcode.3mf"))
        XCTAssertEqual(a.sha, try ArchiveFiles.sha256(Fixture.file("model.3mf")))
        let metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a.path).deletingLastPathComponent().appendingPathComponent("version.json"))) as? [String: String]
        XCTAssertEqual(metadata?["id"], version.id)
        XCTAssertEqual(metadata?["created"], version.created)
        XCTAssertEqual(metadata?["sliced_sha256"], a.sliced_sha)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + "/projects/test/references/atolyem_input"), "dosyanın arşivde tek kopyası olur")
        XCTAssertEqual(try store.verifiedFile(a.id), a.path)
        XCTAssertNil(try store.files("missing"))
        try "tamper".write(toFile: a.path, atomically: false, encoding: .utf8)
        assertUserError("Dosya kayıttan sonra değişmiş; yeni sürüm olarak içe aktarın.") { _ = try store.verifiedFile(a.id) }
        XCTAssertNoThrow(try store.verifiedFile(b.id), "aynı özetli sürüm klondur; birinin değişmesi diğerini bozmaz")
        XCTAssertNoThrow(try store.verifiedFile(b.id, sliced: true))
    }

    func testVersionNumberSkipsFolderOnDisk() throws {
        try FileManager.default.createDirectory(atPath: root.path + "/projects/test/outputs/atolyem/standart_v07", withIntermediateDirectories: true)
        XCTAssertEqual(try version().number, 8)
    }

    func testImportRejectsBadInput() {
        let model = Fixture.file("model.3mf"), sliced = Fixture.file("sliced.gcode.3mf")
        assertUserError("Katalogdan bir proje seçin.") { _ = try store.importVersion(project: "../test", variant: "std", modelPath: model, slicedPath: sliced) }
        assertUserError("Varyant adı küçük ASCII harf, rakam ve alt çizgiden oluşmalı.") { _ = try store.importVersion(project: "test", variant: "Std", modelPath: model, slicedPath: sliced) }
        assertUserError("Kaynak boş veya bir HTTPS MakerWorld bağlantısı olmalı.") {
            _ = try store.importVersion(project: "test", variant: "std", modelPath: model, slicedPath: sliced, source: "http://makerworld.com/x")
        }
        assertUserError("Dilimlenmiş dosyada .gcode bulunamadı. Studio’dan dilimlenmiş tabla dışa aktarın.") {
            _ = try store.importVersion(project: "test", variant: "std", modelPath: model, slicedPath: model)
        }
        XCTAssertTrue(try store.indexFiles().isEmpty)
    }

    func testInitialFinishIsNotANewPrint() throws {
        XCTAssertNil(try observe("FINISH"))
        XCTAssertEqual(cloud.jobs, [])
    }

    func testUserCancelIsRecordedAsCancelledAndNotReviewable() throws {
        var report = PrinterReport()
        report.gcode_state = "RUNNING"
        report.task_id = "1"
        try cloud.observe(serial: serial, report: report)
        report.gcode_state = "FAILED"
        report.print_error = PrinterReport.userCancelledError
        XCTAssertNotNil(try cloud.observe(serial: serial, report: report))
        let job = try XCTUnwrap(cloud.jobs.first)
        XCTAssertEqual(job.state, PrintJob.cancelledState)
        XCTAssertFalse(job.isReviewable)
        assertUserError("Yalnız bitmiş ve değerlendirilmemiş iş değerlendirilebilir.") { try cloud.review(job.id, verdict: "failed") }
    }

    func testFailureWithOtherErrorStaysReviewable() throws {
        var report = PrinterReport()
        report.gcode_state = "RUNNING"
        report.task_id = "1"
        try cloud.observe(serial: serial, report: report)
        report.gcode_state = "FAILED"
        report.print_error = 1
        XCTAssertNotNil(try cloud.observe(serial: serial, report: report))
        XCTAssertEqual(cloud.jobs.first?.state, "FAILED")
    }

    func testReconnectDuplicateFinishAndReview() throws {
        let v = try version()
        _ = try observe("RUNNING", task: "1", file: "x")
        let id = try XCTUnwrap(try observe("FINISH", task: "1", file: "x"))
        XCTAssertNil(try observe("FINISH", task: "1", file: "x"))
        XCTAssertEqual(cloud.jobs.count, 1)
        XCTAssertEqual(store.jobFile(id), "x")
        assertUserError("Nihai onay için gerçekten bastığınız kayıtlı sürümü önce bağlayın.") { try cloud.review(id, verdict: "final") }
        try cloud.linkJob(id, versionID: v.id)
        try cloud.review(id, verdict: "final", note: "iyi")
        XCTAssertEqual(cloud.versions.first?.final, true)
        let job = try cloud.job(id)
        XCTAssertEqual([job.link_evidence, job.project, job.variant, job.verdict, job.note], ["user_confirmed", "test", "standart", "final", "iyi"])
        XCTAssertEqual(job.number, 1)
        assertUserError("Yalnız bitmiş ve değerlendirilmemiş iş değerlendirilebilir.") { try cloud.review(id, verdict: "revise") }
        assertUserError("İş bulunamadı veya değerlendirilmiş.") { try cloud.linkJob(id, versionID: v.id) }
    }

    func testFinalVerdictRecordsPrintedFeedbackOnceForMakerWorldSource() throws {
        let v = try cloud.importVersion(project: "test", variant: "standart", modelPath: Fixture.file("model.3mf"), slicedPath: Fixture.file("sliced.gcode.3mf"),
                                        source: "https://makerworld.com/tr/models/42")
        _ = try observe("RUNNING", task: "1")
        let id = try XCTUnwrap(try observe("FINISH", task: "1"))
        try cloud.linkJob(id, versionID: v.id)
        let linked = try cloud.job(id)
        let first = try XCTUnwrap(store.review(linked, verdict: "final", versions: cloud.versions).feedback)
        try cloud.review(id, verdict: "final")
        XCTAssertEqual(cloud.feedback.map(\.id), [first.id], "bulut yazımı yeniden denenirse geri bildirim çoğalmaz")
        XCTAssertEqual([first.model_id, first.event_type, first.notes], ["42", "printed", id])
    }

    func testInvalidVerdictAndSerialAreRejected() {
        assertUserError("Geçersiz sonuç.") { _ = try store.review(Fixture.job(state: "FINISH"), verdict: "good", versions: []) }
        assertUserError("Geçersiz yazıcı raporu.") { _ = try store.observe(serial: "../x", report: PrinterReport(), jobs: []) }
    }

    func testPreparedIsNotObservedAndCannotBeReviewed() throws {
        let v = try version()
        let id = try cloud.prepared(v.id)
        let job = try XCTUnwrap(cloud.jobs.first)
        XCTAssertEqual(job.id, id)
        XCTAssertTrue(job.isPrepared)
        XCTAssertEqual(job.link_evidence, "prepared_local")
        XCTAssertEqual(job.version_id, v.id)
        assertUserError { try cloud.review(id, verdict: "final") }
    }

    func testSentVersionBecomesFirstMatchingJob() throws {
        let v = try version()
        try cloud.reserveSend(versionID: v.id, serial: serial, fileName: v.printerFileName)
        let reserved = try XCTUnwrap(cloud.jobs.first)
        var other = PrinterReport()
        other.gcode_state = "RUNNING"
        other.subtask_name = "baska_dosya"
        other.task_id = "1"
        try cloud.observe(serial: serial, report: other)
        XCTAssertEqual(cloud.jobs.first?.link_evidence, "unmatched")
        _ = try observe("FINISH", task: "1")
        var sent = PrinterReport()
        sent.gcode_state = "PREPARE"
        sent.subtask_name = String(v.printerFileName.dropLast(".gcode.3mf".count))
        sent.task_id = "2"
        try cloud.observe(serial: serial, report: sent)
        let job = try cloud.job(reserved.id)
        XCTAssertEqual(job.state, "PREPARE")
        XCTAssertEqual(job.version_id, v.id)
        XCTAssertEqual(job.link_evidence, "sent_from_app")
        XCTAssertEqual(cloud.jobs.count, 2)
        XCTAssertEqual(store.setting("sent:" + serial), "")
        let id = try XCTUnwrap(try observe("FINISH", task: "2"))
        XCTAssertEqual(id, reserved.id)
        assertUserError("Yalnız bitmiş ve değerlendirilmemiş iş değerlendirilebilir.") { try cloud.review(id, verdict: "final") }
        let build = try cloud.build(XCTUnwrap(try cloud.job(id).build_id))
        XCTAssertTrue(BuildRules.progress(build, jobs: cloud.jobs).awaitsReview, "gönderilen baskı işine bağlanır, iş bir kez değerlendirilir")
        try cloud.reviewBuild(build.id, liked: true)
        try cloud.setFinal(v.id)
        XCTAssertEqual(cloud.versions.first?.final, true)
    }

    func testSendRecordNeedsIntactFileAndExpires() throws {
        let v = try version()
        try cloud.reserveSend(versionID: v.id, serial: serial, fileName: v.printerFileName)
        let reserved = try XCTUnwrap(cloud.jobs.first)
        try store.setSetting("sent:" + serial, JSONText.object([("job", reserved.id), ("file", v.printerFileName), ("at", String(Date().timeIntervalSince1970 - ArchiveStore.sendWindow - 1))]))
        var report = PrinterReport()
        report.gcode_state = "RUNNING"
        report.gcode_file = v.printerFileName
        try cloud.observe(serial: serial, report: report)
        XCTAssertEqual(cloud.jobs.map(\.link_evidence), ["unmatched"], "süresi dolan rezervasyon silinir")
        XCTAssertEqual(store.setting("sent:" + serial), "")
        try cloud.reserveSend(versionID: v.id, serial: serial, fileName: v.printerFileName)
        try cloud.cancelSend(serial: serial)
        XCTAssertEqual(store.setting("sent:" + serial), "")
        XCTAssertEqual(cloud.jobs.count, 1)
        try "tamper".write(toFile: XCTUnwrap(try store.files(v.id)).sliced, atomically: false, encoding: .utf8)
        assertUserError("Dosya kayıttan sonra değişmiş; yeni sürüm olarak içe aktarın.") { try cloud.reserveSend(versionID: v.id, serial: serial, fileName: v.printerFileName) }
        assertUserError("Geçersiz yazıcı seri numarası.") { try cloud.reserveSend(versionID: v.id, serial: "../x", fileName: v.printerFileName) }
    }

    func testPrinterFileNameIsAcceptedByUploader() throws {
        let v = try version()
        XCTAssertTrue(v.printerFileName.hasPrefix("standart_v01_" + v.id.prefix(6)))
        XCTAssertNoThrow(try PrinterAddress.validateFileName(v.printerFileName))
    }

    /// Biten işin dosyası yazıcıdan indirilmiş gibi `incomingFile`'a kopyalanıp arşivlenir.
    private func archivePrinted(_ fixture: String, task: String) throws -> ArchiveVersion? {
        _ = try observe("RUNNING", task: task)
        let id = try XCTUnwrap(try observe("FINISH", task: task))
        let incoming = store.incomingFile()
        try FileManager.default.copyItem(atPath: Fixture.file(fixture), toPath: incoming)
        defer { XCTAssertFalse(FileManager.default.fileExists(atPath: incoming)) }
        return try cloud.archivePrinted(jobID: id, file: incoming, name: "/cache/Kapi_Kolu.gcode.3mf")
    }

    func testPrintedFileBecomesVersionOfProjectNamedFromModel() throws {
        let v = try XCTUnwrap(try archivePrinted("printed.gcode.3mf", task: "1"))
        XCTAssertEqual(v.project, "kapi_kolu_aski")
        XCTAssertEqual(v.variant, "160mm_profil")
        let files = try XCTUnwrap(try store.files(v.id))
        XCTAssertEqual(files.path, files.sliced)
        XCTAssertEqual(files.sha, files.sliced_sha)
        XCTAssertEqual(v.note, "Yazıcıdan alındı: Kapi_Kolu.gcode.3mf", "SD karttaki klasör yolu nota girmez")
        XCTAssertEqual(cloud.projects.map(\.id), [v.project], "yeni proje buluta yazılacak sonuçta döner")
        XCTAssertEqual(cloud.projects.first?.name, "Kapı Kolu & Askı")
        XCTAssertFalse(v.design.isEmpty, "aynı modelin sonraki baskısı projeyi sürümden bulur")
        let job = try XCTUnwrap(cloud.jobs.first)
        XCTAssertEqual(job.version_id, v.id)
        XCTAssertEqual(job.project, v.project)
        XCTAssertEqual(job.link_evidence, "printer_file")
        XCTAssertEqual(try store.verifiedFile(v.id), files.path)
        try cloud.review(job.id, verdict: "final")
        XCTAssertEqual(cloud.versions.first?.final, true)
    }

    func testReprintReusesVersionAndSameModelReusesProject() throws {
        let first = try XCTUnwrap(try archivePrinted("printed.gcode.3mf", task: "1"))
        let again = try XCTUnwrap(try archivePrinted("printed.gcode.3mf", task: "2"))
        XCTAssertEqual(again.id, first.id)
        let revised = try XCTUnwrap(try archivePrinted("printed_b.gcode.3mf", task: "3"))
        XCTAssertEqual(revised.project, first.project)
        XCTAssertEqual(revised.number, 2)
        XCTAssertEqual(cloud.versions.count, 2)
        XCTAssertEqual(cloud.projects.count, 1)
    }

    func testFileWithoutModelInfoIsNamedAfterPrinterFile() throws {
        let v = try XCTUnwrap(try archivePrinted("sliced.gcode.3mf", task: "1"))
        XCTAssertEqual(v.project, "kapi_kolu")
        XCTAssertEqual(v.variant, "standart")
    }

    func testLinkedJobIsNotArchivedAgain() throws {
        let v = try version()
        try cloud.reserveSend(versionID: v.id, serial: serial, fileName: v.printerFileName)
        var sent = PrinterReport()
        sent.gcode_state = "RUNNING"
        sent.gcode_file = v.printerFileName
        sent.task_id = "1"
        try cloud.observe(serial: serial, report: sent)
        let id = try XCTUnwrap(try observe("FINISH", task: "1"))
        XCTAssertFalse(ArchiveStore.needsPrintedFile(try cloud.job(id)))
        let incoming = store.incomingFile()
        try FileManager.default.copyItem(atPath: Fixture.file("printed.gcode.3mf"), toPath: incoming)
        XCTAssertNil(try cloud.archivePrinted(jobID: id, file: incoming, name: "x.gcode.3mf"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: incoming))
        XCTAssertEqual(cloud.versions.count, 1)
    }

    func testFileOutsideArchiveIsRejected() throws {
        _ = try observe("RUNNING", task: "1")
        let id = try XCTUnwrap(try observe("FINISH", task: "1"))
        let outside = root.appendingPathComponent("printed.gcode.3mf").path
        try FileManager.default.copyItem(atPath: Fixture.file("printed.gcode.3mf"), toPath: outside)
        assertUserError("Güvenli olmayan geçici dosya.") { _ = try cloud.archivePrinted(jobID: id, file: outside, name: "x.gcode.3mf") }
    }

    func testSourceIsRememberedForLaterPrintsOfSameModel() throws {
        let first = try XCTUnwrap(try archivePrinted("printed.gcode.3mf", task: "1"))
        let url = "https://makerworld.com/en/models/1234567-kapi#profileId-7654321"
        try cloud.setSource(versionID: first.id, url: url)
        XCTAssertEqual(try cloud.version(first.id).source, url)
        let revised = try XCTUnwrap(try archivePrinted("printed_b.gcode.3mf", task: "2"))
        XCTAssertEqual(revised.source, url)
        assertUserError("Kaynak boş veya bir HTTPS MakerWorld bağlantısı olmalı.") { try cloud.setSource(versionID: first.id, url: "https://example.com/x") }
    }

    func testJobSurvivesRestart() throws {
        _ = try observe("RUNNING", task: "a")
        store = try ArchiveStore(root: root.path)
        cloud = MemoryCloud(store: store, jobs: cloud.jobs)
        XCTAssertNotNil(try observe("FINISH", task: "a"))
        XCTAssertEqual(cloud.jobs.count, 1)
    }

    func testNewTaskDoesNotCompleteOldJob() throws {
        _ = try observe("RUNNING", task: "a")
        XCTAssertNil(try observe("FINISH", task: "b"))
        XCTAssertEqual(cloud.jobs.first?.state, "RUNNING")
    }

    func testIdleClearsTrackedJob() throws {
        _ = try observe("RUNNING", task: "a")
        XCTAssertNil(try observe("IDLE"))
        XCTAssertNil(try observe("FINISH", task: "a"))
        XCTAssertEqual(cloud.jobs.first?.state, "RUNNING")
        XCTAssertEqual(store.setting("observer:" + serial), "{\"state\": \"IDLE\"}")
    }

    func testFilamentIsValidatedAndTrimmed() throws {
        let saved = try FilamentRules.validated(Filament(id: "s1", brand: " Porima ", material: "PLA Silk", color: " Gümüş ", hex: "c0c0c0", profile: "GFL96", created: ""))
        XCTAssertEqual([saved.brand, saved.material, saved.color, saved.hex, saved.profile], ["Porima", "PLA Silk", "Gümüş", "C0C0C0", "GFL96"])
        func spool(brand: String = "A", material: String = "PLA", hex: String = "0000FF", profile: String = "", id: String = "s1") -> Filament {
            Filament(id: id, brand: brand, material: material, color: "Mavi", hex: hex, profile: profile, created: "")
        }
        assertUserError("Marka için kısa bir metin girin.") { _ = try FilamentRules.validated(spool(brand: " ")) }
        assertUserError { _ = try FilamentRules.validated(spool(material: "PLA\nx")) }
        assertUserError("Renk kodu RRGGBB biçiminde olmalı.") { _ = try FilamentRules.validated(spool(hex: "0000FFFF")) }
        assertUserError("Geçersiz Studio profili.") { _ = try FilamentRules.validated(spool(profile: "../x")) }
        assertUserError("Geçersiz makara kimliği.") { _ = try FilamentRules.validated(spool(id: "a/b")) }
    }

    func testProjectCreation() throws {
        let project = try store.createProject(id: "kablo_kutusu", title: "Kablo \"kutusu\"")
        XCTAssertEqual(project, Project(id: "kablo_kutusu", name: "Kablo \"kutusu\"", status: "prototype"))
        XCTAssertEqual(try store.projects().map(\.id), ["kablo_kutusu", "test"])
        // Ad yalnız bulut kaydındadır: manifest adı taşımaz, README ve katalog satırı yazılmaz.
        XCTAssertEqual(try store.projects().first?.name, "kablo_kutusu")
        let manifest = try String(contentsOfFile: root.path + "/projects/kablo_kutusu/manifest.yaml")
        XCTAssertEqual(manifest, "schema_version: 1\nid: kablo_kutusu\nstatus: prototype\nprinter: Bambu Lab A1\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + "/projects/kablo_kutusu/README.md"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + "/PROJECT_CATALOG.md"))
        for folder in ["references", "work", "diagnostics", "outputs"] {
            XCTAssertTrue(ArchiveFiles.isDirectory(root.path + "/projects/kablo_kutusu/" + folder))
        }
        assertUserError("Bu proje kimliği zaten kullanılıyor.") { _ = try store.createProject(id: "kablo_kutusu", title: "duplicate") }
        assertUserError("Proje kimliği küçük ASCII harf, rakam ve alt çizgiden oluşmalı.") { _ = try store.createProject(id: "../escape", title: "invalid") }
        assertUserError("Kısa bir proje adı girin.") { _ = try store.createProject(id: "bos", title: "  ") }
    }

    func testSymlinkedManifestIsSkipped() throws {
        try FileManager.default.createDirectory(atPath: root.path + "/projects/link", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root.path + "/projects/link/manifest.yaml", withDestinationPath: root.path + "/projects/test/manifest.yaml")
        XCTAssertEqual(try store.projects().map(\.id), ["test"])
    }
}
