import Foundation

/// Katalog yenileme, arama, günlük öneri ve geri bildirim kuralları. Katalog Mac'te yerel, geri bildirim ve öneri kayıt dosyasındadır;
/// kurallar çağıranın verdiği listelerle çalışır ve yazılacak kaydı döndürür.
public enum CatalogRules {
    /// Adında, tasarımcısında, koleksiyonunda ya da kategorisinde aranan metin geçen modeller, ada göre; en çok 600 model.
    public static func search(_ models: [CatalogModel], query: String) -> [CatalogModel] {
        let matches = query.isEmpty ? models : models.filter { model in
            ([model.name, model.creator ?? ""] + model.collections + model.categories).contains { $0.localizedCaseInsensitiveContains(query) }
        }
        return Array(matches.sorted { ($0.name, $0.id) < ($1.name, $1.id) }.prefix(600))
    }

    /// Günün iki önerisi bir kez seçilir; geri bildirimi olan model tekrar önerilmez. Ana aday 180 dakikaya kadar süren, tercihen
    /// ev/organizasyon modeli; alternatif daha uzun süren, tercihen aydınlatma modeli. Eşitlikte süre, sonra kimlik sırası.
    public static func recommend(models: [CatalogModel], feedback: [CatalogFeedback], saved: [CatalogRecommendation], day: String? = nil) -> CatalogSelection {
        let day = day ?? ArchiveFiles.format("yyyy-MM-dd")
        if let existing = saved.first(where: { $0.id == day }) {
            return CatalogSelection(picks: picks(existing, models: models), recommendation: nil, feedback: [])
        }
        let seen = Set(feedback.filter { CatalogFeedback.events.contains($0.event_type) }.map(\.model_id))
        let eligible = models.filter { !seen.contains($0.id) }
        func prefers(_ model: CatalogModel, _ names: [String]) -> Int {
            model.collections.contains { collection in names.contains { collection.localizedCaseInsensitiveContains($0) } } ? 0 : 1
        }
        let short = eligible.filter { ($0.minutes ?? 0) > 0 && ($0.minutes ?? 0) <= 180 }
            .min { (prefers($0, ["ev/organizasyon"]), $0.minutes ?? 0, $0.id) < (prefers($1, ["ev/organizasyon"]), $1.minutes ?? 0, $1.id) }
        let long = eligible.filter { ($0.minutes ?? 0) > 180 }
            .min { (prefers($0, ["aydınlatma", "lighting"]), $0.id) < (prefers($1, ["aydınlatma", "lighting"]), $1.id) }
        guard short != nil || long != nil else { return CatalogSelection(picks: [], recommendation: nil, feedback: []) }
        let recommendation = CatalogRecommendation(id: day, short: short?.id, long: long?.id)
        let now = ArchiveFiles.now()
        let notes = [short, long].compactMap { $0 }.map {
            CatalogFeedback(id: ArchiveFiles.uuidHex(), model_id: $0.id, event_time: now, event_type: "recommended",
                            notes: "Atölyem: yayıncı tahmini, A1 yerel süre doğrulanmadı.")
        }
        return CatalogSelection(picks: picks(recommendation, models: models), recommendation: recommendation, feedback: notes)
    }

    /// Önerinin katalogda duran modelleri, ana aday önce.
    public static func picks(_ recommendation: CatalogRecommendation, models: [CatalogModel]) -> [CatalogPick] {
        [recommendation.short, recommendation.long].enumerated().compactMap { slot, id in
            models.first { $0.id == id }.map { CatalogPick(model: $0, slot: slot) }
        }
    }

    /// Kullanıcının modeli seçmesi ya da reddetmesi; model katalogda olmalı.
    public static func feedback(modelID: String, event: String, models: [CatalogModel]) throws -> CatalogFeedback {
        guard ["selected", "rejected"].contains(event) else { throw ArchiveError("Geçersiz geri bildirim.") }
        guard models.contains(where: { $0.id == modelID }) else { throw ArchiveError("Model bulunamadı.") }
        return CatalogFeedback(id: ArchiveFiles.uuidHex(), model_id: modelID, event_time: ArchiveFiles.now(), event_type: event)
    }

