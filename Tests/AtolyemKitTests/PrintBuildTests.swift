import XCTest
@testable import AtolyemKit

final class PrintBuildTests: XCTestCase {
    private var root: URL!
    private var store: ArchiveStore!
    private var cloud: MemoryCloud!
    private var clock = 0

    private let plan: [(number: Int, name: String, parts: [String])] = [
        (1, "01_test", ["Bar_3", "Nut"]), (2, "02_govde", ["Plate_3x5"]), (3, "03_govde", ["Bar_5", "Bar_5"]), (4, "04_vida", ["Screw", "Screw"]),
    ]

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects/test"), withIntermediateDirectories: true)
        try "status: accepted\n".write(to: root.appendingPathComponent("projects/test/manifest.yaml"), atomically: true, encoding: .utf8)
        store = try ArchiveStore(root: root.path)
        cloud = MemoryCloud(store: store)
    }

    override func tearDownWithError() throws {
        store = nil; cloud = nil
        try? FileManager.default.removeItem(at: root)
    }

    /// Buluttaki eski baskı: sürüme bağlı, işe bağlı değil.
    @discardableResult
    private func printed(_ version: ArchiveVersion, state: String = "FINISH", verdict: String? = nil, plate: Int? = nil) -> PrintJob {
        clock += 1
        let time = String(format: "2026-10-%02dT10:00:00+03:00", clock)
        let job = PrintJob(id: UUID().uuidString, version_id: version.id, project: version.project, variant: version.variant, number: version.number,
                           state: state, started: time, ended: time, verdict: verdict, link_evidence: "printer_file",
                           filaments: plate.map { [JobFilament(filament_id: "f", plate: $0)] } ?? [])
        cloud.write(job)
        return job
    }

    private func onlyBuild() throws -> PrintBuild {
        XCTAssertEqual(cloud.builds.count, 1)
        return try XCTUnwrap(cloud.builds.first)
    }

    func testPartsAreReadFromSourceAndSliceAlike() throws {
        let source = try PlateParts.planned(Fixture.source([(2, "govde", ["B", "A", "A"]), (1, "", ["C"])]))
        XCTAssertEqual(source.map(\.number), [1, 2])
        XCTAssertEqual(source.map(\.name), ["", "govde"])
        let sliced = try PlateParts.sliced(Fixture.sliced(plates: [(2, ["A", "B", "A"])], skipped: ["C"]))
        XCTAssertEqual(sliced[2], source[1].parts, "nesne sırası, iç parça adları ve atlanan nesne özeti değiştirmez")
        XCTAssertEqual(sliced[2]?.count, 16)
        XCTAssertNotEqual(PlateParts.fingerprint(["A", "B"]), PlateParts.fingerprint(["A", "A", "B"]), "adet özete girer")
        XCTAssertEqual(PlateParts.fingerprint([]), "")
    }

    /// Plansız iki yazıcı dosyası, planlı tablalar, ayrı kaynakla güncellenen tabla ve ayrı kaynaktan eklenen tabla tek işte birleşir.
    func testHistoryReconcilesIntoOneBuildAndIsIdempotent() throws {
        let first = try cloud.addVersion(variant: "standart", model: nil, sliced: Fixture.sliced(plates: [(1, ["Bar_3", "Nut"])]))
        let second = try cloud.addVersion(variant: "standart", model: nil, sliced: Fixture.sliced(plates: [(2, ["Plate_3x5"])]))
        let third = try cloud.addVersion(variant: "a1", model: Fixture.source(plan), sliced: Fixture.sliced(plates: [(3, ["Bar_5", "Bar_5"])]))
        let fourth = try cloud.addVersion(variant: "vida", model: Fixture.source(plan), sliced: Fixture.sliced(plates: [(4, ["Screw", "Screw"])]))
        let connector = try cloud.addVersion(variant: "baglanti", model: Fixture.source([(1, "09_baglanti", ["Connector", "Bearing"])]),
                                             sliced: Fixture.sliced(plates: [(1, ["Connector", "Bearing"])]))
        printed(first, verdict: "final"); printed(second, verdict: "final", plate: 1); printed(third, verdict: "final")
        let cancelled = printed(fourth, state: PrintJob.cancelledState); printed(fourth)
        _ = try cloud.prepared(connector.id)
        printed(connector)

        cloud.reconcileBuilds()
        let build = try onlyBuild()
        XCTAssertEqual(build.plates.map(\.number), [1, 2, 3, 4, 5])
        XCTAssertEqual(build.plates.map(\.name), ["01_test", "02_govde", "03_govde", "04_vida", "09_baglanti"])
        XCTAssertTrue(build.planned)
        let progress = BuildRules.progress(build, jobs: cloud.jobs)
        XCTAssertEqual(progress.plates.map(\.status), Array(repeating: .done, count: 5))
        XCTAssertEqual(progress.attempts.count, 6, "hazırlık kaydı deneme değildir")
        XCTAssertEqual(progress.plates[3].attempts.first?.id, cancelled.id)
        XCTAssertTrue(progress.unmatched.isEmpty)
        XCTAssertNil(build.verdict, "son baskılar değerlendirilmediği için beğeni sorulur")
        XCTAssertEqual(BuildRules.metrics(builds: cloud.builds, jobs: cloud.jobs), BuildMetrics(ongoing: 0, completed: 1, awaitingReview: 1, attempts: 6))

        let saved = (cloud.builds, cloud.jobs)
        let again = store.reconcileBuilds(versions: cloud.versions, builds: cloud.builds, jobs: cloud.jobs)
        XCTAssertTrue(again.builds.isEmpty && again.jobs.isEmpty)
        XCTAssertEqual(saved.0, cloud.builds); XCTAssertEqual(saved.1, cloud.jobs)
        try cloud.reviewBuild(build.id, liked: false)
        XCTAssertEqual(try cloud.build(build.id).isLiked, false)
    }

    func testAgreeingOldVerdictsBecomeTheBuildVerdict() throws {
        let version = try cloud.addVersion(variant: "tek", model: nil, sliced: Fixture.sliced(plates: [(1, ["A"])]))
        printed(version, state: "FAILED", verdict: "failed"); printed(version, verdict: "revise")
        cloud.reconcileBuilds()
        XCTAssertEqual(try onlyBuild().verdict, PrintBuild.disliked, "başarısız deneme beğeniyi belirlemez")
    }

    func testUnprovenPlateIsAskedOnceAndChangedPlateNeedsReprint() throws {
        let planned = try cloud.addVersion(variant: "a1", model: Fixture.source(plan), sliced: Fixture.sliced(plates: [(1, ["Bar_3", "Nut"])]))
        printed(planned)
        let other = try cloud.addVersion(variant: "standart", model: nil, sliced: Fixture.sliced(plates: [(1, ["Bar_3"])]))
        let stray = printed(other)
        cloud.reconcileBuilds()
        var build = try onlyBuild()
        XCTAssertEqual(try cloud.job(stray.id).build_id, build.id)
        XCTAssertNil(try cloud.job(stray.id).build_plate, "planlı işte eşleşmeyen yazıcı dosyası yeni tabla açmaz")
        XCTAssertEqual(BuildRules.progress(build, jobs: cloud.jobs).unmatched.map(\.id), [stray.id])
        try cloud.assignPlate(jobID: stray.id, plate: 2)
        XCTAssertEqual(BuildRules.progress(build, jobs: cloud.jobs).plates.map(\.status), [.done, .done, .waiting, .waiting])
        XCTAssertThrowsError(try cloud.reviewBuild(build.id, liked: true))

        var updated = plan
        updated[0].parts = ["Bar_3", "Nut", "Nut"]
        let update = try cloud.addVersion(variant: "a1", model: Fixture.source(updated), sliced: Fixture.sliced(plates: [(3, ["Bar_5", "Bar_5"])]))
        try cloud.linkBuild(jobID: printed(update).id)
        build = try onlyBuild()
        XCTAssertEqual(build.plates.map(\.number), [1, 2, 3, 4], "adı aynı tablanın parçaları güncellenir")
        XCTAssertEqual(BuildRules.progress(build, jobs: cloud.jobs).plates.map(\.status), [.waiting, .done, .done, .waiting],
                       "içeriği değişen tablanın eski baskısı saymaz")
    }

    /// Biten işe yalnız işin bir kısmını taşıyan sürümün yeni parçaları katılır; işin bütün tablalarını taşıyan yeni sürüm ve aynı
    /// tablaların baskısı yeni kopya açar; tablanın satırından seçilen işte yeniden basılır.
    func testCompletedBuildStartsNewCopyUnlessChosenOrPartialUpdateArrives() throws {
        let version = try cloud.addVersion(variant: "iki", model: nil, sliced: Fixture.sliced(plates: [(1, ["A"]), (2, ["B"])]))
        try cloud.linkBuild(jobID: printed(version).id, plate: 1)
        try cloud.linkBuild(jobID: printed(version).id, plate: 2)
        let first = try onlyBuild()
        XCTAssertTrue(BuildRules.progress(first, jobs: cloud.jobs).isComplete)
        try cloud.linkBuild(jobID: printed(version).id, plate: 1, intent: .build(first.id))
        XCTAssertEqual(BuildRules.attempts(try onlyBuild(), jobs: cloud.jobs).count, 3, "seçilen işte yeniden basılır")
        let extra = try cloud.addVersion(variant: "ek", model: nil, sliced: Fixture.sliced(plates: [(1, ["C"])]))
        try cloud.linkBuild(jobID: printed(extra).id)
        XCTAssertEqual(try onlyBuild().plates.map(\.number), [1, 2, 3], "işin bir kısmını taşıyan sürümün yeni parçaları işe eklenir")
        let again = try cloud.addVersion(variant: "tekrar", model: nil, sliced: Fixture.sliced(plates: [(1, ["A"])]))
        try cloud.linkBuild(jobID: printed(again).id)
        XCTAssertEqual(cloud.builds.count, 2, "biten işin aynı tablası yeni kopyadır")
        let whole = try cloud.addVersion(variant: "yeni", model: nil, sliced: Fixture.sliced(plates: [(1, ["A2"]), (2, ["B"]), (3, ["C"])]))
        try cloud.linkBuild(jobID: printed(whole).id, plate: 1)
        XCTAssertEqual(cloud.builds.count, 3, "işin bütün tablalarını taşıyan yeni sürüm, parçası değişse de yeni kopya açar")
        XCTAssertEqual(try cloud.build(first.id).plates.count, 3, "biten iş değişmez")
    }

    func testSendLinksChosenPlateOfMultiPlateSlice() throws {
        let version = try cloud.addVersion(variant: "a1", model: Fixture.source(plan),
                                           sliced: Fixture.sliced(plates: [(2, ["Plate_3x5"]), (3, ["Bar_5", "Bar_5"])]))
        try cloud.reserveSend(versionID: version.id, serial: "TESTSERIAL01", fileName: version.printerFileName, plate: 3)
        let job = try XCTUnwrap(cloud.jobs.first)
        XCTAssertEqual([job.state, job.build_id, job.build_plate.map(String.init)], [PrintJob.sentState, try onlyBuild().id, "3"])
        XCTAssertEqual(BuildRules.progress(try onlyBuild(), jobs: cloud.jobs).attempts, [], "gönderim kaydı deneme değildir")
    }

    func testOnlyUnprintedVersionIsRemoved() throws {
        let source = try Fixture.source(plan)
        let kept = try cloud.addVersion(variant: "beyaz", model: source, sliced: Fixture.sliced(plates: [(1, ["A"])]))
        let copy = try cloud.addVersion(variant: "petg", model: source, sliced: Fixture.sliced(plates: [(1, ["A", "A"])]))
        let prepared = try cloud.prepared(copy.id)
        printed(kept)
        XCTAssertThrowsError(try cloud.removeVersion(kept.id))
        try cloud.removeVersion(copy.id)
        XCTAssertEqual(cloud.versions.map(\.id), [kept.id])
        XCTAssertFalse(cloud.jobs.contains { $0.id == prepared })
        XCTAssertNil(try store.files(copy.id))
        XCTAssertNil(try store.indexFiles()[copy.id])
        XCTAssertNoThrow(try store.verifiedFile(kept.id), "silinen sürümle aynı kaynağı paylaşan sürüm bozulmaz")
    }

    /// D-2: bulut kaydı güvenilmez; arşiv dışına çıkan ya da başka sürüme ait klasör silinmez.
    func testRemoveRefusesFoldersOutsideTheVersionOutputs() throws {
        let version = try cloud.addVersion(variant: "beyaz", model: nil, sliced: Fixture.sliced(plates: [(1, ["A"])]))
        let victim = root.appendingPathComponent("victim")
        try FileManager.default.createDirectory(at: victim, withIntermediateDirectories: true)
        try "x".write(to: victim.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)
        func forged(project: String? = nil, variant: String? = nil) -> ArchiveVersion {
            ArchiveVersion(id: version.id, project: project ?? version.project, variant: variant ?? version.variant, number: version.number, created: version.created)
        }
        for bad in [forged(project: "../victim"), forged(project: ".."), forged(project: "test/.."), forged(project: ""), forged(project: "/test"), forged(project: "test//x"), forged(project: "test/"),
                    forged(project: "a\\b"), forged(project: "test/../../victim"),
                    forged(variant: "../../../../victim"), forged(variant: "a/b"), forged(variant: ".."), forged(variant: "")] {
            XCTAssertThrowsError(try store.removeVersion(bad, jobs: []), "\(bad.project)|\(bad.variant)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.appendingPathComponent("keep.txt").path))
        XCTAssertNotNil(try store.files(version.id), "gerçek sürüm dokunulmadan kalır")
    }

    /// Canlıda iç içe proje kimliği `ust/alt`'tir; sürüm ekleme ve silme bu projede de çalışır.
    func testNestedProjectVersionCanBeAddedAndRemoved() throws {
        let nested = root.appendingPathComponent("projects/ust/alt")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try "title_tr: Alt\nstatus: accepted\n".write(to: nested.appendingPathComponent("manifest.yaml"), atomically: true, encoding: .utf8)
        let version = try cloud.addVersion(project: "ust/alt", variant: "beyaz", model: nil, sliced: Fixture.sliced(plates: [(1, ["A"])]))
        XCTAssertEqual(version.project, "ust/alt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: nested.path + "/outputs/atolyem/beyaz_v01"))
        try cloud.removeVersion(version.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: nested.path + "/outputs/atolyem/beyaz_v01"))
    }

    func testRemoveRefusesAFolderWhoseVersionFileHasAnotherID() throws {
        let source = try Fixture.source(plan)
        let first = try cloud.addVersion(variant: "beyaz", model: source, sliced: Fixture.sliced(plates: [(1, ["A"])]))
        let second = try cloud.addVersion(variant: "petg", model: source, sliced: Fixture.sliced(plates: [(1, ["A"])]))
        let forged = ArchiveVersion(id: second.id, project: first.project, variant: first.variant, number: first.number, created: second.created)
        XCTAssertThrowsError(try store.removeVersion(forged, jobs: []))
        XCTAssertNotNil(try store.files(first.id), "kimliği uyuşmayan kayıt başka sürümün klasörünü silemez")
        XCTAssertNoThrow(try store.removeVersion(second, jobs: []), "kendi klasörü silinir")
    }

    func testFinalVersionNeedsAFinishedPrint() throws {
        let version = try cloud.addVersion(variant: "tek", model: nil, sliced: Fixture.sliced(plates: [(1, ["A"])]))
        XCTAssertThrowsError(try cloud.setFinal(version.id))
        printed(version)
        try cloud.setFinal(version.id)
        XCTAssertEqual(cloud.versions.first?.final, true)
    }

    /// Basılan sürüm son baskısının işine ve tablasına, basılmamış sürüm aynı modelin en yeni işine düşer; gerisi grupsuz kalır.
    func testVersionsGroupByTheirBuildInPlateOrder() {
        let plates = (1...3).map { BuildPlate(number: $0, name: "", parts: "") }
        let old = PrintBuild(id: "b0", project: "p", design: "d", created: "2026-10-01", plates: plates)
        let current = PrintBuild(id: "b1", project: "p", design: "d", created: "2026-10-05", plates: plates)
        func version(_ id: String, project: String = "p") -> ArchiveVersion {
            ArchiveVersion(id: id, project: project, variant: "a1", number: 1, created: "2026-10-0" + id.suffix(1), design: "d")
        }
        func job(_ version: String, build: String?, plate: Int?, state: String = "FINISH", day: Int) -> PrintJob {
            PrintJob(id: version + "-\(day)", version_id: version, state: state, started: "2026-10-\(10 + day)", link_evidence: "printer_file",
                     build_id: build, build_plate: plate)
        }
        let jobs = [job("v1", build: "b1", plate: 3, day: 1), job("v2", build: "b1", plate: 1, day: 2),
                    job("v3", build: nil, plate: nil, state: PrintJob.preparedState, day: 3),
                    job("v4", build: "b0", plate: 1, day: 4), job("v5", build: nil, plate: nil, day: 5),
                    job("v7", build: "b0", plate: 2, day: 6), job("v7", build: "b1", plate: 2, day: 7)]
        let versions = ["v3", "v4", "v1", "v2", "v5"].map { version($0) } + [version("v6", project: "q"), version("v7")]

        let groups = BuildRules.groups(versions: versions, builds: [old, current], jobs: jobs)

        XCTAssertEqual(groups.map(\.id), ["b1", "b0", ""])
        XCTAssertEqual(groups[0].versions.map(\.id), ["v2", "v7", "v1", "v3"], "tabla sırası; basılmamış sürüm sonda")
        XCTAssertEqual(groups[0].versions.map(\.plate?.number), [1, 2, 3, nil])
        XCTAssertEqual(groups[0].progress?.done, 3)
        XCTAssertEqual(groups[1].versions.map(\.id), ["v4"])
        XCTAssertEqual(groups[2].versions.map(\.id), ["v5", "v6"], "işe bağlanmamış baskı ve işi olmayan proje grupsuz")
        XCTAssertNil(groups[2].progress)
    }
}
