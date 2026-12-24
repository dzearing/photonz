import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// The painted scene lives in `PaintedCapture.swift`, shared with the alignment
/// scan tests, which read the same pixels.
private typealias Capture = PaintedCapture

/// Whether a detected rect is the element these scenes painted. What these tests
/// are for is WHICH element gets picked — the button rather than a letter inside
/// it, the switch rather than its knob, the row rather than its card — so they
/// allow a few pixels: a 2 px painted border has two flanks and the gradient peak
/// can name either. The exact numbers a person reads are pinned separately,
/// against a real screenshot, in `ElementDetectionFixtureTests`.
private func expectRect(_ rect: CGRect?, _ expected: CGRect, slack: CGFloat = 3,
                        sourceLocation: SourceLocation = #_sourceLocation) {
    guard let rect else {
        Issue.record("expected \(expected), got nothing", sourceLocation: sourceLocation)
        return
    }
    let matches = abs(rect.minX - expected.minX) <= slack
        && abs(rect.minY - expected.minY) <= slack
        && abs(rect.width - expected.width) <= slack * 2
        && abs(rect.height - expected.height) <= slack * 2
    if !matches {
        Issue.record("expected \(expected), got \(rect)", sourceLocation: sourceLocation)
    }
}

// MARK: Timing without the machine's mood in it
//
// Budgets fail when the runner is busy: a build or the rest of the (parallel)
// suite takes the core away, and on Apple silicon the scheduler then parks the
// test thread on an efficiency core, where the very same code runs close to
// twice as slow with nobody stealing time from it. On top of that, what six
// hundred suites running at once really take away is the allocator, and time
// spent there IS charged to the thread, so not even the thread's own CPU clock
// makes an absolute number honest. No absolute budget can tell any of that from
// extra work, and the one that used to live here went red three times in two
// days saying it could.
//
// So NOTHING below is an absolute number. Every timing check is a ratio,
// measured on this thread's CPU clock against a second piece of work taken back
// to back with it inside every round: the checks that mean "this many probes"
// divide by those probes, and the one that has no probes of its own divides by
// `CPUYardstick`, which is not this app's code at all. Whatever a round is
// competing with slows both halves and cancels out; a real regression (more
// probes, a scan back over whole rows) slows only the subject, so the readings
// still move with it. Spreads are printed so a flake, if one ever gets through,
// can be told from a regression.

private func threadCPUNow() -> Duration {
    var ts = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &ts)
    return .seconds(ts.tv_sec) + .nanoseconds(ts.tv_nsec)
}

private func ms(_ d: Duration?) -> String {
    String(format: "%.1f", (d ?? .zero) / .milliseconds(1))
}

/// How much more `body` costs than `reference`, over `rounds` rounds with the
/// two interleaved so they share whatever core and cache the round happened to
/// get, answered from the typical round. `called` names the reference in the
/// printout.
private func costRatio(of name: String, rounds: Int, called: String = "probes'",
                       _ body: () -> Void, to reference: () -> Void) -> Double {
    reference()
    body()
    var measured: [Duration] = []
    var baseline: [Duration] = []
    for _ in 0..<rounds {
        var start = threadCPUNow()
        reference()
        baseline.append(threadCPUNow() - start)
        start = threadCPUNow()
        body()
        measured.append(threadCPUNow() - start)
    }
    let best = measured.min() ?? .zero
    let referenceCost = baseline.min() ?? .zero
    // The TYPICAL round's ratio, subject over reference within the round.
    //
    // Neither end of the spread will do here, and both were tried on 2026-09-17
    // against a full suite with eight spin loops on top. The best subject
    // reading over the best reference reading drifts UP under load, because
    // whichever half is shorter fits into a quiet gap more often and so comes
    // back cleaner. The best single round's ratio drifts DOWN, because with
    // twenty rounds to choose from one of them is bound to have caught the
    // reference slow and the subject fast: that read 0.35 on a guard of 1.3,
    // loose enough to wave a real regression through. The middle of the pairs
    // has no such luck in it and held steady both ways.
    let paired = zip(measured, baseline).filter { $0.1 > .zero }
        .map { $0.0 / $0.1 }.sorted()
    let ratio = paired.isEmpty ? .infinity : paired[paired.count / 2]
    print("[perf] \(name) over \(rounds) rounds: fastest \(ms(best)) ms against its \(called) "
          + "\(ms(referenceCost)) ms, ratio \(String(format: "%.2f", ratio)) in a typical round "
          + "(slowest \(ms(measured.max())) ms and \(ms(baseline.max())) ms)")
    return ratio
}

