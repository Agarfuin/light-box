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

    @Test func statusAreaStartsAtNotchOnBuiltInDisplay() {
        // 14" MacBook Pro: the notch ends at 848.5, past a quarter of the width.
        #expect(MenuBarGeometry.statusAreaMinX(screenFrame: screen, notchRightX: 848.5) == 848.5)
    }

    @Test func firstGuessOnExternalDisplayIsInMeasuredRange() {
        // 1920 pt display right of the built-in one. Measured on macOS 27.3 with the box at 2909: 910–930 pt
        // hid the icons in every Space, 880 pt left a gap, 945 pt was dropped.
        let external = CGRect(x: 1512, y: -98, width: 1920, height: 1080)
        let minX = MenuBarGeometry.statusAreaMinX(screenFrame: external, notchRightX: nil)
        #expect(minX == 1992, "got \(minX)")
        let width = MenuBarGeometry.collapsedSeparatorLength(
            boxMinX: 2909, statusAreaMinX: minX, maxLength: MenuBarGeometry.maxSeparatorLength(screenFrame: external)
        )
        #expect((910...930).contains(width))
    }

    @Test func separatorPlacementFromChevron() {
        // Readings from macOS 27.3 on the 1920 pt display, box at 2909.
        let hidden = MenuBarGeometry.separatorPlacement(
            separatorFrame: CGRect(x: 1975, y: 0, width: 926, height: 30), chevronFrame: CGRect(x: 2884, y: 1, width: 18, height: 27))
        #expect(hidden == .hidden)
        let chevronFarLeft = MenuBarGeometry.separatorPlacement(
            separatorFrame: CGRect(x: 2013, y: 0, width: 896, height: 30), chevronFrame: CGRect(x: 1988, y: 1, width: 18, height: 27))
        #expect(chevronFarLeft == .showing)
        let noChevron = MenuBarGeometry.separatorPlacement(
            separatorFrame: CGRect(x: 2493, y: 0, width: 416, height: 30), chevronFrame: nil)
        #expect(noChevron == .showing)
        #expect(MenuBarGeometry.separatorPlacement(separatorFrame: nil, chevronFrame: nil) == .dropped)
    }

    @Test func boxIconsHiddenPerCopy() {
        // Readings from macOS 27.3: four icons in the box, a 1920 pt external display and a full built-in one.
        let chevronByBox = CGRect(x: 2884, y: 1, width: 18, height: 27)
        let stacked = [CGRect(x: 2863, y: 0, width: 38, height: 30), CGRect(x: 2867, y: 0, width: 34, height: 30)]
        #expect(MenuBarGeometry.boxIconsHidden(
            inBoxFrames: stacked, separatorFrame: CGRect(x: 1953, y: 0, width: 946, height: 30), chevronFrame: chevronByBox))

        // The built-in display's 217 pt on the external bar: an empty gap, icons visible, no chevron.
        #expect(!MenuBarGeometry.boxIconsHidden(
            inBoxFrames: [CGRect(x: 2528, y: 0, width: 38, height: 30)],
            separatorFrame: CGRect(x: 2674, y: 0, width: 233, height: 30), chevronFrame: nil))

        // The Teams Space at 813 pt: the chevron far left of the separator, so the separator is a gap.
        #expect(!MenuBarGeometry.boxIconsHidden(
            inBoxFrames: [CGRect(x: 1978, y: 0, width: 38, height: 30)],
            separatorFrame: CGRect(x: 2090, y: 0, width: 829, height: 30),
            chevronFrame: CGRect(x: 2065, y: 1, width: 18, height: 27)))

        // The full built-in bar at 930 pt: the separator was dropped, but macOS keeps the icons in its overflow.
        #expect(MenuBarGeometry.boxIconsHidden(
            inBoxFrames: [CGRect(x: 1019, y: 0, width: 38, height: 33), CGRect(x: 1023, y: 0, width: 34, height: 33)],
            separatorFrame: nil, chevronFrame: CGRect(x: 1040, y: 1, width: 18, height: 30)))

        // A built-in bar with room: the dropped separator lets the icons back into the bar.
        #expect(!MenuBarGeometry.boxIconsHidden(
            inBoxFrames: [CGRect(x: 900, y: 0, width: 38, height: 33)],
            separatorFrame: nil, chevronFrame: nil))
    }

    @Test func everyCopyMustHide() {
        #expect(MenuBarGeometry.combinedPlacement([.hidden, .hidden]) == .hidden)
        #expect(MenuBarGeometry.combinedPlacement([.hidden, .showing]) == .showing)
        #expect(MenuBarGeometry.combinedPlacement([.showing, .dropped]) == .dropped)
        #expect(MenuBarGeometry.combinedPlacement([]) == nil)
    }

    @Test func widthSearchFindsNarrowRange() {
        // Pretend widths 905–935 work: below shows, above is dropped.
        func placement(_ width: CGFloat) -> MenuBarGeometry.SeparatorPlacement {
            width < 905 ? .showing : width > 935 ? .dropped : .hidden
        }
        for upperGuess in [nil, 930] as [CGFloat?] {
            for start in [219.0, 651, 797, 1300] as [CGFloat] {
                var search = MenuBarGeometry.SeparatorWidthSearch(upperGuess: upperGuess)
                var width = start
                var tries = 0
                while let next = search.next(after: width, placement: placement(width)) {
                    width = next
                    tries += 1
                }
                #expect(placement(width) == .hidden, "start \(start), guess \(String(describing: upperGuess)): ended at \(width)")
                #expect(tries <= 10)
            }
        }
    }

    @Test func widthSearchJumpsToUpperGuess() {
        // Seen on macOS 27.3: the external display started from the built-in display's 219 pt and crept
        // up 15% at a time, moving the icons on every step. With the display's widest width as a guess it
        // takes one step.
        var search = MenuBarGeometry.SeparatorWidthSearch(upperGuess: 930)
        #expect(search.next(after: 219, placement: .showing) == 930)
        #expect(search.next(after: 930, placement: .hidden) == nil)
    }

    @Test func widthSearchGivesUpWhenNothingWorks() {
        var search = MenuBarGeometry.SeparatorWidthSearch(upperGuess: 930)
        var width: CGFloat = 698
        var tries = 0
        // Shows up to 940, dropped from 941: no width hides it.
        while let next = search.next(after: width, placement: width <= 940 ? .showing : .dropped), tries < 20 {
            width = next
            tries += 1
        }
        #expect(tries < 20)
        #expect(search.bestEffort.map { (930...940).contains($0) } == true)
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
