import Foundation

/// Denetimin bir bulgusu. `blocking` hazırlığı, içe aktarmayı ve gönderimi durdurur; `warning` gösterilir.
public struct FilamentFinding: Equatable, Hashable, Sendable {
    public enum Severity: String, Sendable { case blocking, warning }
    public let plate: Int
    public let slot: Int
    public let severity: Severity
    public let message: String

    public init(plate: Int, slot: Int, severity: Severity, message: String) {
        self.plate = plate; self.slot = slot; self.severity = severity; self.message = message
    }
}

/// Dilimlenmiş 3MF'in yuva başına filament ayarları ve plaka özetleri; makaraya göre denetlenir.
// İş kuralı: docs/memory-bank/filament-settings.md (FS-01, FS-03, FS-04).
public struct SlicedFilaments: Sendable {
    public struct Slot: Equatable, Sendable {
        /// `filament_settings_id`: Studio profilinin adı.
        public let profile: String
        /// `filament_ids`: profilin `filament_id`'si (ör. `GFL99`).
        public let filamentID: String
        public let type: String
        public let nozzle: Int?
        public let firstLayerNozzle: Int?
    }

    public let slots: [Slot]
    public let plates: [SlicedPlateSummary]
    /// Plaka → Studio'nun kullandığı yuvalar; bilinmiyorsa bütün yuvalar denetlenir.
    private let used: [Int: [Int]]

    public init(slots: [Slot], plates: [SlicedPlateSummary], used: [Int: [Int]] = [:]) {
        self.slots = slots; self.plates = plates; self.used = used
    }

    /// Dosya önceden `validate(sliced: true)` ile denetlenmiş olmalıdır.
    public init(path: String) throws {
        let settings = try Preparation.projectSettings(source: path)
        guard let profiles = settings["filament_settings_id"] as? [String], !profiles.isEmpty, profiles.count <= 16 else {
            throw ArchiveError("Dilimlenmiş dosyada filament profilleri okunamadı; Studio'dan dilimlenmiş proje 3MF'i kaydedin.")
        }
        func list(_ key: String) -> [String] { settings[key] as? [String] ?? [] }
        let ids = list("filament_ids"), types = list("filament_type")
        let nozzle = list("nozzle_temperature"), first = list("nozzle_temperature_initial_layer")
        slots = profiles.indices.map { index in
            func value(_ values: [String]) -> String { values.indices.contains(index) ? values[index] : "" }
            return Slot(profile: profiles[index], filamentID: value(ids), type: value(types),
                        nozzle: Int(value(nozzle)), firstLayerNozzle: Int(value(first)))
        }
        plates = try ThreeMF.plateSummaries(path)
        used = Dictionary(try ThreeMF.plates(path).compactMap { plate in plate.filamentSlots.map { (plate.number, $0) } }) { first, _ in first }
    }

    /// Plakada kullanılan yuvalar; Studio yuvaları yazmadıysa bütün yuvalar.
    public func usedSlots(plate: Int) -> [Int] {
        if let slots = used[plate], !slots.isEmpty { return slots.sorted() }
        return slots.indices.map { $0 + 1 }
    }

    /// Profil adı makaranın markası ve malzemesiyle, `filament_ids` makaranın `profile`'ıyla aynı olmalıdır.
    public static func profileMatches(name: String, filamentID: String, filament: Filament) -> Bool {
        if Preparation.usesGenericTPU(name, filament: filament) { return filamentID == filament.profile }
        return Preparation.profileMatches(name, filament: filament) && (filamentID.isEmpty || filament.profile.isEmpty || filamentID == filament.profile)
    }

    /// Yuvanın plakadaki ayarları makarayla karşılaştırılır.
    public func findings(plate: Int, slot: Int, spool: Filament) -> [FilamentFinding] {
        guard slots.indices.contains(slot - 1) else {
            return [FilamentFinding(plate: plate, slot: slot, severity: .blocking, message: "Yuva \(slot) dosyanın filament ayarlarında yok.")]
        }
        let settings = slots[slot - 1], summary = plates.first { $0.number == plate }
        let name = "\(spool.brand) \(spool.material)"
        var result: [FilamentFinding] = []
        func add(_ severity: FilamentFinding.Severity, _ message: String) {
            result.append(FilamentFinding(plate: plate, slot: slot, severity: severity, message: "Plaka \(plate), yuva \(slot): " + message))
        }
        if !Preparation.profileMatches(settings.profile, filament: spool) {
            add(.blocking, "\(settings.profile) profili \(name) makarasına ait değil.")
        } else if !Self.profileMatches(name: settings.profile, filamentID: settings.filamentID, filament: spool) {
            add(.blocking, "profilin filament kimliği \(settings.filamentID), makaranınki \(spool.profile).")
        }
        if Filament.materialFamily(settings.type) != spool.materialFamily {
            add(.blocking, "dosyadaki malzeme \(settings.type), makara \(spool.material).")
        }
        return result + temperatureFindings(plate: plate, slot: slot, spool: spool, warnsAboutUnknownBedType: summary?.bedType == nil)
    }

