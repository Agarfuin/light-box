import AppKit

/// `LightBox --scan`: prints what the Accessibility scan sees and exits. Accessibility trust is checked
/// for the process that launches the binary (e.g. your terminal app).
enum DebugScan {
    @MainActor
    static func run() {
        print("Accessibility trusted: \(Permissions.accessibility)")
        print("Screen Recording granted: \(Permissions.screenRecording)")
        print("Screens (top-left): \(Screens.topLeftFrames())")

        let snapshot = MenuBarItemScanner.scanSync(MenuBarItemScanner.runningApps())
        print("Scan source: \(snapshot.source)")
        print("Our box: \(fmt(snapshot.boxFrame)), separator: \(fmt(snapshot.separatorFrame))")
        print("macOS overflow chevron: \(fmt(snapshot.overflowFrame))")

        let inBox = Set(MenuBarItemScanner.itemsInBox(snapshot, hiddenBoundaryX: snapshot.separatorFrame?.minX).map(\.id))

        print("\nItems (\(snapshot.items.count)), [box] = would be shown in the panel:")
        for item in snapshot.items.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            let mark = inBox.contains(item.id) ? "[box]" : "     "
            let line = "  \(mark) \(fmt(item.frame))  \(item.id)  \"\(item.displayName)\"  actions=\(item.element.actionNames.filter { !$0.contains("\n") })"
            print(line)
        }
    }

    private static func fmt(_ r: CGRect?) -> String {
        guard let r else { return "nil" }
        return String(format: "x=%7.1f y=%5.1f w=%5.1f h=%4.1f", r.minX, r.minY, r.width, r.height)
    }
}
