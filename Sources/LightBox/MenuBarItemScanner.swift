import AppKit
import ApplicationServices
import LightBoxCore

/// Everything one scan of the menu bar found.
struct MenuBarSnapshot {
    /// Other apps' items (and system extras). Our own two items are not included.
    var items: [MenuBarItem] = []
    /// Our box and separator, in top-left coordinates, when the scan could see them.
    var boxFrame: CGRect?
    var separatorFrame: CGRect?
    /// macOS's own "Show Hidden Menu Bar Items" chevron (macOS 26+), when present.
    var overflowFrame: CGRect?
    /// Which strategy produced this snapshot: "MenuBarAgent" or "per-app".
    var source = ""
    /// macOS 26+: what each copy of the bar on the preferred display did with our separator (one copy
    /// per Space). Empty when unknown, for example before macOS 26.
    var separatorPlacements: [MenuBarGeometry.SeparatorPlacement] = []
    /// Whether our separator sits left of the box, read from the first copy of the bar (active display
    /// first) where the two are laid out side by side. On a full bar macOS stacks both under its chevron,
    /// where their order means nothing. nil when no copy shows them side by side.
    var separatorLeftOfBox: Bool?
    /// macOS 26+: for each display with a copy of the bar, whether every copy hides the icons in the box
    /// (`MenuBarGeometry.boxIconsHidden`). The icons in the box are the apps' icons listed before our
    /// separator: MenuBarAgent lists each copy's icons in the bar's left-to-right order, even where the
    /// frames are stacked under the chevron. Empty when no copy shows our separator.
    var boxHiddenByDisplay: [(displayFrame: CGRect, hidden: Bool)] = []
    /// `boxHiddenByDisplay` for the preferred display.
    var boxHiddenOnPreferredDisplay: Bool?
}

/// Finds the menu bar icons through the Accessibility API.
///
/// **macOS 26 and later:** a system process, MenuBarAgent, draws every status item in one window. Each
/// icon is a top-level group in that window; the group's child is a remote element that belongs to the
/// app owning the icon, so `AXUIElementGetPid` on it names the owner. System extras (Wi-Fi, Battery, ...)
/// belong to MenuBarAgent itself and carry an `AXMenuExtra` element with an identifier.
///
/// MenuBarAgent keeps a separate copy of the bar for every display (when "Displays have separate Spaces" is
/// on), each laid out on its own. Positions are taken from the display named by `preferredPoint`: the one
/// the box is on, which is where the user is working and where the panel opens.
///
/// **Older macOS:** each app exposes its icons as children of its own `AXExtrasMenuBar` attribute.
enum MenuBarItemScanner {
    static let boxIdentifier = "LightBox.Box"
    static let separatorIdentifier = "LightBox.Separator"
    static let agentBundleID = "com.apple.MenuBarAgent"

    struct AppInfo: Sendable {
        let pid: pid_t
        let name: String
        let bundleID: String?
    }