@Suite("ElementBounds hover detection")
struct ElementBoundsTests {

    // MARK: The pick

    @Test func findsTheBoxAroundTheProbe() {
        var c = Capture(w: 400, h: 300)
        let button = CGRect(x: 60, y: 50, width: 140, height: 70)
        c.box(button, border: 90)
        expectRect(ElementBounds.detect(at: CGPoint(x: 130, y: 80), in: c.map, luma: c.luma),
                   button)
    }

    @Test func aProbeOverTextStillReadsTheButton() {
        // The exact failure the audit of 2026-08-23 measured: glyph strokes
        // inside a button won the nearest-edge walk, so the readout was a sliver
        // of a letter — or, when the walks disagreed, nothing at all.
        // The label is centered, as a button's is: a line of text a control
        // hugs and centers belongs to the control. (A left-aligned label in a
        // wide row is its own element; see `ElementBoundsTextRungTests`.)
        var c = Capture(w: 400, h: 300)
        let button = CGRect(x: 60, y: 50, width: 200, height: 60)
        c.box(button, border: 90)
        c.text(x: 130, y: 72, glyphs: 8)
        expectRect(ElementBounds.detect(at: CGPoint(x: 135, y: 80), in: c.map, luma: c.luma),
                   button)
        // And the pick does not change as the pointer crosses the letters.
        expectRect(ElementBounds.detect(at: CGPoint(x: 170, y: 80), in: c.map, luma: c.luma),
                   button)
    }

    @Test func aRowWithNoSidesReadsAsWideAsItsDivider() {
        // A settings row has no left or right border at all: its width is only
        // knowable from how far the hairline under it runs, which is the whole
        // reason detection reads pixels. The card around it is 30 px wider.
        var c = Capture(w: 700, h: 400)
        c.box(CGRect(x: 40, y: 40, width: 620, height: 264), border: 200, width: 1)
        c.rule(y: 128, x0: 70, x1: 630, tone: 220)
        c.rule(y: 216, x0: 70, x1: 630, tone: 220)
        expectRect(ElementBounds.detect(at: CGPoint(x: 350, y: 170), in: c.map, luma: c.luma),
                   CGRect(x: 70, y: 128, width: 560, height: 88))
    }

    @Test func aSwitchReadsTheSwitchNotTheKnobUnderThePointer() {
        // A knob sits inside a switch, and the middle of the switch lands on it.
        // The knob is a real element; nobody pointing at the middle of a switch
        // means the knob.
        var c = Capture(w: 300, h: 200)
        let track = CGRect(x: 100, y: 88, width: 84, height: 48)
        c.fill(track, 120)
        c.fill(CGRect(x: 140, y: 92, width: 40, height: 40), 250) // knob, right-hand end
        expectRect(ElementBounds.detect(at: CGPoint(x: 142, y: 112), in: c.map, luma: c.luma),
                   track)
    }

    @Test func flatRegionShowsNothing() {
        let c = Capture(w: 400, h: 300)
        #expect(ElementBounds.detect(at: CGPoint(x: 200, y: 150), in: c.map, luma: c.luma) == nil)
    }

    @Test func aBoxMissingASideIsStillReadableFromItsRuns() {
        // Two rules and no vertical borders anywhere: the pair still describes a
        // band, and its width is the stretch they share.
        var c = Capture(w: 400, h: 300)
        c.rule(y: 80, x0: 50, x1: 350, tone: 90)
        c.rule(y: 160, x0: 50, x1: 350, tone: 90)
        expectRect(ElementBounds.detect(at: CGPoint(x: 200, y: 120), in: c.map, luma: c.luma),
                   CGRect(x: 50, y: 80, width: 300, height: 80))
    }

    @Test func sidesBeyondMaxRadiusDoNotCount() {
        var c = Capture(w: 1200, h: 400)
        c.box(CGRect(x: 10, y: 40, width: 1090, height: 300), border: 90)
        let probe = CGPoint(x: 550, y: 190)
        #expect(ElementBounds.detect(at: probe, in: c.map, luma: c.luma) != nil)
        #expect(ElementBounds.detect(at: probe, in: c.map, luma: c.luma, maxRadius: 100) == nil)
    }

