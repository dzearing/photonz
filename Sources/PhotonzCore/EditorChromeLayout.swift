import CoreGraphics

/// Pure, testable layout policy for the editor's *chrome* — the floating tool
/// toolbar and the docked right-side inspector — as the window is resized down.
///
/// The SwiftUI shell (`EditorView`, `LayersPanel`) owns the views; this type
/// owns the *decisions* so they can be unit-tested without a running app:
///  - the window's minimum size (the floor the layout is designed against),
///  - whether the inspector should auto-collapse at a given window width.
///
/// Toolbar overflow is measured, not estimated: the app hands `fittedToolCount`
/// the bar's real width and the room it has, and this decides how many tools
/// stay inline. The arithmetic here only sizes the STEP, so a wrong estimate
/// costs a layout pass, never a clipped bar.
///
/// Everything here is a pure function of sizes — no UIKit/AppKit/SwiftUI.
public enum EditorChromeLayout {

    // MARK: Window floor

    /// The smallest the editor window may get. Low enough that the responsive
    /// behavior (toolbar overflow, inspector auto-collapse) genuinely exercises
    /// *above* this floor — people resize to arbitrary sizes, not just the min.
    public static let minWindowWidth: CGFloat = 480
    /// The smallest window height. Leaves room for the canvas plus the floating
    /// toolbar without the two fighting for space.
    public static let minWindowHeight: CGFloat = 400

    // MARK: Floating tool bar

    /// How far the floating tool bar floats off the bottom of the canvas.
    public static let toolBarInset: CGFloat = 16
    /// The height EVERY glass group along the bottom of the canvas is drawn
    /// at: the tools, the colours, the grid chip, the zoom.
    ///
    /// Measured off the running app rather than guessed: the capsule around a
    /// 28pt control row comes out at 48pt. It is one number because the groups
    /// sit side by side and a person reads them as one row — and because each
    /// group used to take its height from whatever was inside it, which on
    /// 2026-09-07 had the tools at 48pt, the colours at 45pt and the zoom at
    /// 35pt on the same row. The zoom is the extreme case: a small slider and
    /// a borderless menu are only 15pt of content, so no amount of padding
    /// picked by hand keeps it level with a bar of buttons.
    public static let toolBarGroupHeight: CGFloat = 48

    /// The bar's own height, which is one group's height: everything that has
    /// to clear the bar measures from this.
    public static let toolBarHeight: CGFloat = toolBarGroupHeight
    /// How far below its place the bar waits, out of sight, while Edit's
    /// pieces are kept built behind View: past the canvas's bottom edge.
    public static let toolBarHiddenDrop: CGFloat = toolBarInset + toolBarHeight
    /// The breathing room between the bar and whatever stacks on top of it, so
    /// the two read as two surfaces rather than one sitting on the other.
    public static let toolBarStackGap: CGFloat = 12

    /// Bottom padding for anything the canvas floats at bottom center — the
    /// Measure hint, the crop's Cancel/Crop pill — so it lands ABOVE the
    /// floating tool bar instead of behind it. The bar is drawn last and wins
    /// every overlap, so an overlay that does not clear this is simply
    /// invisible: the hint chip spent its life at 14pt, fully covered.
    public static let aboveToolBar: CGFloat = toolBarInset + toolBarHeight + toolBarStackGap

    /// The band along the bottom of the canvas the floating bar covers, from
    /// the floor to the bar's top edge. Fitting a picture (on open, ⌘0, a
    /// resize while fitted) centres it in the canvas ABOVE this band, so the
    /// bar never sits over the bottom of what was fitted (`Viewport.obscuredBottom`).
    /// Only the bar: the tool settings capsule comes and goes with the tool,
    /// and a fit that moved every time you picked up Measure would be worse.
    public static let toolBarCovers: CGFloat = toolBarInset + toolBarHeight

    /// The same band for the bar in use: the one glass bar is shorter than
    /// the separate capsules, so a picture fitted above it keeps more room.
    public static func toolBarCovers(bar: ToolBarSpacing) -> CGFloat {
        toolBarInset + bar.height
    }

