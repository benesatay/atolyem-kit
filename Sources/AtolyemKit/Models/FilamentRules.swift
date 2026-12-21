import Foundation

/// Makara ve baskı kayıtlarının birlikte uyduğu kurallar. Kayıtların kaynağı uygulamanın kayıt dosyasıdır; uygulama yazmadan
/// önce dosyadaki güncel listelerle bunları denetler.
public enum FilamentRules {
    /// Baskı geçmişinde geçen makara.
    public static func isUsed(_ id: String, in jobs: [PrintJob]) -> Bool { jobs.contains { $0.filamentIDs.contains(id) } }

    /// Gönderim bekleyen ya da süren baskının makarası.
    public static func isBusy(_ id: String, in jobs: [PrintJob]) -> Bool { jobs.contains { $0.holdsFilaments && $0.filamentIDs.contains(id) } }

    /// Yeni ya da düzenlenen makaranın alanları; metinler kırpılır, renk kodu büyük harfe çevrilir.
    public static func validated(_ spool: Filament) throws -> Filament {
        guard ArchiveFiles.fullMatch("[A-Za-z0-9_-]{1,64}", spool.id) != nil else { throw ArchiveError("Geçersiz makara kimliği.") }
        let label = spool.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard label.count <= 80, !label.contains("\n") else { throw ArchiveError("Makara adı kısa ve tek satır olmalı.") }
        try spool.limits.validate()
        guard spool.remaining.map(validRemaining.contains) != false else { throw ArchiveError("Kalan gram 0 ile 5000 arasında olmalı.") }
        let values = try values(brand: spool.brand, material: spool.material, color: spool.color, hex: spool.hex, profile: spool.profile)
        return Filament(id: spool.id, brand: values[0], material: values[1], color: values[2], hex: values[3], profile: values[4], created: spool.created,
                        status: spool.status, label: label, colorStyle: spool.color_style, limits: spool.limits,
                        remaining: spool.remaining, remainingApprox: spool.remainingApprox)
    }

    /// Elle girilebilen kalan gram; 5 kg'lık makarayı da kapsar.
    public static let validRemaining: ClosedRange<Double> = 0...5000
    /// Kalan bunun altına inerse baskı sonunda makaranın bitip bitmediği sorulur (FB-04).
    public static let lowGrams: Double = 50

    /// Renk adı ve kodu boş olabilir; Studio'dan aktarılan profillerde renk yoktur, sonradan girilir.
    static func values(brand: String, material: String, color: String, hex: String, profile: String) throws -> [String] {
        let fields = try [("Marka", brand, false), ("Malzeme", material, false), ("Renk adı", color, true)].map { label, value, optional in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard optional || !text.isEmpty, text.unicodeScalars.count <= 80, !text.contains("\n") else { throw ArchiveError("\(label) için kısa bir metin girin.") }
            return text
        }
        guard hex.isEmpty || ArchiveFiles.fullMatch("[0-9A-Fa-f]{6}", hex) != nil else { throw ArchiveError("Renk kodu RRGGBB biçiminde olmalı.") }
        guard profile.isEmpty || ArchiveFiles.fullMatch("[A-Za-z0-9_-]{1,32}", profile) != nil else { throw ArchiveError("Geçersiz Studio profili.") }
        return fields + [hex.uppercased(), profile]
    }