    /// MakerWorld koleksiyonlarından yenilenen katalog, kimliğe göre: koleksiyonda duran her model bir kez, koleksiyon adlarıyla;
    /// hiçbir koleksiyonda kalmayan model düşer. Ayrıntısı gelmeyen model önceki profillerini, süresini ve açıklamasını korur.
    public static func refresh(_ existing: [CatalogModel], collections: [CatalogCollection], details: [String: CatalogDetail], day: String) throws -> [CatalogModel] {
        guard collections.contains(where: { !$0.designs.isEmpty }) else {
            throw ArchiveError("MakerWorld dışa aktarımında model yok; koleksiyonlar sayfasında yeniden dışa aktarın.")
        }
        let previous = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var order: [String] = [], designs: [String: CatalogDesign] = [:], memberships: [String: [String]] = [:]
        for collection in collections {
            for design in collection.designs {
                if designs[design.id] == nil { order.append(design.id); designs[design.id] = design }
                if !(memberships[design.id] ?? []).contains(collection.name) { memberships[design.id, default: []].append(collection.name) }
            }
        }
        return order.map { id in
            let design = designs[id]!, names = memberships[id] ?? [], old = previous[id], detail = details[id]
            let fromCollections = categories(collections: names, text: design.name + " " + (detail?.tags ?? []).joined(separator: " "))
            let categories = detail != nil ? fromCollections : Array(Set(fromCollections + (old?.categories ?? []))).sorted()
            return CatalogModel(id: id, name: design.name, creator: design.creator.isEmpty ? old?.creator : design.creator,
                                url: old?.url ?? "https://makerworld.com/tr/models/" + id, collections: names, categories: categories,
                                minutes: detail.map(\.minutes) ?? old?.minutes, profiles: detail?.profiles ?? old?.profiles ?? [],
                                description: detail?.description ?? old?.description ?? "", scanned: day)
        }.sorted { $0.id < $1.id }
    }

    /// Koleksiyon adından ve model adı ile etiketlerindeki anahtar kelimelerden çıkan Türkçe kategoriler; çıkarımdır, onaylanmış değildir.
    public static func categories(collections: [String], text: String) -> [String] {
        var found = Set(collections.compactMap { collectionCategories[$0] })
        for (category, pattern) in keywordCategories where text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            found.insert(category)
        }
        return found.sorted()
    }

    static let collectionCategories = [
        "shelf": "Raf ve mobilya", "cabinet knob": "Mobilya kulpları", "aydınlatma": "Aydınlatma", "printer": "Yazıcı bakımı ve aksesuarları",
        "Kitchen": "Mutfak", "bath": "Banyo", "figure": "Figürler ve oyuncaklar", "PS5": "Oyun aksesuarları", "Cat": "Kedi aksesuarları",
        "depolama düzenleme": "Düzenleme ve depolama", "ev/organizasyon": "Düzenleme ve depolama", "drawer": "Düzenleme ve depolama",
        "pot": "Saksı ve bitkiler", "wall": "Duvar dekorasyonu", "Car": "Otomobil aksesuarları", "ikea skadis pegboard": "Skådis ve pegboard",
        "side table": "Raf ve mobilya", "ikea": "IKEA uyarlamaları", "office": "Masa ve ofis", "basket": "Düzenleme ve depolama",
        "tools": "El aletleri ve tamir", "incense": "Dekorasyon", "stash / bin": "Düzenleme ve depolama", "akvaryum": "Akvaryum",
        "ikea keson Alex organizer": "IKEA uyarlamaları", "keyboard": "Masa ve ofis", "garden": "Saksı ve bitkiler",
        "stand/ holder": "Tutucu ve standlar", "dyson": "Ev cihazı aksesuarları", "robot": "Figürler ve oyuncaklar",
        "oyuncak": "Figürler ve oyuncaklar", "keychain anahtarlık": "Anahtarlıklar",
    ]

    static let keywordCategories = [
        ("Düzenleme ve depolama", #"organiz|organis|storage|drawer|basket|caddy|bin\b|box\b|crate|tray"#),
        ("Kablo yönetimi", #"cable|cord|wire|kablo"#),
        ("Telefon ve şarj aksesuarları", #"phone|magsafe|charger|charging|apple watch|airpod"#),
        ("Raf ve mobilya", #"shelf|shelves|nightstand|furniture|cabinet|table\b|rack\b"#),
        ("El aletleri ve tamir", #"caliper|drill|screw|bolt|nut\b|vise|wrench|caulk|silicone|measure|repair"#),
        ("Aydınlatma", #"lamp|lampshade|light\b|lantern"#),
        ("Saksı ve bitkiler", #"planter|vase|flower|plant\b|pot\b"#),
        ("Yazıcı bakımı ve aksesuarları", #"filament|nozzle|spool|hotend|poop|a1\b|lubric|respool"#),
        ("IKEA uyarlamaları", #"ikea|kallax|raskog|alex\b|skadis|skådis"#),
        ("Tutucu ve standlar", #"holder|stand\b|mount|hanger|hook|bracket"#),
    ]

    /// Nihai onaylanan sürümün MakerWorld modeli basılmış sayılır; kimlik baskıdan çıktığı için tekrar yazım çoğalmaz.
    public static func printed(job: PrintJob, version: ArchiveVersion) -> CatalogFeedback? {
        guard let model = ArchiveFiles.firstMatch("/models/(\\d+)", version.source)?[1] else { return nil }
        return CatalogFeedback(id: "printed_" + job.id, model_id: model, event_time: ArchiveFiles.now(), event_type: "printed", notes: job.id)
    }
}

/// `CatalogRules.recommend` sonucu.
public struct CatalogSelection: Equatable, Sendable {
    public let picks: [CatalogPick]
    /// Yeni seçimde kayıt dosyasına yazılacak öneri ve `recommended` geri bildirimleri; gün önceden seçildiyse ya da aday yoksa boştur.
    public let recommendation: CatalogRecommendation?
    public let feedback: [CatalogFeedback]
}
