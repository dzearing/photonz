import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Rendered light holds still from frame to frame. On the lighthouse film
/// (the user, 2026-12-20: "small reflections flicker pixels off and on
/// causing noise rather than smooth, consistent lighting") the gallery's
/// thin dark rails, in front of the lamp room's lit white plinth, had specks
/// and a bright seam along their edges on different pixels each frame, and
/// the plinth behind them streaked. Each frame alone could pass the
/// single-still speck check; the fault is between frames. This set is that
/// gallery, small: a lamp-lit white plinth, three thin rails and posts of
/// dark glossy paint in front of it, a glossy deck, and a lit wall behind
/// the camera that the paint mirrors.
@Suite("Real light holds still", .serialized)
struct RealLightSteadyTests {
    static let canvas = CGSize(width: 1920, height: 1080)

    /// `pan` slides the camera sideways, in metres: 1.5 mm is about a pixel
    /// and a half at 1080p.
    static func railScene(seconds: Double, pan: Double = 0) -> LitScene {
        let iron = NaturalMaterial.carPaint.material(tintHex: "#1C2226")
        let white = LitMaterial(colorHex: "#E4E1DA", roughness: 0.75)
        let floor = LitMaterial(colorHex: "#20242A", roughness: 0.35, clearcoat: 0.6)
        var solids: [LitSolid] = [
            .box(size: Vec3(30, 0.1, 30), at: Vec3(0, -0.05, 0), material: floor, name: "Deck"),
            // The lamp room's white plinth behind the rail, and a white wall
            // behind the camera the rails' paint mirrors.
            .box(size: Vec3(1.8, 0.5, 0.3), at: Vec3(0, 0.25, -0.6), bevel: 0.02, material: white, name: "Plinth"),
            .box(size: Vec3(8, 4, 0.1), at: Vec3(0, 2, 4.2), material: white, name: "Wall behind"),
        ]
        // Three rails, thick, thin and thin, a few pixels across at 1080p,
        // and posts, in dark glossy paint.
        for (i, (y, r)) in [(0.45, 0.0065), (0.32, 0.0032), (0.19, 0.0032)].enumerated() {
            solids.append(.box(size: Vec3(2.4, r * 2, r * 2), at: Vec3(0, y, 0), bevel: r, material: iron,
                               name: "Rail \(i + 1)"))
        }
        for i in 0..<9 {
            solids.append(.box(size: Vec3(0.0084, 0.45, 0.0084), at: Vec3(-1.1 + Double(i) * 0.275, 0.225, 0),
                               bevel: 0.0042, material: iron, name: "Post \(i + 1)"))
        }
        return LitScene(
            camera: LitCamera(position: Vec3(0.1 + pan, 0.42, 1.7), target: Vec3(pan, 0.3, 0), fieldOfView: 34),
            lights: [
                // The lamp, above and between the plinth and the rail.
                .omni(at: Vec3(0, 0.9, -0.25), colorHex: "#FFD89A", intensity: 1.6, size: 0.06),
                // Lighting the wall behind the camera, which the rails mirror.
                .omni(at: Vec3(0, 0.9, 3.2), colorHex: "#FFE2B8", intensity: 4, size: 0.05),
            ],
            solids: solids,
            air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0.1, flare: 0, exposure: 0),
            backgroundHex: "#0E1A33", backgroundIntensity: 0.3, ambient: 0.01, seconds: seconds)
    }

    nonisolated(unsafe) static let tracer = LightTransport()

    /// Frames a thirtieth of a second apart from `start`, the camera moving
    /// `pan` metres a frame, and nothing else in the set moving.
    static func frames(_ count: Int, quality: LightTransport.Quality, start: Double = 10, pan: Double,
                       size: CGSize = canvas, name: String) throws -> [SpeckMeasure] {
        let lt = try #require(tracer)
        return try (0..<count).map { i in
            let scene = railScene(seconds: start + Double(i) / 30, pan: Double(i) * pan)
            let image = try #require(lt.render(scene, size: size, quality: quality)).image
            RealLightSmoothTests.dump(image, "steady-\(name)-\(i)")
            return SpeckMeasure(image)
        }
    }

    /// The rails, posts, the plinth behind them and the deck's edge.
    static let rails = SpeckMeasure.Region(name: "rails", x: 0.1, y: 0.3, w: 0.8, h: 0.45)

    static func quality(_ kind: String) -> LightTransport.Quality { kind == "export" ? .export : .canvas }

    /// Locked off, a frame is the frame before it: the same samples every
    /// frame. Before (2026-12-20) each frame drew a fresh set: 3.1 per cent
    /// of this set's pixels changed from frame to frame finished and 4.4 in
    /// a draft, and 0.5 per cent of the lighthouse gallery's, held still,
    /// jumped by more than 0.1.
    @Test(arguments: ["export", "draft"])
    func aLockedOffShotIsTheSamePictureEveryFrame(kind: String) throws {
        let shots = try Self.frames(3, quality: Self.quality(kind), pan: 0, name: "\(kind)-still")
        let jumps = FlickerMeasure.share(shots, in: Self.rails, by: 1.0 / 255)
        print("[steady] \(kind) locked off: \(String(format: "%.4f", jumps * 100))% of pixels change at all")
        #expect(jumps == 0, "\(kind): a still shot changes from frame to frame in \(jumps * 100)% of its pixels")
    }

    /// A slow pan, a pixel and a half a frame: what changes from one frame
    /// to the next is only what the move changes. Each frame is measured
    /// against the same frame traced at 128 samples from samples of its
    /// own (fewer only ever reads as more flicker, never less), and the share of pixels whose error jumps by more than 0.1
    /// (linear) from one frame to the next is the flicker.
    @Test(arguments: ["export", "draft"])
    func aSlowPanHoldsStill(kind: String) throws {
        let pan = 0.0015
        let shots = try Self.frames(4, quality: Self.quality(kind), pan: pan, name: kind)
        var deep = Self.quality(kind)
        deep.samples = 128
        deep.sampleStart = 7
        let truth = try Self.frames(4, quality: deep, pan: pan, name: "\(kind)-truth")
        let flicker = FlickerMeasure.errorFlicker(shots, against: truth, in: Self.rails)
        print("[steady] \(kind) slow pan: error flicker \(String(format: "%.3f", flicker * 100))%")
        #expect(flicker < Self.panBar[kind] ?? 0, "\(kind): \(flicker * 100)% of the rails' pixels flicker")
    }
    /// Measured 2026-12-20 on this set: before, a finished frame 0.078 per
    /// cent and a draft 0.313 (each frame a fresh set of samples at random
    /// places in its pixels, and the bounced light divided by its surface's
    /// colour sample by sample, which lit a seam along every rail); after,
    /// 0.001 and 0.007.
    static let panBar: [String: Double] = ["export": 0.0002, "draft": 0.0005]
}

