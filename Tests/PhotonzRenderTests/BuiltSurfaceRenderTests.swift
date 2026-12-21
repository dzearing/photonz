import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The surfaces of a building as they are drawn: texture that shows under low
/// light, veins that run over an edge, grout set back, no two tiles one shade
/// (`architectural-surfaces-textured-painted-walls-ma`).
@Suite("Built surfaces render", .serialized)
struct BuiltSurfaceRenderTests {
    typealias Luma = (values: [Float], width: Int, height: Int)

    static func laid(_ s: BuiltSurface, _ fill: (inout MaterialPattern.Change) -> Void = { _ in }) -> MaterialPattern {
        var c = MaterialPattern.Change()
        c.surface = s
        fill(&c)
        return c.applied(to: nil)
    }

    static func worn(_ s: BuiltSurface, _ fill: (inout MaterialPattern.Change) -> Void = { _ in }) -> LitMaterial {
        s.under.material(tintHex: nil).laid(laid(s, fill), placement: nil)
    }

    static func swatch(_ p: MaterialPattern, facing: PatternSwatch.Facing = .wall, metres: Double, pixels: Int = 600,
                       show: PatternSwatch.Show = .colour) throws -> Luma {
        let image = try #require(PatternSwatch.render(p, baseHex: "#C0A060", facing: facing,
                                                      metres: CGSize(width: metres, height: metres), pixels: pixels, show: show))
        return try #require(SurfaceRepeat.luma(image))
    }

    /// Mean and how far it strays from it.
    static func stats(_ v: [Float]) -> (mean: Double, spread: Double) {
        let m = v.reduce(0.0) { $0 + Double($1) } / Double(max(v.count, 1))
        return (m, (v.reduce(0.0) { $0 + (Double($1) - m) * (Double($1) - m) } / Double(max(v.count, 1))).squareRoot())
    }

    static func alike(_ a: [Float], _ b: [Float]) -> Double {
        let x = stats(a), y = stats(b)
        let both = zip(a, b).reduce(0.0) { $0 + (Double($1.0) - x.mean) * (Double($1.1) - y.mean) } / Double(max(a.count, 1))
        return both / max(x.spread * y.spread, 1e-12)
    }

    static func scene(_ solids: [LitSolid], camera: LitCamera, lights: [LitLight], sky: Double) -> LitScene {
        var s = LitScene(camera: camera, lights: lights, solids: solids, air: LitAir(density: 0, dust: 0),
                         ambient: 0, environment: sky > 0 ? LitEnvironment(.overcast, intensity: sky) : nil)
        s.lens = LitLens(bloom: 0, flare: 0)
        return s
    }

    static func lit(_ s: LitScene, _ size: CGSize = CGSize(width: 384, height: 384), samples: Int = 24) throws -> Luma {
        let lt = try #require(LightTransport())
        var q = LightTransport.Quality.still
        q.samples = samples
        q.bounces = 1
        let frame = try #require(lt.render(s, size: size, quality: q))
        return try #require(SurfaceRepeat.luma(frame.image))
    }

    @Test func aWallsTextureShowsAsReliefUnderLowLight() throws {
        // The same paint, a lamp almost along the wall.
        func rough(_ s: BuiltSurface) throws -> Double {
            let wall = LitSolid.box(size: Vec3(4, 4, 0.1), at: Vec3(0, 0, -0.05), material: Self.worn(s) { $0.tintHex = "#D8D4CC" })
            let l = try Self.lit(Self.scene([wall], camera: LitCamera(position: Vec3(0, 0, 1.2), target: .zero, fieldOfView: 26),
                                            lights: [.sun(from: Vec3(-1, 0.3, 0.2), intensity: 3)], sky: 0.15))
            let d = SurfaceRepeat.detail(l.values, width: l.width, height: l.height, radius: 48), st = Self.stats(d)
            return st.spread / max(Self.stats(l.values).mean, 1e-6)
        }
        let smooth = try rough(.smooth)
        for s in [BuiltSurface.orangePeel, .knockdown, .skipTrowel, .sandSwirl, .skimCoat, .stucco] {
            let r = try rough(s)
            print("[built] \(s.rawValue) under low light: \(r), smooth \(smooth)")
            #expect(r > smooth * (s == .skimCoat ? 1.3 : 2), "\(s): its texture does not show, \(r) beside smooth's \(smooth)")
        }
    }

    @Test func aVeinRunsOverACountersEdge() throws {
        // Looking close at the front edge from in front and above, 0.6 mm to
        // a pixel: the row just over the corner against the one just under.
        for s in [BuiltSurface.carrara, .calacatta, .blackMarble] {
            let top = LitSolid.box(size: Vec3(1.4, 0.3, 0.8), at: .zero, material: Self.worn(s) { $0.builtFinish = .honed })
            let edge = Vec3(0, 0.15, 0.4)
            let camera = LitCamera(position: edge + Vec3(0, 1.0, 1.0), target: edge, fieldOfView: 6)
            let size = CGSize(width: 480, height: 240)
            let l = try Self.lit(Self.scene([top], camera: camera, lights: [], sky: 1), size, samples: 48)
            let y = Int(try #require(camera.project(edge, in: size)).y.rounded())
            func row(_ from: Int, _ along: Int) -> [Float] {
                // Over 7 mm along, so each hair vein may lean its own way.
                (60..<420).map { x in
                    (0..<24).reduce(Float(0)) { $0 + l.values[(from + $1 / 12) * l.width + (x + along + $1 % 12 - 6 + 480) % 480] } / 24
                }
            }
            // A vein crosses at a slant: a few pixels along is still it.
            let over = row(y - 3, 0)
            let runs = (-8...8).map { Self.alike(over, row(y + 2, $0)) }.max() ?? 0
            let chance = [-120, -90, 90, 120].map { Self.alike(over, row(y + 2, $0)) }.max() ?? 0
            print("[built] \(s.rawValue) over its edge: \(runs), moved along \(chance)")
            #expect(runs > 0.8, "\(s): its veins stop at the edge, \(runs)")
            #expect(runs > chance + 0.3)
        }
    }

    @Test func polishedReflectsAndHonedDoesNot() throws {
        func brightest(_ f: BuiltFinish) throws -> Double {
            let top = LitSolid.box(size: Vec3(4, 0.1, 4), at: .zero, material: Self.worn(.blackMarble) { $0.builtFinish = f })
            let l = try Self.lit(Self.scene([top], camera: LitCamera(position: Vec3(0, 1, 2), target: .zero, fieldOfView: 40),
                                            lights: [.sun(from: Vec3(0, 1, -2), intensity: 0.12)], sky: 0.1))
            return Double(l.values.sorted()[l.values.count * 998 / 1000])
        }
        let polished = try brightest(.polished), honed = try brightest(.honed)
        print("[built] a light in black marble: polished \(polished), honed \(honed)")
        #expect(polished > honed * 1.5)
    }

    @Test func groutIsSetBackInItsOwnColour() throws {
        for (s, wide) in [(BuiltSurface.square, 0.4), (.subway, 0.45), (.hexagon, 0.4), (.penny, 0.09), (.brick, 0.6)] {
            let p = Self.laid(s) { $0.tintHex = "#F0F0EC"; $0.groutHex = "#202020"; $0.grout = s == .penny ? 0.003 : 0.008; $0.relief = 0.004 }
            let h = try Self.swatch(p, metres: wide, show: .height), c = try Self.swatch(p, metres: wide)
            let pairs = zip(h.values, c.values)
            let low = pairs.filter { $0.0 < 0.55 }.map(\.1), high = pairs.filter { $0.0 > 0.72 }.map(\.1)
            let dark = Self.stats(low).mean, pale = Self.stats(high).mean
            print("[built] \(s.rawValue): \(Double(low.count) / Double(h.values.count)) of it joint, \(dark) dark beside \(pale)")
            #expect(Double(low.count) / Double(h.values.count) > 0.04, "\(s): no joints set back")
            #expect(high.count > low.count, "\(s): more joint than tile")
            #expect(dark < pale * 0.6, "\(s): the joint is not its own colour")
        }
        // A matte tile is grouted nearly flush, and still never level.
        let m = try Self.swatch(Self.laid(.subway) { $0.builtFinish = .matte; $0.grout = 0.008 }, metres: 0.45, show: .height).values.sorted()
        let joint = m[m.count / 50], face = m[m.count / 2]
        print("[built] matte subway: joint at \(joint), face at \(face)")
        #expect(joint < face - 0.12 && joint > 0.5)
    }

    @Test func noTwoTilesAreOneShade() throws {
        // The middle of each square tile of ten by ten, and each brick's.
        let p = Self.laid(.square) { $0.layout = nil; $0.bond = .stack }
        let l = try Self.swatch(p, metres: 1, pixels: 1000)
        var means: [Float] = []
        for y in 0..<10 { for x in 0..<10 {
            var t: Float = 0
            for j in 35..<65 { for i in 35..<65 { t += l.values[(y * 100 + j) * l.width + x * 100 + i] } }
            means.append(t / 900)
        } }
        let st = Self.stats(means)
        print("[built] a hundred tiles: shade \(st.mean) ± \(st.spread)")
        #expect(st.spread > 0.004 && st.spread < 0.06)
        #expect(Set(means.map { ($0 * 1e5).rounded() }).count > 90)
    }

    @Test func everyBondIsItsOwn() throws {
        for (s, wide) in [(BuiltSurface.brick, 1.3), (.subway, 0.8)] {
            let drawn = try s.layouts.map { bond in
                (bond, try Self.swatch(Self.laid(s) { $0.bond = bond }, metres: wide, show: .height))
            }
            for (i, a) in drawn.enumerated() {
                for b in drawn.dropFirst(i + 1) {
                    let same = Self.alike(a.1.values, b.1.values)
                    print("[built] \(s.rawValue) \(a.0) beside \(b.0): \(same)")
                    // Rows are rows in any bond of them: what is left to tell
                    // them apart is where the upright joints fall.
                    #expect(same < 0.85, "\(s): \(a.0) and \(b.0) are one drawing")
                }
            }
        }
    }

    @Test func everySurfaceShowsAndNoneRepeats() throws {
        for s in BuiltSurface.allCases where s != .smooth {
            // Forty of its features: a repeat a person could see from where
            // they stand. Pieces laid in rows match a row on, so only what
            // is drawn on them counts for those.
            let wide = min(max(s.size * 40, 0.4), 12)
            let l = try Self.swatch(Self.laid(s), facing: .floor, metres: wide, pixels: 512)
            let h = try Self.swatch(Self.laid(s), facing: .floor, metres: min(wide, 1), pixels: 512, show: .height)
            #expect(Self.stats(l.values).spread > 0.002 || Self.stats(h.values).spread > 0.01, "\(s) draws nothing")
            guard s.layouts.isEmpty, s != .hexagon, s != .penny, s != .boardFormed, s != .flatWeave, s != .sandSwirl else { continue }
            if let found = SurfaceRepeat.strongest(l.values, width: l.width, height: l.height, dip: 0.1, broad: 12) {
                print("[built] \(s.rawValue): strongest repeat \(found)")
                #expect(found.score < 0.35, "\(s) repeats")
            }
        }
    }

    @Test func pileLiesItsOwnWay() throws {
        // Cut pile lit from one side and the other: the sweep of its lay
        // shows, so the two are not one picture dimmed.
        func from(_ x: Double) throws -> [Float] {
            let floor = LitSolid.box(size: Vec3(4, 0.02, 4), at: .zero, material: Self.worn(.cutPile))
            let l = try Self.lit(Self.scene([floor], camera: LitCamera(position: Vec3(0, 1.2, 0.02), target: .zero, fieldOfView: 40),
                                            lights: [.sun(from: Vec3(x, 0.6, 0), intensity: 3)], sky: 0.1))
            return l.values
        }
        let left = try from(-1), right = try from(1)
        let same = Self.alike(left, right)
        print("[built] cut pile lit from either side: \(same) alike")
        #expect(same < 0.9)
    }
}
