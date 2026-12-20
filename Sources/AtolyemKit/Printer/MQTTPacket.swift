import Foundation

/// MQTT 3.1.1'in izleme ve kapalı komut seti için gereken alt kümesi. Giden PUBLISH yalnız `PrinterCommand`'ı
/// `device/<seri>/request`'e kodlar; konu ve yük dışarıdan verilemez.
enum MQTTPacket {
    enum Kind: UInt8 {
        case connack = 0x20, publish = 0x30, suback = 0x90, pingresp = 0xD0
    }

    static func connect(clientID: String, username: String, password: String, keepAlive: UInt16) -> Data {
        // 0xC2: kullanıcı adı, parola ve temiz oturum bayrakları.
        var body = string("MQTT") + Data([4, 0xC2, UInt8(keepAlive >> 8), UInt8(keepAlive & 0xFF)])
        body += string(clientID) + string(username) + string(password)
        return frame(0x10, body)
    }

    static func subscribe(topic: String, packetID: UInt16) -> Data {
        frame(0x82, Data([UInt8(packetID >> 8), UInt8(packetID & 0xFF)]) + string(topic) + Data([0]))
    }

    /// QoS 0 PUBLISH (0x30). A1 QoS 1'de PUBACK göndermiyor; onay `PrinterMonitor.send`'de rapordan okunur.
    static func publish(_ command: PrinterCommand, serial: String, sequence: String) -> Data {
        frame(0x30, string("device/\(serial)/request") + command.payload(sequence: sequence))
    }

    /// Tam durum isteği (`pushing.pushall`). Yazıcıda hiçbir şeyi değiştirmez; A1 bağlantıdan sonra yalnız değişen
    /// alanları gönderdiği için `gcode_state` buna kadar bilinmez. `PrinterCommand` dışındaki tek giden PUBLISH budur.
    static func pushAll(serial: String) -> Data {
        frame(0x30, string("device/\(serial)/request") + Data(#"{"pushing":{"command":"pushall","sequence_id":"0"}}"#.utf8))
    }

    static let pingRequest = Data([0xC0, 0])
    static let disconnect = Data([0xE0, 0])

    /// PUBLISH gövdesinden konu ve yükü ayırır; QoS > 0 ise paket kimliği atlanır.
    static func publish(flags: UInt8, body: Data) -> (topic: String, payload: Data)? {
        let bytes = [UInt8](body)
        guard bytes.count >= 2 else { return nil }
        let length = Int(bytes[0]) << 8 | Int(bytes[1])
        let start = 2 + length + ((flags >> 1) & 0x3 > 0 ? 2 : 0)
        guard start <= bytes.count, let topic = String(bytes: bytes[2..<2 + length], encoding: .utf8) else { return nil }
        return (topic, Data(bytes[start...]))
    }

    static func remainingLength(_ value: Int) -> Data {
        var value = value, out = Data()
        repeat {
            var byte = UInt8(value % 128)
            value /= 128
            if value > 0 { byte |= 0x80 }
            out.append(byte)
        } while value > 0
        return out
    }

    private static func frame(_ header: UInt8, _ body: Data) -> Data {
        Data([header]) + remainingLength(body.count) + body
    }

    private static func string(_ value: String) -> Data {
        let utf8 = Data(value.utf8)
        return Data([UInt8(utf8.count >> 8), UInt8(utf8.count & 0xFF)]) + utf8
    }
}
