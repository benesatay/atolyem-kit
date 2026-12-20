import XCTest
@testable import AtolyemKit

final class PrintJobTests: XCTestCase {
    func testReviewableStatesMatchBackendReview() {
        // ArchiveStore.review yalnız bu durumlardaki işleri değerlendirir.
        XCTAssertEqual(PrintJob.reviewableStates, ["FINISH", "FAILED"])
    }

    func testFinishedJobAwaitsReviewUntilVerdictIsSaved() {
        XCTAssertTrue(Fixture.job(state: "FINISH").awaitsReview)
        XCTAssertTrue(Fixture.job(state: "FAILED", verdict: "").awaitsReview)
        XCTAssertFalse(Fixture.job(state: "FINISH", verdict: "final").awaitsReview)
        XCTAssertFalse(Fixture.job(state: "RUNNING").awaitsReview)
        XCTAssertFalse(Fixture.job(state: "prepared").awaitsReview)
    }

    func testVerdictRawValuesMatchBackend() {
        XCTAssertEqual(Verdict.allCases.map(\.rawValue), ["final", "revise", "failed"])
    }
}
