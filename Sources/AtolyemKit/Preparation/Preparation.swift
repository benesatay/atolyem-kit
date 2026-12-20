import Foundation

/// Bir 3MF'in filament yuvaları korunur; birden fazla yuvayı tek malzemeye körlemesine dönüştürmez.
public enum Preparation {
    public static func validateLink(_ text: String, profileID: String) throws -> URL {
        guard let url = ExternalLinks.preparationLink(text, profileID: profileID) else {
            throw ArchiveError("Geçerli MakerWorld model bağlantısı ve sayısal baskı profili kimliği girin.")
        }
        return url
    }

    /// Bağlantılı reçetede MakerWorld bağlantısı ve profil kimliği doğrulanır; yerel dosyanın reçetesinde ikisi de boştur.
    public static func validateSource(_ recipe: PreparationRecipe) throws {
        if !recipe.isLocal { _ = try validateLink(recipe.source, profileID: recipe.profileID) }
    }

    /// Kaynağın gömülü proje ayarları (`Metadata/project_settings.config`).
    public static func projectSettings(source: String) throws -> [String: Any] {
        _ = try ThreeMF.validate(source)
        let zip = try ZipArchive(contentsOf: URL(fileURLWithPath: source))
        guard let data = try zip.contents(of: "Metadata/project_settings.config", limit: 8 * 1024 * 1024),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ArchiveError("Kaynağın proje ayarları okunamadı; Studio'dan proje 3MF'i kaydedin.")
        }
        return json
    }

    /// Kaynağın dilimlendiği işlem profili (`print_settings_id`); değişiklikler bu sistem profilinin üstüne kurulur.
    public static func processName(source: String) -> String? {
        (try? projectSettings(source: source))?["print_settings_id"] as? String
    }

    /// Üst düzey ayarları okur; parça ayarlarına, destek boyasına ve plaka yerleşimine dokunmaz.
    public static func slots(source: String) throws -> [MaterialSlot] {
        guard let json = try? projectSettings(source: source),
              let materials = json["filament_type"] as? [String], !materials.isEmpty, materials.count <= 16 else {
            throw ArchiveError("Kaynakta filament yuvaları okunamadı; Studio'dan proje 3MF'i kaydedin.")
        }
        return materials.enumerated().map { MaterialSlot(id: $0.offset + 1, material: $0.element) }
    }

    static func usesGenericTPU(_ profile: String, filament: Filament) -> Bool {
        profile == "Generic TPU @BBL A1" && filament.brand.lowercased() == "porima"
            && filament.material.lowercased() == "tpu flex 98a" && filament.profile == "GFU99"
    }

    public static func profileMatches(_ profile: String, filament: Filament) -> Bool {
        if usesGenericTPU(profile, filament: filament) { return true }
        let base = profile.components(separatedBy: " @")[0]
        return base.caseInsensitiveCompare("\(filament.brand) \(filament.material)") == .orderedSame
    }

    public static func validateAssignments(slots: [MaterialSlot], assignments: [MaterialAssignment], inventory: [Filament], requireAvailable: Bool = true) throws {
        guard Set(assignments.map(\.slot)) == Set(slots.map(\.id)), assignments.count == slots.count else {
            throw ArchiveError("Kaynağın her filament yuvası için makara ve profil seçin.")
        }
        for slot in slots {
            guard let assignment = assignments.first(where: { $0.slot == slot.id }),
                  !assignment.profileName.isEmpty,
                  let filament = inventory.first(where: { $0.id == assignment.filamentID }),
                  (!requireAvailable || filament.status == .available),
                  filament.materialFamily == Filament.materialFamily(slot.material),
                  profileMatches(assignment.profileName, filament: filament) else {
                throw ArchiveError("Yuva \(slot.id) için eldeki uygun \(slot.material) makarasını seçin.")
            }
        }
    }

    /// İşlem profilinin kimliği; kaynaktan taşınmaz ve sistem profiliyle farkı aranmaz.
    static let identityKeys: Set<String> = ["name", "from", "inherits", "type", "setting_id", "instantiation", "compatible_printers",
                                            "compatible_printers_condition", "version", "print_settings_id"]

    /// Sistem profili + kaynağın gömülü işlem değerleri + değişiklikler; verilen işlem profili gömülü değerlerin yerine geçer.
    /// Değişiklik yoksa da üretilir: profil verilmezse Studio olmayan varsayılan işlem dosyasını arar ve dilimleme düşer.
    /// `from` sistem kalmalıdır; kullanıcı profilini Studio A1 ile uyumsuz sayar (rc 239).
    public static func processProfile(system: [String: Any], source: [String: Any], changes: [String: String]) throws -> Data {
        guard system["from"] as? String == "system" else { throw ArchiveError("A1 işlem profili sistem profili olmalı.") }
        var json = system
        for (key, value) in source where !identityKeys.contains(key) && !StudioOverrides.isForbidden(key) && system[key] != nil { json[key] = value }
        json = StudioOverrides.applied(changes, to: json)
        json["type"] = "process"
        return try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted])
    }

    public static func run(source: URL, slots: [MaterialSlot], recipe: PreparationRecipe, inventory: [Filament], profiles: [URL], process: URL? = nil, directory: URL, slicer: any PreparationSlicer, expectedSourceSHA256: String? = nil) async throws -> URL {
        try validateSource(recipe)
        try validateAssignments(slots: slots, assignments: recipe.assignments, inventory: inventory)
        guard profiles.count == slots.count else { throw ArchiveError("Filament profilleri eksik.") }
        let sourceHash = try ThreeMF.validate(source.path)
        guard expectedSourceSHA256 == nil || expectedSourceSHA256 == sourceHash else { throw ArchiveError("İncelenen kaynak değişti; dosyayı yeniden seçin.") }
        try recipe.settings?.validate()
        try recipe.overrides?.validateValues()
        guard (recipe.settings == nil && recipe.overrides == nil) || process != nil else { throw ArchiveError("Değiştirilen ayarlar için işlem profili eksik.") }
        let result = try await slicer.slice(source: source, profiles: profiles, process: process, plate: recipe.plate, outputDirectory: directory)
        guard try ThreeMF.validate(source.path) == sourceHash else { throw ArchiveError("Dilimleme sırasında kaynak dosya değişti.") }
        _ = try ThreeMF.validate(result.path, sliced: true)
        let plates = try ThreeMF.plates(result.path)
        guard !plates.isEmpty else { throw ArchiveError("Dilimleyici basılabilir plaka üretmedi.") }
        if let plate = recipe.plate, plates.map(\.number) != [plate] { throw ArchiveError("Dilimleyici yalnız istenen plakayı (\(plate)) üretmedi.") }
        for plate in plates {
            guard let used = plate.filamentSlots, !used.isEmpty, Set(used).isSubset(of: Set(slots.map(\.id))) else {
                throw ArchiveError("Dilimlenmiş plakanın filament eşleşmesi doğrulanamadı.")
            }
        }
        // İş kuralı: docs/memory-bank/filament-settings.md (FS-02).
        let sliced = try SlicedFilaments(path: result.path)
        guard sliced.slots.count == slots.count else { throw ArchiveError("Dilimlenmiş dosyanın filament yuvaları kaynakla eşleşmiyor.") }
        for assignment in recipe.assignments where sliced.slots[assignment.slot - 1].profile != assignment.profileName {
            throw ArchiveError("Yuva \(assignment.slot) \(sliced.slots[assignment.slot - 1].profile) profiliyle dilimlendi; atanan profil \(assignment.profileName).")
        }
        let spools = Dictionary(recipe.assignments.compactMap { assignment in inventory.first { $0.id == assignment.filamentID }.map { (assignment.slot, $0) } }) { first, _ in first }
        try sliced.findings(assignments: spools).throwIfBlocked()
        return result
    }
}
