import XCTest
@testable import AtolyemKit

final class PrinterMetadataTests: XCTestCase {
    func testRejectsBlankForeignAndDuplicatePrinterMetadata() throws {
        XCTAssertNoThrow(try ThreeMF.validateA1Printer(Fixture.file("prepared.gcode.3mf")))
        XCTAssertEqual(try ThreeMF.printerModels(Fixture.file("a1-missing-model.gcode.3mf")), [1: "", 2: ""])
        for name in ["a1-missing-model.gcode.3mf", "a1-wrong-model.gcode.3mf", "a1-duplicate-model.gcode.3mf"] {
            XCTAssertThrowsError(try ThreeMF.validateA1Printer(Fixture.file(name)), name)
        }
    }
}
