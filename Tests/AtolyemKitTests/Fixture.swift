import Foundation
@testable import AtolyemKit

/// `Tests/Fixtures`'teki test 3MF'leri ve yardımcıları.
enum Fixture {
    static func file(_ name: String) -> String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/" + name).path
    }

    /// Studio'nun dilimlenmiş 3MF'e yazdığı `Metadata/project_settings.config`'i fixture kopyasına ekler.
    static func addProjectSettings(_ settings: [String: Any], to path: String) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Metadata"), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: settings).write(to: directory.appendingPathComponent("Metadata/project_settings.config"))
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", path, "Metadata/project_settings.config"]
        zip.currentDirectoryURL = directory
        try zip.run(); zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw ArchiveError("zip başarısız") }
    }

    /// Yuva başına profil adı, `filament_id`, malzeme ve nozul sıcaklığı.
    static func filamentSettings(_ slots: [(profile: String, id: String, type: String, nozzle: Int)]) -> [String: [String]] {
        ["filament_settings_id": slots.map(\.profile), "filament_ids": slots.map(\.id), "filament_type": slots.map(\.type),
         "nozzle_temperature": slots.map { String($0.nozzle) }, "nozzle_temperature_initial_layer": slots.map { String($0.nozzle) }]
    }

    /// Kaynak 3MF: `model_settings.config`'te numaralı, adlı tablalar ve nesneleri.
    static func source(_ plates: [(number: Int, name: String, parts: [String])]) throws -> String {
        var objects = "", blocks = "", id = 1
        for plate in plates {
            var instances = ""
            for part in plate.parts {
                objects += "<object id=\"\(id)\"><metadata key=\"name\" value=\"\(part)\"/><part id=\"\(id + 1000)\"><metadata key=\"name\" value=\"govde\"/></part></object>"
                instances += "<model_instance><metadata key=\"object_id\" value=\"\(id)\"/></model_instance>"
                id += 1
            }
            blocks += "<plate><metadata key=\"plater_id\" value=\"\(plate.number)\"/><metadata key=\"plater_name\" value=\"\(plate.name)\"/>\(instances)</plate>"
        }
        return try zip(["3D/3dmodel.model": "<model/>", "Metadata/model_settings.config": "<config>\(blocks)\(objects)</config>"], suffix: ".3mf")
    }

    /// Dilimlenmiş 3MF: `slice_info.config`'te tablanın nesneleri; `skipped` nesne basılmaz.
    static func sliced(plates: [(number: Int, parts: [String])], skipped: [String] = []) throws -> String {
        var files: [String: String] = [:], info = ""
        for plate in plates {
            files["Metadata/plate_\(plate.number).gcode"] = "G28\n"
            let objects = plate.parts.map { "<object identify_id=\"1\" name=\"\($0)\" skipped=\"false\"/>" } + skipped.map { "<object name=\"\($0)\" skipped=\"true\"/>" }
            info += "<plate><metadata key=\"index\" value=\"\(plate.number)\"/>\(objects.joined())</plate>"
        }
        files["Metadata/slice_info.config"] = "<config>\(info)</config>"
        return try zip(files, suffix: ".gcode.3mf")
    }

    static func zip(_ files: [String: String], suffix: String) throws -> String {
        try zip(data: files.mapValues { Data($0.utf8) }, suffix: suffix)
    }

    static func zip(data files: [String: Data], suffix: String) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for (name, bytes) in files {
            let url = directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url)
        }
        let path = directory.path + suffix
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", path] + files.keys.sorted()
        zip.currentDirectoryURL = directory
        try zip.run(); zip.waitUntilExit()
        try? FileManager.default.removeItem(at: directory)
        guard zip.terminationStatus == 0 else { throw ArchiveError("zip başarısız") }
        return path
    }

    static func job(state: String, verdict: String? = nil, versionID: String? = nil) -> PrintJob {
        PrintJob(id: UUID().uuidString, version_id: versionID, state: state, started: "", verdict: verdict, link_evidence: "unmatched")
    }
}
