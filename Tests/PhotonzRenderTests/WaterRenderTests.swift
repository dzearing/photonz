import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Water as real light draws it: wind ruffles its top, the ruffles gather
/// the sun into a moving net of bright lines on a pool's floor, it bends
/// what is seen through it, and still water is a mirror
/// (`foliage-and-water-in-a-model-trees-shrubs-grass`).
@Suite("Water, rendered", .serialized)
struct WaterRenderTests {
    typealias Luma = (values: [Float], width: Int, height: Int)

    /// A pool 4 m by 3 m and 1.2 m deep, sunk in a stone deck, under a
    /// high sun and a pale sky. The water stands 8 cm under the deck.
    static func pool(wind: Double?, seconds: Double = 0, water: Bool = true, camera: LitCamera? = nil,
                     colorHex: String? = nil, sunFrom: Vec3 = Vec3(0.35, 1, 0.25), plasterHex: String = "#E4ECEA") -> LitScene {
        let plaster = LitMaterial(colorHex: plasterHex, roughness: 0.85)
        let deck = LitMaterial(colorHex: "#B8AE9E", roughness: 0.8)
        let line = LitMaterial(colorHex: "#1F3A5A", roughness: 0.8)
        let w = 4.0, d = 3.0, depth = 1.2, rim = 0.08
        var solids: [LitSolid] = [
            .box(size: Vec3(w, 0.1, d), at: Vec3(0, -depth - 0.05, 0), material: plaster, name: "Pool floor"),
            .box(size: Vec3(0.1, depth, d), at: Vec3(-w / 2 - 0.05, -depth / 2, 0), material: plaster, name: "Left side"),
            .box(size: Vec3(0.1, depth, d), at: Vec3(w / 2 + 0.05, -depth / 2, 0), material: plaster, name: "Right side"),
            .box(size: Vec3(w + 0.2, depth, 0.1), at: Vec3(0, -depth / 2, -d / 2 - 0.05), material: plaster, name: "Back side"),
            .box(size: Vec3(w + 0.2, depth, 0.1), at: Vec3(0, -depth / 2, d / 2 + 0.05), material: plaster, name: "Front side"),
            // A lane line down the middle of the floor, to see it bend.
            .box(size: Vec3(0.12, 0.01, d * 0.8), at: Vec3(0, -depth + 0.005, 0), material: line, name: "Lane line"),
            // The deck round it.
            .box(size: Vec3(12, 0.2, 4), at: Vec3(0, -0.1, -d / 2 - 0.1 - 2), material: deck, name: "Deck back"),
            .box(size: Vec3(12, 0.2, 4), at: Vec3(0, -0.1, d / 2 + 0.1 + 2), material: deck, name: "Deck front"),
            .box(size: Vec3(4, 0.2, d + 0.2), at: Vec3(-w / 2 - 0.1 - 2, -0.1, 0), material: deck, name: "Deck left"),
            .box(size: Vec3(4, 0.2, d + 0.2), at: Vec3(w / 2 + 0.1 + 2, -0.1, 0), material: deck, name: "Deck right"),
        ]
        if water {
            let look = MaterialTuning(colorHex: colorHex, wind: wind)
            let m = NaturalMaterial.water.material(tintHex: nil, finish: look)
            solids.append(.box(size: Vec3(w, depth - rim, d), at: Vec3(0, -depth + (depth - rim) / 2, 0),
                               material: m, name: "Water"))
        }
        var s = LitScene(camera: camera ?? LitCamera(position: Vec3(0, 3.4, 3.6), target: Vec3(0, -1.0, 0), fieldOfView: 50),
                         lights: [.sun(from: sunFrom, colorHex: "#FFF4E4", intensity: 1.4)],
                         solids: solids, air: LitAir(density: 0, dust: 0), ambient: 0,
                         // A clear day: the sky lights about a fifth as much as the sun.
                         environment: LitEnvironment(.overcast, intensity: 0.12))
        s.seconds = seconds
        s.lens = LitLens(bloom: 0, flare: 0)
        return s
    }

    /// Straight down on the floor from above the middle.
    static let overhead = LitCamera(position: Vec3(0, 2.6, 0.01), target: Vec3(0, -1.2, 0), fieldOfView: 48)