/// How much of a picture changes between frames that should be the same.
enum FlickerMeasure {
    /// The share of pixels in `region` whose linear brightness jumps by more
    /// than `by` between consecutive frames, over every pair.
    static func share(_ shots: [SpeckMeasure], in region: SpeckMeasure.Region, by: Float = 0.1) -> Double {
        guard let first = shots.first, shots.count > 1 else { return 0 }
        let w = first.width, h = first.height
        let x0 = Int(region.x * Double(w)), y0 = Int(region.y * Double(h))
        let x1 = min(w, x0 + Int(region.w * Double(w))), y1 = min(h, y0 + Int(region.h * Double(h)))
        var jumps = 0, seen = 0
        for (a, b) in zip(shots, shots.dropFirst()) {
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let i = y * w + x
                    if abs(a.linear[i] - b.linear[i]) > by { jumps += 1 }
                    seen += 1
                }
            }
        }
        return Double(jumps) / Double(max(seen, 1))
    }

    /// The share of pixels in `region` whose error against `truth` (the same
    /// frames traced clean) jumps by more than `by` (linear) from one frame
    /// to the next: noise that comes and goes, with what moves taken out.
    static func errorFlicker(_ shots: [SpeckMeasure], against truth: [SpeckMeasure],
                             in region: SpeckMeasure.Region, by: Float = 0.1) -> Double {
        guard let first = shots.first, shots.count > 1, truth.count == shots.count else { return 0 }
        let w = first.width, h = first.height
        let x0 = Int(region.x * Double(w)), y0 = Int(region.y * Double(h))
        let x1 = min(w, x0 + Int(region.w * Double(w))), y1 = min(h, y0 + Int(region.h * Double(h)))
        var jumps = 0, seen = 0
        for k in 1..<shots.count {
            let (a, b, ta, tb) = (shots[k - 1].linear, shots[k].linear, truth[k - 1].linear, truth[k].linear)
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let i = y * w + x
                    if abs((b[i] - tb[i]) - (a[i] - ta[i])) > by { jumps += 1 }
                    seen += 1
                }
            }
        }
        return Double(jumps) / Double(max(seen, 1))
    }
}
