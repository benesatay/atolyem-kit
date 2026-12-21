import Foundation

/// Kayıt dosyasının günlük yedeği. `.atolyem/` Git dışında olduğundan yedek arşivin Git'e giren `backup/` klasöründedir;
/// `cloud.json` adı kayıtların Firebase'de olduğu dönemden kalır ve arşivde kullanıldığı için değişmez.
extension ArchiveStore {
    public static let backupPath = "backup/cloud.json"
    static let backupDayKey = "backup_day"

    /// O günün yedeği alınmadıysa içeriği yazar; içerik dosyadakiyle aynıysa dosyaya dokunmaz. Dosya yazıldıysa `true`.
    @discardableResult
    public func backup(_ content: Data, day: String) throws -> Bool {
        try transaction {
            guard state[Self.backupDayKey] != day else { return false }
            let folder = root + "/" + (Self.backupPath as NSString).deletingLastPathComponent
            try ArchiveFiles.makeDirectory(folder, existOK: true)
            guard ArchiveFiles.isInside(ArchiveFiles.resolve(folder), root) else { throw ArchiveError("Güvenli olmayan yedek klasörü.") }
            let path = root + "/" + Self.backupPath
            let changed = FileManager.default.contents(atPath: path) != content
            if changed {
                let pending = folder + "/.cloud_" + ArchiveFiles.uuidHex()
                defer { unlink(pending) }
                guard FileManager.default.createFile(atPath: pending, contents: content), rename(pending, path) == 0 else { throw ArchiveFiles.posixError() }
            }
            state[Self.backupDayKey] = day
            return changed
        }
    }
}
