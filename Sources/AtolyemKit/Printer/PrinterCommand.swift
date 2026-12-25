import Foundation

/// `MQTTPacket.publish` yalnız bu kapalı komut kümesini kodlar.
public enum PrinterCommand: Equatable, Sendable {
    /// FTPS ile yüklenmiş dilimlenmiş 3MF'in bir plakasını basar. AMS yoktur; harici makara kullanılır.
    case projectFile(fileName: String, plate: Int)
    case stop
    case pause
    case resume
    case chamberLight(on: Bool)

    public static let commandNames: Set<String> = ["project_file", "stop", "pause", "resume", "ledctrl"]

    public var name: String {
        switch self {
        case .projectFile: "project_file"
        case .stop: "stop"
        case .pause: "pause"
        case .resume: "resume"
        case .chamberLight: "ledctrl"
        }
    }

    /// Komut uygulandığında yazıcının raporunda görülen durumlar. A1 PUBACK göndermediği için (canlı ölçüldü) onay
    /// ya komutun yankısından ya da bu durumlardan birinin gelmesinden okunur.
    var confirmingStates: Set<String> {
        switch self {
        case .projectFile: ["PREPARE", "RUNNING"]
        case .stop: ["FAILED", "IDLE", "FINISH"]
        case .pause: ["PAUSE"]
        case .resume: ["RUNNING"]
        case .chamberLight: []
        }
    }

    func payload(sequence: String) -> Data {
        if case .chamberLight(let on) = self {
            let light: [String: Any] = [
                "sequence_id": sequence, "command": name, "led_node": "chamber_light",
                "led_mode": on ? "on" : "off", "led_on_time": 500, "led_off_time": 500,
                "loop_times": 0, "interval_time": 0
            ]
            return try! JSONSerialization.data(withJSONObject: ["system": light], options: [.sortedKeys])
        }
        var print: [String: Any] = ["sequence_id": sequence, "command": name, "param": ""]
        if case .projectFile(let fileName, let plate) = self {
            let stem = fileName.hasSuffix(".gcode.3mf") ? String(fileName.dropLast(10)) : fileName
            print.merge([
                "param": "Metadata/plate_\(plate).gcode",
                "project_id": "0", "profile_id": "0", "task_id": "0", "subtask_id": "0",
                "subtask_name": stem,
                "file": fileName,
                "url": PrinterProtocolValues.fileURL(fileName),
                "md5": "",
                "bed_type": PrinterProtocolValues.bedType,
                "use_ams": false,
                "ams_mapping": [Int](),
                // Studio'nun "Gönder" ekranındaki seçenekler; kalibrasyonlar baskıyı uzattığı için kapalı.
                "timelapse": false,
                "bed_levelling": true,
                "flow_cali": false,
                "vibration_cali": false,
                "layer_inspect": false,
            ]) { $1 }
        }
        // Sözlük yalnız sabit tiplerden kurulduğu için kodlama hata vermez.
        return try! JSONSerialization.data(withJSONObject: ["print": print], options: [.sortedKeys])
    }
}
