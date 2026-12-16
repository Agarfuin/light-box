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

    /// First guess for the collapsed separator width on macOS 26+. `SeparatorWidthSearch` corrects it
    /// when the menu bar shows the guess was wrong.
    ///
    /// Measured on macOS 27.3: MenuBarAgent moves the separator, and every icon left of it, into its own
    /// overflow once the separator no longer fits left of the box (`statusAreaMinX`). Narrower, and it
    /// stays in the bar as an empty gap (sometimes with the icons pushed behind a `«` far to its left).
    /// Too wide, and MenuBarAgent drops it from the bar altogether and hides nothing: on a 1920 pt display
    /// that happened at 945 pt, about half the display's width.
    ///
    /// - Parameters:
    ///   - boxMinX: the box's left edge on the display the width is for.
    ///   - statusAreaMinX: where status items may start on that display (`statusAreaMinX(screenFrame:...)`).
    ///   - maxLength: the widest the separator may get before MenuBarAgent drops it.
    public static func collapsedSeparatorLength(
        boxMinX: CGFloat,
        statusAreaMinX: CGFloat,
        maxLength: CGFloat = .greatestFiniteMagnitude,
        margin: CGFloat = 40
    ) -> CGFloat {
        min(max(boxMinX - statusAreaMinX + margin, margin), max(maxLength, margin))
    }

    /// The widest a collapsed separator may get on a display before MenuBarAgent drops it (about half the
    /// display's width, measured on a 1920 pt display), less a safety margin.
    public static func maxSeparatorLength(screenFrame: CGRect, margin: CGFloat = 30) -> CGFloat {
        screenFrame.width / 2 - margin
    }

    /// Where status items may start on one display's menu bar (global x): the notch's right edge
    /// (`notchRightX`, from `NSScreen.auxiliaryTopRightArea`) or, on a display without a notch, a quarter
    /// of the way across. Measured on macOS 27.3 with a 1920 pt external display: the separator hid icons
    /// once its left edge crossed about 480 pt, in every Space, whatever app was frontmost.
    public static func statusAreaMinX(
        screenFrame: CGRect,
        notchRightX: CGFloat?,
        reservedAppMenuShare: CGFloat = 0.25
    ) -> CGFloat {
        let share = screenFrame.minX + screenFrame.width * reservedAppMenuShare
        guard let notchRightX else { return share }
        return max(share, notchRightX)
    }

    // MARK: - Checking the collapsed width

    /// What one copy of the menu bar did with the collapsed separator.
    public enum SeparatorPlacement: Sendable, Equatable {
        /// In macOS's overflow with the icons left of it: the `«` chevron sits by the box.
        case hidden
        /// Still in the bar: an empty gap, possibly with icons visible or with the chevron far to its left.
        case showing
        /// Gone from the bar: MenuBarAgent dropped it because it was too wide, so it hides nothing.
        case dropped
    }

    /// Reads one copy of the bar. When the separator is hidden, MenuBarAgent still reports its old frame,
    /// but the chevron moves next to the box, inside that frame. When the separator is still showing, the
    /// chevron (if any) is left of it, or missing.
    public static func separatorPlacement(separatorFrame: CGRect?, chevronFrame: CGRect?) -> SeparatorPlacement {
        guard let separatorFrame else { return .dropped }
        guard let chevronFrame, chevronFrame.minX > separatorFrame.minX else { return .showing }
        return .hidden
    }

    /// Whether one copy of the bar hides the icons that are in the box: each of them is stacked under
    /// macOS's chevron, and the separator is not showing as an empty gap (either it is in the overflow
    /// too, or MenuBarAgent dropped it). A dropped separator is fine here when the bar is so full that
    /// macOS keeps the icons in its overflow anyway, which is what lets one width serve two displays.
    ///
    /// - Parameters:
    ///   - inBoxFrames: this copy's frames of the icons in the box.
    ///   - separatorFrame: this copy's separator frame; nil when MenuBarAgent dropped it.
    ///   - chevronFrame: this copy's overflow chevron; nil when nothing overflows.
    public static func boxIconsHidden(inBoxFrames: [CGRect], separatorFrame: CGRect?, chevronFrame: CGRect?) -> Bool {
        guard let chevronFrame else { return false } // nothing in the overflow: the icons or the gap show
        if let separatorFrame, chevronFrame.minX <= separatorFrame.minX { return false } // gap before the box
        return inBoxFrames.allSatisfy { $0.width < 1 || chevronFrame.intersection($0).width >= 1 }
    }

    /// One display has a copy of the bar for each Space, each laid out for that Space's app menus. The
    /// width is right only when every copy hides the separator. Dropped wins, since only a narrower width
    /// can fix it. nil when there was nothing to read.
    public static func combinedPlacement(_ placements: [SeparatorPlacement]) -> SeparatorPlacement? {
        if placements.isEmpty { return nil }
        if placements.contains(.dropped) { return .dropped }
        if placements.contains(.showing) { return .showing }
        return .hidden
    }

    /// Narrows in on a width that hides the separator: wider while it shows, narrower when it is dropped.
    ///
    /// Every try moves the icons in the menu bar, so it takes few, large steps. While the separator shows
    /// and nothing has been dropped yet, it jumps straight to `upperGuess` (the widest width the display
    /// is expected to take, `maxSeparatorLength`). Past that, it goes up in small steps. Once it has a
    /// too narrow and a too wide width, it halves the gap.
    public struct SeparatorWidthSearch: Sendable {
        /// The widest width seen still showing.
        public private(set) var tooNarrow: CGFloat?
        /// The narrowest width seen dropped.
        public private(set) var tooWide: CGFloat?
        public let upperGuess: CGFloat?
        public let resolution: CGFloat

        public init(upperGuess: CGFloat? = nil, resolution: CGFloat = 4) {
            self.upperGuess = upperGuess
            self.resolution = resolution
        }

        /// The best width found when none hid the separator: the widest one MenuBarAgent kept, which
        /// hides the most.
        public var bestEffort: CGFloat? { tooNarrow }

        /// The width to try after `width` gave `placement`; nil when it is hidden, or when no width is left
        /// to try between the too narrow and too wide ones.
        public mutating func next(after width: CGFloat, placement: SeparatorPlacement) -> CGFloat? {
            switch placement {
            case .hidden: return nil
            case .showing: tooNarrow = max(tooNarrow ?? width, width)
            case .dropped: tooWide = min(tooWide ?? width, width)
            }
            switch (tooNarrow, tooWide) {
            case let (low?, high?):
                guard high - low > 2 * resolution else { return nil }
                return ((low + high) / 2).rounded()
            case let (low?, nil):
                guard let upperGuess else { return (low + max(60, low * 0.15)).rounded() }
                if upperGuess > low + resolution { return upperGuess.rounded() }
                return (low + max(20, low * 0.05)).rounded() // past the guess: small steps
            case let (nil, high?):
                guard high > 40 else { return nil }
                return max(40, (high * 0.8).rounded())
            case (nil, nil):
                return nil
            }
        }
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
