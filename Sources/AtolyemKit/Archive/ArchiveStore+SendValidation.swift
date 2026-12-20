import Foundation

extension ArchiveStore {
    /// Yeni reçetelerde bu plakaya ait tüm makaralar zorunludur; eski sürümlerde elle teyit korunur.
    public func requiredFilamentIDs(version: ArchiveVersion, plate: Int, inventory: [Filament]) throws -> Set<String>? {
        try locked {
            guard let recipe = version.recipe else { return nil }
            let versionID = version.id
            let path = try verifiedFile(versionID, sliced: true)
            guard let used = try ThreeMF.plates(path).first(where: { $0.number == plate })?.filamentSlots, !used.isEmpty else {
                throw ArchiveError("Plakanın filament eşleşmesi eksik; yeniden hazırlayın.")
            }
            let slots = try Preparation.slots(source: verifiedFile(versionID)).filter { used.contains($0.id) }
            let assignments = recipe.assignments.filter { used.contains($0.slot) }
            guard slots.count == used.count else { throw ArchiveError("Kaynak filament eşleşmesi değişmiş.") }
            // Tükenen başka bir plakanın makarası bu plakayı engellemez.
            try Preparation.validateAssignments(slots: slots, assignments: assignments, inventory: inventory, requireAvailable: false)
            return Set(assignments.map(\.filamentID))
        }
    }

    public func validateSend(version: ArchiveVersion, filamentIDs: [String], plate: Int, inventory: [Filament]) throws {
        try locked {
            let path = try verifiedFile(version.id, sliced: true)
            guard try ThreeMF.plates(path).contains(where: { $0.number == plate }) else { throw ArchiveError("Geçersiz plaka.") }
            guard Set(filamentIDs).count == filamentIDs.count else { throw ArchiveError("Aynı makara iki kez seçilemez.") }
            for id in filamentIDs where !inventory.contains(where: { $0.id == id && $0.status == .available }) {
                throw ArchiveError("Seçilen makara kullanılabilir değil; stok durumunu teyit edin.")
            }
            if let required = try requiredFilamentIDs(version: version, plate: plate, inventory: inventory), Set(filamentIDs) != required {
                throw ArchiveError("Bu plakanın gerektirdiği tüm makaraları teyit edin.")
            }
        }
    }
}
