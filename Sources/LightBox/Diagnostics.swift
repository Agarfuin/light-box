import AppKit
import LightBoxCore

/// Writes what the last scan saw to ~/Library/Logs/LightBox/last-scan.txt, so menu bar layout problems
/// can be looked at without a screenshot. Contains only menu bar positions and app names.
enum Diagnostics {
    static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/LightBox/last-scan.txt")
    /// Every scan appended, newest last. Trimmed when it grows past ~512 KB.
    static let historyURL = fileURL.deletingLastPathComponent().appendingPathComponent("scan-history.txt")

    @MainActor
    static func write(snapshot: MenuBarSnapshot, statusBar: StatusBarController, event: String) {
        let boundary = snapshot.separatorFrame?.minX ?? statusBar.hiddenBoundaryX
        let inBox = Set(MenuBarItemScanner.itemsInBox(snapshot, hiddenBoundaryX: boundary).map(\.id))

        var lines: [String] = []
        lines.append("Light Box diagnostics, \(Date().formatted(date: .numeric, time: .standard)), after: \(event)")
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), scan source: \(snapshot.source)")
        lines.append("collapsed: \(statusBar.isCollapsed), separator length: \(statusBar.separatorItem.length)")
        let activeScreen = statusBar.boxFrame.flatMap { box in NSScreen.screens.first { $0.frame.intersects(box) } }
        lines.append("screens (Cocoa): \(NSScreen.screens.map { fmt($0.frame) }.joined(separator: " | "))")
        lines.append("box is on screen: \(activeScreen.map { "\($0.localizedName) \(fmt($0.frame))" } ?? "unknown")")
        lines.append("box window (Cocoa):       \(fmt(statusBar.boxFrame))")
        lines.append("separator window (Cocoa): \(fmt(statusBar.separatorItem.button?.window?.frame))")
        lines.append("box (AX):        \(fmt(snapshot.boxFrame))")
        lines.append("separator (AX):  \(fmt(snapshot.separatorFrame))")
        lines.append("overflow chevron (AX): \(fmt(snapshot.overflowFrame))")
        lines.append("boundary x: \(boundary.map { String(format: "%.1f", $0) } ?? "nil")")
        lines.append("separator in each copy of this display's bar: \(snapshot.separatorPlacements.map { "\($0)" }.joined(separator: ", "))")
        lines.append("box icons hidden per display: \(snapshot.boxHiddenByDisplay.map { "x=\(Int($0.displayFrame.minX)): \($0.hidden)" }.joined(separator: ", "))")
        lines.append("")
        lines.append("items (\(snapshot.items.count)), [box] = shown in the panel:")
        for item in snapshot.items.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            let mark = inBox.contains(item.id) ? "[box]" : "     "
            lines.append("  \(mark) \(fmt(item.frame))  \(item.id)  \"\(item.displayName)\"")
        }
        let text = lines.joined(separator: "\n") + "\n"

        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: fileURL, atomically: true, encoding: .utf8)
            try appendToHistory(text + "\n")
        } catch {
            Log.app.error("Could not write diagnostics: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func appendToHistory(_ text: String) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: historyURL.path)[.size] as? Int) ?? 0
        if size > 512 * 1024 { try? FileManager.default.removeItem(at: historyURL) }
        if !FileManager.default.fileExists(atPath: historyURL.path) {
            FileManager.default.createFile(atPath: historyURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: historyURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private static func fmt(_ rect: CGRect?) -> String {
        guard let r = rect else { return "nil" }
        return String(format: "x=%8.1f y=%6.1f w=%7.1f h=%5.1f", r.minX, r.minY, r.width, r.height)
    }
}
