import XCTest
@testable import AtolyemKit

final class PrinterAddressTests: XCTestCase {
    func testAcceptsOnlyPrivateNumericAddresses() throws {
        for value in ["1.1.1.1", "127.0.0.1", "localhost", "169.254.1.1", "::1", "fd00::5", "172.32.0.1", "192.168.1.3%en0"] {
            XCTAssertThrowsError(try PrinterAddress.validate(value), value)
        }
        XCTAssertEqual(try PrinterAddress.validate("192.168.1.3"), "192.168.1.3")
        XCTAssertEqual(try PrinterAddress.validate("10.0.0.7"), "10.0.0.7")
    }

    func testFingerprintSerialAndCode() throws {
        XCTAssertEqual(try PrinterAddress.fingerprint(String(repeating: "AB:", count: 31) + "AB"), String(repeating: "ab", count: 32))
        XCTAssertThrowsError(try PrinterAddress.fingerprint("abc"))
        XCTAssertThrowsError(try PrinterAddress.fingerprint(String(repeating: "g", count: 64)))
        XCTAssertNoThrow(try PrinterAddress.validateSerial("0309ABC12345678"))
        XCTAssertThrowsError(try PrinterAddress.validateSerial("S"))
        XCTAssertThrowsError(try PrinterAddress.validateSerial("serial/../x"))
        XCTAssertThrowsError(try PrinterAddress.validateCode(""))
    }

    func testPublicInitializerRejectsLoopbackBeforeConnecting() {
        XCTAssertThrowsError(try PrinterMonitor(ip: "127.0.0.1", serial: "TESTSERIAL01", code: "x", pin: String(repeating: "a", count: 64)) { _ in }) {
            XCTAssertEqual($0 as? PrinterError, .invalidAddress)
        }
    }
}
