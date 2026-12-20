import Foundation

/// A1'de (Developer Mode, LAN-only, AMS yok) ölçülen protokol değerleri. Ölçüm ayrıntısı `docs/a1-protokol.md`'dedir.
public enum PrinterProtocolValues {
    /// Veri kanalı TLS oturumunun yeniden kullanılmasını istemiyor (curl `--no-sessionid` ile geçti);
    /// Network.framework yükleyicisi yeterli.
    public static func fileTransfer(ip: String, code: String, pin: String) throws -> any PrinterFileTransfer {
        try FTPSClient(ip: ip, code: code, pin: pin)
    }

    /// `project_file` `url` alanı; FTPS kökü (`/`) SD kartın köküdür.
    public static func fileURL(_ name: String) -> String {
        "file:///sdcard/" + name
    }

    /// Biten baskının dosyasının SD karttaki olası yolları, denenme sırasıyla. Yazıcı raporun `gcode_file`'ında
    /// yerel baskıda dosya adını verdi; Studio'nun gönderdiği baskı kökte bulundu (`/<görev>.gcode.3mf`), `cache/` yedektir.
    public static func printedFileCandidates(gcodeFile: String?, subtaskName: String?) -> [String] {
        var names: [String] = []
        if var file = gcodeFile?.trimmingCharacters(in: .whitespaces), file.lowercased().hasSuffix(".3mf") {
            for prefix in ["file://", "/sdcard", "/mnt/sdcard"] where file.hasPrefix(prefix) { file.removeFirst(prefix.count) }
            names.append(file.hasPrefix("/") ? file : "/" + file)
            names.append("/cache/" + (file as NSString).lastPathComponent)
        }
        if let task = subtaskName?.trimmingCharacters(in: .whitespaces), !task.isEmpty, !task.contains("/") {
            for folder in ["/", "/cache/"] { names += [folder + task + ".gcode.3mf", folder + task + ".3mf"] }
        }
        var seen = Set<String>()
        return names.filter { (try? PrinterAddress.validateRemotePath($0)) != nil && seen.insert($0).inserted }
    }

    /// `project_file` `bed_type` alanı.
    public static let bedType = "auto"
}
