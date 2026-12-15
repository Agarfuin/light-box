import AppKit
@preconcurrency import ApplicationServices

/// Clicks an icon that sits in the box.
///
/// The icon's own app draws its menu next to the icon, so the icon has to be on screen first:
/// expand the hidden section → press the item through Accessibility → wait for its menu (or popover) to
/// close → collapse again.
@MainActor
final class ItemClicker {
    private let statusBar: StatusBarController
    private var watchTask: Task<Void, Never>?

    /// Re-reads an item after the menu bar has moved, so the click lands on the current position.
    var refreshItem: ((MenuBarItem) async -> MenuBarItem?)?
    /// Hides the box's icons again once the clicked icon's menu has closed.
    var recollapse: (() async -> Void)?

    init(statusBar: StatusBarController) {
        self.statusBar = statusBar
    }

    /// Stops waiting for a menu to close. Called when the user clicks the box again.
    func cancel() {
        watchTask?.cancel()
        watchTask = nil
    }

    func click(_ item: MenuBarItem) {
        cancel()
        watchTask = Task { [weak self] in
            guard let self else { return }
            let wasCollapsed = self.statusBar.isCollapsed
            self.statusBar.expand()
            if wasCollapsed {
                try? await Task.sleep(for: .milliseconds(250)) // let the menu bar re-layout
            }
            let current = await self.refreshItem?(item) ?? item

            let before = Self.popupWindows(of: current.pid)
            await Self.press(current)

            // Wait up to 2 s for a menu or popover to appear, then until it is gone.
            var opened: Set<CGWindowID> = []
            for _ in 0..<20 where !Task.isCancelled {
                opened = Self.popupWindows(of: current.pid).subtracting(before)
                if !opened.isEmpty { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if opened.isEmpty {
                Log.click.debug("No menu window seen for \(current.id, privacy: .public)")
            }
            var waited = 0
            while !Task.isCancelled, !opened.isEmpty, waited < 600 { // give up after 10 min
                try? await Task.sleep(for: .seconds(1))
                waited += 1
                opened.formIntersection(Self.popupWindows(of: current.pid))
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .milliseconds(150))
            if wasCollapsed { await self.recollapse?() }
        }
    }

    /// Opens the item's menu: AXPress, then AXShowMenu, then a synthesized mouse click as the last resort.
    private static func press(_ item: MenuBarItem) async {
        let element = item.element
        let actions = element.actionNames
        Log.click.debug("Pressing \(item.id, privacy: .public), actions: \(actions, privacy: .public)")

        for action in [kAXPressAction as String, kAXShowMenuAction as String] where actions.contains(action) {
            // Some apps only return once their menu closes, so call off the main thread with a short timeout.
            let result = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    AXUIElementSetMessagingTimeout(element, 0.5)
                    continuation.resume(returning: AXUIElementPerformAction(element, action as CFString))
                }
            }
            // A timeout usually means the menu opened and is tracking.
            if result == .success || result == .cannotComplete { return }
            Log.click.debug("\(action, privacy: .public) failed with \(result.rawValue)")
        }

        let frame = element.frame ?? item.frame
        synthesizeClick(at: CGPoint(x: frame.midX, y: frame.midY))
    }

    /// Posts a left click at a point in top-left coordinates. Moves the mouse pointer.
    private static func synthesizeClick(at point: CGPoint) {
        Log.click.debug("Synthesizing click at \(String(describing: point), privacy: .public)")
        let source = CGEventSource(stateID: .hidSystemState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    }

    /// On-screen windows that look like a menu or popover belonging to `pid`.
    /// Normal app windows (layer 0) and the status items themselves are left out.
    private static func popupWindows(of pid: pid_t) -> Set<CGWindowID> {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let statusLevel = Int(CGWindowLevelForKey(.statusWindow))
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        var ids: Set<CGWindowID> = []
        for info in list {
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer != 0, layer != statusLevel else { continue }
            let owner = info[kCGWindowOwnerPID as String] as? pid_t
            if owner == pid || layer == menuLevel {
                ids.insert(id)
            }
        }
        return ids
    }
}