    /// Snapshot of running apps, our own process included. Call on the main thread.
    @MainActor
    static func runningApps() -> [AppInfo] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.processIdentifier > 0 else { return nil }
            let name = app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)"
            return AppInfo(pid: app.processIdentifier, name: name, bundleID: app.bundleIdentifier)
        }
    }

    /// Scans on a background queue. `preferredPoint` (top-left coordinates) picks the display whose copy
    /// of the bar positions come from; nil prefers the main display's.
    static func scan(_ apps: [AppInfo], preferredPoint: CGPoint? = nil) async -> MenuBarSnapshot {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: scanSync(apps, preferredPoint: preferredPoint))
            }
        }
    }

    static func scanSync(_ apps: [AppInfo], preferredPoint: CGPoint? = nil) -> MenuBarSnapshot {
        let snapshot: MenuBarSnapshot
        if let agent = apps.first(where: { $0.bundleID == agentBundleID }) {
            snapshot = scanMenuBarAgent(agent, apps: apps, preferredPoint: preferredPoint)
        } else {
            snapshot = scanPerApp(apps)
        }
        Log.scan.debug("Scan (\(snapshot.source, privacy: .public)) found \(snapshot.items.count) items")
        return snapshot
    }

    /// The items currently in the box, ordered as they appear in the menu bar.
    @MainActor
    static func itemsInBox(_ snapshot: MenuBarSnapshot, hiddenBoundaryX: CGFloat?) -> [MenuBarItem] {
        let screens = Screens.topLeftFrames()
        return snapshot.items
            .filter {
                MenuBarGeometry.isInBox(itemFrame: $0.frame, hiddenBoundaryX: hiddenBoundaryX,
                                        overflowFrame: snapshot.overflowFrame, screenFrames: screens)
            }
            .sorted { $0.frame.minX < $1.frame.minX }
    }

    // MARK: - macOS 26+: MenuBarAgent

    private struct RawItem {
        let ownerPID: pid_t
        let frame: CGRect
        var target: AXUIElement
        var targetIsButton: Bool
        var identifier: String?
        var title: String?
        let isSystem: Bool
    }

    /// One of MenuBarAgent's copies of the bar. Each display has a few.
    private struct BarCopy {
        /// The copy's window, in top-left coordinates: tells which display it is on.
        var windowFrame: CGRect?
        var entries: [RawItem] = []
        var chevronID: String?
        var chevronFrame: CGRect?

        /// Copies that show the normal bar come first. The copy whose chevron is "…-expanded" lays the
        /// hidden icons out in a row (what macOS shows while its overflow is open), so its positions say
        /// nothing about what is hidden.
        var rank: Int {
            guard let chevronID else { return 1 }
            return chevronID == "menu-bar-overflow-indicator" ? 0 : 2
        }
    }

    private static func scanMenuBarAgent(_ agent: AppInfo, apps: [AppInfo], preferredPoint: CGPoint?) -> MenuBarSnapshot {
        var snapshot = MenuBarSnapshot(source: "MenuBarAgent")
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let appsByPID = Dictionary(apps.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })

        let agentElement = AXUIElementCreateApplication(agent.pid)
        AXUIElementSetMessagingTimeout(agentElement, 0.5)
        let windows = agentElement.elements(kAXWindowsAttribute)
            .filter { $0.string(kAXIdentifierAttribute) != "MenuBarRevealShield" }

        // MenuBarAgent keeps several copies of the bar (windows); the same icon shows up in each.
        var copies: [BarCopy] = []
        for window in windows {
            var copy = BarCopy(windowFrame: window.frame)
            for group in window.elements(kAXChildrenAttribute) {
                AXUIElementSetMessagingTimeout(group, 0.25)
                guard let frame = group.frame else { continue }
                let groupID = group.string(kAXIdentifierAttribute)

                if let groupID, groupID.hasPrefix("menu-bar-overflow-indicator") {
                    copy.chevronID = groupID
                    copy.chevronFrame = frame
                    continue
                }
                if group.string(kAXSubroleAttribute) == "AXLiveActivity" { continue } // transient system pill

                guard let child = group.elements(kAXChildrenAttribute).first else { continue }
                var ownerPID: pid_t = 0
                AXUIElementGetPid(child, &ownerPID)

                let entry: RawItem
                if ownerPID == agent.pid {
                    // A system extra drawn by macOS: Wi-Fi, Battery, Clock, ...
                    let extra = group.firstDescendant(maxDepth: 3) { $0.string(kAXSubroleAttribute) == "AXMenuExtra" }
                    entry = RawItem(
                        ownerPID: ownerPID, frame: extra?.frame ?? frame, target: extra ?? group,
                        targetIsButton: extra != nil,
                        identifier: extra?.string(kAXIdentifierAttribute),
                        title: extra?.string(kAXDescriptionAttribute),
                        isSystem: true
                    )
                } else {
                    let button = child.string(kAXRoleAttribute) == kAXButtonRole ? child : nil
                    entry = RawItem(
                        ownerPID: ownerPID, frame: frame, target: button ?? child,
                        targetIsButton: button != nil,
                        identifier: button?.string(kAXIdentifierAttribute),
                        title: button?.string(kAXTitleAttribute).nonEmpty ?? button?.string(kAXDescriptionAttribute),
                        isSystem: false
                    )
                }

                copy.entries.append(entry)
            }
            copies.append(copy)
        }

        // Copies on the preferred display come first: each display lays its bar out on its own, so a
        // position from one display says nothing about another. Without a preferred point, the main
        // display's copies (the ones at the origin) come first.
        let point = preferredPoint ?? CGPoint(x: 1, y: 1)
        let onPreferredDisplay = copies.map { $0.windowFrame?.contains(point) ?? false }
        let hasPreferredCopy = onPreferredDisplay.contains(true)

        // Take positions from the best-ranked copy that has the icon. Match an icon across copies by its
        // owner and its order among that owner's icons, and pick up a pressable button from any copy.
        let ordered = copies.enumerated()
            .sorted {
                (onPreferredDisplay[$0.offset] ? 0 : 1, $0.element.rank, $0.offset)
                    < (onPreferredDisplay[$1.offset] ? 0 : 1, $1.element.rank, $1.offset)
            }
            .map(\.element)
        // The chevron only counts on the preferred display; another display's chevron is somewhere else.
        let chevronCopies = hasPreferredCopy ? ordered.filter { $0.windowFrame?.contains(point) ?? false } : ordered
        snapshot.overflowFrame = chevronCopies.first { $0.chevronFrame != nil }?.chevronFrame

        // Our separator in each copy on the preferred display: by its identifier, or, when the copy has no
        // button to read one from, as the left one of our two items.
        func isOwn(_ entry: RawItem) -> Bool {
            entry.ownerPID == ownPID || entry.identifier == boxIdentifier || entry.identifier == separatorIdentifier
        }
        func separatorFrame(in copy: BarCopy) -> CGRect? {
            let own = copy.entries.filter(isOwn)
            if let named = own.first(where: { $0.identifier == separatorIdentifier }) { return named.frame }
            let others = own.filter { $0.identifier != boxIdentifier }
            guard own.count >= 2 else { return nil }
            return others.min { $0.frame.minX < $1.frame.minX }?.frame
        }
        func boxFrame(in copy: BarCopy) -> CGRect? {
            let own = copy.entries.filter(isOwn)
            if let named = own.first(where: { $0.identifier == boxIdentifier }) { return named.frame }
            guard own.count >= 2 else { return nil }
            return own.filter { $0.identifier != separatorIdentifier }.max { $0.frame.minX < $1.frame.minX }?.frame
        }
        // The icons in the box, by owner and their order among that owner's icons in the copy's list.
        func appKeys(in copy: BarCopy) -> [(key: String, entry: RawItem)] {
            var counts: [pid_t: Int] = [:]
            return copy.entries.compactMap { entry in
                guard !entry.isSystem, !isOwn(entry) else { return nil }
                let n = counts[entry.ownerPID, default: 0]
                counts[entry.ownerPID] = n + 1
                return ("\(entry.ownerPID)#\(n)", entry)
            }
        }
        let inBoxKeys: Set<String>? = ordered.lazy.compactMap { copy -> Set<String>? in
            let own = copy.entries.enumerated().filter { isOwn($0.element) }
            guard let separatorIndex = own.first(where: { $0.element.identifier == separatorIdentifier })?.offset
                    ?? (own.count >= 2 ? own.first?.offset : nil) else { return nil }
            let before = Array(copy.entries.prefix(separatorIndex))
            return Set(appKeys(in: BarCopy(windowFrame: copy.windowFrame, entries: before)).map(\.key))
        }.first
        if let inBoxKeys {
            var byDisplay: [(displayFrame: CGRect, hidden: Bool)] = []
            for copy in copies where copy.entries.contains(where: isOwn) {
                guard let display = copy.windowFrame else { continue }
                let frames = appKeys(in: copy).filter { inBoxKeys.contains($0.key) }.map(\.entry.frame)
                let hidden = MenuBarGeometry.boxIconsHidden(
                    inBoxFrames: frames, separatorFrame: separatorFrame(in: copy), chevronFrame: copy.chevronFrame)
                if let index = byDisplay.firstIndex(where: { $0.displayFrame.origin == display.origin }) {
                    byDisplay[index].hidden = byDisplay[index].hidden && hidden
                } else {
                    byDisplay.append((display, hidden))
                }
            }
            snapshot.boxHiddenByDisplay = byDisplay
            snapshot.boxHiddenOnPreferredDisplay = byDisplay.first { $0.displayFrame.contains(point) }?.hidden
        }

        snapshot.separatorLeftOfBox = ordered.lazy.compactMap { copy -> Bool? in
            guard let separator = separatorFrame(in: copy), let box = boxFrame(in: copy) else { return nil }
            if let chevron = copy.chevronFrame,
               chevron.intersection(separator).width >= 1, chevron.intersection(box).width >= 1 {
                return nil // both stacked under macOS's chevron
            }
            return separator.maxX <= box.minX + 1
        }.first
        snapshot.separatorPlacements = chevronCopies
            .filter { copy in copy.entries.contains(where: isOwn) }
            .map { MenuBarGeometry.separatorPlacement(separatorFrame: separatorFrame(in: $0), chevronFrame: $0.chevronFrame) }

        // An icon missing from the preferred display (our separator, when MenuBarAgent dropped it there)
        // must not borrow a position from another display. Other displays' copies only lend buttons.
        var merged: [String: RawItem] = [:]
        for copy in ordered {
            let lendsPositions = !hasPreferredCopy || (copy.windowFrame?.contains(point) ?? false)
            var ordinals: [String: Int] = [:]
            for entry in copy.entries.sorted(by: { $0.frame.minX < $1.frame.minX }) {
                let owner = entry.isSystem ? "system:\(entry.identifier ?? "")" : "\(entry.ownerPID)"
                let ordinal = ordinals[owner, default: 0]
                ordinals[owner] = ordinal + 1
                let key = "\(owner)#\(ordinal)"
                guard var existing = merged[key] else {
                    if lendsPositions { merged[key] = entry }
                    continue
                }
                if !existing.targetIsButton, entry.targetIsButton {
                    existing.target = entry.target
                    existing.targetIsButton = true
                    existing.identifier = existing.identifier ?? entry.identifier
                    existing.title = existing.title ?? entry.title
                    merged[key] = existing
                }
            }
        }

        var ordinals: [pid_t: Int] = [:]
        for entry in merged.values.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            // Our own items, also when the scan runs in another process (`--scan`).
            let isOwn = entry.ownerPID == ownPID
                || entry.identifier == boxIdentifier || entry.identifier == separatorIdentifier
            if isOwn {
                switch entry.identifier {
                case boxIdentifier: snapshot.boxFrame = entry.frame
                case separatorIdentifier: snapshot.separatorFrame = entry.frame
                default: break
                }
                continue
            }
            let app = appsByPID[entry.ownerPID]
            let ordinal = ordinals[entry.ownerPID, default: 0]
            ordinals[entry.ownerPID] = ordinal + 1

            let appName: String
            if entry.isSystem {
                // "Wi‑Fi, connected, 3 bars" → "Wi‑Fi"
                appName = entry.title?.components(separatedBy: ",").first.nonEmpty
                    ?? entry.identifier?.components(separatedBy: ".").last
                    ?? "System"
            } else {
                appName = app?.name ?? "pid \(entry.ownerPID)"
            }
            let owner = entry.isSystem ? (entry.identifier ?? "system") : (app?.bundleID ?? appName)
            let idSuffix = entry.isSystem ? "" : "#\(entry.identifier.nonEmpty ?? String(ordinal))"

            snapshot.items.append(MenuBarItem(
                id: owner + idSuffix,
                pid: entry.ownerPID,
                appName: appName,
                bundleID: entry.isSystem ? entry.identifier : app?.bundleID,
                title: entry.title,
                frame: entry.frame,
                element: entry.target,
                isSystem: entry.isSystem
            ))
        }
        return snapshot
    }

    // MARK: - Older macOS: per-app AXExtrasMenuBar

    private static func scanPerApp(_ apps: [AppInfo]) -> MenuBarSnapshot {
        var snapshot = MenuBarSnapshot(source: "per-app")
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for app in apps {
            let appElement = AXUIElementCreateApplication(app.pid)
            AXUIElementSetMessagingTimeout(appElement, 0.25)
            guard let extras = appElement.value("AXExtrasMenuBar"),
                  CFGetTypeID(extras) == AXUIElementGetTypeID() else { continue }
            let owner = app.bundleID ?? app.name
            for (index, child) in (extras as! AXUIElement).elements(kAXChildrenAttribute).enumerated() {
                AXUIElementSetMessagingTimeout(child, 0.25)
                guard let frame = child.frame else { continue }
                let identifier = child.string(kAXIdentifierAttribute)
                if app.pid == ownPID {
                    if identifier == boxIdentifier { snapshot.boxFrame = frame }
                    if identifier == separatorIdentifier { snapshot.separatorFrame = frame }
                    continue
                }
                snapshot.items.append(MenuBarItem(
                    id: "\(owner)#\(identifier.nonEmpty ?? String(index))",
                    pid: app.pid,
                    appName: app.name,
                    bundleID: app.bundleID,
                    title: child.string(kAXTitleAttribute).nonEmpty ?? child.string(kAXDescriptionAttribute).nonEmpty,
                    frame: frame,
                    element: child
                ))
            }
        }
        return snapshot
    }
}

enum Screens {
    static var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
    }

    @MainActor
    static func topLeftFrames() -> [CGRect] {
        let height = primaryHeight
        return NSScreen.screens.map { MenuBarGeometry.flip($0.frame, primaryScreenHeight: height) }
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}

extension AXUIElement {
    /// Breadth-first search below this element. Does not descend into application elements, because a
    /// remote child can expose its whole app (menus and all).
    func firstDescendant(maxDepth: Int, where match: (AXUIElement) -> Bool) -> AXUIElement? {
        var level = elements(kAXChildrenAttribute)
        for _ in 0..<maxDepth {
            var next: [AXUIElement] = []
            for element in level {
                if match(element) { return element }
                if element.string(kAXRoleAttribute) != kAXApplicationRole {
                    next.append(contentsOf: element.elements(kAXChildrenAttribute))
                }
            }
            level = next
        }
        return nil
    }
}