    @Test func anElementSmallerThanTheFloorIsNotOffered() {
        // The band between a word's cap height and its baseline looks exactly
        // like a wide, short box. Nothing that small is something anyone means
        // to measure.
        // (The line of text itself is read by `TextLineBounds`, which has its
        // own floor and its own reasons to stay quiet; a centered label in a
        // button is the button's, so nothing under the floor is offered here.)
        var c = Capture(w: 400, h: 300)
        c.box(CGRect(x: 60, y: 50, width: 200, height: 60), border: 90)
        c.text(x: 130, y: 72, glyphs: 8)
        let ladder = ElementBounds.candidates(at: CGPoint(x: 135, y: 80),
                                              in: c.map, luma: c.luma)
        #expect(ladder.allSatisfy { $0.height >= ElementBounds.defaultMinElement })
    }

    @Test func emptyMapMissesQuietly() {
        #expect(ElementBounds.detect(at: CGPoint(x: 50, y: 50), in: .empty, luma: .empty) == nil)
    }

    @Test func anUnanalyzedImageMissesQuietly() {
        // The edge map and the brightness field come from one pass, so a map
        // without pixels only happens before analysis lands. Quiet, not wrong.
        var c = Capture(w: 400, h: 300)
        c.box(CGRect(x: 60, y: 50, width: 140, height: 70), border: 90)
        #expect(ElementBounds.detect(at: CGPoint(x: 130, y: 80), in: c.map, luma: .empty) == nil)
    }

