import AppKit
import Combine

/// State shown by the panel.
@MainActor
final class BoxModel: ObservableObject {
    @Published var items: [MenuBarItem] = []
    /// Pictures of the icons, keyed by `MenuBarItem.id`. Kept across scans as a cache.
    @Published var images: [String: NSImage] = [:]
    @Published var accessibilityGranted = Permissions.accessibility
    @Published var screenRecordingGranted = Permissions.screenRecording
    @Published var isScanning = false

    private var appIcons: [pid_t: NSImage] = [:]

    func appIcon(for pid: pid_t) -> NSImage {
        if let icon = appIcons[pid] { return icon }
        let icon = NSRunningApplication(processIdentifier: pid)?.icon
            ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            ?? NSImage()
        appIcons[pid] = icon
        return icon
    }

    func refreshPermissions() {
        accessibilityGranted = Permissions.accessibility
        screenRecordingGranted = Permissions.screenRecording
    }
}
