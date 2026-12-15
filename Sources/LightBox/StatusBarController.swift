import AppKit

/// Owns the two status items this app puts in the menu bar:
///
/// - the **box**: the icon you click to open the panel;
/// - the **separator**: sits left of the box. Everything left of it is "in the box". When collapsed, the
///   separator gets wider than the room left of it. On macOS 26+ that makes MenuBarAgent move it, and every
///   icon left of it, into macOS's own overflow (see `MenuBarGeometry.collapsedSeparatorLength`). On older
///   macOS a huge width pushes those icons off screen.
///
/// macOS lays out status items right to left, and a newly created item goes to the left of the existing
/// ones. Creating the box first and the separator second puts the separator left of the box on first launch.
/// `autosaveName` makes macOS remember both positions after the user ⌘-drags them.
@MainActor
final class StatusBarController {
    /// Collapsed width used before macOS 26, where a huge width pushes icons off screen.
    static let legacyCollapsedLength: CGFloat = 10_000

    /// A fixed collapsed width chosen in the menu (or with
    /// `defaults write dev.local.LightBox collapsedLength -float 300`). nil means automatic.
    static var collapsedLengthOverride: CGFloat? {
        get {
            let stored = UserDefaults.standard.double(forKey: "collapsedLength")
            return stored > 0 ? CGFloat(stored) : nil
        }
        set {
            if let newValue { UserDefaults.standard.set(Double(newValue), forKey: "collapsedLength") }
            else { UserDefaults.standard.removeObject(forKey: "collapsedLength") }
        }
    }

    let boxItem: NSStatusItem
    let separatorItem: NSStatusItem
    private(set) var isCollapsed = false

    var onBoxClick: (() -> Void)?
    var onBoxMenuRequest: (() -> Void)?
    /// ⌥-click on the box, or a click on the separator: show or hide the icons in the box.
    var onToggleRequest: (() -> Void)?
    var onCollapseChange: ((Bool) -> Void)?

    init() {
        boxItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        boxItem.autosaveName = "LightBox.Box"
        separatorItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        separatorItem.autosaveName = "LightBox.Separator"

        if let button = boxItem.button {
            let image = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: "Light Box")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Light Box: click to open, right-click for options, ⌥-click to rearrange"
            button.setAccessibilityIdentifier(MenuBarItemScanner.boxIdentifier)
            button.target = self
            button.action = #selector(boxClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        if let button = separatorItem.button {
            button.image = Self.separatorImage
            button.toolTip = "Light Box separator: ⌘-drag icons to the left of this line to put them in the box"
            button.setAccessibilityIdentifier(MenuBarItemScanner.separatorIdentifier)
            button.target = self
            button.action = #selector(separatorClicked(_:))
            button.sendAction(on: [.leftMouseUp])
        }
    }

    // MARK: Frames

    /// The box button's window frame in Cocoa coordinates.
    var boxFrame: CGRect? { boxItem.button?.window?.frame }

    /// The x position left of which icons count as "in the box".
    var hiddenBoundaryX: CGFloat? { separatorItem.button?.window?.frame.minX }

    /// Window-based fallback for when the Accessibility scan can't see our items.
    /// The separator must sit left of the box, or collapsing would push the box off screen too.
    var separatorIsLeftOfBox: Bool {
        guard let separator = separatorItem.button?.window?.frame, let box = boxFrame else { return true }
        return separator.maxX <= box.minX + 1
    }

    // MARK: Collapse / expand

    /// Hides the icons left of the separator. The caller checks the separator is left of the box first.
    func collapse(length: CGFloat) {
        guard !isCollapsed else { return }
        separatorItem.button?.image = nil
        separatorItem.length = length
        isCollapsed = true
        onCollapseChange?(true)
    }

    /// Adjusts the collapsed width, for example after the frontmost app changed how much room is free.
    func updateCollapsedLength(_ length: CGFloat) {
        guard isCollapsed, abs(separatorItem.length - length) >= 1 else { return }
        separatorItem.length = length
    }

    /// Shows the icons left of the separator in the menu bar again.
    func expand() {
        guard isCollapsed else { return }
        separatorItem.length = NSStatusItem.variableLength
        separatorItem.button?.image = Self.separatorImage
        isCollapsed = false
        onCollapseChange?(false)
    }

    // MARK: Clicks

    @objc private func boxClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isRightClick {
            onBoxMenuRequest?()
        } else if event?.modifierFlags.contains(.option) == true {
            onToggleRequest?()
        } else {
            onBoxClick?()
        }
    }

    @objc private func separatorClicked(_ sender: NSStatusBarButton) {
        onToggleRequest?()
    }

    /// Shows `menu` under the box, the way a normal status item menu opens.
    func popUpMenu(_ menu: NSMenu) {
        boxItem.menu = menu
        boxItem.button?.performClick(nil) // runs the menu's tracking loop and returns when it closes
        boxItem.menu = nil
    }

    // MARK: Images

    private static let separatorImage: NSImage = {
        let size = NSSize(width: 8, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: rect.midX - 0.75, y: 1, width: 1.5, height: rect.height - 2),
                         xRadius: 0.75, yRadius: 0.75).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Light Box separator"
        return image
    }()
}