    /// The same band, with the tool settings capsule standing in between.
    ///
    /// The capsule (`ToolSettingsBar`) rides on its own row above the bar for
    /// whichever tool has something to set, so anything that used to clear
    /// only the bar has to clear the capsule too or land on top of it. Measure
    /// is one of the tools with a capsule AND the owner of the hint pill, so
    /// this is not a theoretical overlap.
    ///
    /// A height of zero is the no-capsule case and gives back exactly
    /// `aboveToolBar`, so nothing moves when the flag is off or the tool in
    /// hand has nothing to set.
    ///
    /// `bar` is the bar in use: whatever stacks above it clears ITS height.
    public static func aboveToolBar(toolSettingsHeight: CGFloat,
                                    bar: ToolBarSpacing = .capsules) -> CGFloat {
        let clear = toolBarCovers(bar: bar) + toolBarStackGap
        guard toolSettingsHeight > 0 else { return clear }
        return clear + toolSettingsHeight + toolBarStackGap
    }

    /// Where the tool settings capsule sits: centred like the bar, one
    /// `toolBarStackGap` above it, as wide as it measures but never wider than
    /// the bar's own budget — going wider is what would push it off the edge
    /// of the picture, and the view wraps its contents instead.
    ///
    /// Nil when there is no capsule, so callers can treat "no capsule" and "no
    /// rect" as the same thing.
    public static func toolSettingsFrame(canvasSize: CGSize,
                                         width: CGFloat, height: CGFloat,
                                         bar: ToolBarSpacing = .capsules) -> CGRect? {
        guard width > 0, height > 0 else { return nil }
        let capped = min(width, toolBarBudget(canvasWidth: canvasSize.width))
        return CGRect(x: (canvasSize.width - capped) / 2,
                      y: canvasSize.height - toolBarCovers(bar: bar)
                        - toolBarStackGap - height,
                      width: capped, height: height)
    }

    /// Where a bottom-centre notice of `noticeSize` (the Measure mode hint,
    /// the "Copied" pill) sits in a canvas of `canvasSize`: centred, its
    /// bottom edge clear of the bar and of the tool settings capsule when one
    /// is up. Top-left origin, like every other rect the placement code takes.
    public static func bottomNoticeFrame(canvasSize: CGSize, noticeSize: CGSize,
                                         toolSettingsHeight: CGFloat = 0,
                                         bar: ToolBarSpacing = .capsules) -> CGRect {
        CGRect(x: (canvasSize.width - noticeSize.width) / 2,
               y: canvasSize.height - aboveToolBar(toolSettingsHeight: toolSettingsHeight, bar: bar)
                 - noticeSize.height,
               width: noticeSize.width, height: noticeSize.height)
    }

    /// The bottom paddings of the two things that stack above the tool bar.
    public struct CanvasFoot: Equatable, Sendable {
        /// The modal tool's capsule (Trim's In · Out · Cancel · Trim, Crop's
        /// Cancel · Crop).
        public var capsuleBottom: CGFloat
        /// The notice pill.
        public var noticeBottom: CGFloat
    }

    /// One layout for the bottom of the canvas, so the capsule a modal tool
    /// puts up, the notice pill and the captions on the picture never cover
    /// one another.
    ///
    /// Both used to be padded to exactly `base`, so a notice raised while Trim
    /// was in hand ("Captions written") lay wholly under the capsule, and on a
    /// small picture both sat on the caption line. Now the capsule keeps
    /// `base`, the notice stacks one `toolBarStackGap` above it, and either one
    /// that would cover a rect in `keepClear` (the caption boxes, in canvas view
    /// points, top-left origin) rises just clear of it. A lift that would take
    /// it off the top of the canvas is not made: sitting where it always does
    /// beats vanishing.
    ///
    /// `capsuleSize` is nil when no modal tool is up; both are centred.
    public static func canvasFoot(canvasSize: CGSize, base: CGFloat, capsuleSize: CGSize?,
                                  noticeSize: CGSize, keepClear: [CGRect]) -> CanvasFoot {
        func lifted(_ bottom: CGFloat, _ size: CGSize) -> CGFloat {
            guard size.width > 0, size.height > 0 else { return bottom }
            var lift = bottom
            // Lowest first, and round again after each rise: clearing one box
            // can land the pill on the next one up.
            let boxes = keepClear.filter { !$0.isEmpty }.sorted { $0.maxY > $1.maxY }
            for _ in 0...boxes.count {
                let rect = CGRect(x: (canvasSize.width - size.width) / 2,
                                  y: canvasSize.height - lift - size.height,
                                  width: size.width, height: size.height)
                guard let hit = boxes.first(where: {
                    rect.intersects($0.insetBy(dx: 0, dy: -toolBarStackGap / 2))
                }) else { return lift }
                lift = canvasSize.height - hit.minY + toolBarStackGap
                if lift + size.height > canvasSize.height { return bottom }
            }
            return lift
        }
        guard let capsuleSize else {
            let notice = lifted(base, noticeSize)
            return CanvasFoot(capsuleBottom: base, noticeBottom: notice)
        }
        let capsule = lifted(base, capsuleSize)
        let notice = lifted(capsule + capsuleSize.height + toolBarStackGap, noticeSize)
        return CanvasFoot(capsuleBottom: capsule, noticeBottom: notice)
    }

