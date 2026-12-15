import AppKit
import Combine
import LightBoxCore
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = BoxModel()
    private let capturer = ItemImageCapturer()
    private var statusBar: StatusBarController!
    private var panel: BoxPanel!
    private var clicker: ItemClicker!
    private var refreshTask: Task<Void, Never>?
    private var lastSnapshot: MenuBarSnapshot?
    private let overflowWatcher = OverflowWatcher()
    /// Hides the icons again after a temporary reveal (see `revealTemporarily`).
    private var autoHideTask: Task<Void, Never>?
    private var revealClickMonitor: Any?
    /// After the app hides revealed icons, ignore "overflow open" for a moment, so a slow re-layout
    /// can't start a new reveal (reveal → hide → reveal → …).
    private var revealSuppressedUntil = Date.distantPast
    /// Item ids we already tried to picture by briefly showing the hidden section. Avoids repeated flicker.
    private var revealCaptureAttempted: Set<String> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusBar = StatusBarController()
        clicker = ItemClicker(statusBar: statusBar)
        clicker.refreshItem = { [weak self] item in await self?.rescan(item) }
        clicker.recollapse = { [weak self] in await self?.collapseIfSafe(userInitiated: false) }

        panel = BoxPanel(model: model, actions: BoxActions(
            click: { [weak self] item in self?.clickItem(item) },
            grantAccessibility: { [weak self] in
                self?.panel.dismiss()
                Permissions.requestAccessibility()
            },
            grantScreenRecording: { [weak self] in
                self?.panel.dismiss()
                Permissions.requestScreenRecording()
            },
            rearrange: { [weak self] in
                self?.panel.dismiss()
                self?.cancelAutoHide()
                self?.expand(event: "Show Separator button")
            }
        ))

        statusBar.onBoxClick = { [weak self] in self?.togglePanel() }
        statusBar.onBoxMenuRequest = { [weak self] in self?.showSettingsMenu() }
        statusBar.onToggleRequest = { [weak self] in
            Task { await self?.toggleCollapsed() }
        }

        installDebugTrigger()
        observeRoomChanges()

        // While icons are hidden, a click on macOS's own overflow chevron shows them next to the box instead.
        overflowWatcher.onOpen = { [weak self] in self?.revealTemporarily() }
        statusBar.onCollapseChange = { [weak self] collapsed in
            guard let self else { return }
            if collapsed && Self.menuBarAgentIsRunning { self.overflowWatcher.start() } else { self.overflowWatcher.stop() }
            self.scheduleNudge()
        }

        Log.app.info("Light Box started. Accessibility: \(Permissions.accessibility), Screen Recording: \(Permissions.screenRecording)")

        // Give the menu bar a moment to place both items before collapsing.
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            await collapseIfSafe(userInitiated: false)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusBar?.expand() // never leave icons stranded off screen
    }

    // MARK: Layout

    /// Scans the menu bar (needs Accessibility) and records diagnostics.
    @discardableResult
    private func takeSnapshot(event: String) async -> MenuBarSnapshot? {
        guard Permissions.accessibility else { return nil }
        let snapshot = await MenuBarItemScanner.scan(MenuBarItemScanner.runningApps())
        lastSnapshot = snapshot
        Diagnostics.write(snapshot: snapshot, statusBar: statusBar, event: event)
        return snapshot
    }

    private func separatorIsLeftOfBox(_ snapshot: MenuBarSnapshot?) -> Bool {
        if let separator = snapshot?.separatorFrame, let box = snapshot?.boxFrame {
            return separator.maxX <= box.minX + 1
        }
        return statusBar.separatorIsLeftOfBox
    }

    /// Hides the icons in the box, unless the separator sits right of the box (which would hide the box too).
    @discardableResult
    private func collapseIfSafe(userInitiated: Bool) async -> Bool {
        guard !statusBar.isCollapsed else { return true }
        let snapshot = await takeSnapshot(event: "before collapse")
        guard separatorIsLeftOfBox(snapshot) else {
            Log.app.error("Not collapsing: the separator is not left of the box")
            if userInitiated { warnSeparatorMisplaced() }
            return false
        }
        if !userInitiated, let snapshot {
            await waitUntilPointerLeavesIcons(snapshot)
            guard !statusBar.isCollapsed else { return true }
        }
        let length = collapsedLength(snapshot)
        statusBar.collapse(length: length)
        await settleAndRecord(event: "collapse to \(Int(length)) pt")
        return true
    }

    /// The collapsed separator width: a fixed override, the legacy huge width before macOS 26, or just more
    /// than the free room left of the box (see `MenuBarGeometry.collapsedSeparatorLength`).
    private func collapsedLength(_ snapshot: MenuBarSnapshot?) -> CGFloat {
        if let override = StatusBarController.collapsedLengthOverride { return override }
        guard Self.menuBarAgentIsRunning else { return StatusBarController.legacyCollapsedLength }
        let boxMinX = snapshot?.boxFrame?.minX ?? statusBar.boxFrame?.minX ?? 0
        return MenuBarGeometry.collapsedSeparatorLength(boxMinX: boxMinX, statusAreaMinX: Self.statusAreaMinX())
    }

    private static var menuBarAgentIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: MenuBarItemScanner.agentBundleID).isEmpty
    }

    /// Where status items may start on the main menu bar: right of the notch, and right of the frontmost
    /// app's menus.
    private static func statusAreaMinX() -> CGFloat {
        let screen = NSScreen.screens.first
        var minX = screen?.auxiliaryTopRightArea?.minX ?? screen?.frame.minX ?? 0
        if Permissions.accessibility, let front = NSWorkspace.shared.frontmostApplication {
            let app = AXUIElementCreateApplication(front.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 0.2)
            if let bar = app.value(kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() {
                let menusEnd = (bar as! AXUIElement).elements(kAXChildrenAttribute)
                    .compactMap(\.frame).filter { $0.width > 0 }.map(\.maxX).max() ?? 0
                minX = max(minX, menusEnd)
            }
        }
        return minX
    }

    /// The free room changes with the frontmost app's menus and with the displays, so keep the collapsed
    /// width in step.
    private func observeRoomChanges() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleLengthUpdate() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleLengthUpdate() }
        }
    }

    private var lengthUpdateTask: Task<Void, Never>?

    private func scheduleLengthUpdate() {
        guard statusBar.isCollapsed, StatusBarController.collapsedLengthOverride == nil else { return }
        lengthUpdateTask?.cancel()
        lengthUpdateTask = Task {
            try? await Task.sleep(for: .milliseconds(250)) // let the new app's menus appear
            guard !Task.isCancelled, statusBar.isCollapsed else { return }
            statusBar.updateCollapsedLength(collapsedLength(lastSnapshot))
        }
    }

    private func expand(event: String) {
        statusBar.expand()
        Task { await settleAndRecord(event: event) }
    }

    private func toggleCollapsed() async {
        cancelAutoHide()
        if statusBar.isCollapsed {
            expand(event: "expand")
        } else {
            await collapseIfSafe(userInitiated: true)
        }
    }

    /// Waits (up to 5 s) while the pointer rests on an icon that collapsing would move. Moving an icon out from
    /// under the pointer leaves some apps believing the pointer is still on it (a stuck hover card).
    /// The chevron and the box don't count: they are where the user clicks to hide.
    private func waitUntilPointerLeavesIcons(_ snapshot: MenuBarSnapshot) async {
        let boxMinX = snapshot.boxFrame?.minX ?? .greatestFiniteMagnitude
        let movingFrames = snapshot.items.map(\.frame).filter { $0.maxX <= boxMinX + 1 }
        let chevron = snapshot.overflowFrame ?? .null
        func pointerOnMovingIcon() -> Bool {
            let pointer = OverflowWatcher.pointerTopLeft()
            if chevron.insetBy(dx: -2, dy: -2).contains(pointer) { return false }
            return movingFrames.contains { $0.insetBy(dx: -2, dy: -2).contains(pointer) }
        }
        var waited: Duration = .zero
        while pointerOnMovingIcon(), waited < .seconds(5), !Task.isCancelled {
            if waited == .zero { Log.app.debug("Pointer is on an icon; waiting before hiding") }
            try? await Task.sleep(for: .milliseconds(100))
            waited += .milliseconds(100)
        }
    }

    private var nudgeTask: Task<Void, Never>?

    /// After the bar re-lays out, nudge the pointer if it is in the menu bar (see `nudgePointer`).
    private func scheduleNudge() {
        nudgeTask?.cancel()
        nudgeTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, OverflowWatcher.pointerInMenuBar() else { return }
            OverflowWatcher.nudgePointer()
        }
    }

    /// Shows the hidden icons in the menu bar next to the box until the user is done with the menu bar,
    /// then hides them again. Used when macOS's own overflow chevron is clicked: its own layout would show
    /// a wide empty gap. "Done" is the first of:
    /// - the user closes macOS's overflow (a full bar keeps a chevron even while revealed);
    /// - a click outside the menu bar;
    /// - the pointer out of the menu bar for 2 s with no menu open.
    private func revealTemporarily() {
        guard statusBar.isCollapsed, autoHideTask == nil, Date() >= revealSuppressedUntil else { return }
        Log.app.info("macOS overflow opened; revealing icons next to the box")
        statusBar.expand()

        revealClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                if !OverflowWatcher.pointerInMenuBar() { self?.endReveal(reason: "click outside the menu bar") }
            }
        }

        autoHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400)) // let the bar re-layout before reading the chevron
            guard let self, !Task.isCancelled else { return }
            var wasOpen = self.overflowWatcher.isOverflowOpen(refresh: true)
            var idle: Duration = .zero
            while !Task.isCancelled, idle < .seconds(2) {
                try? await Task.sleep(for: .milliseconds(200))
                let open = self.overflowWatcher.isOverflowOpen()
                // Closing macOS's overflow means the user is done. Opening it is left alone: collapsing then
                // would reopen macOS's own wide layout and the two would fight.
                if wasOpen == true, open == false {
                    self.endReveal(reason: "macOS overflow closed", overflowAlreadyClosed: true)
                    return
                }
                if let open { wasOpen = open }
                idle = OverflowWatcher.menuBarInUse() ? .zero : idle + .milliseconds(200)
            }
            guard !Task.isCancelled else { return }
            self.endReveal(reason: "menu bar idle")
        }
    }

    /// Ends a temporary reveal and hides the icons again. macOS's own overflow can still be open at this
    /// point (a full bar keeps it open while revealed); it is closed first, or the watcher would see it open
    /// right after hiding and reveal again.
    private func endReveal(reason: String, overflowAlreadyClosed: Bool = false) {
        guard autoHideTask != nil else { return }
        Log.app.info("Hiding revealed icons: \(reason, privacy: .public)")
        cancelAutoHide()
        revealSuppressedUntil = Date().addingTimeInterval(1.5)
        Task {
            if !overflowAlreadyClosed, overflowWatcher.closeOverflow() {
                try? await Task.sleep(for: .milliseconds(250))
            }
            await collapseIfSafe(userInitiated: false)
            revealSuppressedUntil = Date().addingTimeInterval(1.5)
        }
    }

    /// Stops a temporary reveal without hiding the icons (the user took over).
    private func cancelAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = nil
        if let monitor = revealClickMonitor {
            NSEvent.removeMonitor(monitor)
            revealClickMonitor = nil
        }
    }

    /// Waits for the menu bar to re-layout, then records diagnostics.
    private func settleAndRecord(event: String) async {
        try? await Task.sleep(for: .milliseconds(400))
        await takeSnapshot(event: event)
    }

    // MARK: Panel

    private func togglePanel() {
        clicker.cancel()
        cancelAutoHide()
        if panel.isVisible {
            panel.dismiss()
            return
        }
        // This click already closed the panel through the "clicked elsewhere" monitor.
        if Date().timeIntervalSince(panel.lastDismissal) < 0.4 { return }
        Task {
            if !statusBar.isCollapsed {
                guard await collapseIfSafe(userInitiated: true) else { return }
            }
            guard let anchor = boxAnchor() else { return }
            panel.show(below: anchor)
            refresh()
        }
    }

    /// Where the box is on screen, in Cocoa coordinates.
    private func boxAnchor() -> CGRect? {
        if let frame = statusBar.boxFrame, NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) {
            return frame
        }
        return lastSnapshot?.boxFrame.map { MenuBarGeometry.flip($0, primaryScreenHeight: Screens.primaryHeight) }
    }

    /// Re-reads permissions, scans for the icons in the box and takes their pictures.
    private func refresh() {
        model.refreshPermissions()
        guard model.accessibilityGranted else {
            model.items = []
            return
        }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            self.model.isScanning = true
            guard let snapshot = await self.takeSnapshot(event: "open panel"), !Task.isCancelled else {
                self.model.isScanning = false
                return
            }
            let boundary = snapshot.separatorFrame?.minX ?? self.statusBar.hiddenBoundaryX
            let items = MenuBarItemScanner.itemsInBox(snapshot, hiddenBoundaryX: boundary)
            self.model.items = items
            self.model.isScanning = false
            await self.captureImages(for: items)
        }
    }

    /// Finds `item` again after the menu bar moved.
    private func rescan(_ item: MenuBarItem) async -> MenuBarItem? {
        await takeSnapshot(event: "before click")?.items.first { $0.id == item.id }
    }

    private func captureImages(for items: [MenuBarItem]) async {
        guard model.screenRecordingGranted, !items.isEmpty else { return }

        // Icons that are still on screen (for example in macOS's own overflow) can be pictured as they are.
        let images = await capturer.capture(items)
        model.images.merge(images) { _, new in new }

        // The rest are off screen. Show them for a moment, picture them, and hide them again.
        // Done once per icon, so the flicker is rare.
        let missing = items.filter { images[$0.id] == nil && !revealCaptureAttempted.contains($0.id) }
        guard !missing.isEmpty, statusBar.isCollapsed, !Task.isCancelled else { return }
        revealCaptureAttempted.formUnion(missing.map(\.id))

        statusBar.expand()
        try? await Task.sleep(for: .milliseconds(300))
        let ids = Set(missing.map(\.id))
        let moved = (await takeSnapshot(event: "reveal for pictures"))?.items.filter { ids.contains($0.id) } ?? []
        let revealed = await capturer.capture(moved)
        await collapseIfSafe(userInitiated: false)
        model.images.merge(revealed) { _, new in new }
    }

    private func clickItem(_ item: MenuBarItem) {
        panel.dismiss()
        guard Permissions.accessibility else {
            Permissions.requestAccessibility()
            return
        }
        cancelAutoHide()
        clicker.click(item)
    }

    // MARK: Settings menu

    private func showSettingsMenu() {
        panel.dismiss()
        model.refreshPermissions()
        let menu = NSMenu()

        let toggleTitle = statusBar.isCollapsed ? "Show Hidden Icons to Rearrange" : "Hide Icons in the Box"
        menu.addItem(ActionMenuItem(toggleTitle) { [weak self] in
            Task { await self?.toggleCollapsed() }
        })
        menu.addItem(.separator())

        if !model.accessibilityGranted {
            menu.addItem(ActionMenuItem("Grant Accessibility Access…") { Permissions.requestAccessibility() })
        }
        if !model.screenRecordingGranted {
            menu.addItem(ActionMenuItem("Grant Screen Recording Access (for real icons)…") {
                Permissions.requestScreenRecording()
            })
        }

        let login = ActionMenuItem("Launch at Login") { Self.toggleLaunchAtLogin() }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(widthExperimentMenu())
        menu.addItem(ActionMenuItem("Show Diagnostics File") {
            NSWorkspace.shared.activateFileViewerSelecting([Diagnostics.fileURL])
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Quit Light Box", key: "q") { NSApp.terminate(nil) })

        statusBar.popUpMenu(menu)
    }

    /// Debug only: lets a terminal try separator widths without clicking through the menu.
    ///   swift -e 'import Foundation; DistributedNotificationCenter.default().postNotificationName(.init("dev.local.LightBox.debug"), object: "collapse 300", deliverImmediately: true)'
    /// Commands: "collapse <width>", "expand".
    private func installDebugTrigger() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("dev.local.LightBox.debug"), object: nil, queue: .main
        ) { [weak self] note in
            let command = (note.object as? String) ?? ""
            MainActor.assumeIsolated { self?.runDebugCommand(command) }
        }
    }

    private func runDebugCommand(_ command: String) {
        let parts = command.split(separator: " ")
        Log.app.info("Debug command: \(command, privacy: .public)")
        Task {
            switch parts.first {
            case "collapse":
                if parts.count > 1 {
                    StatusBarController.collapsedLengthOverride = Double(parts[1]).map { CGFloat($0) } // "auto" clears it
                }
                statusBar.expand()
                try? await Task.sleep(for: .milliseconds(300))
                let snapshot = await takeSnapshot(event: "debug before collapse")
                statusBar.collapse(length: collapsedLength(snapshot)) // no safety check: debug only
                try? await Task.sleep(for: .milliseconds(600))
                await takeSnapshot(event: "debug \(command)")
            case "expand":
                statusBar.expand()
                await settleAndRecord(event: "debug expand")
            default:
                break
            }
        }
    }

    /// Separator width: automatic (default) or a fixed value, for menu bars where the automatic width
    /// gets it wrong. Each choice re-collapses and records diagnostics.
    private func widthExperimentMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Separator Width", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let current = StatusBarController.collapsedLengthOverride
        for width in [nil, 150.0, 250, 300, 400, 600, 10_000] as [CGFloat?] {
            let title = width.map { "\(Int($0)) pt" } ?? "Automatic"
            let item = ActionMenuItem(title) { [weak self] in
                guard let self else { return }
                StatusBarController.collapsedLengthOverride = width
                Task {
                    self.statusBar.expand()
                    try? await Task.sleep(for: .milliseconds(300))
                    await self.collapseIfSafe(userInitiated: true)
                    try? await Task.sleep(for: .milliseconds(600))
                    await self.takeSnapshot(event: "separator width \(title)")
                }
            }
            item.state = current == width ? .on : .off
            submenu.addItem(item)
        }
        parent.submenu = submenu
        return parent
    }

    private static func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            Log.app.error("Launch at login failed: \(error.localizedDescription, privacy: .public)")
            NSAlert(error: error).runModal()
        }
    }

    private func warnSeparatorMisplaced() {
        let alert = NSAlert()
        alert.messageText = "Move the separator left of the box"
        alert.informativeText = "Hold ⌘ and drag the thin line so it sits to the left of the box icon. Icons left of the line go in the box."
        NSApp.activate()
        alert.runModal()
    }
}

/// An NSMenuItem that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { handler() }
}