    @Test func detectionStaysWellInsideTheMouseMoveBudget() {
        // Spec budget: under 1 ms per mouse move on a 12-megapixel document.
        // Tests build unoptimized, so this is asserted with generous slack; the
        // real measurement lives in the render-side fixture test, which pins the
        // cost against the edge-map query it rides on.
        //
        // Unlike its two neighbours this call has no probes of its own to be
        // measured against, so the thing it divides by is `CPUYardstick`: a
        // fixed piece of work that is none of this app's code, taken back to
        // back with the pick inside every round. The number below is therefore
        // what a pick would have cost on the calibration machine, whatever this
        // machine is and however busy it is. An absolute budget here read
        // 28.1 ms on a full suite and 4.9 ms alone seconds later, both on the
        // thread's own CPU clock, which is why there is a ruler.
        var c = Capture(w: 2000, h: 1500)
        c.box(CGRect(x: 900, y: 700, width: 400, height: 200), border: 90)
        let map = c.map
        let luma = c.luma
        var i = 0
        let ratio = costRatio(of: "detect", rounds: 20, called: "ruler's") {
            // Fifty picks a round: one is a fiftieth of the ruler, too quick
            // to time on its own.
            for _ in 0..<50 {
                _ = ElementBounds.detect(at: CGPoint(x: 1000 + i % 50, y: 800), in: map, luma: luma)
                i += 1
            }
        } to: {
            CPUYardstick.round()
        }
        let perCallMS = ratio * CPUYardstick.baselineMS / 50
        print("[perf] a hover pick: \(perCallMS) ms")
        // The budget can be a real one, because the ruler divides a busy
        // machine out: a pick that costs two and a half times what it does
        // today has regressed. Scanning whole rows again would read a hundred
        // times it.
        if PerfGate.isOn {
            #expect(perCallMS < 0.08,
                    "a hover pick cost \(perCallMS) ms of the calibration machine's time, \(ratio) times the ruler")
        }
    }

    // MARK: The neighbours (what a readout has to steer around)

    /// Three settings rows stacked in a card. Measuring the middle row, the
    /// rows touching it above and below are what a readout must not park on.
    @Test func neighborsFindTheRowsTouchingTheOneMeasured() {
        var c = Capture(w: 700, h: 400)
        c.box(CGRect(x: 40, y: 40, width: 620, height: 264), border: 200, width: 1)
        c.rule(y: 128, x0: 70, x1: 630, tone: 220)
        c.rule(y: 216, x0: 70, x1: 630, tone: 220)
        let middle = CGRect(x: 70, y: 128, width: 560, height: 88)
        let found = ElementBounds.neighbors(of: middle, in: c.map, luma: c.luma)
        #expect(found.contains { abs($0.minY - 216) <= 4 }, "no row below in \(found)")
        #expect(found.contains { abs($0.maxY - 128) <= 4 }, "no row above in \(found)")
    }

    /// The card AROUND the row is not a neighbour: a readout cannot steer out
    /// of a box it is standing inside, and treating it as one would only push
    /// the number somewhere arbitrary.
    @Test func neighborsIgnoreTheContainerTheElementSitsIn() {
        var c = Capture(w: 700, h: 400)
        c.box(CGRect(x: 40, y: 40, width: 620, height: 264), border: 200, width: 1)
        c.rule(y: 128, x0: 70, x1: 630, tone: 220)
        c.rule(y: 216, x0: 70, x1: 630, tone: 220)
        let middle = CGRect(x: 70, y: 128, width: 560, height: 88)
        let found = ElementBounds.neighbors(of: middle, in: c.map, luma: c.luma)
        #expect(found.allSatisfy { !$0.contains(middle) }, "a container came back: \(found)")
    }

    @Test func neighborsOfSomethingAloneInTheOpenAreEmpty() {
        var c = Capture(w: 400, h: 300)
        let button = CGRect(x: 60, y: 50, width: 140, height: 70)
        c.box(button, border: 90)
        #expect(ElementBounds.neighbors(of: button, in: c.map, luma: c.luma).isEmpty)
    }

    /// Neighbours are read while the pointer moves, so they ride the same
    /// budget the pick does: eight probes, and only when the pick changes.
    @Test func readingTheNeighboursStaysInsideTheMouseMoveBudget() {
        var c = Capture(w: 2000, h: 1500)
        c.box(CGRect(x: 900, y: 700, width: 400, height: 200), border: 90)
        c.box(CGRect(x: 900, y: 900, width: 400, height: 200), border: 90)
        let map = c.map
        let luma = c.luma
        let element = CGRect(x: 900, y: 700, width: 400, height: 200)
        let reaches = [ElementBounds.neighborProbeReach, 90]
        // The eight picks the call is allowed to make: one past the middle of
        // each side, at each reach.
        let probes = reaches.map { CGFloat($0) }.flatMap { r in
            [CGPoint(x: element.midX, y: element.minY - r), CGPoint(x: element.midX, y: element.maxY + r),
             CGPoint(x: element.minX - r, y: element.midY), CGPoint(x: element.maxX + r, y: element.midY)]
        }
        // About 30 ms unoptimized for eight probes on a 3-megapixel scene, and
        // only when the pick changes (the canvas keeps the last answer), so a
        // release build stays well under a mouse move. What the budget guards
        // is the probe count: the call may cost its eight picks and the little
        // it takes to sort them, and no more.
        let ratio = costRatio(of: "neighbours", rounds: 20) {
            _ = ElementBounds.neighbors(of: element, in: map, luma: luma, reaches: reaches)
        } to: {
            for probe in probes { _ = ElementBounds.detect(at: probe, in: map, luma: luma) }
        }
        if PerfGate.isOn {
            #expect(ratio < 1.3, "reading the neighbours cost \(ratio) times its eight probes")
        }
    }

    @Test func neighborsOfAnUnanalyzedImageAreEmpty() {
        #expect(ElementBounds.neighbors(of: CGRect(x: 10, y: 10, width: 40, height: 40),
                                        in: .empty, luma: .empty).isEmpty)
    }

    // MARK: The ladder ([ and ] grow and shrink the pick)

    @Test func candidatesGrowOutwardFromTheInnermost() {
        var c = Capture(w: 600, h: 500)
        let card = CGRect(x: 20, y: 20, width: 540, height: 440)
        let button = CGRect(x: 120, y: 120, width: 200, height: 100)
        c.box(card, border: 180, width: 1)
        c.box(button, border: 90)
        let list = ElementBounds.candidates(at: CGPoint(x: 200, y: 170), in: c.map, luma: c.luma)
        expectRect(list.first, button)
        #expect(list.contains { abs($0.width - card.width) <= 3 && abs($0.height - card.height) <= 3 })
        // Strictly nested, innermost first: that is what makes it a ladder.
        for (inner, outer) in zip(list, list.dropFirst()) {
            #expect(outer.insetBy(dx: -1, dy: -1).contains(inner))
        }
    }

    @Test func detectIsTheFirstCandidate() {
        var c = Capture(w: 600, h: 500)
        c.box(CGRect(x: 20, y: 20, width: 540, height: 440), border: 180, width: 1)
        c.box(CGRect(x: 120, y: 120, width: 200, height: 100), border: 90)
        let probe = CGPoint(x: 200, y: 170)
        #expect(ElementBounds.detect(at: probe, in: c.map, luma: c.luma)
                == ElementBounds.candidates(at: probe, in: c.map, luma: c.luma).first)
    }

    @Test func flatBackgroundOffersNoCandidates() {
        let c = Capture(w: 400, h: 300)
        #expect(ElementBounds.candidates(at: CGPoint(x: 200, y: 150),
                                         in: c.map, luma: c.luma).isEmpty)
    }

    @Test func candidateListStaysShort() {
        var c = Capture(w: 900, h: 900)
        for i in 0..<12 {
            let inset = CGFloat(i) * 30
            c.box(CGRect(x: 20 + inset, y: 20 + inset,
                         width: 860 - inset * 2, height: 860 - inset * 2),
                  border: UInt8(60 + i * 12), inside: 250, width: 2)
        }
        let list = ElementBounds.candidates(at: CGPoint(x: 450, y: 450), in: c.map, luma: c.luma)
        #expect(!list.isEmpty)
        #expect(list.count <= ElementBounds.candidateLimit)
    }
}