    /// Where the floating tool bar sits: centred, `toolBarInset` off the
    /// floor, as tall as the bar in use, and as wide as it measures. A bar that has
    /// not been measured yet (`toolBarWidth` of 0), or one that somehow
    /// overflows, reserves its whole `toolBarBudget`, which is the widest it
    /// can ever be inside the canvas.
    public static func toolBarFrame(canvasSize: CGSize, toolBarWidth: CGFloat,
                                    bar: ToolBarSpacing = .capsules) -> CGRect {
        let budget = toolBarBudget(canvasWidth: canvasSize.width)
        let width = toolBarWidth > 0 ? min(toolBarWidth, budget) : budget
        return CGRect(x: (canvasSize.width - width) / 2,
                      y: canvasSize.height - toolBarCovers(bar: bar),
                      width: width, height: bar.height)
    }

    /// The chrome along the bottom of the canvas that a floating panel (the
    /// measure legend) must never park behind: the notice pill's slot, the
    /// tool settings capsule if one is up, then the tool bar. The pill's slot
    /// is reserved whether or not a pill is up, so the legend never has to
    /// jump when one appears for two seconds.
    public static func bottomChrome(canvasSize: CGSize, toolBarWidth: CGFloat,
                                    noticeSize: CGSize,
                                    toolSettingsSize: CGSize = .zero,
                                    bar: ToolBarSpacing = .capsules) -> [CGRect] {
        let capsule = toolSettingsFrame(canvasSize: canvasSize,
                                        width: toolSettingsSize.width,
                                        height: toolSettingsSize.height, bar: bar)
        return [bottomNoticeFrame(canvasSize: canvasSize, noticeSize: noticeSize,
                                  toolSettingsHeight: capsule?.height ?? 0, bar: bar)]
            + (capsule.map { [$0] } ?? [])
            + [toolBarFrame(canvasSize: canvasSize, toolBarWidth: toolBarWidth, bar: bar)]
    }

    // MARK: Corner chrome

    /// How far anything parked in a canvas corner floats off its two edges.
    /// One number, shared, so two things that ever stack in a corner line up.
    public static let cornerInset: CGFloat = 12

    // Nothing parks in a canvas corner any more. The panel toggle used to,
    // floating in the top-right corner whenever the panel was closed, with the
    // measure legend hanging one stack gap below it; on 2026-09-06 it moved
    // into the window's own title bar, where a Mac keeps a panel toggle. The
    // legend now takes its corner outright, so it asks `PanelPlacement` for a
    // slot with no corner chrome to clear.

    // MARK: The panel's right edge

    /// How far in from the inspector panel's own right edge anything parked on
    /// that edge is drawn: the eye and the lock on a layer row, the grip on a
    /// section header, the cross that takes an effect out of the list.
    ///
    /// ONE number, shared, because the alternative was measured on 2026-09-07
    /// and reported by the user: each row and control carried its own trailing
    /// space (6 here, 12 there, 14 somewhere else) and the icons down the right
    /// of the panel did not share a centre.
    public static let panelEdgeInset: CGFloat = 14

    /// The slot EVERY icon on that edge is drawn in, whatever glyph is in it.
    ///
    /// A shared trailing space is not enough on its own: these glyphs are
    /// different widths, so lining up their BOXES leaves what is DRAWN on
    /// different lines, and the line a person sees is the drawn one. Measured
    /// at 11pt type: the eye is 17 wide, the grip 14, the open padlock 14.5 and
    /// the closed one 10.5 — so locking a layer used to slide its padlock 2pt
    /// sideways. A fixed slot with the glyph centred in it makes all of them
    /// one column.
    ///
    /// It is the eye's own width because the eye is the widest of them: the
    /// column then lands exactly where the eyes already were, so the fix moved
    /// the grips and the padlocks and left the layers list alone.
    public static let panelEdgeIconWidth: CGFloat = 17

    /// The gutter a list inside the panel keeps around its rows, so a selected
    /// row's highlight stops short of the panel's edges instead of running into
    /// them. The layers list and the measurements list share it.
    public static let panelListGutter: CGFloat = 8

