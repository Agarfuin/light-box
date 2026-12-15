import CoreGraphics
import Testing
@testable import LightBoxCore

struct MenuBarGeometryTests {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982) // top-left coordinates

    @Test func flipIsItsOwnInverse() {
        let rect = CGRect(x: 10, y: 20, width: 30, height: 40)
        let flipped = MenuBarGeometry.flip(rect, primaryScreenHeight: 982)
        #expect(flipped == CGRect(x: 10, y: 922, width: 30, height: 40))
        #expect(MenuBarGeometry.flip(flipped, primaryScreenHeight: 982) == rect)
    }

    @Test func itemLeftOfSeparatorIsInBox() {
        let item = CGRect(x: 900, y: 0, width: 30, height: 24)
        #expect(MenuBarGeometry.isInBox(itemFrame: item, hiddenBoundaryX: 1000, screenFrames: [screen]))
    }

    @Test func itemRightOfSeparatorIsNotInBox() {
        let item = CGRect(x: 1100, y: 0, width: 30, height: 24)
        #expect(!MenuBarGeometry.isInBox(itemFrame: item, hiddenBoundaryX: 1000, screenFrames: [screen]))
    }

    @Test func offscreenItemIsInBoxEvenWithoutBoundary() {
        let item = CGRect(x: -9000, y: 0, width: 30, height: 24)
        #expect(MenuBarGeometry.isInBox(itemFrame: item, hiddenBoundaryX: nil, screenFrames: [screen]))
    }

    @Test func itemStackedUnderOverflowChevronIsInBox() {
        // Seen on macOS 27.3: overflowed items sit on top of the chevron at x 932.5.
        let chevron = CGRect(x: 932.5, y: 1, width: 18, height: 30)
        let item = CGRect(x: 915.5, y: 0, width: 34, height: 33)
        #expect(MenuBarGeometry.isInBox(itemFrame: item, hiddenBoundaryX: 900, overflowFrame: chevron, screenFrames: [screen]))
        let visible = CGRect(x: 957.5, y: 0, width: 38, height: 33)
        #expect(!MenuBarGeometry.isInBox(itemFrame: visible, hiddenBoundaryX: 900, overflowFrame: chevron, screenFrames: [screen]))
    }

    @Test func zeroSizedItemIsIgnored() {
        let item = CGRect(x: -9000, y: 0, width: 0, height: 0)
        #expect(!MenuBarGeometry.isInBox(itemFrame: item, hiddenBoundaryX: 1000, screenFrames: [screen]))
    }

    @Test func panelHangsCenteredUnderAnchor() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let anchor = CGRect(x: 1000, y: 950, width: 30, height: 32) // Cocoa coordinates
        let origin = MenuBarGeometry.panelOrigin(anchor: anchor, panelSize: CGSize(width: 200, height: 100), visibleFrame: visible)
        #expect(origin == CGPoint(x: 915, y: 846))
    }

    @Test func panelIsClampedToScreenEdge() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let anchor = CGRect(x: 1490, y: 950, width: 22, height: 32)
        let origin = MenuBarGeometry.panelOrigin(anchor: anchor, panelSize: CGSize(width: 300, height: 100), visibleFrame: visible)
        let expectedX: CGFloat = 1512 - 6 - 300
        #expect(origin.x == expectedX)
    }

    @Test func collapsedLengthFitsMeasuredWorkingRange() {
        // macOS 27.3, notch right edge 848.5, box at 1131.5: widths 250–400 hid cleanly.
        let width = MenuBarGeometry.collapsedSeparatorLength(boxMinX: 1131.5, statusAreaMinX: 848.5)
        #expect(width == 323)
        #expect((250...400).contains(width))
    }

    @Test func collapsedLengthNeverCollapsesToZero() {
        #expect(MenuBarGeometry.collapsedSeparatorLength(boxMinX: 500, statusAreaMinX: 600) == 40)
    }

    @Test func flowLayoutWraps() {
        let sizes = Array(repeating: CGSize(width: 30, height: 22), count: 5)
        let result = MenuBarGeometry.flowLayout(sizes: sizes, maxWidth: 100, spacing: 4)
        // 30 + 4 + 30 + 4 + 30 = 98 fits; the fourth wraps.
        #expect(result.origins[2] == CGPoint(x: 68, y: 0))
        #expect(result.origins[3] == CGPoint(x: 0, y: 26))
        #expect(result.size == CGSize(width: 98, height: 48))
    }

    @Test func flowLayoutEmpty() {
        let result = MenuBarGeometry.flowLayout(sizes: [], maxWidth: 100, spacing: 4)
        #expect(result.origins.isEmpty)
        #expect(result.size == .zero)
    }
}
