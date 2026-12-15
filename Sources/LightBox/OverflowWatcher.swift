import AppKit
@preconcurrency import ApplicationServices

/// Notices when the user opens macOS's own menu bar overflow (the `»` chevron, macOS 26+).
///
/// macOS lays the hidden icons out at the far left of the bar, followed by our wide separator as an empty
/// gap. Measured on macOS 27.3: while the overflow is open, one of MenuBarAgent's copies of the bar renames
/// its chevron from "menu-bar-overflow-indicator" to "menu-bar-overflow-indicator-expanded". Shrinking the
/// separator at that point makes macOS put the icons back in the bar, right next to the box.
///
/// Polls only the chevrons' identifiers (a few cheap Accessibility reads), and only while running.
@MainActor
final class OverflowWatcher {
    var onOpen: (() -> Void)?

    private var timer: Timer?
    private var chevrons: [AXUIElement] = []
    private var lastRefresh = Date.distantPast

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        if isOverflowOpen() == true { onOpen?() }
    }

    /// Whether macOS's overflow is open right now; nil when there is no chevron (nothing overflows) or no
    /// Accessibility permission. `refresh` looks the chevrons up again first, for after the layout changed.
    func isOverflowOpen(refresh: Bool = false) -> Bool? {
        guard Permissions.accessibility else { return nil }
        // The chevron elements come and go with the bar's layout; look them up again now and then.
        if refresh || chevrons.isEmpty || Date().timeIntervalSince(lastRefresh) > 3 {
            refreshChevrons()
        }
        let ids = chevrons.compactMap { $0.string(kAXIdentifierAttribute) }
        guard !ids.isEmpty else { return nil }
        return ids.contains("menu-bar-overflow-indicator-expanded")
    }

    /// Closes macOS's overflow by pressing its expanded chevron, as the user would.
    /// Returns false when it was not open (or could not be pressed).
    @discardableResult
    func closeOverflow() -> Bool {
        _ = isOverflowOpen(refresh: true)
        guard let expanded = chevrons.first(where: {
            $0.string(kAXIdentifierAttribute) == "menu-bar-overflow-indicator-expanded"
        }) else { return false }
        return AXUIElementPerformAction(expanded, kAXPressAction as CFString) == .success
    }

    private func refreshChevrons() {
        lastRefresh = Date()
        chevrons = []
        guard let agent = NSRunningApplication
            .runningApplications(withBundleIdentifier: MenuBarItemScanner.agentBundleID).first else { return }
        let app = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.2)
        for window in app.elements(kAXWindowsAttribute) {
            for child in window.elements(kAXChildrenAttribute)
            where child.string(kAXIdentifierAttribute)?.hasPrefix("menu-bar-overflow-indicator") == true {
                AXUIElementSetMessagingTimeout(child, 0.1)
                chevrons.append(child)
            }
        }
    }

    // MARK: - Idle detection for temporary reveals

    /// True while the user still seems busy with the menu bar: the pointer is in the menu bar strip, or a
    /// menu from another app is open.
    static func menuBarInUse() -> Bool {
        pointerInMenuBar() || otherAppMenuOpen()
    }

    static func pointerInMenuBar() -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return false }
        let barHeight = max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
        return mouse.y >= screen.frame.maxY - barHeight - 4
    }

    /// The pointer in top-left coordinates (the same space as Accessibility frames).
    static func pointerTopLeft() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// Moves the pointer by one pixel and back. When icons move while the pointer rests on one, its app
    /// never hears that the pointer left (seen with an app's custom hover card, which then follows the mouse
    /// around). A fresh mouse-moved event makes the window server re-check what is under the pointer.
    static func nudgePointer() {
        guard Permissions.accessibility else { return }
        let point = pointerTopLeft()
        let source = CGEventSource(stateID: .hidSystemState)
        for dx in [1.0, 0.0] {
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                    mouseCursorPosition: CGPoint(x: point.x + dx, y: point.y), mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    }

    static func otherAppMenuOpen() -> Bool {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        return list.contains {
            ($0[kCGWindowLayer as String] as? Int) == menuLevel
                && ($0[kCGWindowOwnerPID as String] as? pid_t) != ownPID
        }
    }
}
