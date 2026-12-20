import XCTest
@testable import AtolyemKit

final class PrintJobDecodingTests: XCTestCase {
    /// Eksik ya da `null` alanlı bulut belgesi boş değerlerle çözülür.
    func testMissingAndNullFieldsDecodeAsEmpty() throws {
        let json = #"[{"id": "a", "state": "RUNNING", "started": "", "version_id": null, "verdict": null},"#
            + #" {"id": "b", "state": "FINISH", "started": "", "verdict": "final", "variant": "standart", "number": 1, "link_evidence": "sent_from_app"}]"#
        let jobs = try JSONDecoder().decode([PrintJob].self, from: Data(json.utf8))
        XCTAssertNil(jobs[0].verdict)
        XCTAssertNil(jobs[0].number)
        XCTAssertEqual(jobs[0].filaments, [])
        XCTAssertFalse(jobs[0].filamentCheckPending)
        XCTAssertFalse(jobs[0].isLinked)
        XCTAssertEqual(jobs[1].outcome, .final)
        XCTAssertEqual(jobs[1].versionLabel, "standart · V1")
    }
}
