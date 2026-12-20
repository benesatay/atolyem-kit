import Foundation

/// Projenin bulut kaydı (`users/{uid}/projects`); dosyaları arşivin `projects/<kimlik>` klasöründedir.
public struct Project: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let status: String

    public init(id: String, name: String, status: String) {
        self.id = id; self.name = name; self.status = status
    }
}
