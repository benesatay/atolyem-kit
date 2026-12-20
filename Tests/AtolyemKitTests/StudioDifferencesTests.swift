import XCTest
@testable import AtolyemKit

final class StudioDifferencesTests: XCTestCase {
    /// Studio CLI işlem profilini sistem sayar ve listeye yalnız kendi değiştirdiğini yazar (v17 dilimi, 2026-12-08).
    private let config: [String: Any] = [
        "filament_settings_id": ["Porima PETG @BBL A1", "Porima PLA @BBL A1"],
        "different_settings_to_system": ["enable_prime_tower", "", "", ""],
        "print_settings_id": "0.20mm Standard @BBL A1",
        "enable_support": "1", "sparse_infill_density": "8%", "wall_loops": "2", "default_acceleration": ["4000"], "post_process": ["x"],
    ]
    private let system: [String: Any] = [
        "name": "0.20mm Standard @BBL A1", "from": "system", "enable_support": "0", "sparse_infill_density": "15%", "wall_loops": "2",
        "default_acceleration": ["10000"], "post_process": [], "top_shell_layers": "5",
    ]

    func testSupportAndInfillOverridesAreListedSoStudioKeepsThem() throws {
        let marked = try StudioDifferences.marked(config, system: system, filaments: [2: ["nozzle_temperature", "hot_plate_temp"]])
        XCTAssertEqual(marked[StudioDifferences.key] as? [String], [
            "enable_prime_tower;default_acceleration;enable_support;sparse_infill_density", "", "hot_plate_temp;nozzle_temperature", ""])
        XCTAssertEqual(marked["enable_support"] as? String, "1")
    }

    func testExistingEntriesAreKeptAndKeysAreNotRepeated() throws {
        var config = config
        config[StudioDifferences.key] = ["enable_support;brim_type", "nozzle_temperature", "", "printer_notes"]
        let marked = try StudioDifferences.marked(config, system: system, filaments: [1: ["nozzle_temperature", "fan_max_speed"]])
        XCTAssertEqual(marked[StudioDifferences.key] as? [String], [
            "enable_support;brim_type;default_acceleration;sparse_infill_density", "nozzle_temperature;fan_max_speed", "", "printer_notes"])
    }

    func testUnexpectedListShapeOrSlotIsRejected() {
        var short = config
        short[StudioDifferences.key] = ["", ""]
        XCTAssertThrowsError(try StudioDifferences.marked(short, system: system, filaments: [:]))
        XCTAssertThrowsError(try StudioDifferences.marked(config, system: system, filaments: [3: ["nozzle_temperature"]]))
    }
}
