import XCTest
@testable import AtolyemKit

final class ToolpathTests: XCTestCase {
    private let gcode = """
    ; HEADER_BLOCK_START
    ; EXECUTABLE_BLOCK_START
    M83
    G90
    G1 X-48 Y0 E10 ; mor çizgi, katmandan önce: yol sayılmaz
    ; CHANGE_LAYER
    ; Z_HEIGHT: 0.2
    ; LAYER_HEIGHT: 0.2
    G1 X10 Y10 F30000
    ; FEATURE: Brim
    ; LINE_WIDTH: 0.5
    G1 X20 Y10 E.5
    G1 X20 Y20 E.5
    G1 E-.8
    G1 X30 Y30
    ; FEATURE: Outer wall
    ; LINE_WIDTH: 0.42
    G3 X20 Y30 I-5 J0 E.3
    ; CHANGE_LAYER
    ; Z_HEIGHT: 0.4
    ; LAYER_HEIGHT: 0.2
    ; FEATURE: Support
    G91
    G1 X5 E.2
    G90
    G1 X40 Y40
    G1 X40 Y40 E.2 ; yerinde ekstrüzyon çizgi değildir
    ; EXECUTABLE_BLOCK_END
    G1 X50 Y50 E5
    """

    private func plate(_ text: String) throws -> String {
        try Fixture.zip(["Metadata/plate_1.gcode": text, "Metadata/slice_info.config": "<config/>"], suffix: ".gcode.3mf")
    }

    func testParsesLayersFeaturesWidthsAndBreaks() throws {
        let path = try plate(gcode)
        var fractions: [Double] = []
        let toolpath = try ThreeMF.toolpath(path, plate: 1) { fractions.append($0) }
        XCTAssertEqual(fractions.last, 1)
        XCTAssertEqual(toolpath.layers.map(\.z), [0.2, 0.4])
        XCTAssertEqual(toolpath.layers.map(\.height), [0.2, 0.2])
        XCTAssertEqual(toolpath.features, [.brim, .outerWall, .support])

        let first = toolpath.layers[0].points.map { toolpath.points[$0] }
        // Brim: başlangıç + 2 nokta; yay: başlangıç (boş hareketten sonra) + parçalar.
        XCTAssertEqual(first[0].startsLine, true)
        XCTAssertEqual(first[0].kind, .brim)
        XCTAssertEqual(Toolpath.millimetres(first[0].x), 10, accuracy: 0.01)
        XCTAssertEqual(Toolpath.millimetres(first[2].y), 20, accuracy: 0.01)
        XCTAssertEqual(first[1].width, 50)
        XCTAssertEqual(first[3].startsLine, true)
        let arc = first[4...]
        XCTAssertGreaterThan(arc.count, 8, "yarım daire parçalara bölünür")
        XCTAssertTrue(arc.allSatisfy { $0.kind == .outerWall && $0.width == 42 && !$0.startsLine })
        // G3 (ters yön) merkezin üstünden geçer: en yüksek nokta y ≈ 35.
        XCTAssertEqual(arc.map { Toolpath.millimetres($0.y) }.max() ?? 0, 35, accuracy: 0.05)
        XCTAssertEqual(Toolpath.millimetres(arc.last!.x), 20, accuracy: 0.01)

        let second = toolpath.layers[1].points.map { toolpath.points[$0] }
        XCTAssertEqual(second.count, 2, "göreli hareket bir çizgi; yerinde ekstrüzyon ve bitiş bloğu sayılmaz")
        XCTAssertEqual(Toolpath.millimetres(second[1].x), 25, accuracy: 0.01)
        XCTAssertEqual(toolpath.segmentCount, 2 + (arc.count) + 1)
    }

    func testFeatureThatStartsWithoutTravelIsListed() throws {
        let path = try plate("; CHANGE_LAYER\n; Z_HEIGHT: 0.2\n; FEATURE: Outer wall\nG1 X10 Y10\nG1 X20 Y10 E.5\n; FEATURE: Bridge\nG1 X30 Y10 E.5\n")
        let toolpath = try ThreeMF.toolpath(path, plate: 1)
        XCTAssertEqual(toolpath.features, [.outerWall, .bridge])
        XCTAssertEqual(toolpath.points.last?.kind, .bridge)
    }

    func testClockwiseArcGoesBelowTheCenter() throws {
        let path = try plate("; CHANGE_LAYER\n; Z_HEIGHT: 0.2\nG1 X30 Y30\nG2 X20 Y30 I-5 J0 E.3\n")
        let points = try ThreeMF.toolpath(path, plate: 1).points
        XCTAssertEqual(points.map { Toolpath.millimetres($0.y) }.min() ?? 0, 25, accuracy: 0.05)
    }

    func testMissingPlateAndCancellationAreReported() throws {
        let path = try plate(gcode)
        XCTAssertThrowsError(try ThreeMF.toolpath(path, plate: 2)) { XCTAssertEqual(($0 as? ArchiveError)?.message, "Plaka 2 dosyada yok.") }
        let expectation = expectation(description: "iptal")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertThrowsError(try ThreeMF.toolpath(path, plate: 1)) { XCTAssertTrue($0 is CancellationError) }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        _ = task
    }
}