    /// How far the column's centre line is in from the panel's right edge.
    /// This is the number a ruler on a screenshot measures.
    public static let panelEdgeCenterInset: CGFloat = panelEdgeInset + panelEdgeIconWidth / 2

    /// Where that line falls in a panel of this width. A distance from the
    /// panel's own edge, so resizing the panel carries the whole column with it.
    public static func panelEdgeCenterX(panelWidth: CGFloat) -> CGFloat {
        panelWidth - panelEdgeCenterInset
    }

    /// The trailing space a row needs when it is drawn inside a list that is
    /// already inset by `gutter`, so it reaches the same line as a control
    /// drawn straight onto the panel.
    ///
    /// Clamped at zero: a list inset further than the edge itself cannot reach
    /// the line, which is why `panelListGutter` is the smaller of the two.
    public static func panelEdgeInset(insideGutter gutter: CGFloat) -> CGFloat {
        max(0, panelEdgeInset - gutter)
    }

    // MARK: The panel's left edge

    /// Where EVERYTHING inside a panel begins: a section's heading, every row
    /// under it, the label over a slider, the first field of a pair.
    ///
    /// The same number as the right edge, so a panel has one margin rather
    /// than two, and a ruler laid across a screenshot reads the same on both
    /// sides.
    ///
    /// Reported by the user on 2026-09-08: the rows in Appearance started 38pt
    /// in, which is this margin plus the width of the tick column, so the
    /// section's content lined up with neither its own heading nor the
    /// sections above and below it. The tick column was the name column back
    /// when the name came first; when the tick moved to the front of the row
    /// it stopped being a column and became an indent standing in for a
    /// control the row did not have.
    public static var panelStartInset: CGFloat { panelEdgeInset }

    /// The column a row holds open for its leading control — the tick on a
    /// part, the chevron on an effect — whether or not it has one to put
    /// there. It is INSIDE the row, so a row with a tick and a row without
    /// still begin on `panelStartInset`.
    public static let panelRowLeadingColumn: CGFloat = 16

    /// The gap between one thing in a row and the next.
    public static let panelRowGap: CGFloat = 8

    /// The ONE reason anything inside a panel steps in past the margin: it is
    /// a subsection folded under the row above it, drawn behind a rule that
    /// says whose it is.
    ///
    /// It is exactly the leading column and its gap, so a folded subsection's
    /// content starts under its parent's NAME. That is what makes the step
    /// read as a bracket rather than as a second margin, and it is why the
    /// number is shared: a section added later cannot pick its own.
    public static var panelSubsectionIndent: CGFloat { panelRowLeadingColumn + panelRowGap }

    /// Where a folded subsection's content begins, from the panel's own left
    /// edge. The number a ruler measures.
    public static var panelSubsectionStartInset: CGFloat { panelStartInset + panelSubsectionIndent }

    // MARK: Tool bar fit

    /// One tool slot's share of the bar: a 28pt control plus the 14pt gap that
    /// follows it. Measured off the running app, not guessed.
    public static let toolBarSlotWidth: CGFloat = 42

    /// The widest a single slot gets: the selection group button wears a mode
    /// glyph and a chooser, so it runs about half again as wide as a plain tool.
    /// Growing the bar counts every slot at this width, so putting a tool back
    /// can never push the bar past the edge it just pulled back from.
    public static let toolBarWidestSlotWidth: CGFloat = 68

    /// The width the floating bar may use inside a canvas of this width: the
    /// canvas less one `toolBarInset` at each end, so both rounded ends of the
    /// capsule stay inside the picture.
    public static func toolBarBudget(canvasWidth: CGFloat) -> CGFloat {
        max(0, canvasWidth - 2 * toolBarInset)
    }

    /// How many leading tools the bar should show, given how wide it currently
    /// measures and how much room it has. The rest collapse into the overflow
    /// menu.
    ///
    /// This has to cross the whole gap in ONE step. The previous version moved
    /// by a single tool per layout pass and relied on the new measurement being
    /// fed back for the next pass; SwiftUI stops feeding a measurement back into
    /// the state that caused it after a couple of passes, so on a 435pt canvas
    /// the bar got two tools narrower and then simply stopped, 900pt of bar in a
    /// 435pt picture. Sizing the step from the actual overflow converges before
    /// the feedback runs out.
    ///
    /// Growing back stays deliberately conservative: it only happens when there
    /// is at least a full slot of slack, so the count cannot flip between two
    /// values every frame.
    ///
    /// `spacing` is the bar being fitted: a slot is a control plus that bar's
    /// gap, so the one tight bar sheds and grows by its own slot, not by the
    /// separate capsules' wider one.
    public static func fittedToolCount(current: Int, maximum: Int,
                                       contentWidth: CGFloat,
                                       budget: CGFloat,
                                       spacing: ToolBarSpacing = .capsules) -> Int {
        guard budget > 0, contentWidth > 0 else { return current }
        if contentWidth > budget {
            let over = contentWidth - budget
            let drop = max(1, Int((over / spacing.slotWidth).rounded(.up)))
            return max(0, current - drop)
        }
        let slack = budget - contentWidth
        guard current < maximum, slack >= spacing.widestSlotWidth else { return current }
        return min(maximum, current + Int(slack / spacing.widestSlotWidth))
    }

