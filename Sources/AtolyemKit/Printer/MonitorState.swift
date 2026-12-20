import Foundation

/// `PrinterMonitor`'ün yayımladığı izleme durumu.
public struct MonitorState: Equatable, Sendable {
    public enum Status: String, Sendable {
        case disconnected, connecting, connected, error
    }

    public var status: Status
    public var lastMessage: Date?
    /// Son rapor `PrinterMonitor.staleAfter` saniyeden eskiyse ya da hiç gelmediyse `true`.
    public var stale: Bool
    public var data: PrinterReport
    public var error: String

    public static let disconnected = MonitorState(status: .disconnected, lastMessage: nil, stale: true, data: PrinterReport(), error: "")
}