@Suite("ElementBounds gap mode")
struct ElementGapTests {

    @Test func gapReadsTheShorterSpanThroughTheClick() {
        // Two buttons side by side inside a tall card: clicking between them
        // must measure the 40 px horizontal gap, not the card's height.
        var s = PaintedCapture(w: 600, h: 500)
        s.box(CGRect(x: 20, y: 20, width: 560, height: 440), border: 120)
        s.box(CGRect(x: 100, y: 150, width: 120, height: 60), border: 120)
        s.box(CGRect(x: 260, y: 150, width: 120, height: 60), border: 120)
        let gap = ElementBounds.gap(at: CGPoint(x: 240, y: 180), luma: s.luma)
        #expect(gap?.axis == .horizontal)
        #expect(gap?.length == 40)
        #expect(gap?.start == CGPoint(x: 220, y: 180))
        #expect(gap?.end == CGPoint(x: 260, y: 180))
    }

    @Test func gapReadsAVerticalStackToo() {
        var s = PaintedCapture(w: 600, h: 500)
        s.box(CGRect(x: 20, y: 20, width: 560, height: 440), border: 120)
        s.box(CGRect(x: 100, y: 100, width: 400, height: 60), border: 120)
        s.box(CGRect(x: 100, y: 184, width: 400, height: 60), border: 120)
        let gap = ElementBounds.gap(at: CGPoint(x: 300, y: 172), luma: s.luma)
        #expect(gap?.axis == .vertical)
        #expect(gap?.length == 24)
        #expect(gap?.start == CGPoint(x: 300, y: 160))
        #expect(gap?.end == CGPoint(x: 300, y: 184))
    }

    @Test func gapOnFlatBackgroundIsAQuietMiss() {
        let s = PaintedCapture(w: 400, h: 300)
        #expect(ElementBounds.gap(at: CGPoint(x: 200, y: 150), luma: s.luma) == nil)
    }

    /// A box the app DREW is not in the picture at all, so a gap that only ever
    /// read pixels could not measure the space between two rectangles somebody
    /// made a moment ago — the most ordinary gap there is on a canvas you are
    /// building UI on.
    @Test func gapBetweenTwoDrawnBoxesNeedsNoPictureAtAll() {
        let left = CGRect(x: 200, y: 240, width: 180, height: 180)
        let right = CGRect(x: 460, y: 240, width: 180, height: 180)
        let gap = ElementBounds.gap(at: CGPoint(x: 420, y: 330), luma: .empty,
                                    drawn: [left, right])
        #expect(gap?.axis == .horizontal)
        #expect(gap?.length == 80)
        #expect(gap?.start == CGPoint(x: 380, y: 330))
        #expect(gap?.end == CGPoint(x: 460, y: 330))
    }

    @Test func gapReadsADrawnStackTheSameWay() {
        let top = CGRect(x: 100, y: 100, width: 400, height: 60)
        let bottom = CGRect(x: 100, y: 184, width: 400, height: 60)
        let gap = ElementBounds.gap(at: CGPoint(x: 300, y: 172), luma: .empty,
                                    drawn: [top, bottom])
        #expect(gap?.axis == .vertical)
        #expect(gap?.length == 24)
        #expect(gap?.start == CGPoint(x: 300, y: 160))
        #expect(gap?.end == CGPoint(x: 300, y: 184))
    }