    /// How the floating bar is sized and spaces what is on it: its height,
    /// the tools, the hairlines between tool families and between sections,
    /// the room at its ends, and the zoom slider's length.
    public struct ToolBarSpacing: Sendable, Equatable {
        /// How tall the glass is drawn: every group on it, and every band
        /// that has to clear it (`toolBarCovers(bar:)`, `aboveToolBar`).
        public var height: CGFloat
        /// Between two neighbouring tools.
        public var toolGap: CGFloat
        /// How tall a hairline is drawn.
        public var hairlineHeight: CGFloat
        /// Room either side of a hairline among the tools, on top of `toolGap`.
        public var hairlineMargin: CGFloat
        /// Between a section of the one bar and the hairline next to it.
        public var sectionGap: CGFloat
        /// Between the glass's rounded ends and the first and last control.
        public var endPadding: CGFloat
        /// How long the zoom slider runs.
        public var zoomSliderWidth: CGFloat

        /// One tool's share of the bar: its 28pt control and the gap after it.
        public var slotWidth: CGFloat { toolBarControlSize + toolGap }
        /// The bar's corner: a capsule's, half its height. The transform
        /// values popover rising out of it wears the same one.
        public var cornerRadius: CGFloat { height / 2 }
        /// The widest slot: the selection group's button runs 54pt with its
        /// mode glyph and chooser.
        public var widestSlotWidth: CGFloat { 54 + toolGap }

        /// Current's row of separate capsules, as measured off the running app.
        public static let capsules = ToolBarSpacing(height: toolBarGroupHeight,
                                                    toolGap: 14, hairlineHeight: 20, hairlineMargin: 0,
                                                    sectionGap: 14, endPadding: 18, zoomSliderWidth: 110)

        /// The one glass bar (`next-one-glass-tool-bar`), as tight as
        /// `video.html` draws it. The mock's `.tool` is 30pt wide with 2pt
        /// between (a glyph every 32pt); the app's tools are 28pt circles, so
        /// a 4pt gap keeps that step. Its `.tsep` is 18pt tall, sits 2pt gap
        /// plus 4pt margin from the tools in its strip (4 + 2 here), and 4pt
        /// gap plus 4pt margin from the sections either side of it (8 here).
        /// The mock's glass is a 28pt row inside 4pt of padding and a 1pt
        /// edge, 38pt tall, and ends 8pt plus that edge past its last tool;
        /// its `.zslider` is 92pt.
        public static let oneGlass = ToolBarSpacing(height: 38,
                                                    toolGap: 4, hairlineHeight: 18, hairlineMargin: 2,
                                                    sectionGap: 8, endPadding: 9, zoomSliderWidth: 92)

        public static func bar(oneGlass isOneGlass: Bool) -> ToolBarSpacing {
            isOneGlass ? .oneGlass : .capsules
        }
    }

    /// The side of every control on the floating bar.
    public static let toolBarControlSize: CGFloat = 28

    // MARK: One glass bar

    /// One part of the floating tool bar when it is drawn as ONE glass bar
    /// (`next-one-glass-tool-bar`), the way `video.html` draws it: the tools
    /// and More, then the colour pair, with a hairline between. Before, each
    /// was its own capsule side by side.
    ///
    /// The bar holds tools (the placement contract at the top of
    /// UX-PATTERNS.md). There is no zoom section, because zoom is not a tool
    /// (the user, 2026-09-29: "zoom isn't a tool"): it lives in pinch,
    /// Cmd +/-, Cmd 0, Cmd 1 and the View menu. There is no grid section
    /// either, for the same reason: the grid is a way of looking at the
    /// picture, and the View menu carries all of it. The separate capsules
    /// Current still draws keep their zoom capsule. `ToolBarPurposeTests`
    /// fails on a new case until the contract says it belongs here.
    public enum ToolBarSection: String, Sendable, CaseIterable {
        case tools, color
        /// The Info button that opens the picked layer's transform values
        /// (the placement contract's one named section that is not a tool).
        case info
    }