    /// Kullanılmış makaranın ürün kimliği, meşgul makaranın durumu değişmez; yeni makara gerekir.
    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-01, FI-02).
    public static func validateEdit(from old: Filament?, to new: Filament, jobs: [PrintJob]) throws {
        guard let old else { return }
        if (old.brand, old.material, old.profile) != (new.brand, new.material, new.profile), isUsed(old.id, in: jobs) || isBusy(old.id, in: jobs) {
            throw ArchiveError("Kullanılmış veya gönderimi bekleyen makaranın ürün kimliği değiştirilemez; yeni makara ekleyin.")
        }
        if old.status != new.status, isBusy(old.id, in: jobs) {
            throw ArchiveError("Gönderim sonucu beklenen ya da baskıda olan makaranın durumu henüz değiştirilemez.")
        }
    }

    public static func validateDelete(_ id: String, jobs: [PrintJob]) throws {
        guard !isUsed(id, in: jobs) else { throw ArchiveError("Baskıda kullanılmış makara silinemez; durumunu güncelleyin.") }
    }

    /// Makaraları işe bağlar ve teyit bekleyen duruma alır; dönen makaralar yazılmalıdır. Aynı makaralar zaten bağlıysa değişiklik yoktur.
    public static func assign(_ ids: [String], plate: Int, to job: PrintJob, inventory: [Filament], jobs: [PrintJob]) throws -> (job: PrintJob, filaments: [Filament]) {
        guard plate > 0, !ids.isEmpty, !job.isPrepared else { throw ArchiveError("Gözlenmiş baskı ve kullanılan makaralar seçilmeli.") }
        if Set(job.filamentIDs) == Set(ids) { return (job, []) }
        guard job.filaments.isEmpty else { throw ArchiveError("Bu baskının makaraları zaten kayıtlı.") }
        guard Set(ids).count == ids.count else { throw ArchiveError("Aynı makara iki kez seçilemez.") }
        let spools = try ids.sorted().map { id in
            guard let spool = inventory.first(where: { $0.id == id }), spool.status == .available else {
                throw ArchiveError("Seçilen makara kullanılabilir değil; stok durumunu teyit edin.")
            }
            guard !isBusy(id, in: jobs.filter { $0.id != job.id }) else { throw ArchiveError("Makara başka bir gönderimin ya da baskının makarası.") }
            return spool
        }
        var job = job
        job.filaments = spools.map { JobFilament(filament_id: $0.id, plate: plate) }
        job.filamentCheckPending = true
        return (job, spools.map { $0.with(status: .pending) })
    }

    /// Kullanılan her makara için Bitti/Bitmedi ve renk; makarası bağlanmamış işte seçimle birlikte bağlanır. Eksik yanıt kısmi kayıt oluşturmaz.
    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-05); atolyem filament-feedback.md (FB-04).
    public static func answer(_ checks: [FilamentCheck], plate: Int = 1, for job: PrintJob, inventory: [Filament], jobs: [PrintJob]) throws -> (job: PrintJob, filaments: [Filament]) {
        guard job.isEnded else { throw ArchiveError("Baskı henüz tamamlanmadı.") }
        guard job.awaitsFilamentCheck else { throw ArchiveError("Filament kontrolü zaten kaydedildi.") }
        var job = job
        // Sonradan seçilen makaradan baskının gramı düşülmedi; kalanı yaklaşıktır (FI-07).
        let boundLater = job.filaments.isEmpty
        if boundLater { job = try assign(checks.map(\.filamentID), plate: plate, to: job, inventory: inventory, jobs: jobs).job }
        guard checks.count == job.filaments.count, Set(checks.map(\.filamentID)) == Set(job.filamentIDs) else {
            throw ArchiveError("Kullanılan her makara için yanıt verin.")
        }
        var spools: [Filament] = []
        job.filaments = try job.filaments.map { used in
            guard let spool = inventory.first(where: { $0.id == used.filament_id }) else { throw ArchiveError("Makara bulunamadı.") }
            var answered = try checks.first { $0.filamentID == used.filament_id }!.answered(spool)
            if answered.status == .empty {
                answered = answered.with(remaining: 0, approx: false)
            } else if boundLater, answered.remaining != nil {
                answered = answered.with(approx: true)
            }
            spools.append(answered)
            return JobFilament(filament_id: used.filament_id, plate: used.plate, color: answered.color, result: answered.status.rawValue, grams: used.grams)
        }
        job.filamentCheckPending = false
        return (job, spools)
    }

    /// Biten baskının dilim gramını makaradan bir kez düşer; `progress` yarıda kalanın 0…1 ilerlemesi, `runout` makaranın bittiğidir.
    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-07, FI-08); atolyem filament-feedback.md (FB-04).
    public static func consume(_ job: PrintJob, grams: Double?, progress: Double?, runout: Bool, inventory: [Filament], jobs: [PrintJob]) -> (job: PrintJob, filaments: [Filament])? {
        guard job.isEnded, !job.filamentConsumed, job.awaitsFilamentCheck else { return nil }
        var job = job
        job.filamentConsumed = true
        if job.filaments.isEmpty {
            let others = jobs.filter { $0.id != job.id }
            let candidates = (job.spool?.candidates(in: inventory) ?? []).filter { !isBusy($0.id, in: others) }
            guard candidates.count == 1, let bound = try? assign([candidates[0].id], plate: 1, to: job, inventory: inventory, jobs: jobs) else { return (job, []) }
            job = bound.job
        }
        let amount = grams.flatMap { grams -> Double? in
            if job.state == "FINISH" { return grams }
            return progress.map { grams * min(max($0, 0), 1) }
        }
        guard job.filaments.count == 1, let used = job.filaments.first, !used.isAnswered,
              let spool = inventory.first(where: { $0.id == used.filament_id }) else {
            // Gram makaralara bölünemez: düşüm yapılmaz, kalan yaklaşık olur.
            let spools = inventory.filter { spool in job.filaments.contains { $0.filament_id == spool.id && !$0.isAnswered } }
                .map { $0.with(status: .available).with(approx: $0.remaining != nil) }
            job.filaments = job.filaments.map {
                $0.isAnswered ? $0 : JobFilament(filament_id: $0.filament_id, plate: $0.plate, color: $0.color, result: FilamentStatus.available.rawValue)
            }
            job.filamentCheckPending = false
            return (job, spools)
        }
        let remaining = spool.remaining.map { left in amount.map { left - $0 } ?? left }
        let approx = spool.remainingApprox || (spool.remaining != nil && amount == nil) || (remaining ?? 0) < 0
        var updated = spool.with(remaining: remaining.map { max($0, 0) }, approx: approx)
        let result: FilamentStatus
        if runout {
            updated = updated.with(status: .empty).with(remaining: 0, approx: false)
            result = .empty
        } else if let remaining, remaining < lowGrams {
            // Az kaldı ya da hesap eksiye düştü: kontrol açık kalır, yalnız Bitti/Bitmedi sorulur.
            job.filaments = [JobFilament(filament_id: used.filament_id, plate: used.plate, color: used.color, grams: amount)]
            return (job, [updated])
        } else {
            updated = updated.with(status: .available)
            result = .available
        }
        job.filaments = [JobFilament(filament_id: used.filament_id, plate: used.plate, color: spool.color, result: result.rawValue, grams: amount)]
        job.filamentCheckPending = false
        return (job, [updated])
    }

    /// Plakanın dilim gramı: yuvaların toplamı, yoksa plakanın toplamı. Plaka bilinmiyorsa yalnız tek plakalı dilim kesindir.
    public static func slicedGrams(_ previews: [PlatePreview], plate: Int?) -> Double? {
        guard let preview = plate.map({ number in previews.first { $0.number == number } }) ?? (previews.count == 1 ? previews.first : nil) else { return nil }
        let slots = preview.filaments.map(\.grams)
        if !slots.isEmpty, !slots.contains(nil) { return slots.compactMap { $0 }.reduce(0, +) }
        return preview.grams
    }

    /// Kullanıcı makarayı hatırlamıyor: kontrol kalıcı kapanır, tahmini makara bağlanmaz, ayrılmış makara kullanılabilir olur.
    // İş kuralı: docs/memory-bank/filament-inventory.md (FI-06); atolyem filament-feedback.md (FB-05).
    public static func dismiss(_ job: PrintJob, inventory: [Filament], jobs: [PrintJob]) throws -> (job: PrintJob, filaments: [Filament]) {
        guard job.isEnded else { throw ArchiveError("Baskı henüz tamamlanmadı.") }
        guard job.awaitsFilamentCheck else { throw ArchiveError("Filament kontrolü zaten kaydedildi.") }
        var job = job
        job.filaments = job.filaments.map { used in
            used.isAnswered ? used : JobFilament(filament_id: used.filament_id, plate: used.plate, color: used.color, result: JobFilament.unknownResult)
        }
        job.filamentCheckPending = false
        let waiting = jobs.filter { $0.id != job.id && ($0.holdsFilaments || $0.awaitsFilamentCheck) }
        let released = inventory.filter { job.filamentIDs.contains($0.id) && $0.status == .pending && !isUsed($0.id, in: waiting) }
        return (job, released.map { $0.with(status: .available) })
    }

    /// Gönderimi iptal edilen ya da süresi dolan rezervasyonun makaraları yeniden kullanılabilir olur; başka işe geçen makara kalır.
    public static func release(_ job: PrintJob, inventory: [Filament], jobs: [PrintJob]) -> [Filament] {
        let others = jobs.filter { $0.id != job.id }
        return inventory.filter { job.filamentIDs.contains($0.id) && $0.status == .pending && !isUsed($0.id, in: others) }.map { $0.with(status: .available) }
    }
}

extension Filament {
    func with(status: FilamentStatus) -> Filament { copy(status: status, remaining: remaining, approx: remainingApprox) }
    func with(remaining: Double?, approx: Bool) -> Filament { copy(status: status, remaining: remaining, approx: approx) }
    func with(approx: Bool) -> Filament { copy(status: status, remaining: remaining, approx: approx) }

    private func copy(status: FilamentStatus, remaining: Double?, approx: Bool) -> Filament {
        Filament(id: id, brand: brand, material: material, color: color, hex: hex, profile: profile, created: created, status: status,
                 label: label, colorStyle: color_style, limits: limits, remaining: remaining, remainingApprox: approx)
    }
}