    @Test func aDrawnBoxNowhereNearThePointerIsNotAGap() {
        // Both boxes sit well above the probe, and the probe is in the channel
        // between them, so neither box has an edge running through it.
        let left = CGRect(x: 200, y: 40, width: 180, height: 100)
        let right = CGRect(x: 460, y: 40, width: 180, height: 100)
        #expect(ElementBounds.gap(at: CGPoint(x: 420, y: 500), luma: .empty,
                                  drawn: [left, right]) == nil)
    }

    @Test func aDrawnBoxStandsInForAnElementTheresNoPictureOf() {
        // The same two-buttons-in-a-card scene as above, except the right-hand
        // button was drawn rather than photographed: the reading is identical.
        var s = PaintedCapture(w: 600, h: 500)
        s.box(CGRect(x: 20, y: 20, width: 560, height: 440), border: 120)
        s.box(CGRect(x: 100, y: 150, width: 120, height: 60), border: 120)
        let gap = ElementBounds.gap(at: CGPoint(x: 240, y: 180), luma: s.luma,
                                    drawn: [CGRect(x: 260, y: 150, width: 120, height: 60)])
        #expect(gap?.axis == .horizontal)
        #expect(gap?.length == 40)
        #expect(gap?.start == CGPoint(x: 220, y: 180))
        #expect(gap?.end == CGPoint(x: 260, y: 180))
    }

    @Test func aHighlightBoxDrawnAroundThingsDoesNotSwallowTheGapInsideIt() {
        // Whichever boundary is NEARER wins, so a box drawn around a whole row
        // never takes the place of the two buttons inside it.
        var s = PaintedCapture(w: 600, h: 500)
        s.box(CGRect(x: 20, y: 20, width: 560, height: 440), border: 120)
        s.box(CGRect(x: 100, y: 150, width: 120, height: 60), border: 120)
        s.box(CGRect(x: 260, y: 150, width: 120, height: 60), border: 120)
        let gap = ElementBounds.gap(at: CGPoint(x: 240, y: 180), luma: s.luma,
                                    drawn: [CGRect(x: 60, y: 100, width: 460, height: 200)])
        #expect(gap?.axis == .horizontal)
        #expect(gap?.length == 40)
        #expect(gap?.start == CGPoint(x: 220, y: 180))
        #expect(gap?.end == CGPoint(x: 260, y: 180))
    }

    /// The budget is 30 ms per mouse move on the biggest capture this is
    /// pointed at, a 3456 x 2234 retina screen, in the shipping (optimized)
    /// build: measured on 2026-10-13 at 4.7 ms worst and 1.8 ms typical over
    /// eighty pointer spots on this very scene, and under 1 ms on the user's own
    /// capture of a display heading. Tests build unoptimized, so what is pinned
    /// here is the cost against `CPUYardstick`, the way the pick's budget is.
    /// The scene is the worst case for the walks: twelve lines of heavy
    /// letters, every reading inside a band between two of them.
    @Test func aGapReadingStaysInsideTheMouseMoveBudget() {
        let w = 3456, h = 2234
        var pixels = [UInt8](repeating: 18, count: w * h)
        for line in 0..<12 {
            let top = 40 + line * 180
            for glyph in 0..<120 {
                let left = 30 + glyph * 28
                for row in top..<min(h, top + 110) {
                    for col in left..<min(w, left + 18) { pixels[row * w + col] = 240 }
                }
            }
        }
        let luma = LumaField(width: w, height: h, samples: pixels)
        var i = 0
        let ratio = costRatio(of: "gap", rounds: 12, called: "ruler's") {
            let point = CGPoint(x: 200 + (i * 283) % 3000, y: 160 + (i * 7) % 50 + (i % 11) * 180)
            let gap = ElementBounds.gap(at: point, luma: luma, textGap: 16)
            #expect(gap?.axis == .vertical && gap?.length == 70, "\(point): \(String(describing: gap))")
            i += 1
        } to: {
            CPUYardstick.round()
        }
        let perCallMS = ratio * CPUYardstick.baselineMS
        // Reads about 1.2 ms (2026-12-24; 225 compiled unoptimised). These
        // walks are memory bound and the ruler is not, so a full suite beside
        // them moves the two apart by up to half. A reading that costs well
        // over twice what it does under load has regressed.
        if PerfGate.isOn {
            #expect(perCallMS < 4,
                    "a gap reading cost \(perCallMS) ms of the calibration machine's time, \(ratio) times the ruler")
        }
    }

    @Test func gapNeedsOnlyTheAxisItMeasures() {
        // Two stacked cards with nothing to their left or right: the space
        // between them has a top and a bottom and no sides at all. Refusing to
        // measure it would fail the most ordinary gap there is.
        var s = PaintedCapture(w: 600, h: 500)
        s.fill(CGRect(x: 0, y: 100, width: 600, height: 100), 200)
        s.fill(CGRect(x: 0, y: 240, width: 600, height: 100), 200)
        let gap = ElementBounds.gap(at: CGPoint(x: 300, y: 220), luma: s.luma)
        #expect(gap?.axis == .vertical)
        #expect(gap?.length == 40)
    }
}

