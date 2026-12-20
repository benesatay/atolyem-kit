import XCTest
@testable import AtolyemKit

final class CleanupTests: XCTestCase {
    private var root: URL!
    private var store: ArchiveStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects"), withIntermediateDirectories: true)
        store = try ArchiveStore(root: root.path)
    }

    override func tearDownWithError() throws {
        store = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("projects/" + relative).path)
    }

    private func version(_ project: String, variant: String = "beyaz") throws -> ArchiveVersion {
        let model = try Fixture.source([(1, "", ["A"])]), sliced = try Fixture.sliced(plates: [(1, ["A"])])
        return try store.importVersion(project: project, variant: variant, modelPath: model, slicedPath: sliced)
    }

    private func job(_ version: ArchiveVersion, state: String) -> PrintJob {
        PrintJob(id: UUID().uuidString, version_id: version.id, project: version.project, variant: version.variant, number: version.number,
                 state: state, started: "2026-12-01T10:00:00+03:00", link_evidence: "printer_file")
    }

    func testOnlyUnprintedVersionsAndEmptyProjectsArePlanned() throws {
        let stand = try store.createProject(id: "stand", title: "Stand")
        let draft = try version("stand"), printed = try version("stand"), sent = try version("stand")
        let empty = try store.createProject(id: "bos", title: "Boş")
        let prepared = job(draft, state: PrintJob.preparedState)
        let jobs = [prepared, job(printed, state: "FINISH"), job(sent, state: PrintJob.sentState)]
        let versions = [draft, printed, sent], projects = [stand, empty]

        let cleanup = try CleanupRules.plan(versionIDs: [draft.id, draft.id], projectIDs: ["bos"], versions: versions, projects: projects,
                                            jobs: jobs, builds: [])
        XCTAssertEqual(cleanup.versions.map(\.id), [draft.id], "aynı kimlik bir kez sayılır")
        XCTAssertEqual(cleanup.projects.map(\.id), ["bos"])
        XCTAssertEqual(cleanup.jobs.map(\.id), [prepared.id], "hazırlık kaydı sürümle birlikte gider")

        for refused in [printed.id, sent.id] {
            XCTAssertThrowsError(try CleanupRules.plan(versionIDs: [draft.id, refused], projectIDs: [], versions: versions, projects: projects,
                                                       jobs: jobs, builds: []), "biri reddedilirse hiçbiri silinmez")
        }
        XCTAssertThrowsError(try CleanupRules.plan(versionIDs: [], projectIDs: ["stand"], versions: versions, projects: projects, jobs: jobs, builds: []),
                             "sürümü kalan proje silinmez")
        XCTAssertThrowsError(try CleanupRules.plan(versionIDs: [], projectIDs: [], versions: versions, projects: projects, jobs: jobs, builds: []))
        XCTAssertThrowsError(try CleanupRules.plan(versionIDs: ["yok"], projectIDs: [], versions: versions, projects: projects, jobs: jobs, builds: []))
        let many = (0...CleanupRules.itemLimit).map { "v\($0)" }
        XCTAssertThrowsError(try CleanupRules.plan(versionIDs: many, projectIDs: [], versions: versions, projects: projects, jobs: jobs, builds: []))
    }

    func testProjectWithItsDraftVersionsIsPlannedButNotWithBuildsOrChildren() throws {
        let stand = try store.createProject(id: "stand", title: "Stand")
        let draft = try version("stand")
        let child = Project(id: "stand/alt", name: "Alt", status: "active")
        let prepared = job(draft, state: PrintJob.preparedState)
        let cleanup = try CleanupRules.plan(versionIDs: [draft.id], projectIDs: ["stand"], versions: [draft], projects: [stand],
                                            jobs: [prepared], builds: [])
        XCTAssertEqual(cleanup.projects.map(\.id), ["stand"])
        let build = PrintBuild(id: "b1", project: "stand", created: "2026-12-01T10:00:00+03:00")
        XCTAssertThrowsError(try CleanupRules.plan(versionIDs: [draft.id], projectIDs: ["stand"], versions: [draft], projects: [stand],
                                                   jobs: [prepared], builds: [build]))
        XCTAssertThrowsError(try CleanupRules.plan(versionIDs: [draft.id], projectIDs: ["stand"], versions: [draft], projects: [stand, child],
                                                   jobs: [prepared], builds: []))
    }

    func testTrashMovesFilesAndRestoreBringsThemBack() throws {
        let stand = try store.createProject(id: "stand", title: "Stand")
        let draft = try version("stand")
        let cleanup = try CleanupRules.plan(versionIDs: [draft.id], projectIDs: ["stand"], versions: [draft], projects: [stand], jobs: [], builds: [])

        try store.trash(cleanup)
        XCTAssertFalse(exists("stand"))
        XCTAssertEqual(try store.projects().map(\.id), [])
        XCTAssertEqual(try store.trashEntries(), [cleanup])
        XCTAssertThrowsError(try store.trash(cleanup), "aynı temizlik iki kez yapılmaz")

        try store.restoreTrash(id: cleanup.id)
        XCTAssertTrue(exists("stand/manifest.yaml"))
        XCTAssertNotNil(try store.files(draft.id), "sürümün dosyaları yeniden bulunur")
        XCTAssertEqual(try store.trashEntries(), [])
        XCTAssertNoThrow(try store.restoreTrash(id: cleanup.id), "ikinci geri alma bir şey yapmaz")
    }

    func testFailedTrashLeavesArchiveUntouched() throws {
        let stand = try store.createProject(id: "stand", title: "Stand")
        let draft = try version("stand")
        try Data("not".utf8).write(to: root.appendingPathComponent("projects/stand/notlar.txt"))
        let cleanup = try CleanupRules.plan(versionIDs: [draft.id], projectIDs: ["stand"], versions: [draft], projects: [stand], jobs: [], builds: [])

        XCTAssertThrowsError(try store.trash(cleanup), "dosya taşıyan proje klasörü çöpe gitmez")
        XCTAssertNotNil(try store.files(draft.id), "taşınan sürüm geri konur")
        XCTAssertTrue(exists("stand/notlar.txt"))
        XCTAssertEqual(try store.trashEntries(), [])
    }

    func testRestoreRefusesAReusedVersionNumber() throws {
        let stand = try store.createProject(id: "stand", title: "Stand")
        let draft = try version("stand")
        let cleanup = try CleanupRules.plan(versionIDs: [draft.id], projectIDs: [], versions: [draft], projects: [stand], jobs: [], builds: [])
        try store.trash(cleanup)
        let reused = try version("stand")
        XCTAssertEqual(reused.number, draft.number)

        XCTAssertThrowsError(try CleanupRules.validateRestore(cleanup, versions: [reused], projects: [stand]))
        XCTAssertNoThrow(try CleanupRules.validateRestore(cleanup, versions: [], projects: [stand]))
        XCTAssertThrowsError(try CleanupRules.validateRestore(cleanup, versions: [], projects: []), "sürümün projesi yoksa geri alınmaz")
        XCTAssertThrowsError(try store.restoreTrash(id: cleanup.id), "yeni sürümün klasörünün üstüne yazılmaz")
        XCTAssertEqual(try store.trashEntries().map(\.id), [cleanup.id])
    }

    func testReconcileRestoresUndoneAndPurgesExpired() {
        let now = Date()
        let fresh = Cleanup(id: "a", created: ISO8601DateFormatter().string(from: now), projects: [],
                            versions: [ArchiveVersion(id: "v1", project: "p", variant: "beyaz", number: 1, created: "")], jobs: [])
        let old = Cleanup(id: "b", created: ISO8601DateFormatter().string(from: now.addingTimeInterval(-CleanupRules.retention - CleanupRules.purgeGrace - 60)),
                          projects: [Project(id: "bos", name: "Boş", status: "active")], versions: [], jobs: [])
        let restored = ArchiveVersion(id: "v1", project: "p", variant: "beyaz", number: 1, created: "")
        let reopened = Project(id: "bos", name: "Boş", status: "active")

        XCTAssertEqual(CleanupRules.reconcile(trash: [fresh, old], cloud: [fresh, old], versions: [], projects: [], now: now),
                       CleanupReconciliation(restore: [], purge: [], expire: ["b"]))
        XCTAssertEqual(CleanupRules.reconcile(trash: [fresh, old], cloud: [], versions: [restored], projects: [reopened], now: now),
                       CleanupReconciliation(restore: ["a"], purge: ["b"], expire: []), "süresi dolan girdiyi aynı adla açılan proje geri getirmez")
        XCTAssertThrowsError(try CleanupRules.validateRestore(old, versions: [], projects: [], now: now), "süresi dolan temizlik geri alınmaz")
        XCTAssertEqual(CleanupRules.reconcile(trash: [fresh], cloud: [], versions: [], projects: [], now: now),
                       CleanupReconciliation(), "kaydı görünmeyen yeni girdi süresi dolana kadar bekler")
    }
}