    /// The sections on the bar right now, left to right.
    ///
    /// The tools are always there. The colour pair is there only for a tool
    /// that paints (`Tool.colorControl`), and Info only while something is
    /// picked that has transform values, always last.
    public static func toolBarSections(showsColor: Bool, showsInfo: Bool) -> [ToolBarSection] {
        var sections: [ToolBarSection] = [.tools]
        if showsColor { sections.append(.color) }
        if showsInfo { sections.append(.info) }
        return sections
    }

    /// Whether a hairline goes before the section at `index`: between every
    /// pair of sections, never at either end of the bar.
    public static func toolBarHasHairline(before index: Int) -> Bool {
        index > 0
    }

    /// The narrowest canvas that still gets the zoom slider in the tool bar.
    ///
    /// The slider is 110pt of a bar that also has to hold the tools, and it is
    /// the one control in the bar with full keyboard and trackpad equivalents
    /// (⌘0, ⌘1, pinch, and the percentage menu that stays). So on a cramped
    /// canvas it is what gives way first, and the tools keep the room.
    public static let zoomSliderMinCanvasWidth: CGFloat = 620

    /// Whether the tool bar's zoom capsule shows its slider at this canvas width.
    public static func showsZoomSlider(canvasWidth: CGFloat) -> Bool {
        canvasWidth >= zoomSliderMinCanvasWidth
    }

    /// How long the zoom percentage waits, after a click, to see whether a
    /// second one is coming — which is how double clicking it can mean "back
    /// to a hundred percent" while a single click still opens the stop menu.
    ///
    /// The wait is unavoidable: a menu opens on the press and then owns every
    /// event until it closes, so the second click of a double click would land
    /// inside the menu rather than on the number. The only way to tell the two
    /// apart is to let the first click sit for a moment.
    ///
    /// So the number is capped. The system's own interval is half a second by
    /// default, and half a second of nothing after clicking reads as a control
    /// that did not work; a quarter of a second reads as the menu opening.
    /// Someone who has set a FASTER double click gets their own shorter wait,
    /// since waiting longer than their machine would ever call a double click
    /// buys nothing.
    public static let zoomReadoutDoubleClickCap: CGFloat = 0.25

    public static func zoomReadoutDoubleClickWindow(systemInterval: Double) -> Double {
        max(0, min(systemInterval, Double(zoomReadoutDoubleClickCap)))
    }

    /// The narrowest canvas on which the active tool's options still lay
    /// themselves out along the tool bar.
    ///
    /// The Magic Wand's Tolerance label, slider and readout are 176pt of bar,
    /// and unlike a tool they are not something the overflow loop can shed: on
    /// a 435pt canvas the bar had already dropped every tool it has and still
    /// measured 473pt against a 403pt budget, so 35pt of capsule hung off each
    /// end of the picture and clicks near either edge landed on a control that
    /// was only half drawn.
    ///
    /// Below this width the options collapse to one small chip that shows the
    /// live value and opens the full control. Squeezing the slider instead was
    /// measured and rejected: the only variant that fit left a 44pt track for a
    /// 0 to 128 range, roughly three tolerance steps per point, with 6pt to
    /// spare. The chip costs 69pt and brings the bar to 366pt, leaving 37pt —
    /// deliberately less than one `toolBarWidestSlotWidth`, so freeing the room
    /// cannot tempt the fit loop into putting a tool back and starting the
    /// overflow over again.
    ///
    /// The threshold is set so the budget at it covers that whole 473pt bar.
    public static let toolOptionsMinCanvasWidth: CGFloat = 520

    /// Whether the active tool's options lay out in full at this canvas width.
    public static func showsFullToolOptions(canvasWidth: CGFloat) -> Bool {
        canvasWidth >= toolOptionsMinCanvasWidth
    }

