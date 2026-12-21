import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Which keys a lane draws, and what a press on a crowded one takes
/// (`KeyCrowd.swift`).
@Suite("Key crowd")
struct KeyCrowdTests {

    private func crowd(_ xs: [CGFloat], across: ClosedRange<CGFloat> = 0...1000,
                       always: Set<Int> = [], picked: Set<Int> = []) -> KeyCrowd {
        KeyCrowd(points: xs.map { CGPoint(x: $0, y: 9) }, across: across, always: always, picked: picked)
    }

    @Test("Only the keys on screen are drawn, with a diamond's half width either side")
    func onScreen() {
        #expect(crowd([-300, -8, -5, 0, 500, 1000, 1006, 1008, 4000]).drawn == [2, 3, 4, 5, 6])
        #expect(crowd([]).drawn.isEmpty)
        #expect(crowd([-300, 4000]).drawn.isEmpty)
    }

    @Test("Keys closer than a point apart draw as one, and a point apart as two")
    func thinned() {
        #expect(crowd([10, 10.3, 10.9, 11, 11.5, 12]).drawn == [0, 3, 5])
        // At different heights on a graph they are two marks.
        let graph = KeyCrowd(points: [CGPoint(x: 10, y: 4), CGPoint(x: 10.2, y: 40)], across: 0...1000)
        #expect(graph.drawn == [0, 1])
    }

    @Test("A picked key speaks for the ones it draws with")
    func pickedWins() {
        #expect(crowd([10, 10.3, 10.6, 20], picked: [1]).drawn == [1, 3])
    }

    @Test("A key in the hand is drawn wherever it has gone")
    func always() {
        #expect(crowd([-300, 10, 20], always: [0]).drawn == [0, 1, 2])
        #expect(crowd([10, 10.3, 20], always: [1]).drawn == [1, 2])
    }

    @Test("Which keys stand for a crowd does not change as the lane scrolls")
    func steady() {
        let xs = (0..<4000).map { CGFloat($0) * 0.37 }
        let here = Set(crowd(xs, across: 0...500).drawn)
        let there = Set(crowd(xs.map { $0 - 100 }, across: 0...500).drawn)
        let both = Set(xs.indices.filter { xs[$0] > 110 && xs[$0] < 490 })
        #expect(here.intersection(both) == there.intersection(both))
    }

    @Test("Keys out of order, as a drag leaves them, are still read left to right")
    func unsorted() {
        let made = crowd([50, 10, 30, 10.2])
        #expect(Set(made.drawn) == [0, 1, 2])
        #expect(made.nearest(to: CGPoint(x: 31, y: 9)) == 2)
    }

    @Test("A lane is crowded past the keys a hand can tell apart, counted as drawn")
    func crowded() {
        let few = (0..<KeyCrowd.liveLimit).map { CGFloat($0) * 20 }
        #expect(!crowd(few).isCrowded)
        #expect(crowd(few + [990]).isCrowded)
        // Hundreds off screen do not make it one.
        #expect(!crowd(few + (0..<900).map { 2000 + CGFloat($0) * 5 }).isCrowded)
    }

    @Test("Keys that overlap are packed, and one on its own is not")
    func packed() {
        let made = crowd([10, 14, 18, 40, 60, 66])
        #expect([0, 1, 2, 3, 4, 5].filter(made.isPacked) == [0, 1, 2, 4, 5])
    }

    @Test("A press takes the nearest key within reach, one the crowd hid included")
    func nearest() {
        let made = crowd([10, 10.4, 40, 900])
        #expect(made.nearest(to: CGPoint(x: 10.5, y: 9)) == 1)
        #expect(made.nearest(to: CGPoint(x: 36, y: 12)) == 2)
        #expect(made.nearest(to: CGPoint(x: 25, y: 9)) == nil)
        #expect(made.nearest(to: CGPoint(x: 40, y: 30)) == nil)
    }

    @Test("What takes a press is the runs the diamonds cover, not the gaps between")
    func runs() {
        #expect(crowd([10, 15, 40]).runs(halfWidth: 6) == [4...21, 34...46])
        #expect(crowd([]).runs(halfWidth: 6).isEmpty)
    }
}
