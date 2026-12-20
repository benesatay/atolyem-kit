import XCTest
@testable import AtolyemKit

final class CatalogRulesTests: XCTestCase {
    private func model(_ id: String, _ name: String, minutes: Double?, collections: [String] = [], categories: [String] = []) -> CatalogModel {
        CatalogModel(id: id, name: name, url: "https://makerworld.com/tr/models/" + id, collections: collections, categories: categories, minutes: minutes)
    }

    func testRecommendationSkipsModelsWithFeedbackAndIsChosenOncePerDay() {
        let models = [model("1", "A", minutes: 10), model("2", "B", minutes: 20)]
        let seen = [CatalogFeedback(id: "f", model_id: "1", event_time: "old", event_type: "recommended")]
        let first = CatalogRules.recommend(models: models, feedback: seen, saved: [], day: "2026-10-27")
        XCTAssertEqual(first.recommendation, CatalogRecommendation(id: "2026-10-27", short: "2", long: nil))
        XCTAssertEqual(first.picks.map(\.model.id), ["2"])
        XCTAssertEqual(first.feedback.map(\.model_id), ["2"])
        XCTAssertEqual(first.feedback.map(\.event_type), ["recommended"])
        let again = CatalogRules.recommend(models: models, feedback: seen + first.feedback, saved: [first.recommendation!], day: "2026-10-27")
        XCTAssertEqual(again.picks, first.picks)
        XCTAssertNil(again.recommendation, "aynı gün yeniden yazılmaz")
        XCTAssertEqual(again.feedback, [])
        let empty = CatalogRules.recommend(models: models, feedback: seen + first.feedback, saved: [first.recommendation!], day: "2026-10-28")
        XCTAssertEqual(empty, CatalogSelection(picks: [], recommendation: nil, feedback: []), "aday yoksa gün kaydedilmez, sonra yeniden denenir")
    }

    func testCatalogShowsCategoriesAndPrefersHomeAndLightingCollections() {
        let models = [model("1", "Lamba", minutes: 300, collections: ["Default Maker"], categories: ["Aydınlatma"]),
                      model("2", "Raf", minutes: 240, collections: ["shelf"]),
                      model("3", "Avize", minutes: 400, collections: ["aydınlatma"]),
                      model("4", "Kanca", minutes: 50),
                      model("5", "Kutu", minutes: 120, collections: ["ev/organizasyon"])]
        XCTAssertEqual(models[0].categoryText, "Aydınlatma")
        XCTAssertEqual(models[1].categoryText, "shelf")
        let selection = CatalogRules.recommend(models: models, feedback: [], saved: [], day: "d")
        XCTAssertEqual(selection.picks.map(\.model.id), ["5", "3"])
        XCTAssertEqual(selection.picks.map(\.slot), [0, 1])
        XCTAssertEqual(CatalogRules.search(models, query: "aydınlatma").map(\.id), ["3", "1"])
        XCTAssertEqual(CatalogRules.search(models, query: "").map(\.name), ["Avize", "Kanca", "Kutu", "Lamba", "Raf"])
    }

    func testFeedbackNeedsKnownModelAndUserEvent() throws {
        let models = [model("7", "A", minutes: nil)]
        let selected = try CatalogRules.feedback(modelID: "7", event: "selected", models: models)
        XCTAssertEqual([selected.model_id, selected.event_type, selected.notes], ["7", "selected", ""])
        XCTAssertThrowsError(try CatalogRules.feedback(modelID: "7", event: "printed", models: models))
        XCTAssertThrowsError(try CatalogRules.feedback(modelID: "8", event: "rejected", models: models))
    }

    func testPrintedFeedbackNeedsMakerWorldModel() {
        let job = PrintJob(id: "j1", state: "FINISH", started: "", link_evidence: "user_confirmed")
        let linked = ArchiveVersion(id: "v", project: "p", variant: "a", number: 1, source: "https://makerworld.com/tr/models/42", created: "")
        let printed = CatalogRules.printed(job: job, version: linked)
        XCTAssertEqual(printed?.id, "printed_j1")
        XCTAssertEqual([printed?.model_id, printed?.event_type, printed?.notes], ["42", "printed", "j1"])
        XCTAssertNil(CatalogRules.printed(job: job, version: ArchiveVersion(id: "v", project: "p", variant: "a", number: 1, created: "")))
    }

    func testRefreshFollowsCollectionsAndKeepsDetailsOfKnownModels() throws {
        let known = CatalogModel(id: "1", name: "Eski ad", creator: "eski", url: "https://makerworld.com/en/models/1", collections: ["bath"],
                                 categories: ["Banyo"], minutes: 30, profiles: ["0.2 mm"], description: "Açıklama", scanned: "2026-10-17")
        let gone = CatalogModel(id: "9", name: "Silinen", url: "u", collections: ["printer"])
        let collections = [CatalogCollection(name: "Kitchen", designs: [CatalogDesign(id: "1", name: "Kutu", creator: "maker"),
                                                                         CatalogDesign(id: "2", name: "Desk Lamp", creator: "")]),
                           CatalogCollection(name: "aydınlatma", designs: [CatalogDesign(id: "2", name: "Desk Lamp", creator: ""),
                                                                            CatalogDesign(id: "1", name: "Kutu", creator: "maker")])]
        let detail = CatalogDetail(profiles: ["PLA · 1 sa"], minutes: 60, description: "Yeni", tags: ["storage"])
        let models = try CatalogRules.refresh([known, gone], collections: collections, details: ["2": detail], day: "2026-10-28")
        XCTAssertEqual(models.map(\.id), ["1", "2"], "koleksiyonda kalmayan model düşer")
        XCTAssertEqual(models[0], CatalogModel(id: "1", name: "Kutu", creator: "maker", url: "https://makerworld.com/en/models/1",
                                               collections: ["Kitchen", "aydınlatma"], categories: ["Aydınlatma", "Banyo", "Mutfak"], minutes: 30,
                                               profiles: ["0.2 mm"], description: "Açıklama", scanned: "2026-10-28"))
        XCTAssertEqual(models[1], CatalogModel(id: "2", name: "Desk Lamp", creator: nil, url: "https://makerworld.com/tr/models/2",
                                               collections: ["Kitchen", "aydınlatma"], categories: ["Aydınlatma", "Düzenleme ve depolama", "Mutfak"],
                                               minutes: 60, profiles: ["PLA · 1 sa"], description: "Yeni", scanned: "2026-10-28"))
        XCTAssertThrowsError(try CatalogRules.refresh([known], collections: [CatalogCollection(name: "boş", designs: [])], details: [:], day: "d"),
                             "boş dışa aktarım kataloğu silmez")
    }
}
