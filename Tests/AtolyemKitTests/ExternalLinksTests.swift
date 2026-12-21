import XCTest
@testable import AtolyemKit

final class ExternalLinksTests: XCTestCase {
    func testModelLinkRequiresHTTPSMakerWorld() {
        XCTAssertNotNil(ExternalLinks.makerWorldModel("https://makerworld.com/tr/models/1"))
        XCTAssertNil(ExternalLinks.makerWorldModel("http://makerworld.com/tr/models/1"))
        XCTAssertNil(ExternalLinks.makerWorldModel("https://example.com/models/1"))
        XCTAssertNil(ExternalLinks.makerWorldModel("https://cdn.makerworld.com/models/1"))
    }

    func testPreviewAllowsSubdomainsButNotLookalikes() {
        XCTAssertTrue(ExternalLinks.isMakerWorldPage(URL(string: "https://cdn.makerworld.com/a.png")!))
        XCTAssertFalse(ExternalLinks.isMakerWorldPage(URL(string: "https://evilmakerworld.com/")!))
        XCTAssertFalse(ExternalLinks.isMakerWorldPage(URL(string: "http://makerworld.com/")!))
    }

    func testSignInPageIsRecognisedButNotAPreviewPage() {
        let signIn = URL(string: "https://bambulab.com/sign-in?to=x")!
        XCTAssertTrue(ExternalLinks.isSignInPage(signIn))
        XCTAssertFalse(ExternalLinks.isMakerWorldPage(signIn))
        XCTAssertFalse(ExternalLinks.isSignInPage(URL(string: "https://bambulab.com.example/sign-in")!))
        XCTAssertFalse(ExternalLinks.isSignInPage(URL(string: "http://bambulab.com/sign-in")!))
    }

    func testStudioOpenNeedsTrustedHTTPSDownload() {
        let trusted = "bambustudioopen://" + "https://makerworld.bblmw.com/makerworld/model/x.3mf?e=1".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        XCTAssertNotNil(ExternalLinks.studioOpenRequest(URL(string: trusted)!))
        for target in ["http://makerworld.bblmw.com/x.3mf", "https://example.com/x.3mf", "https://a:b@public-cdn.bblmw.com/x.3mf"] {
            let url = URL(string: "bambustudioopen://" + target.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)!
            XCTAssertNil(ExternalLinks.studioOpenRequest(url), target)
        }
        XCTAssertNil(ExternalLinks.studioOpenRequest(URL(string: "https://makerworld.bblmw.com/x.3mf")!))
    }

    func testLocalNetworkSettingsOpensPrivacyPane() {
        // `.query` macOS 15'te bu `//`'suz adreste nil döner; adres bütün olarak karşılaştırılır.
        XCTAssertEqual(ExternalLinks.localNetworkSettings.absoluteString, "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
    }

    func testCoverLookupAcceptsOnlyNumericIDsAndBambuImageHosts() {
        XCTAssertEqual(ExternalLinks.makerWorldDesign("2898245")?.absoluteString, "https://makerworld.com/api/v1/design-service/design/2898245")
        for id in ["", "12a", "../1", "١٢"] { XCTAssertNil(ExternalLinks.makerWorldDesign(id), id) }
        XCTAssertEqual(ExternalLinks.makerWorldCollections(handle: "maker_1").absoluteString, "https://makerworld.com/tr/@maker_1/collections")
        for handle in ["", "a/b", "x?y", "a@b"] { XCTAssertEqual(ExternalLinks.makerWorldCollections(handle: handle).absoluteString, "https://makerworld.com/tr", handle) }
        XCTAssertNotNil(ExternalLinks.makerWorldCover("https://makerworld.bblmw.com/makerworld/model/x/design/y.jpg"))
        for url in ["http://makerworld.bblmw.com/a.jpg", "https://example.com/a.jpg", "https://a:b@public-cdn.bblmw.com/a.jpg"] {
            XCTAssertNil(ExternalLinks.makerWorldCover(url), url)
        }
    }
}