    /// Yuvanın nozul, ilk katman nozulu ve tabla sıcaklıkları; makaranın üretici aralığı ne olursa olsun A1'in nozul tavanını
    /// (`FilamentLimits.a1NozzleCeiling`) aşan değer engeldir. Reçeteli sürümde gönderimde yeniden çalışır.
    public func temperatureFindings(plate: Int, slot: Int, spool: Filament, warnsAboutUnknownBedType: Bool = false) -> [FilamentFinding] {
        guard slots.indices.contains(slot - 1) else { return [] }
        let settings = slots[slot - 1], summary = plates.first { $0.number == plate }
        let name = "\(spool.brand) \(spool.material)"
        var result: [FilamentFinding] = []
        func add(_ severity: FilamentFinding.Severity, _ message: String) {
            result.append(FilamentFinding(plate: plate, slot: slot, severity: severity, message: "Plaka \(plate), yuva \(slot): " + message))
        }
        let ceiling = FilamentLimits.a1NozzleCeiling
        let nozzles = [("nozul", summary?.nozzleTemperatures[slot] ?? settings.nozzle), ("ilk katman nozulu", settings.firstLayerNozzle)]
        for (label, value) in nozzles {
            if let value, value > ceiling { add(.blocking, "\(label) \(value) °C, A1'in nozul sınırı \(ceiling) °C'yi aşıyor.") }
        }
        if let range = spool.limits.nozzle {
            for (label, value) in nozzles {
                if let value, value <= ceiling, !range.contains(value) { add(.blocking, "\(label) \(value) °C, \(name) için üretici aralığı \(range.lowerBound)–\(range.upperBound) °C.") }
            }
        } else {
            add(.warning, "\(name) için üretici nozul aralığı kayıtlı değil; makaraya girin.")
        }
        if warnsAboutUnknownBedType { add(.warning, "plaka tipi dosyada okunamadı.") }
        if let range = spool.limits.bed {
            if let bed = summary?.bedTemperature, !range.contains(bed) {
                add(.blocking, "tabla \(bed) °C, \(name) için üretici aralığı \(range.lowerBound)–\(range.upperBound) °C.")
            }
        } else {
            add(.warning, "\(name) için üretici tabla aralığı kayıtlı değil; makaraya girin.")
        }
        return result
    }

    /// Hazırlıkta yuvaya atanan makaralarla; plakada kullanılmayan yuva denetlenmez.
    public func findings(assignments: [Int: Filament]) -> [FilamentFinding] {
        plates.flatMap { plate in
            usedSlots(plate: plate.number).flatMap { slot -> [FilamentFinding] in
                guard let spool = assignments[slot] else {
                    return [FilamentFinding(plate: plate.number, slot: slot, severity: .blocking, message: "Plaka \(plate.number), yuva \(slot): makara atanmamış.")]
                }
                return findings(plate: plate.number, slot: slot, spool: spool)
            }
        }
    }

    /// Yuvanın ayarlarına engelsiz uyan kullanılabilir makaralar.
    public func matchingSpools(plate: Int, slot: Int, inventory: [Filament]) -> [Filament] {
        inventory.filter { $0.status == .available && !findings(plate: plate, slot: slot, spool: $0).contains { $0.severity == .blocking } }
    }

    /// Makara atanmamış dosyada (içe aktarma, reçetesiz sürüm) her kullanılan yuvanın engelsiz bir makarası olmalıdır.
    /// Uyan makara yoksa profili tutan makaranın, o da yoksa yuvanın bulguları döner.
    public func findings(inventory: [Filament]) -> [FilamentFinding] {
        plates.flatMap { plate in
            usedSlots(plate: plate.number).flatMap { slot -> [FilamentFinding] in
                let candidates = inventory.filter { $0.status == .available }
                if let match = matchingSpools(plate: plate.number, slot: slot, inventory: candidates).first {
                    return findings(plate: plate.number, slot: slot, spool: match)
                }
                let profile = slots.indices.contains(slot - 1) ? slots[slot - 1] : nil
                if let profile, let named = candidates.first(where: { Self.profileMatches(name: profile.profile, filamentID: profile.filamentID, filament: $0) }) {
                    return findings(plate: plate.number, slot: slot, spool: named)
                }
                return [FilamentFinding(plate: plate.number, slot: slot, severity: .blocking,
                                        message: "Plaka \(plate.number), yuva \(slot): \(profile?.profile ?? "profil") ayarına uyan kullanılabilir makara yok.")]
            }
        }
    }
}

extension Array where Element == FilamentFinding {
    public var blocking: [FilamentFinding] { filter { $0.severity == .blocking } }
    public var warnings: [FilamentFinding] { filter { $0.severity == .warning } }

    /// Engeller tek `ArchiveError` olur; uyarılar durdurmaz.
    public func throwIfBlocked() throws {
        let messages = blocking.map(\.message)
        if !messages.isEmpty { throw ArchiveError(messages.joined(separator: "\n")) }
    }
}
