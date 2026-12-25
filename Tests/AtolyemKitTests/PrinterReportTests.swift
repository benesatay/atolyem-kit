import XCTest
@testable import AtolyemKit

final class PrinterReportTests: XCTestCase {
    private func filter(_ json: String) throws -> PrinterReport? {
        try PrinterReport.filter(Data(json.utf8))
    }

    func testKeepsAllowedFieldsAndDropsControlFields() throws {
        let report = try XCTUnwrap(filter(#"{"print":{"mc_percent":64,"gcode_state":"RUNNING","task_id":42,"access_code":"neverforward"}}"#))
        var expected = PrinterReport()
        expected.mc_percent = 64
        expected.gcode_state = "RUNNING"
        expected.task_id = "42"
        XCTAssertEqual(report, expected)
    }

    func testRejectsOversizedAndOutOfRangeValues() {
        XCTAssertThrowsError(try PrinterReport.filter(Data(repeating: 0x20, count: PrinterReport.maxMessage + 1))) {
            XCTAssertEqual($0 as? PrinterReport.FilterError, .oversized)
        }
        XCTAssertThrowsError(try filter(#"{"print":{"mc_percent":999}}"#))
        XCTAssertThrowsError(try filter(#"{"print":{"mc_percent":NaN}}"#))
        XCTAssertThrowsError(try filter(#"{"print":{"bed_temper":true}}"#))
        XCTAssertThrowsError(try filter(#"{"print":{"gcode_state":{"x":1}}}"#))
    }

    func testIgnoresMessagesWithoutPrintObject() throws {
        XCTAssertNil(try filter(#"{"info":{"command":"get_version"}}"#))
        XCTAssertNil(try filter(#"[1,2]"#))
    }

    func testTruncatesLongText() throws {
        let long = String(repeating: "ğ", count: 600)
        XCTAssertEqual(try filter(#"{"print":{"subtask_name":"\#(long)"}}"#)?.subtask_name?.unicodeScalars.count, 500)
    }

    func testUserCancelIsNotAnActiveErrorOnlyAfterFailure() {
        var report = PrinterReport()
        XCTAssertFalse(report.hasActiveError)
        report.gcode_state = "FAILED"
        report.print_error = 0
        XCTAssertFalse(report.hasActiveError)
        report.print_error = PrinterReport.userCancelledError
        XCTAssertFalse(report.hasActiveError)
        report.gcode_state = "IDLE"
        XCTAssertTrue(report.hasActiveError)
        report.gcode_state = "FAILED"
        report.print_error = 50_348_045
        XCTAssertTrue(report.hasActiveError)
    }

    func testFileParseRejectionNeedsRetryAcknowledgementOnlyWhileIdle() {
        var report = PrinterReport()
        report.print_error = PrinterReport.fileParseError
        for state in ["FAILED", "IDLE"] {
            report.gcode_state = state
            XCTAssertTrue(report.requiresFileRetryAcknowledgement)
            XCTAssertFalse(report.hasActiveError)
        }
        for state in ["RUNNING", "PAUSE", "PREPARE", "FINISH"] {
            report.gcode_state = state
            XCTAssertFalse(report.requiresFileRetryAcknowledgement)
            XCTAssertTrue(report.hasActiveError)
        }
        report.gcode_state = "FAILED"
        report.print_error = PrinterReport.fileParseError + 1
        XCTAssertTrue(report.hasActiveError)
    }

    func testKeepsExternalSpoolAndDropsItsBadFields() throws {
        let report = try XCTUnwrap(filter(#"{"print":{"gcode_state":"RUNNING","vt_tray":{"tray_type":"PLA","tray_color":"000000FF","tray_info_idx":"GFL96","tray_sub_brands":"","remain":0,"k":0.02}}}"#))
        var spool = PrinterSpool()
        spool.tray_type = "PLA"
        spool.tray_color = "000000FF"
        spool.tray_info_idx = "GFL96"
        spool.tray_sub_brands = ""
        XCTAssertEqual(report.vt_tray, spool)
        let bad = try XCTUnwrap(filter(#"{"print":{"gcode_state":"RUNNING","vt_tray":{"tray_type":7,"tray_color":"silver"}}}"#))
        XCTAssertEqual(bad.gcode_state, "RUNNING")
        XCTAssertEqual(bad.vt_tray, PrinterSpool())
        XCTAssertNil(try filter(#"{"print":{"vt_tray":[1]}}"#)?.vt_tray)
    }

    func testSpoolDeltaKeepsEarlierSpoolFields() throws {
        var merged = try XCTUnwrap(filter(#"{"print":{"vt_tray":{"tray_type":"PLA","tray_info_idx":"GFL96"}}}"#))
        merged.merge(try XCTUnwrap(filter(#"{"print":{"vt_tray":{"tray_color":"C0C0C0FF"}}}"#)))
        XCTAssertEqual(merged.vt_tray?.tray_type, "PLA")
        XCTAssertEqual(merged.vt_tray?.tray_info_idx, "GFL96")
        XCTAssertEqual(merged.vt_tray?.tray_color, "C0C0C0FF")
    }

    func testChamberLightFollowsOnlyItsOwnReports() throws {
        var report = try XCTUnwrap(filter(#"{"print":{"lights_report":[{"node":"work_light","mode":"on"},{"node":"chamber_light","mode":"off"}]}}"#))
        XCTAssertEqual(report.chamberLight, .off)
        report.merge(try XCTUnwrap(filter(#"{"print":{"lights_report":[{"node":"chamber_light","mode":"on"}]}}"#)))
        report.merge(try XCTUnwrap(filter(#"{"print":{"lights_report":[{"node":"work_light","mode":"off"}]}}"#)))
        XCTAssertEqual(report.chamberLight, .on)
        report.merge(try XCTUnwrap(filter(#"{"print":{"lights_report":[{"node":"chamber_light","mode":"flashing"}]}}"#)))
        XCTAssertEqual(report.chamberLight, .unknown)
    }

    func testMergeKeepsEarlierFields() throws {
        var merged = try XCTUnwrap(filter(#"{"print":{"gcode_state":"RUNNING","nozzle_temper":219.5}}"#))
        merged.merge(try XCTUnwrap(filter(#"{"print":{"mc_percent":10}}"#)))
        XCTAssertEqual(merged.gcode_state, "RUNNING")
        XCTAssertEqual(merged.nozzle_temper, 219.5)
        XCTAssertEqual(merged.mc_percent, 10)
        XCTAssertTrue(MonitorState.disconnected.data.isEmpty)
    }

    func testObservePayloadUsesPrinterKeys() throws {
        var report = PrinterReport()
        report.gcode_state = "FINISH"
        report.task_id = "a"
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: String]
        XCTAssertEqual(object, ["gcode_state": "FINISH", "task_id": "a"])
    }
}