    /// The narrowest canvas that still gets the grid's own chip in the tool
    /// bar — the glass capsule that appears beside the zoom while the grid is
    /// showing, reads its spacing, and opens every grid setting.
    ///
    /// It shares the zoom slider's threshold on purpose. Both are the same kind
    /// of thing: chrome for how the canvas is being LOOKED at, with a full
    /// keyboard and menu equivalent behind it (⌘0 and ⌘1 for the zoom, the View
    /// menu's Show Grid and Grid Settings for the grid). So they are the first
    /// two things the bar sheds, and they go together rather than one at a
    /// time. Below this width the grid is still switched on and tuned from the
    /// View menu, which is where a person on a 500pt canvas is reaching anyway.
    ///
    /// The arithmetic: at the threshold the budget has to cover the widest the
    /// bar ever gets with no tools inline — 473pt, measured — plus the chip,
    /// which is under 115pt with its glyph, its spacing and its chevron. The
    /// chip's number carries two spacings when the zoom has coarsened the grid
    /// ("4 → 32 px"), and 56pt of fixed, monospaced digits is what that costs:
    /// at the 620pt threshold the budget is 588 and the bar with the chip on it
    /// is 587.
    public static let gridChipMinCanvasWidth: CGFloat = zoomSliderMinCanvasWidth

    /// Whether the grid has anything at all in the tool bar at this canvas
    /// width. With the grid off that is one icon; see `gridChipParts`.
    public static func showsGridChip(canvasWidth: CGFloat) -> Bool {
        canvasWidth >= gridChipMinCanvasWidth
    }

    /// One of the things the grid's capsule in the tool bar can carry.
    public enum GridChipPart: String, Sendable, CaseIterable {
        /// The grid's own icon. A DOOR, not a switch: it opens the settings,
        /// where the switch that draws the grid is the first row. Always there
        /// when the capsule is there at all.
        case settings
        /// The button reading the cell the grid works to, with the sizes
        /// behind it.
        case cell
        /// The gear that takes the canvas over to place the zero point and pin
        /// guides. It brings its own divider with it.
        case adjust
    }

    /// What the grid's capsule carries right now.
    ///
    /// The rule is the one thing the whole capsule turns on: **a grid that is
    /// not drawn takes one icon of the bar and no more.** The cell and the gear
    /// only ever act on lines that are on the picture, so with the grid off
    /// they are two controls asking for room on the scarcest strip in the app
    /// to do nothing. They come back the moment the grid does.
    ///
    /// The icon stays either way, because with the grid off it is the only
    /// thing left saying the grid exists, and pressing it is how you get to the
    /// switch.
    ///
    /// The one glass bar (`oneGlass`) carries none of it: the grid is a way of
    /// looking at the picture, and the View menu is where that lives.
    public static func gridChipParts(canvasWidth: CGFloat,
                                     isGridVisible: Bool,
                                     oneGlass: Bool = false) -> [GridChipPart] {
        guard !oneGlass, showsGridChip(canvasWidth: canvasWidth) else { return [] }
        return isGridVisible ? [.settings, .cell, .adjust] : [.settings]
    }

    /// What the grid's settings come out of on a canvas this wide.
    public enum GridSettingsAnchor: String, Sendable, Equatable, CaseIterable {
        /// The grid's own icon in the tool bar, which is where the settings
        /// belong: they point at the thing that opened them.
        case gridChip
        /// The floating tool bar itself. On a canvas too narrow for the grid to
        /// have a chip there is no icon to point at, so the settings rise out
        /// of the bar as a whole instead.
        case toolBar
    }

    /// Where the grid's settings open from, whichever door was used.
    ///
    /// They used to open from the chip and from nowhere else, so on a canvas
    /// that had shed the chip the View menu's Grid Settings row raised a flag
    /// that no surface in the app was reading: the row did nothing, and the
    /// flag stayed up, so widening the window later could present the settings
    /// unbidden. Below the threshold they come out of the bar itself now — the
    /// same popover, the same controls, out of the same strip of the window,
    /// just without an icon under the arrow.
    ///
    /// One width, one answer: the app builds the settings once, at the anchor
    /// this names, so the two can never both be up on the one flag.
    ///
    /// On the one glass bar there is no grid icon at any width, so the
    /// settings always rise out of the bar.
    public static func gridSettingsAnchor(canvasWidth: CGFloat,
                                          oneGlass: Bool = false) -> GridSettingsAnchor {
        !oneGlass && showsGridChip(canvasWidth: canvasWidth) ? .gridChip : .toolBar
    }

