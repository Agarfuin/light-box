import AppKit
import ApplicationServices

/// One menu bar icon owned by another app, as seen through the Accessibility API.
struct MenuBarItem: Identifiable, Hashable {
    /// Stable across scans: owner + AX identifier, or owner + index when there is no identifier.
    let id: String
    let pid: pid_t
    let appName: String
    let bundleID: String?
    let title: String?
    /// Frame in top-left (Accessibility) coordinates.
    let frame: CGRect
    /// The element to press to open the item's menu.
    let element: AXUIElement
    /// A system extra (Wi-Fi, Battery, ...) drawn by macOS itself rather than by a third-party app.
    var isSystem = false

    var displayName: String {
        if let title, !title.isEmpty, title != appName { return "\(appName): \(title)" }
        return appName
    }

    static func == (lhs: MenuBarItem, rhs: MenuBarItem) -> Bool { lhs.id == rhs.id && lhs.frame == rhs.frame }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - Small Accessibility helpers

extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    func string(_ attribute: String) -> String? {
        value(attribute) as? String
    }

    func elements(_ attribute: String) -> [AXUIElement] {
        guard let value = value(attribute), CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
        return (value as? [AXUIElement]) ?? []
    }

    func bool(_ attribute: String) -> Bool? {
        guard let value = value(attribute), CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue((value as! CFBoolean))
    }

    var position: CGPoint? {
        guard let value = value(kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    var size: CGSize? {
        guard let value = value(kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    var frame: CGRect? {
        guard let position, let size else { return nil }
        return CGRect(origin: position, size: size)
    }

    var actionNames: [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(self, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }
}
