import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// A video lit by a real light plays moving on the canvas (task
/// `a-scene-lit-by-real-light-plays-in-the-editor-pr`). Measured on the
/// "Measured in light" reel on 2026-12-09: each moment cost about 175 ms, 83
/// of them building its ten solids again because only six were kept, and 80
/// tracing it at the canvas's look; and while anything else in the app traced
/// a finished frame (an export, a contact sheet, a still for an agent) every
/// canvas frame waited behind it, 1.0 to 1.5 s each, which is the picture
/// that stood still until the user paused.
@Suite("A real-light video plays moving", .serialized)
struct RealLightPlaysMovingTests {

    /// A tiny solid to keep: what it is does not matter, only how often it
    /// is made.
    static func cube() throws -> LitMesh {
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0)))
        return try #require(LitMesh.make(from: root, box: SIMD3(1, 1, 1)))
    }

    @Test("Every solid of an edit with ten of them is kept from one frame to the next")
    func tenSolidsAreKeptBetweenFrames() throws {
        let memo = RealLightMemo()
        let cube = try Self.cube()
        let ids = (0..<10).map { _ in UUID() }
        var made = 0
        // Two frames, each asking for the same ten solids in the same order,
        // as a playing edit does.
        for _ in 0..<2 {
            for id in ids {
                _ = memo.mesh(for: .solid(id, 0)) {
                    made += 1
                    return cube
                }
            }
        }
        #expect(made == 10, "the second frame built \(made - 10) solids again")
    }

    /// The pale wall and a card in front of it under a spot, with the card's
    /// distance keyed so the document is drawn over time like a video.
    static func document() -> PhotonzDocument {
        var document = RealLightDocumentTests.document(kind: .spot, angle: 150, altitude: 40, haze: 0.3)
        document.camera = SceneCamera(depth: 40)
        return document
    }

    @Test("A moving frame is traced more cheaply than the canvas's look")
    func aMovingFrameIsCheaper() {
        let moving = DocumentRenderer.realLightQuality(finished: false, moving: true)
        let still = DocumentRenderer.realLightQuality(finished: false, moving: false)
        let finished = DocumentRenderer.realLightQuality(finished: true, moving: true)
        #expect(still == .canvas)
        #expect(finished == .export, "an export is never traced quickly, playing or not")
        // Its cost is the samples it traces, in passes: at most a third.
        #expect(moving.samples * 3 <= still.samples)
        #expect(moving.airSteps <= still.airSteps)
    }

    @Test("A frame drawn moving, then stopped, is the stopped picture exactly as before")
    func stoppedAfterMovingIsAsBefore() throws {
        let store = ImageStore()
        let document = Self.document()
        let before = try #require(DocumentRenderer().renderInteractiveFrame(document, store: store))
        let again = try #require(DocumentRenderer().renderInteractiveFrame(document, store: store))
        let reference = LightTransportMeasureTests.Shot(before.image)
        // The canvas's look is the same picture every time it is drawn.
        #expect(Self.difference(reference, LightTransportMeasureTests.Shot(again.image)) == 0)

        let renderer = DocumentRenderer()
        let moving = try #require(renderer.renderInteractiveFrame(document, store: store, moving: true))
        let stopped = try #require(renderer.renderInteractiveFrame(document, store: store, moving: false))
        // Moving, the picture is the quick one, not the canvas's look...
        #expect(Self.difference(reference, LightTransportMeasureTests.Shot(moving.image)) > 0)
        // ...and stopped on the same moment, the canvas's look comes back,
        // pixel for pixel, rather than the quick picture handed back again.
        #expect(Self.difference(reference, LightTransportMeasureTests.Shot(stopped.image)) == 0)
    }

    @Test("A canvas trace never waits behind a finished one")
    func canvasNeverWaitsBehindAFinishedTrace() throws {
        let memo = RealLightMemo()
        let document = Self.document()
        let scene = LitStage.scene(canvas: document.canvasSize, light: try #require(document.light),
                                   setPicture: nil, pieces: [], seconds: 0, view: nil)
        let done = DispatchSemaphore(value: 0)
        let traced = LockedFlag()
        // While a finished frame holds the tracer it traces on...
        memo.holdingFinishedTracer {
            DispatchQueue.global(qos: .userInitiated).async {
                let frame = memo.trace(scene, size: CGSize(width: 96, height: 54), quality: .canvas, finished: false,
                                       pictures: [:])
                traced.set(frame != nil)
                done.signal()
            }
            // ...the canvas's frame is traced all the same. Sharing one
            // tracer, this waited forever.
            #expect(done.wait(timeout: .now() + 60) == .success, "the canvas waited behind the finished frame")
        }
        #expect(traced.value)
    }

    /// Letting go under memory pressure held the memo's lock while it
    /// waited for the finished tracer, and the finished tracer, between
    /// passes, waited for that same lock to ask whether the canvas was
    /// tracing: every real-light render in the test run stood still for good
    /// (2026-12-12, the glass pane test's full run, parked twice).
    @Test("Letting go while a finished frame is tracing never stops both")
    func lettingGoWhileAFinishedFrameTracesNeverDeadlocks() throws {
        let memo = RealLightMemo()
        let passed = DispatchSemaphore(value: 0)
        let letGo = DispatchSemaphore(value: 0)
        // A finished frame holds its tracer...
        DispatchQueue.global(qos: .userInitiated).async {
            memo.holdingFinishedTracer {
                // ...memory runs short and everything is let go meanwhile...
                DispatchQueue.global().async {
                    memo.letGo()
                    letGo.signal()
                }
                Thread.sleep(forTimeInterval: 0.1)
                // ...and its next pass asks whether the canvas is tracing.
                memo.giveWayToTheCanvas()
                passed.signal()
            }
        }
        #expect(passed.wait(timeout: .now() + 5) == .success, "the finished frame's pass never went on")
        #expect(letGo.wait(timeout: .now() + 5) == .success, "letting go never finished")
    }

    @Test("A finished frame's passes wait for a canvas frame being traced, a bounded while")
    func finishedPassesGiveWay() throws {
        let memo = RealLightMemo()
        // Nothing on the canvas: a finished pass goes at once.
        let idle = ContinuousClock.now
        memo.giveWayToTheCanvas()
        #expect(idle.duration(to: .now) < .milliseconds(50))
        // A canvas frame tracing: the pass waits until it is done, not for
        // its whole bound.
        memo.canvasTracing(true)
        // The clock starts before the canvas's timer does: on a busy Mac the
        // timer can go off before this thread gets to its next line.
        let waited = ContinuousClock.now
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { memo.canvasTracing(false) }
        memo.giveWayToTheCanvas(atMostMS: 10_000)
        let took = waited.duration(to: .now)
        #expect(took >= .milliseconds(40) && took < .seconds(5), "waited \(took)")
        // ...but never longer than its bound, so an export keeps going under
        // a canvas that never stops asking.
        memo.canvasTracing(true)
        let bounded = ContinuousClock.now
        memo.giveWayToTheCanvas()
        let held = bounded.duration(to: .now)
        memo.canvasTracing(false)
        #expect(held >= .milliseconds(RealLightMemo.mostGivenWayMS - 5) && held < .seconds(5), "held \(held)")
    }

    final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        var value: Bool { lock.withLock { flag } }
        func set(_ new: Bool) { lock.withLock { flag = new } }
    }

    /// The largest difference between two pictures' pixels' light, 0 to 1.
    static func difference(_ a: LightTransportMeasureTests.Shot, _ b: LightTransportMeasureTests.Shot) -> Float {
        guard a.width == b.width, a.height == b.height else { return 1 }
        var worst: Float = 0
        for (x, y) in zip(a.linear, b.linear) { worst = max(worst, abs(x - y)) }
        return worst
    }
}
