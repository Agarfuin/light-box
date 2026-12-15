import CoreGraphics

/// Geometry helpers shared by the app. Everything here is pure so it can be tested.
///
/// Two coordinate systems are involved:
/// - **Cocoa** (`NSWindow.frame`, `NSScreen.frame`): origin at the bottom-left of the primary screen, y grows up.
/// - **Top-left** (Accessibility, `CGWindowList`, ScreenCaptureKit, `CGEvent`): origin at the top-left of the
///   primary screen, y grows down. x is identical in both systems.
public enum MenuBarGeometry {

    /// Converts a rect between Cocoa and top-left coordinates. The conversion is its own inverse.
    public static func flip(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Whether a menu bar item belongs in the box.
    ///
    /// An item is "in the box" when it sits left of the separator (`hiddenBoundaryX`, the separator's minX),
    /// when macOS put it in its own overflow (macOS 26+ stacks those under the "Show Hidden Menu Bar Items"
    /// chevron, `overflowFrame`), or when it is not on any screen at all.
    ///
    /// - Parameters:
    ///   - itemFrame: the item's frame in top-left coordinates.
    ///   - hiddenBoundaryX: the separator's minX, or nil when unknown.
    ///   - overflowFrame: the frame of macOS's overflow chevron, when there is one.
    ///   - screenFrames: every screen's frame in top-left coordinates.
    public static func isInBox(
        itemFrame: CGRect,
        hiddenBoundaryX: CGFloat?,
        overflowFrame: CGRect? = nil,
        screenFrames: [CGRect]
    ) -> Bool {
        guard itemFrame.width >= 1, itemFrame.height >= 1 else { return false }
        if let boundary = hiddenBoundaryX, itemFrame.maxX <= boundary + 1 {
            return true
        }
        if let overflowFrame, overflowFrame.intersection(itemFrame).width >= 1 {
            return true
        }
        let onScreen = screenFrames.contains { $0.intersection(itemFrame).width >= itemFrame.width / 2 }
        return !onScreen
    }

    /// Width for the collapsed separator on macOS 26+.
    ///
    /// Measured on macOS 27.3: MenuBarAgent moves the separator, and every icon left of it, into its own
    /// overflow when the separator is a bit wider than the free room left of the box. An item that is much
    /// wider (about 1.5x the room or more) is dropped from the bar instead and hides nothing. So: the free
    /// room plus a small margin.
    ///
    /// - Parameters:
    ///   - boxMinX: the box's left edge.
    ///   - statusAreaMinX: where status items may start: the right edge of the notch or of the frontmost
    ///     app's menus, whichever is further right.
    public static func collapsedSeparatorLength(boxMinX: CGFloat, statusAreaMinX: CGFloat, margin: CGFloat = 40) -> CGFloat {
        max(boxMinX - statusAreaMinX + margin, margin)
    }

    /// Where to put a panel of `panelSize` so it hangs centered under `anchor`, kept inside `visibleFrame`.
    /// All values are in Cocoa coordinates.
    public static func panelOrigin(
        anchor: CGRect,
        panelSize: CGSize,
        visibleFrame: CGRect,
        gap: CGFloat = 4,
        margin: CGFloat = 6
    ) -> CGPoint {
        var x = anchor.midX - panelSize.width / 2
        let minX = visibleFrame.minX + margin
        let maxX = visibleFrame.maxX - margin - panelSize.width
        x = max(minX, min(x, maxX))

        var y = anchor.minY - gap - panelSize.height
        y = max(y, visibleFrame.minY + margin)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// Lays out items left to right, wrapping to a new row when `maxWidth` would be exceeded.
    /// Returns each item's origin (top-left, y grows down) and the total size.
    public static func flowLayout(
        sizes: [CGSize],
        maxWidth: CGFloat,
        spacing: CGFloat
    ) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        origins.reserveCapacity(sizes.count)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0

        for size in sizes {
            if x > 0, x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width
            widest = max(widest, x)
            x += spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (origins, CGSize(width: widest, height: sizes.isEmpty ? 0 : y + rowHeight))
    }
}