    /// The narrowest canvas on which the CROP tool's options still lay
    /// themselves out along the tool bar.
    ///
    /// Crop needs its own threshold because its options are the widest in the
    /// bar: four aspect chips plus a tick and a cross are 231pt, against the
    /// wand's 176pt. Measured at a 435pt canvas with the bar already pulled
    /// back to zero inline tools, the crop bar is 505pt against a 403pt
    /// budget — 51pt of capsule off each end of the picture, where a click
    /// near either edge lands on a control that is only half drawn.
    ///
    /// 505pt does not fit at the wand's 520 threshold either (the budget there
    /// is 488), which is why this is a separate number and not a shared one.
    /// The threshold is set so the budget at it covers the whole 505pt bar
    /// with a little to spare, and so the slack it leaves stays under one
    /// `toolBarWidestSlotWidth` — otherwise the fit loop would put a tool back,
    /// push the bar out again, and flip forever.
    ///
    /// Below this width the four locks collapse to one chip showing the live
    /// lock, which opens the same four in a popover. The tick and the cross
    /// stay in the bar: at 392pt the compacted bar has 11pt to spare with them
    /// still there, and they are the two things you reach for to finish a crop.
    public static let cropOptionsMinCanvasWidth: CGFloat = 545

    /// Whether the crop tool's aspect locks lay out in full at this canvas width.
    public static func showsFullCropOptions(canvasWidth: CGFloat) -> Bool {
        canvasWidth >= cropOptionsMinCanvasWidth
    }

    // MARK: Inspector auto-collapse

    /// Below this window width the docked inspector hides itself so the canvas
    /// and toolbar stay usable (Finder/Photos-style). At or above it, the panel
    /// follows the user's own show/hide preference.
    ///
    /// This is NOT what keeps the tool bar inside the canvas. It used to claim
    /// that, and a hit-test sweep of the running app disproved it: at a 700pt
    /// window the panel stays, the canvas is 435pt, and the bar has to fit
    /// itself. `fittedToolCount` and `showsZoomSlider` do that job.
    public static let inspectorAutoCollapseWidth: CGFloat = 680

    /// Whether the docked inspector should auto-collapse at this window width.
    public static func shouldAutoCollapseInspector(windowWidth: CGFloat) -> Bool {
        windowWidth < inspectorAutoCollapseWidth
    }

    // MARK: The side pane is never clipped

    /// The narrowest the side pane is drawn, by the person's drag or by a
    /// small window. Measured, not guessed: on 2026-12-17, with the pane held
    /// at the old 220pt, an arrow's style grid and the Measure tool's section
    /// would not go below 258pt and a text layer's below 239.5pt, so the pane
    /// grew past its dock and off the window. Every control fits at this width.
    public static let sidePaneMinimumWidth: CGFloat = 260
    /// The widest the person can drag the pane.
    public static let sidePaneMaximumWidth: CGFloat = 480
    /// The hairline on the pane's leading edge that the person drags.
    public static let sidePaneHandleWidth: CGFloat = 1

    /// How narrow the column left of the pane can go before something in it
    /// is cut: nothing on a picture (the tool bar is an overlay and fits
    /// itself; the modelling view's does not, and gives its own room,
    /// `EditorState.modelerBarRoom`), and on a document with time the transport row under the
    /// picture, whose volume, buttons, times and 180pt scrubber measured 556pt
    /// at a 783pt window on 2026-12-17. A running window measures its own
    /// column and raises this when the times are longer.
    public static func columnFloor(documentHasTime: Bool) -> CGFloat {
        documentHasTime ? 560 : 0
    }

    /// How wide to draw the side pane, or nil when it folds away.
    ///
    /// The person's own width when the window has room; narrower, down to
    /// `sidePaneMinimumWidth`, when the column beside it cannot give way any
    /// further; folded when not even the minimum fits, or below
    /// `inspectorAutoCollapseWidth` as before. The pane and the column never
    /// add up to more than the window, so the pane is never drawn past its
    /// right edge. What the person stored is untouched: the window growing
    /// back draws their width again.
    public static func sidePaneWidth(windowWidth: CGFloat, preferred: CGFloat,
                                     columnFloor: CGFloat) -> CGFloat? {
        guard !shouldAutoCollapseInspector(windowWidth: windowWidth) else { return nil }
        let wanted = min(sidePaneMaximumWidth, max(sidePaneMinimumWidth, preferred))
        let room = (windowWidth - max(0, columnFloor) - sidePaneHandleWidth).rounded(.down)
        guard room >= sidePaneMinimumWidth else { return nil }
        return min(wanted, room)
    }

    /// The narrowest the editor window may be made: the general floor, or the
    /// column's own floor when that is wider. Below the room for the column
    /// AND the pane the pane folds away (`sidePaneWidth`), so the window only
    /// has to hold the column.
    public static func editorWindowFloor(columnFloor: CGFloat) -> CGFloat {
        max(minWindowWidth, columnFloor.rounded(.up))
    }
}