/// What a hand-drawn caliper is ABOUT: the elements its two feet landed on.
/// A foot carries only a point, so the element is read back off the picture at
/// placement time, and the readout planner is told to stay off it the way it
/// already stays off the element Size mode measured.
@Suite("ElementBounds subjects of a caliper")
struct ElementBoundsSubjectTests {

    private func subjects(_ c: Capture, from start: CGPoint, to end: CGPoint,
                          mode: MeasureMode) -> [CGRect] {
        ElementBounds.subjects(from: start, to: end, mode: mode, in: c.map, luma: c.luma)
    }

    @Test func aCaliperBetweenTwoButtonsKnowsBothButtons() {
        var c = Capture(w: 500, h: 200)
        let left = CGRect(x: 60, y: 50, width: 140, height: 70)
        let right = CGRect(x: 260, y: 50, width: 140, height: 70)
        c.box(left, border: 90)
        c.box(right, border: 90)
        let found = subjects(c, from: CGPoint(x: 200, y: 85), to: CGPoint(x: 260, y: 85),
                             mode: .horizontal)
        #expect(found.count == 2, "\(found)")
        expectRect(found.first { $0.midX < 230 }, left)
        expectRect(found.first { $0.midX > 230 }, right)
    }

    @Test func aCaliperBetweenTwoStackedCardsKnowsBothCards() {
        var c = Capture(w: 600, h: 400)
        let top = CGRect(x: 100, y: 100, width: 400, height: 60)
        let bottom = CGRect(x: 100, y: 184, width: 400, height: 60)
        c.box(top, border: 90)
        c.box(bottom, border: 90)
        // Feet the way a foot drag lands them: on the clean background hugging
        // each element, a pixel or two off the painted edge.
        let found = subjects(c, from: CGPoint(x: 300, y: 161), to: CGPoint(x: 300, y: 183),
                             mode: .vertical)
        expectRect(found.first { $0.maxY <= 170 }, top)
        expectRect(found.first { $0.minY >= 170 }, bottom)
        // Two bordered cards also bound the strip of whitespace between them,
        // which reads as a band of its own. That band is the gap being
        // measured, so it is a fine thing for the number to stay off, but it
        // is the only other thing that may come back.
        let extra = found.filter { $0.maxY > 170 && $0.minY < 170 }
        #expect(found.count - extra.count == 2, "\(found)")
        #expect(extra.allSatisfy { $0.minY >= 155 && $0.maxY <= 190 }, "\(extra)")
    }

    @Test func theSameGapReadsTheSameSubjectsFromEitherDirection() {
        var c = Capture(w: 500, h: 200)
        c.box(CGRect(x: 60, y: 50, width: 140, height: 70), border: 90)
        c.box(CGRect(x: 260, y: 50, width: 140, height: 70), border: 90)
        let forward = subjects(c, from: CGPoint(x: 200, y: 85), to: CGPoint(x: 260, y: 85),
                               mode: .horizontal)
        let backward = subjects(c, from: CGPoint(x: 260, y: 85), to: CGPoint(x: 200, y: 85),
                                mode: .horizontal)
        #expect(Set(forward.map { "\($0)" }) == Set(backward.map { "\($0)" }))
    }

