import XCTest
@testable import AtolyemKit

final class RetentionTests: XCTestCase {
    private var root: URL!
    private var store: ArchiveStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects"), withIntermediateDirectories: true)
        store = try ArchiveStore(root: root.path)
        _ = try store.createProject(id: "kapak", title: "Kapak")
    }

    override func tearDownWithError() throws {
        store = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func versions(_ count: Int, variant: String = "beyaz") throws -> [ArchiveVersion] {
        try (0..<count).map { _ in
            let model = try Fixture.source([(1, "", ["A"])]), sliced = try Fixture.sliced(plates: [(1, ["A"])])
            return try store.importVersion(project: "kapak", variant: variant, modelPath: model, slicedPath: sliced)
        }
    }

    private func job(_ version: ArchiveVersion, _ state: String, ended: String? = nil) -> PrintJob {
        PrintJob(id: UUID().uuidString, version_id: version.id, project: version.project, variant: version.variant, number: version.number,
                 state: state, started: "2026-12-01T10:00:00+03:00", ended: ended, link_evidence: "printer_file")
    }

    func testOnlyTheLatestFinishedVersionIsTrackedAndLaterDraftsStayLocal() throws {
        let all = try versions(12)
        let v10 = all[9]
        let jobs = [job(all[2], "FINISH", ended: "2026-12-01T12:00:00+03:00"), job(v10, "FINISH", ended: "2026-12-02T12:00:00+03:00"),
                    job(all[11], PrintJob.preparedState)]

        let plan = RetentionRules.plan(versions: all, jobs: jobs)

        XCTAssertEqual(plan.tracked.map(\.number), [10])
        XCTAssertEqual(plan.superseded.map(\.version.number), Array(1...9))
        XCTAssertEqual(Set(plan.superseded.map(\.by.id)), [v10.id])
    }

    func testNewFinishSupersedesOlderVersionsAndTheirPrintHistoryStays() throws {
        let all = try versions(12)
        let (v10, v11, v12) = (all[9], all[10], all[11])
        let printed = job(v10, "FINISH", ended: "2026-12-02T12:00:00+03:00")
        let draftPreparation = job(v11, PrintJob.preparedState)
        let jobs = [printed, draftPreparation, job(v12, "FINISH", ended: "2026-12-03T12:00:00+03:00")]

        let plan = RetentionRules.plan(versions: [v10, v11, v12], jobs: jobs)
        let cleanup = try XCTUnwrap(RetentionRules.cleanup(plan.superseded, jobs: jobs))

        XCTAssertEqual(plan.tracked.map(\.id), [v12.id])
        XCTAssertEqual(cleanup.versions.map(\.id), [v10.id, v11.id])
        XCTAssertEqual(cleanup.jobs.map(\.id), [draftPreparation.id], "baskı geçmişi kayıtta kalır, yalnız hazırlık kaydı gider")
        XCTAssertEqual(cleanup.supersededBy, [v10.id: v12.id, v11.id: v12.id])
        XCTAssertTrue(cleanup.versions.allSatisfy(\.keep), "geri alınan sürüm sonraki çalışmada yeniden silinmez")
        XCTAssertTrue(cleanup.isRetention)

        try store.trash(cleanup)
        XCTAssertNil(try store.files(v10.id), "dosyalar geri alınabilir çöpe taşınır")
        XCTAssertNotNil(try store.files(v12.id))
        try store.restoreTrash(id: cleanup.id)
        XCTAssertNotNil(try store.files(v10.id))
    }

    func testKeptAndFinalVersionsAreTrackedAndNeverSuperseded() throws {
        let all = try versions(3)
        var final = all[1]
        final.final = true
        let kept = RetentionRules.keeping(all[0], true)
        let jobs = [job(all[1], "FINISH", ended: "2026-12-01T12:00:00+03:00"), job(all[2], "FINISH", ended: "2026-12-02T12:00:00+03:00")]

        let plan = RetentionRules.plan(versions: [kept, final, all[2]], jobs: jobs)

        XCTAssertEqual(plan.tracked.map(\.number), [1, 2, 3])
        XCTAssertTrue(plan.superseded.isEmpty)
        XCTAssertFalse(RetentionRules.keeping(kept, false).keep)
    }

    func testCancelledFailedOrRunningPrintDoesNotSupersede() throws {
        let all = try versions(3)
        let (v1, v2, v3) = (all[0], all[1], all[2])
        let finished = job(v2, "FINISH", ended: "2026-12-01T12:00:00+03:00")

        for state in [PrintJob.cancelledState, "FAILED", "RUNNING", PrintJob.sentState] {
            let plan = RetentionRules.plan(versions: all, jobs: [finished, job(v3, state, ended: "2026-12-02T12:00:00+03:00")])
            XCTAssertEqual(plan.tracked.map(\.id), [v2.id], state)
            XCTAssertEqual(plan.superseded.map(\.version.id), [v1.id], state)
        }
    }

    func testLatestFinishIsByEndTimeAndActiveOrOtherVariantVersionsStay() throws {
        let all = try versions(3), other = try versions(1, variant: "siyah")
        let (v1, v2, v3) = (all[0], all[1], all[2])
        let jobs = [job(v3, "FINISH", ended: "2026-12-01T12:00:00+03:00"), job(v2, "FINISH", ended: "2026-12-05T12:00:00+03:00"),
                    job(v1, "RUNNING")]

        let plan = RetentionRules.plan(versions: all + other, jobs: jobs)

        XCTAssertEqual(plan.tracked.map(\.id), [v2.id], "en son biten baskı numaradan önce gelir")
        XCTAssertTrue(plan.superseded.isEmpty, "süren baskının sürümü ve sonraki numara silinmez; başka varyant etkilenmez")
    }

    func testCleanupStaysWithinTheChangeLimits() throws {
        let newest = try versions(1)[0]
        let superseded = (0..<(CleanupRules.itemLimit + 5)).map { index in
            Supersession(version: ArchiveVersion(id: "v\(index)", project: "kapak", variant: "beyaz", number: index, created: newest.created), by: newest)
        }

        let cleanup = try XCTUnwrap(RetentionRules.cleanup(superseded, jobs: []))

        XCTAssertEqual(cleanup.versions.count, CleanupRules.itemLimit)
        XCTAssertNil(RetentionRules.cleanup([], jobs: []))
    }

    func testGitRulesTrackOnlyListedVersionFoldersAndKeepOtherLines() throws {
        let all = try versions(2)
        try "*.log\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)

        XCTAssertTrue(try store.writeGitRules(tracked: [all[1]]))
        XCTAssertFalse(try store.writeGitRules(tracked: [all[1]]), "aynı içerik dosyaya dokunmaz")
        try git("init", "-q")
        XCTAssertTrue(try ignored("projects/kapak/outputs/atolyem/beyaz_v01/beyaz_v01.gcode.3mf"))
        XCTAssertFalse(try ignored("projects/kapak/outputs/atolyem/beyaz_v02/beyaz_v02.gcode.3mf"))
        XCTAssertFalse(try ignored("projects/kapak/manifest.yaml"))

        try store.writeGitRules(tracked: [all[0]])
        let text = try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("*.log\n"))
        XCTAssertEqual(text.components(separatedBy: ArchiveStore.gitRulesBegin).count, 2, "blok yerinde yenilenir")
        XCTAssertTrue(try ignored("projects/kapak/outputs/atolyem/beyaz_v02/beyaz_v02.gcode.3mf"))
        XCTAssertFalse(try ignored("projects/kapak/outputs/atolyem/beyaz_v01/version.json"))
    }

    func testGitPatternEscapesWildcards() {
        XCTAssertEqual(ArchiveStore.gitPattern("projects/a/outputs/atolyem/[x]*_v01 "), "projects/a/outputs/atolyem/\\[x\\]\\*_v01\\ ")
        XCTAssertEqual(ArchiveStore.replacingBlock(in: "a", with: "b\n"), "a\nb\n")
    }

    @discardableResult
    private func git(_ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func ignored(_ path: String) throws -> Bool {
        try git("check-ignore", "-q", "--no-index", path) == 0
    }
}
