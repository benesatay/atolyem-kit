import XCTest
@testable import AtolyemKit

/// Komut kümesinin kapalılığı ve OpenBambuAPI `mqtt.md` biçimindeki yükler.
final class PrinterCommandTests: XCTestCase {
    private func print(_ command: PrinterCommand) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: command.payload(sequence: "atolyem-1")) as? [String: Any]
        XCTAssertEqual(object?.keys.sorted(), ["print"])
        return try XCTUnwrap(object?["print"] as? [String: Any])
    }

    func testCommandSetIsClosed() {
        let all: [PrinterCommand] = [.projectFile(fileName: "a.gcode.3mf", plate: 1), .stop, .pause, .resume, .chamberLight(on: true)]
        XCTAssertEqual(Set(all.map(\.name)), PrinterCommand.commandNames)
        XCTAssertEqual(PrinterCommand.commandNames, ["project_file", "stop", "pause", "resume", "ledctrl"])
    }

    func testOnlyChamberLightIsAddressed() {
        for (on, mode) in [(true, "on"), (false, "off")] {
            let data = PrinterCommand.chamberLight(on: on).payload(sequence: "test")
            XCTAssertEqual(String(decoding: data, as: UTF8.self),
                           #"{"system":{"command":"ledctrl","interval_time":0,"led_mode":"\#(mode)","led_node":"chamber_light","led_off_time":500,"led_on_time":500,"loop_times":0,"sequence_id":"test"}}"#)
        }
    }

    func testControlPayloads() throws {
        for command in [PrinterCommand.stop, .pause, .resume] {
            XCTAssertEqual(String(decoding: command.payload(sequence: "atolyem-1"), as: UTF8.self), #"{"print":{"command":"\#(command.name)","param":"","sequence_id":"atolyem-1"}}"#)
        }
    }

    func testProjectFilePayloadUsesMeasuredValues() throws {
        let body = try print(.projectFile(fileName: "standart_v02_abc123.gcode.3mf", plate: 2))
        XCTAssertEqual(body["command"] as? String, "project_file")
        XCTAssertEqual(body["param"] as? String, "Metadata/plate_2.gcode")
        XCTAssertEqual(body["file"] as? String, "standart_v02_abc123.gcode.3mf")
        XCTAssertEqual(body["subtask_name"] as? String, "standart_v02_abc123")
        XCTAssertEqual(body["url"] as? String, PrinterProtocolValues.fileURL("standart_v02_abc123.gcode.3mf"))
        XCTAssertEqual(body["bed_type"] as? String, PrinterProtocolValues.bedType)
        XCTAssertEqual(body["use_ams"] as? Bool, false)
        XCTAssertEqual(body["ams_mapping"] as? [Int], [])
        XCTAssertEqual(body["sequence_id"] as? String, "atolyem-1")
    }

    func testPublishEncodesRequestTopicWithQoS0() throws {
        let packet = MQTTPacket.publish(.stop, serial: "TESTSERIAL01", sequence: "atolyem-7")
        XCTAssertEqual(packet.first, 0x30)
        let topic = "device/TESTSERIAL01/request"
        let body = packet.dropFirst(2)
        XCTAssertEqual(Int(packet[1]), body.count)
        XCTAssertEqual(Array(body.prefix(2 + topic.utf8.count)), [0, UInt8(topic.utf8.count)] + Array(topic.utf8))
        XCTAssertEqual(Data(body.dropFirst(2 + topic.utf8.count)), PrinterCommand.stop.payload(sequence: "atolyem-7"))
    }

    func testFileNameValidation() {
        XCTAssertNoThrow(try PrinterAddress.validateFileName("standart_v02_abc123.gcode.3mf"))
        for bad in ["../x.3mf", "a b.3mf", "x.3mf\r\nDELE y", "/x.3mf", ".x.3mf", "x.gcode", String(repeating: "a", count: 101) + ".3mf"] {
            XCTAssertThrowsError(try PrinterAddress.validateFileName(bad), bad)
        }
        XCTAssertThrowsError(try PrinterAddress.validateCode("1234\r\nDELE x"))
    }
}
