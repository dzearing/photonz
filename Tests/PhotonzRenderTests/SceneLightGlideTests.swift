import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Nothing a lit scene throws jitters while things move
/// (`photonz-renders-a-lit-scene-one-light-real-shado`, the jitter bar from
/// `a-slow-zoom-on-a-screenshot-glides-no-jitter-ste`). The light lays its
/// shadows from half-size records of each piece (`SceneLighting`), so a piece
/// creeping half a pixel a frame is the case that would make a shadow snap
/// between pixels or breathe: this follows the shadow frame by frame at 30 fps
/// under a slow camera drift, a push in and a light swinging round, and holds
/// it to the glide bar: every step the same size as its neighbours (0.8 to
/// 1.25 on a linear key), never back, and its darkness steady.
@Suite("Scene light: shadows glide with the camera and the light")
struct SceneLightGlideTests {

    /// What the shadow is at one frame: where its darkness sits (a centroid,
    /// to a fraction of a pixel) and how much of it there is, and where the
    /// piece casting it sits, read the same way.
    struct Reading {
        var x: Double
        var y: Double
        var mass: Double
        var pieceX: Double
        var pieceY: Double
    }

    /// A white set wider than the frame and a grey piece 80 pt in front of
    /// it, the light standard, over two seconds; `move` keys what travels.
    static func scene(store: ImageStore, move: (inout PhotonzDocument) -> Void) -> PhotonzDocument {
        let back = Layer(name: "Set", content: .image(store.register(SceneLightRenderTests.solid(1200, 800, gray: 1))),
                         frame: CGRect(x: -300, y: -200, width: 1200, height: 800))
        var piece = Layer(name: "Piece", content: .image(store.register(SceneLightRenderTests.solid(120, 80, gray: 0.5))),
                          frame: CGRect(x: 200, y: 120, width: 120, height: 80))
        piece.turn3D = LayerTurn3D(depth: 80)
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [back, piece])
        doc.durationMS = 2000
        doc.light = SceneLight()
        move(&doc)
        return doc
    }

    static func linear(_ property: MotionProperty, _ from: Double, _ to: Double) -> LayerMotion {
        LayerMotion(property: property, from: .number(from), to: .number(to),
                    timing: MotionTiming(startMS: 0, durationMS: 2000), curve: .linear, repeats: .once)
    }

    /// An 8-bit sRGB level as light.
    static func linearLight(_ level: Int) -> Double {
        let c = Double(level) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// Every 30 fps frame of the two seconds. The shadow is what the light
    /// takes off each pixel: the frame drawn lit against the same frame drawn
    /// with no light, so nothing but the shadow is counted (the piece's own
    /// soft edges cancel). The piece is its coverage in the unlit frame, read
    /// in light rather than in encoded levels, so its soft edge weighs what
    /// it covers.
    static func readings(_ doc: PhotonzDocument, store: ImageStore) throws -> [Reading] {
        let renderer = DocumentRenderer()
        var unlitDoc = doc
        unlitDoc.light = nil
        let grey = linearLight(128)
        return try (0...60).map { frame in
            let ms = Int((Double(frame) * 1000 / 30).rounded())
            let lit = SceneLightRenderTests.Pixels(try #require(renderer.render(doc.drawn(atTimeMS: ms), store: store)))
            let unlit = SceneLightRenderTests.Pixels(try #require(renderer.render(unlitDoc.drawn(atTimeMS: ms),
                                                                                    store: store)))
            var mass = 0.0, sx = 0.0, sy = 0.0
            var cover = 0.0, px = 0.0, py = 0.0
            for y in 0..<lit.height {
                for x in 0..<lit.width {
                    let level = unlit.red(x, y)
                    let piece = (1 - linearLight(level)) / (1 - grey)
                    cover += piece
                    px += piece * Double(x)
                    py += piece * Double(y)
                    let dark = Double(max(0, level - lit.red(x, y)))
                    guard dark > 0 else { continue }
                    mass += dark
                    sx += dark * Double(x)
                    sy += dark * Double(y)
                }
            }
            return Reading(x: mass > 0 ? sx / mass : 0, y: mass > 0 ? sy / mass : 0, mass: mass,
                           pieceX: cover > 0 ? px / cover : 0, pieceY: cover > 0 ? py / cover : 0)
        }
    }

    /// How the shadow travelled. The light answers for the shadow keeping
    /// with the piece that casts it, so the jerk is of the shadow's path
    /// RELATIVE to the piece's: its worst frame-to-frame change of step, in
    /// pixels (nought for a shadow carried exactly with its piece, or swept
    /// round it evenly). Also whether it ever stepped back along its travel,
    /// the worst frame-to-frame wobble in its darkness as a share of it
    /// after the steady change a push in makes is taken out, and the worst
    /// ratio between the piece's own neighbouring steps, which the light has
    /// no part in.
    struct Glide: CustomStringConvertible {
        var travel: Double
        var worstJerk: Double
        var reversals: Int
        var worstBreath: Double
        var worstShadowStepRatio: Double
        var worstPieceStepRatio: Double
        var description: String {
            String(format: "travel %.1f px, shadow jerk against its piece %.3f px, reversals %d, darkness wobble %.4f, "
                   + "shadow step ratio %.2f, piece step ratio %.2f",
                   travel, worstJerk, reversals, worstBreath, worstShadowStepRatio, worstPieceStepRatio)
        }
    }

    static func ratio(_ steps: [Double]) -> Double {
        var worst = 1.0
        for (a, b) in zip(steps, steps.dropFirst()) where min(a, b) > 1e-6 {
            worst = max(worst, max(a, b) / min(a, b))
        }
        return worst
    }

    static func glide(_ readings: [Reading]) -> Glide {
        guard let first = readings.first, let last = readings.last else {
            return Glide(travel: 0, worstJerk: 0, reversals: 0, worstBreath: 0, worstShadowStepRatio: 1,
                         worstPieceStepRatio: 1)
        }
        let dx = last.x - first.x, dy = last.y - first.y
        let along = zip(readings, readings.dropFirst()).map { ($1.x - $0.x) * dx + ($1.y - $0.y) * dy }
        let relative = readings.map { CGPoint(x: $0.x - $0.pieceX, y: $0.y - $0.pieceY) }
        var jerk = 0.0, breath = 0.0
        for i in 1..<(readings.count - 1) {
            let bendX = relative[i + 1].x - 2 * relative[i].x + relative[i - 1].x
            let bendY = relative[i + 1].y - 2 * relative[i].y + relative[i - 1].y
            jerk = max(jerk, hypot(bendX, bendY))
            let bend = readings[i + 1].mass - 2 * readings[i].mass + readings[i - 1].mass
            breath = max(breath, abs(bend) / max(readings[i].mass, 1))
        }
        let shadowSteps = zip(readings, readings.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let pieceSteps = zip(readings, readings.dropFirst()).map { hypot($1.pieceX - $0.pieceX, $1.pieceY - $0.pieceY) }
        return Glide(travel: hypot(dx, dy), worstJerk: jerk, reversals: along.filter { $0 < 0 }.count,
                     worstBreath: breath, worstShadowStepRatio: ratio(shadowSteps),
                     worstPieceStepRatio: pieceSteps.contains { $0 > 0.05 } ? ratio(pieceSteps) : 1)
    }

    /// What the light may add to how a moving scene glides, set where the
    /// shadow's blur shrunk unsoftened fails it: a shadow that keeps with its
    /// piece (jerk against it 0.95 px under the drift and 0.58 under the push
    /// in before, 0.11 and 0.26 after; what is left is the same few
    /// hundredths of a pixel of resampling the piece itself shows), never
    /// steps back (the push in did twice), and keeps its darkness to within
    /// half a percent from one frame to the next (1.3 and 1.5 percent
    /// before, 0.2 and 0.4 after).
    static let driftJerkBar = 0.2
    static let pushJerkBar = 0.4
    static let breathBar = 0.005

    @Test("A slow camera drift: the shadow keeps with its piece, never steps back, and keeps its darkness")
    func drift() throws {
        let store = ImageStore()
        let doc = Self.scene(store: store) { doc in
            doc.camera = SceneCamera(motions: [Self.linear(.cameraX, 0, 30)])
        }
        let glide = Self.glide(try Self.readings(doc, store: store))
        print("[scene light glide] camera drift 30 pt over 2 s: \(glide)")
        #expect(glide.travel > 20, "the shadow went with the camera: \(glide)")
        #expect(glide.worstJerk < Self.driftJerkBar, "\(glide)")
        #expect(glide.reversals == 0, "\(glide)")
        #expect(glide.worstBreath < Self.breathBar, "\(glide)")
    }

    @Test("A push in: the shadow grows with its piece, never steps back, and keeps its darkness")
    func pushIn() throws {
        let store = ImageStore()
        let doc = Self.scene(store: store) { doc in
            doc.camera = SceneCamera(motions: [Self.linear(.cameraDepth, 0, 120)])
        }
        let glide = Self.glide(try Self.readings(doc, store: store))
        print("[scene light glide] camera push in 120 pt over 2 s: \(glide)")
        #expect(glide.travel > 5, "\(glide)")
        #expect(glide.worstJerk < Self.pushJerkBar, "\(glide)")
        #expect(glide.reversals == 0, "\(glide)")
        #expect(glide.worstBreath < Self.breathBar, "\(glide)")
    }

    @Test("A light keyed to swing round: the shadow sweeps round its still piece in even steps")
    func lightSwing() throws {
        let store = ImageStore()
        let doc = Self.scene(store: store) { doc in
            doc.light?.motions = [Self.linear(.lightAngle, 150, 60)]
        }
        let readings = try Self.readings(doc, store: store)
        let glide = Self.glide(readings)
        print("[scene light glide] light swung 150 -> 60 degrees over 2 s: \(glide)")
        // From down and right of the piece to down and left of it.
        #expect((readings.last?.x ?? 0) < readings[0].x - 10, "\(glide)")
        #expect(glide.worstShadowStepRatio < 1.25, "\(glide)")
        #expect(glide.reversals == 0, "\(glide)")
        #expect(glide.worstBreath < Self.breathBar, "\(glide)")
    }
}