    static func render(_ s: LitScene, _ size: CGSize = CGSize(width: 320, height: 240), samples: Int = 16) throws -> (Luma, CGImage) {
        let lt = try #require(LightTransport())
        var q = LightTransport.Quality.export
        q.samples = samples
        q.bounces = 2
        let frame = try #require(lt.render(s, size: size, quality: q))
        return (try #require(SurfaceRepeat.luma(frame.image)), frame.image)
    }

    /// The middle `share` of the picture, each way.
    static func middle(_ l: Luma, share: Double = 0.5) -> [Float] {
        let x0 = Int(Double(l.width) * (1 - share) / 2), y0 = Int(Double(l.height) * (1 - share) / 2)
        let x1 = l.width - x0, y1 = l.height - y0
        var out: [Float] = []
        for y in y0..<y1 { for x in x0..<x1 { out.append(l.values[y * l.width + x]) } }
        return out
    }

    /// The floor seen from overhead, left of the lane line.
    static func patch(_ l: Luma) -> [Float] {
        var out: [Float] = []
        for y in Int(Double(l.height) * 0.2)..<Int(Double(l.height) * 0.8) {
            for x in Int(Double(l.width) * 0.1)..<Int(Double(l.width) * 0.4) { out.append(l.values[y * l.width + x]) }
        }
        return out
    }

    static func stats(_ v: [Float]) -> (mean: Double, spread: Double) {
        let m = v.reduce(0.0) { $0 + Double($1) } / Double(max(v.count, 1))
        return (m, (v.reduce(0.0) { $0 + (Double($1) - m) * (Double($1) - m) } / Double(max(v.count, 1))).squareRoot())
    }

    static func meanDifference(_ a: [Float], _ b: [Float]) -> Double {
        zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(max(a.count, 1))
    }

    static func save(_ image: CGImage, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PHOTONZ_WATER_DUMP"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    @Test func windRufflesThePoolFloorIntoANetOfLight() throws {
        // Seen straight down through the water: still water lays the sun on
        // the floor evenly, a breeze gathers it into bright lines.
        let (still, a) = try Self.render(Self.pool(wind: 0, camera: Self.overhead))
        let (breeze, b) = try Self.render(Self.pool(wind: 0.3, camera: Self.overhead))
        Self.save(a, "floor-still")
        Self.save(b, "floor-breeze")
        // The open floor left of the lane line, clear of the wall's shadow.
        let s = Self.stats(Self.patch(still)), r = Self.stats(Self.patch(breeze))
        let stillContrast = s.spread / max(s.mean, 1e-6), breezeContrast = r.spread / max(r.mean, 1e-6)
        print("[water] floor contrast still \(stillContrast), breeze \(breezeContrast); means \(s.mean), \(r.mean)")
        // Measured 2026-12-21: still 0.007, a breeze 0.117. Before the waves
        // gathered the sun (light passed through water as through glass, or
        // not at all) the floor under a breeze read 0.04 at best.
        #expect(breezeContrast > stillContrast * 5, "the floor under rippled water is as even as under still water")
        #expect(breezeContrast > 0.08, "the net of light is too faint to see: \(breezeContrast)")
        // The waves move light about, they do not make or lose it.
        #expect(abs(r.mean - s.mean) / s.mean < 0.1, "the floor is \(r.mean) under a breeze against \(s.mean) still")
    }

    @Test func theRipplesMoveWithTime() throws {
        let (t0, _) = try Self.render(Self.pool(wind: 0.3, seconds: 0, camera: Self.overhead))
        let (t1, _) = try Self.render(Self.pool(wind: 0.3, seconds: 0.5, camera: Self.overhead))
        let (s0, _) = try Self.render(Self.pool(wind: 0, seconds: 0, camera: Self.overhead))
        let (s1, _) = try Self.render(Self.pool(wind: 0, seconds: 0.5, camera: Self.overhead))
        let moving = Self.meanDifference(Self.middle(t0), Self.middle(t1))
        let still = Self.meanDifference(Self.middle(s0), Self.middle(s1))
        print("[water] half a second apart: breeze \(moving), still \(still)")
        #expect(moving > still * 3, "rippled water looks the same half a second later")
    }

    @Test func waterBendsWhatIsSeenThroughIt() throws {
        // The lane line on the floor, looked at from the side: water lifts
        // the floor toward the eye, so the line shows higher in the picture
        // than it does in an empty pool.
        let side = LitCamera(position: Vec3(0, 1.6, 3.4), target: Vec3(0, -1.2, -0.4), fieldOfView: 40)
        func lineTop(_ water: Bool) throws -> Int {
            let (l, image) = try Self.render(Self.pool(wind: 0, water: water, camera: side))
            Self.save(image, water ? "side-water" : "side-empty")
            // The line is the dark run down the middle column, far darker
            // than the floor beside it.
            let x = l.width / 2
            let floor = l.values[(l.height / 2) * l.width + l.width / 3]
            var rows: [Int] = []
            for y in 0..<l.height where l.values[y * l.width + x] < floor * 0.55 { rows.append(y) }
            return rows.min() ?? l.height
        }
        let empty = try lineTop(false), full = try lineTop(true)
        print("[water] the lane line's far end at row \(empty) empty, \(full) full")
        #expect(full < empty - 4 || full > empty + 4, "the line is where it is without water")
    }

    @Test func stillWaterMirrorsTheSkyAtAGraze() throws {
        // Open water over a black bed under an even sky: what shows on the
        // water is what it mirrors. Low toward the horizon it mirrors the
        // bright sky; straight down, about two percent, and the bed shows.
        let bed = LitMaterial(colorHex: "#080808", roughness: 0.9)
        let lake = NaturalMaterial.water.material(tintHex: nil, finish: MaterialTuning(wind: 0))
        func open(_ camera: LitCamera) -> LitScene {
            var s = LitScene(camera: camera, lights: [], solids: [
                .box(size: Vec3(400, 0.1, 400), at: Vec3(0, -1.05, 0), material: bed, name: "Bed"),
                .box(size: Vec3(400, 1, 400), at: Vec3(0, -0.5, 0), material: lake, name: "Lake"),
            ], air: LitAir(density: 0, dust: 0), ambient: 0, environment: LitEnvironment(.overcast, intensity: 0.6))
            s.lens = LitLens(bloom: 0, flare: 0)
            return s
        }
        let (graze, image) = try Self.render(open(LitCamera(position: Vec3(0, 0.6, 0), target: Vec3(0, 0.3, -20), fieldOfView: 40)))
        let (down, top) = try Self.render(open(LitCamera(position: Vec3(0, 2, 0.01), target: Vec3(0, -1, 0), fieldOfView: 40)))
        Self.save(image, "graze-still")
        Self.save(top, "down-still")
        // The water just under the horizon, against the water underfoot.
        var near: [Float] = []
        for y in Int(Double(graze.height) * 0.62)..<Int(Double(graze.height) * 0.72) {
            for x in 0..<graze.width { near.append(graze.values[y * graze.width + x]) }
        }
        let g = Self.stats(near).mean, d = Self.stats(Self.middle(down, share: 0.5)).mean
        print("[water] open water: toward the horizon \(g), straight down \(d)")
        #expect(g > d * 4, "still water mirrors as much straight down as at a graze")
    }

    @Test func dumpAPoolForTheAudit() throws {
        guard ProcessInfo.processInfo.environment["PHOTONZ_WATER_DUMP"] != nil else { return }
        let (_, hero) = try Self.render(Self.pool(wind: 0.3), CGSize(width: 960, height: 640), samples: 96)
        Self.save(hero, "pool-breeze")
        let (_, still) = try Self.render(Self.pool(wind: 0), CGSize(width: 960, height: 640), samples: 96)
        Self.save(still, "pool-still")
        let (_, gale) = try Self.render(Self.pool(wind: 0.85), CGSize(width: 960, height: 640), samples: 96)
        Self.save(gale, "pool-wind")
        // Three seconds of a breeze over the pool at 24 frames a second, for
        // a reel (PHOTONZ_WATER_REEL=1): low over the near edge, the sun
        // behind the far wall so its net of light lies across the floor.
        guard ProcessInfo.processInfo.environment["PHOTONZ_WATER_REEL"] != nil else { return }
        let view = LitCamera(position: Vec3(-0.6, 1.5, 2.9), target: Vec3(0.2, -1.0, -0.4), fieldOfView: 46)
        for f in 0..<72 {
            let (_, frame) = try Self.render(Self.pool(wind: 0.3, seconds: Double(f) / 24, camera: view),
                                            CGSize(width: 640, height: 400), samples: 24)
            Self.save(frame, String(format: "reel-%03d", f))
        }
    }
}
