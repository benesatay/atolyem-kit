import XCTest
@testable import AtolyemKit

final class ProjectLifecycleTests: XCTestCase {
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

    func testProjectOpensWithItsFirstVersion() throws {
        let model = try Fixture.source([(1, "", ["A"])]), sliced = try Fixture.sliced(plates: [(1, ["A"])])
        let (project, version) = try store.createProject(id: "stand", title: "Stand") { project in
            try store.importVersion(project: project.id, variant: "beyaz", modelPath: model, slicedPath: sliced)
        }
        XCTAssertEqual(project.id, "stand")
        XCTAssertEqual(version.project, "stand")
        XCTAssertEqual(try store.projects().map(\.id), ["stand"])
    }

    func testFailedFirstVersionLeavesNoProject() throws {
        XCTAssertThrowsError(try store.createProject(id: "stand", title: "Stand") { project in
            try store.importVersion(project: project.id, variant: "beyaz", modelPath: "/yok.3mf", slicedPath: "/yok.gcode.3mf")
        })
        XCTAssertFalse(exists("stand"))
        XCTAssertEqual(try store.projects().map(\.id), [])
        XCTAssertNoThrow(try store.createProject(id: "stand", title: "Stand"), "aynı adla yeniden denemek ikinci klasör açmaz")
    }

    func testOnlyVersionlessProjectIsRemoved() throws {
        let model = try Fixture.source([(1, "", ["A"])]), sliced = try Fixture.sliced(plates: [(1, ["A"])])
        let (_, version) = try store.createProject(id: "dolu", title: "Dolu") { project in
            try store.importVersion(project: project.id, variant: "beyaz", modelPath: model, slicedPath: sliced)
        }
        _ = try store.createProject(id: "bos", title: "Boş")
        XCTAssertThrowsError(try store.removeEmptyProject("dolu", versions: [version]))
        try store.removeEmptyProject("bos", versions: [version])
        XCTAssertFalse(exists("bos"))
        XCTAssertNoThrow(try store.removeEmptyProject("bos", versions: [version]), "klasörü olmayan proje yeniden silinebilir")
        XCTAssertTrue(exists("dolu/manifest.yaml"))
    }

    /// Bulut kaydı güvenilmez: dosya taşıyan, arşiv dışına çıkan ya da bağlantı olan klasör silinmez.
    func testRemoveRefusesFoldersWithFilesOrOutsideProjects() throws {
        _ = try store.createProject(id: "notlu", title: "Notlu")
        try "x".write(to: root.appendingPathComponent("projects/notlu/references/not.txt"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.removeEmptyProject("notlu", versions: []))
        XCTAssertTrue(exists("notlu/references/not.txt"))

        _ = try store.createProject(id: "ust", title: "Üst")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects/ust/alt"), withIntermediateDirectories: true)
        try "status: accepted\n".write(to: root.appendingPathComponent("projects/ust/alt/manifest.yaml"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.removeEmptyProject("ust", versions: []), "iç içe proje taşıyan klasör silinmez")

        let victim = root.appendingPathComponent("victim")
        try FileManager.default.createDirectory(at: victim, withIntermediateDirectories: true)
        try "status: accepted\n".write(to: victim.appendingPathComponent("manifest.yaml"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("projects/link"), withDestinationURL: victim)
        for bad in ["../victim", "..", "", "/victim", "link", "notlu/..", "a\\b"] {
            XCTAssertThrowsError(try store.removeEmptyProject(bad, versions: []), bad)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.appendingPathComponent("manifest.yaml").path))
        XCTAssertTrue(exists("ust/alt/manifest.yaml"))
    }

    func testFinderMetadataDoesNotKeepAnEmptyProject() throws {
        _ = try store.createProject(id: "bos", title: "Boş")
        try Data().write(to: root.appendingPathComponent("projects/bos/.DS_Store"))
        try Data().write(to: root.appendingPathComponent("projects/bos/outputs/.DS_Store"))
        try store.removeEmptyProject("bos", versions: [])
        XCTAssertFalse(exists("bos"))
    }

    /// Başka cihazdan silinen kaydın boş klasörü kalkar; listelenen ya da dosya taşıyan klasöre dokunulmaz.
    func testUnlistedEmptyProjectsAreSwept() throws {
        _ = try store.createProject(id: "silinen", title: "Silinen")
        _ = try store.createProject(id: "listede", title: "Listede")
        _ = try store.createProject(id: "notlu", title: "Notlu")
        try "x".write(to: root.appendingPathComponent("projects/notlu/references/not.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try store.removeUnlistedEmptyProjects(listed: ["listede"]), ["silinen"])
        XCTAssertFalse(exists("silinen"))
        XCTAssertTrue(exists("listede/manifest.yaml"))
        XCTAssertTrue(exists("notlu/references/not.txt"))
    }
}
