import Foundation

/// Modele verilen geri bildirimin kaydı (kayıt dosyasının `feedback` koleksiyonu); alan adları eski arşiv tablosunun sütunlarıdır.
public struct CatalogFeedback: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let model_id: String
    public let event_time: String
    /// `recommended`, `selected`, `rejected` ya da `printed`.
    public let event_type: String
    /// `printed` kaydında baskının kimliği.
    public let notes: String

    public init(id: String, model_id: String, event_time: String, event_type: String, notes: String = "") {
        self.id = id; self.model_id = model_id; self.event_time = event_time; self.event_type = event_type; self.notes = notes
    }

    public static let events: Set<String> = ["recommended", "selected", "rejected", "printed"]
}
