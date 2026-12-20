import XCTest
@testable import AtolyemKit

final class PrintLessonTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { root.appendingPathComponent("projects/main/part/diagnostics/print_results/run.json") }
    private var store: ArchiveStore!
    private var job = PrintJob(id: "run", version_id: "v", project: "main/part", state: "FINISH", started: "",
                               link_evidence: "sent_from_app", filaments: [JobFilament(filament_id: "a", plate: 3)], build_plate: 5)
    private let result: [String: Any] = [
        "job": "run", "version": "v", "plate": 3, "confirmed": ["Brim vardı."], "observations": ["Köşe kalktı."],
        "experiments": ["İlk katmanı 20 mm/s dene."], "unknown": ["Nedeni"], "sourcePath": "/private/test"
    ]

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        store = try ArchiveStore(root: root.path)
    }

    override func tearDownWithError() throws {
        store = nil
        try FileManager.default.removeItem(at: root)
    }

    private func write(_ changes: [String: Any] = [:]) throws {
        let object = result.merging(changes) { _, new in new }
        try JSONSerialization.data(withJSONObject: object).write(to: file)
    }

    func testEndedAttemptsKeepEvidenceSeparateAndIgnoreExtraFields() throws {
        XCTAssertNil(try store.printLesson(for: job))
        try write()
        for state in ["FINISH", "FAILED", "CANCELLED"] {
            job.state = state
            let lesson = try XCTUnwrap(store.printLesson(for: job))
            XCTAssertEqual(lesson.plate, 3)
            XCTAssertEqual(lesson.confirmed, ["Brim vardı."])
            XCTAssertEqual(lesson.observations, ["Köşe kalktı."])
            XCTAssertEqual(lesson.experiments, ["İlk katmanı 20 mm/s dene."])
            XCTAssertEqual(lesson.unknown, ["Nedeni"])
            XCTAssertNil(lesson.calibration)
            let encoded = try JSONEncoder().encode(lesson)
            XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("sourcePath"))
        }
    }

    func testActiveAndUnlinkedJobsDoNotReadEvenMalformedResults() throws {
        try Data("invalid".utf8).write(to: file)
        XCTAssertThrowsError(try store.printLesson(for: job))
        job.state = "RUNNING"
        XCTAssertNil(try store.printLesson(for: job))
        job.state = "FINISH"
        job.version_id = nil
        XCTAssertNil(try store.printLesson(for: job))
    }

    func testResultMustMatchAttemptVersionAndSentPlateNotBuildOrder() throws {
        XCTAssertEqual(job.sentPlate, 3)
        for change: [String: Any] in [["job": "other"], ["version": "other"], ["plate": 5], ["plate": 0]] {
            try write(change)
            XCTAssertThrowsError(try store.printLesson(for: job))
        }
        job.filaments.append(JobFilament(filament_id: "b", plate: 4))
        XCTAssertNil(job.sentPlate)
        job.filaments = []
        XCTAssertNil(job.sentPlate)
    }

    func testSpoolAssignedAfterPrintingDoesNotIdentifyTheSlicedPlate() throws {
        try write()
        job.filaments = [JobFilament(filament_id: "a", plate: 1)]
        for evidence in ["printer_file", "user_confirmed"] {
            job.link_evidence = evidence
            XCTAssertNil(job.sentPlate)
            XCTAssertEqual(try store.printLesson(for: job)?.plate, 3)
        }
    }

    func testCalibrationNeedsContextAndAtLeastOneValidMeasurement() throws {
        var fields: [String: Any] = ["material": "PLA", "brand": "Test", "color": "Kırmızı"]
        let context: [String: Any] = ["printer": "A1", "profile": "Test PLA", "nozzleDiameter": 0.4]
        for values: [String: Any] in [[:], ["k": -1], ["flowRatio": 0], ["maxVolumetricSpeed": -1],
                                      ["k": 0, "printer": " "], ["k": 0, "profile": ""], ["k": 0, "nozzleDiameter": 0]] {
            fields["calibration"] = context.merging(values) { _, new in new }
            try write(fields)
            XCTAssertThrowsError(try store.printLesson(for: job))
        }
        fields["calibration"] = context.merging(["k": 0]) { _, new in new }
        try write(fields)
        XCTAssertEqual(try store.printLesson(for: job)?.calibration?.k, 0)
        fields["calibration"] = context.merging(["flowRatio": 0.98, "maxVolumetricSpeed": 12]) { _, new in new }
        try write(fields)
        let measurement = try XCTUnwrap(store.printLesson(for: job)?.calibration)
        XCTAssertEqual(measurement.flowRatio, 0.98)
        XCTAssertEqual(measurement.maxVolumetricSpeed, 12)
        for key in ["brand", "material", "color"] {
            try write(fields.filter { $0.key != key })
            XCTAssertThrowsError(try store.printLesson(for: job))
        }
    }

    func testTraversalAndPathsInExportedTextAreRejected() throws {
        try write()
        job.project = "main/../main/part"
        XCTAssertThrowsError(try store.printLesson(for: job))
        let invalid = PrintJob(id: "../run", version_id: "v", project: "main/part", state: "FINISH", started: "", link_evidence: "user_confirmed")
        XCTAssertThrowsError(try store.printLesson(for: invalid))
        job.project = "main/part"
        for value in ["/private/test", "Dosya: ~/test", "../test", "file:///test"] {
            try write(["observations": [value]])
            XCTAssertThrowsError(try store.printLesson(for: job))
        }
    }

    func testSymlinksInFileOrParentAreRejected() throws {
        try write()
        let target = root.appendingPathComponent("other")
        try FileManager.default.moveItem(at: file, to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertThrowsError(try store.printLesson(for: job))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: target, to: file)
        let folder = file.deletingLastPathComponent()
        try FileManager.default.moveItem(at: folder, to: target)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: target)
        XCTAssertThrowsError(try store.printLesson(for: job))
    }

    func testOnlyRegularFilesOfAtMost32KiBAreRead() throws {
        var data = try JSONSerialization.data(withJSONObject: result)
        data.append(Data(repeating: 32, count: 32 * 1024 - data.count))
        try data.write(to: file)
        XCTAssertNotNil(try store.printLesson(for: job))
        data.append(32)
        try data.write(to: file)
        XCTAssertThrowsError(try store.printLesson(for: job))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.printLesson(for: job))
    }
}
