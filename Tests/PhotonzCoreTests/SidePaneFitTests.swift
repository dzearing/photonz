import CoreGraphics
import PhotonzCore
import Testing

/// The side pane is never pushed past the window's right edge.
///
/// The user, 2026-12-17, on a small video window whose Properties ran off the
/// window: "ux should never be clipped and i think the sidepane should have a
/// reasonable minimum width". The transport row under a video holds the left
/// column at about 556pt, so a 783pt window had 227pt left for a 264pt pane and
/// SwiftUI laid the pane out past the edge. `EditorChromeLayout.sidePaneWidth`
/// decides how wide the pane is drawn, or that it folds away, from the window
/// and the column's floor, so the sum never exceeds the window.
@Suite("Side pane fit")
struct SidePaneFitTests {
    private typealias Layout = EditorChromeLayout

    @Test func aRoomyWindowDrawsThePaneAtThePersonsWidth() {
        #expect(Layout.sidePaneWidth(windowWidth: 1400, preferred: 300, columnFloor: 556) == 300)
        #expect(Layout.sidePaneWidth(windowWidth: 1400, preferred: 264, columnFloor: 0) == 264)
    }

    /// The user's case: a 783pt window, a video's 556pt transport, the 264pt
    /// default. 226pt is left, under the minimum, so the pane folds away
    /// rather than run past the window.
    @Test func theUsersSmallVideoWindowFoldsThePaneInsteadOfCuttingIt() {
        #expect(Layout.sidePaneWidth(windowWidth: 783, preferred: 264, columnFloor: 556) == nil)
    }

    /// A little wider and the pane gives up what it must, down to its
    /// minimum, rather than fold.
    @Test func aSlightlyWiderVideoWindowNarrowsThePane() throws {
        let width = try #require(Layout.sidePaneWidth(windowWidth: 820, preferred: 300, columnFloor: 556))
        #expect(width == 820 - 556 - Layout.sidePaneHandleWidth)
        #expect(width >= Layout.sidePaneMinimumWidth)
    }

    @Test func whenEvenTheMinimumDoesNotFitThePaneFoldsAway() {
        let floor: CGFloat = 556
        let justShort = floor + Layout.sidePaneHandleWidth + Layout.sidePaneMinimumWidth - 1
        #expect(Layout.sidePaneWidth(windowWidth: justShort, preferred: 264, columnFloor: floor) == nil)
        let exact = justShort + 1
        #expect(Layout.sidePaneWidth(windowWidth: exact, preferred: 264, columnFloor: floor)
                == Layout.sidePaneMinimumWidth)
    }

    /// Below the old threshold the pane still folds away on a picture, as it
    /// always has (Finder and Photos do the same).
    @Test func theOldCollapseThresholdStillFoldsIt() {
        #expect(Layout.sidePaneWidth(windowWidth: Layout.inspectorAutoCollapseWidth - 1,
                                     preferred: 264, columnFloor: 0) == nil)
        #expect(Layout.sidePaneWidth(windowWidth: Layout.inspectorAutoCollapseWidth,
                                     preferred: 264, columnFloor: 0) == 264)
    }

    /// Whatever is stored, the pane and the column never add up past the
    /// window: a sweep of every window width, stored width and floor.
    @Test func thePaneAndTheColumnNeverOverflowTheWindow() {
        for window in stride(from: CGFloat(400), through: 1600, by: 7) {
            for preferred in stride(from: CGFloat(100), through: 700, by: 37) {
                for floor in [CGFloat(0), 300, 556, 640] {
                    guard let pane = Layout.sidePaneWidth(windowWidth: window, preferred: preferred,
                                                         columnFloor: floor) else { continue }
                    #expect(floor + Layout.sidePaneHandleWidth + pane <= window + 0.001,
                            "window \(window), stored \(preferred), floor \(floor) drew \(pane)")
                    #expect(pane >= Layout.sidePaneMinimumWidth)
                    #expect(pane <= Layout.sidePaneMaximumWidth)
                }
            }
        }
    }

    /// A stored width from before the minimum went up is drawn at the new
    /// minimum, never below it.
    @Test func aStoredWidthBelowTheMinimumIsRaisedToIt() {
        #expect(Layout.sidePaneWidth(windowWidth: 1400, preferred: 220, columnFloor: 0)
                == Layout.sidePaneMinimumWidth)
        #expect(Layout.sidePaneWidth(windowWidth: 1400, preferred: 900, columnFloor: 0)
                == Layout.sidePaneMaximumWidth)
    }

    /// Measured on 2026-12-17 with the pane at 220pt (`every-panel-keeps-its-
    /// margins-walk` with `dockNarrowest`): an arrow's and the Measure tool's
    /// sections would not go below 258pt and a text layer's below 239.5pt, so
    /// they pushed the pane wider than its dock. The minimum is the widest of
    /// those, rounded up.
    @Test func theMinimumHoldsTheWidestSectionMeasured() {
        let widestMeasured: CGFloat = 258
        #expect(Layout.sidePaneMinimumWidth >= widestMeasured)
        #expect(Layout.sidePaneMinimumWidth <= 264, "the default must stay at or above the minimum")
    }

    /// The window cannot shrink below what the left column needs on its own;
    /// below the room for both, the pane folds instead.
    @Test func theWindowFloorHoldsTheColumn() {
        #expect(Layout.editorWindowFloor(columnFloor: 0) == Layout.minWindowWidth)
        #expect(Layout.editorWindowFloor(columnFloor: 556) == 556)
        #expect(Layout.editorWindowFloor(columnFloor: 556.4) == 557)
    }

    /// A document with time starts from the measured transport floor, before
    /// the running window has measured its own.
    @Test func aTimedDocumentStartsFromTheMeasuredTransportFloor() {
        #expect(Layout.columnFloor(documentHasTime: false) == 0)
        #expect(Layout.columnFloor(documentHasTime: true) >= 556)
    }
}