    /// Measuring one element edge to edge by hand is Size mode drawn slowly, and
    /// it gets the same subject: that element, once.
    @Test func anElementMeasuredEdgeToEdgeIsItsOwnSubjectOnce() {
        var c = Capture(w: 400, h: 300)
        let button = CGRect(x: 60, y: 50, width: 140, height: 70)
        c.box(button, border: 90)
        let found = subjects(c, from: CGPoint(x: 60, y: 85), to: CGPoint(x: 200, y: 85),
                             mode: .horizontal)
        #expect(found.count == 1, "\(found)")
        expectRect(found.first, button)
    }

    /// A caliper from a card's edge to a button inside it runs INSIDE the card.
    /// The number cannot steer out of a box it is standing in, so the card is
    /// not a subject; the button is.
    @Test func aContainerTheCaliperRunsInsideIsNotASubject() {
        var c = Capture(w: 600, h: 500)
        let card = CGRect(x: 20, y: 20, width: 540, height: 440)
        let button = CGRect(x: 120, y: 120, width: 200, height: 100)
        c.box(card, border: 180, width: 1)
        c.box(button, border: 90)
        let found = subjects(c, from: CGPoint(x: 20, y: 170), to: CGPoint(x: 120, y: 170),
                             mode: .horizontal)
        #expect(found.count == 1, "\(found)")
        expectRect(found.first, button)
    }

    @Test func aFootOnOpenBackgroundContributesNothing() {
        var c = Capture(w: 500, h: 200)
        let button = CGRect(x: 60, y: 50, width: 140, height: 70)
        c.box(button, border: 90)
        #expect(subjects(c, from: CGPoint(x: 300, y: 85), to: CGPoint(x: 400, y: 85),
                         mode: .horizontal).isEmpty)
        let half = subjects(c, from: CGPoint(x: 200, y: 85), to: CGPoint(x: 400, y: 85),
                            mode: .horizontal)
        #expect(half.count == 1, "\(half)")
        expectRect(half.first, button)
    }

    /// A foot dropped in the MIDDLE of a button did not snap to its edge, so
    /// the button is not what the caliper is describing.
    @Test func aFootInsideAnElementIsNotOnItsEdge() {
        var c = Capture(w: 500, h: 200)
        c.box(CGRect(x: 60, y: 50, width: 140, height: 70), border: 90)
        #expect(subjects(c, from: CGPoint(x: 130, y: 85), to: CGPoint(x: 400, y: 85),
                         mode: .horizontal).isEmpty)
    }

    /// The measuring line runs beside the element, not through it: nothing to
    /// stand on, nothing read.
    @Test func aLineDrawnPastAnElementDoesNotReadIt() {
        var c = Capture(w: 500, h: 300)
        c.box(CGRect(x: 60, y: 50, width: 140, height: 70), border: 90)
        #expect(subjects(c, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 300, y: 200),
                         mode: .horizontal).isEmpty)
    }

    @Test func subjectsOfAnUnanalyzedImageAreEmpty() {
        #expect(ElementBounds.subjects(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 90, y: 10),
                                       mode: .horizontal, in: .empty, luma: .empty).isEmpty)
    }

    /// Two probes per foot, once per placement: nothing here runs per mouse
    /// move, but it still has to be cheap enough to never be felt on a click.
    @Test func readingTheSubjectsCostsFourProbes() {
        var c = Capture(w: 2000, h: 1500)
        c.box(CGRect(x: 900, y: 700, width: 400, height: 200), border: 90)
        c.box(CGRect(x: 900, y: 1000, width: 400, height: 200), border: 90)
        let map = c.map
        let luma = c.luma
        let feet = [CGPoint(x: 1100, y: 900), CGPoint(x: 1100, y: 1000)]
        let reach = CGFloat(ElementBounds.neighborProbeReach)
        // The four picks the call is allowed to make: one just past each foot,
        // on each side, along the measuring axis.
        let probes = feet.flatMap { [CGPoint(x: $0.x, y: $0.y - reach), CGPoint(x: $0.x, y: $0.y + reach)] }
        let ratio = costRatio(of: "subjects", rounds: 20) {
            _ = ElementBounds.subjects(from: feet[0], to: feet[1], mode: .vertical, in: map, luma: luma)
        } to: {
            for probe in probes { _ = ElementBounds.detect(at: probe, in: map, luma: luma) }
        }
        if PerfGate.isOn {
            #expect(ratio < 1.3, "reading the subjects cost \(ratio) times its four probes")
        }
    }
}
