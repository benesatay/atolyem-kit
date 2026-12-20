import Foundation

/// `ArchiveStore.review`un kabul ettiği sonuçlar.
public enum Verdict: String, CaseIterable, Identifiable, Sendable {
    case final, revise, failed

    public var id: String { rawValue }

    public var summary: String {
        switch self {
        case .final: "Beğendim · nihai sürüm"
        case .revise: "Beğenmedim"
        case .failed: "Başarısız"
        }
    }
}
