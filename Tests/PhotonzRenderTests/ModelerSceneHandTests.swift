import CoreGraphics
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// A move of the camera is put into the scene off the main thread, which
/// otherwise waited for the frame being drawn, up to a whole refresh, at every
/// move.
@Suite("Modelling view: a camera's moves are handed to the scene")
struct ModelerSceneHandTests {
    /// What was done, in order, from any thread.
    final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [Int] = []
        func add(_ n: Int) { lock.withLock { kept.append(n) } }
        var all: [Int] { lock.withLock { kept } }
    }

    @Test("Whoever hands over a change does not wait for it, and settling does")
    func waiting() {
        let hand = ModelerSceneHand(), tally = Tally(), gate = DispatchSemaphore(value: 0)
        hand.change { gate.wait(); tally.add(1) }
        #expect(tally.all.isEmpty)
        gate.signal()
        hand.settle()
        #expect(tally.all == [1])
    }

    @Test("Of changes that pile up only the newest is made, after the one under way")
    func newest() {
        let hand = ModelerSceneHand(), tally = Tally(), begun = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0)
        hand.change { begun.signal(); gate.wait(); tally.add(1) }
        begun.wait()
        for n in 2...40 { hand.change { tally.add(n) } }
        gate.signal()
        hand.settle()
        #expect(tally.all == [1, 40])
        hand.change { tally.add(41) }
        hand.settle()
        #expect(tally.all == [1, 40, 41])
    }

    @Test("Marks handed over whole replace what was shown, pictures that went included")
    @MainActor
    func whole() throws {
        let hand = ModelerSceneHand(), layer = ModelerMarkLayer(pane: 0), inks = ModelerMarkLayer.Inks()
        let flag = try ModelerMarkLayerTests.flag(), size = CGSize(width: 20, height: 20)
        let dot = ModelerMarkLayerTests.red(.zero, radius: 5)
        func show(_ over: ModelerMarkLayer.Over) { hand.change { layer.show(over) }; hand.settle() }
        let at = ModelerMarkLayer.Picture(image: flag, size: size, at: .view(.zero))
        show(.init(marks: [dot], dots: [dot], pictures: ["size": at, "cube": at], scale: 2, inks: inks))
        #expect(layer.node.childNodes.count == 6)
        #expect(layer.node.childNodes.filter { $0.geometry != nil }.count == 4)
        show(.init(marks: [], dots: [], pictures: ["cube": at], scale: 2, inks: inks))
        #expect(layer.node.childNodes.count == 5)
        #expect(layer.node.childNodes.filter { $0.geometry != nil }.count == 1)
    }
}
