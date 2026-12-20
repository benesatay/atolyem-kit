import XCTest
@testable import AtolyemKit

final class FilamentGroupingTests: XCTestCase {
    private func spool(_ id: String, color: String, status: FilamentStatus = .available, profile: String = "GF1", style: FilamentColorStyle = .solid) -> Filament {
        Filament(id: id, brand: "Porima", material: "Silk PLA", color: color, hex: "", profile: profile, created: "", status: status, colorStyle: style)
    }
    func testColorsAndDuplicatePhysicalSpoolsKeepSeparateIdentityAndStatus() {
        let groups = FilamentProductGroup.group([spool("a", color: "White"), spool("b", color: "white", status: .empty), spool("c", color: "Rainbow", style: .multicolor)])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].colors.count, 2)
        let white = groups[0].colors.first { $0.name.lowercased() == "white" }
        XCTAssertEqual(white?.spools.map(\.id), ["a", "b"])
        XCTAssertEqual(white?.spools.map(\.status), [.available, .empty])
        XCTAssertEqual(groups[0].profile, "GF1")
    }
    func testMixedProfilesAreNeverSilentlyChosenAsACommonProfile() {
        let group = FilamentProductGroup.group([spool("a", color: "White"), spool("b", color: "Silver", profile: "GF2")])[0]
        XCTAssertTrue(group.hasMixedProfiles)
        XCTAssertEqual(group.profile, "")
    }
}
