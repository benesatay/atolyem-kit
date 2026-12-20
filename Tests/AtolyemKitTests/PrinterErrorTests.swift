import XCTest
@testable import AtolyemKit

final class PrinterErrorTests: XCTestCase {
    /// Kullanıcıya giden metin başka platformun adını taşımaz; ayar yolu çalışılan platformunkidir.
    func testTextsNameOnlyTheRunningPlatform() {
        let texts = [PrinterError.localNetworkDenied, .timeout, .credentialsRejected].compactMap(\.errorDescription)
        #if os(iOS)
        XCTAssertFalse(texts.contains { $0.contains("Mac") })
        #else
        XCTAssertFalse(texts.contains { $0.contains("iPhone") })
        XCTAssertTrue(texts[0].hasPrefix("macOS"))
        #endif
        XCTAssertFalse(texts[1].contains("Mac "))
        XCTAssertTrue(texts[2].contains("erişim kodunu yeniden girin"))
    }
}
