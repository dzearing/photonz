import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A lit set seen from round the side
/// (`the-wall-of-a-lit-set-never-ends-in-view-when-th`): no pixel looks past
/// the wall or over it, its picture runs on with no seam, and the frame
/// seen straight on is the frame it was before the set carried on.
@Suite("A lit set never ends in view", .serialized)
struct LitBackdropRenderTests {
    static let canvas = CGSize(width: 1280, height: 720)
    static let small = CGSize(width: 320, height: 180)

    struct Set {
        var scene: LitScene
        var pictures: [String: CGImage]
        var meshes: [String: LitMesh]

        func shot(_ lt: LightTransport, size: CGSize = small, quality: LightTransport.Quality,
                  carriedOn: Bool = true) throws -> LightTransport.Frame {
            var scene = scene
            if !carriedOn { scene.backdrop = nil }
            return try #require(lt.render(scene, size: size, quality: quality, pictures: pictures, meshes: meshes,
                                          depths: true), "\(lt.lastFailure ?? "")")
        }
    }

    /// A picture `w` by `h` coloured point by point, 0 to 1 across and down.
    static func picture(_ w: Int = 320, _ h: Int = 180, _ colour: (Double, Double) -> (Double, Double, Double)) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let c = colour((Double(x) + 0.5) / Double(w), (Double(y) + 0.5) / Double(h))
                bytes[(y * w + x) * 4] = UInt8(min(max(c.0, 0), 1) * 255)
                bytes[(y * w + x) * 4 + 1] = UInt8(min(max(c.1, 0), 1) * 255)
                bytes[(y * w + x) * 4 + 2] = UInt8(min(max(c.2, 0), 1) * 255)
            }
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try bytes.withUnsafeMutableBytes { raw in
            let ctx = try #require(CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                             bytesPerRow: w * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(ctx.makeImage())
        }
    }

    static func view(swing: Double = 0, tip: Double = 0, focal: Double = 50) -> SceneCamera {
        var view = SceneCamera()
        view.lens = CameraLens()
        view.perspective = CameraLens.angleOfView(focalLength: focal)
        view.swing = swing
        view.tip = tip
        return view
    }

    /// The triage's set: amber wall and floor under a soft window light and
    /// an overcast sky, `wall` its picture.
    static func set(_ view: SceneCamera?, floor: SceneFloor? = SceneFloor(gloss: 0, colorHex: "#B08040", sweep: 0.25),
                    wall: CGImage? = nil, sky: Bool = true, pieces: [LitStagePiece] = [],
                    piecePictures: [String: CGImage] = [:]) throws -> Set {
        var light = SceneLight(angle: 140, altitude: 42, softness: 0.55, strength: 0.7)
        light.real = .area
        light.haze = 0
        light.floor = floor
        if sky { light.environment = LitEnvironment(.overcast, intensity: 0.35) }
        var pictures = piecePictures
        pictures["set"] = try wall ?? picture { _, _ in (0.69, 0.5, 0.25) }
        let scene = LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: pieces, seconds: 0, view: view)
        var meshes: [String: LitMesh] = [:]
        if let floor, let swept = scene.solids.first(where: { $0.name == LitStage.floorName }),
           let mesh = DocumentRenderer.sweptFloor(swept, floor: floor.bounded) {
            meshes[LitStage.sweepMeshName] = mesh
        }
        return Set(scene: scene, pictures: pictures, meshes: meshes)
    }

    static func bytes(_ image: CGImage) throws -> [UInt8] {
        let w = image.width, h = image.height
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try out.withUnsafeMutableBytes { raw in
            let ctx = try #require(CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                             bytesPerRow: w * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return out
    }

    // MARK: Nothing past the wall

    static let quick = LightTransport.Quality(samples: 1, airSteps: 4, bounces: 0, samplesPerPass: 1)

    @Test func noPixelLooksPastTheWallOrOverItFromAnyCameraInReach() throws {
        let lt = try #require(LightTransport())
        let floors: [SceneFloor?] = [nil, SceneFloor(gloss: 0.85, colorHex: "#B08040"),
                                     SceneFloor(gloss: 0, colorHex: "#B08040", sweep: 0.25)]
        var past = 0
        for floor in floors {
            for swing in [-45.0, -25, 0, 25, 45] {
                for tip in [-30.0, 0, 30] {
                    for focal in [24.0, 50] {
                        let set = try Self.set(Self.view(swing: swing, tip: tip, focal: focal), floor: floor)
                        let depth = try #require(try set.shot(lt, quality: Self.quick).depth)
                        let missed = depth.filter { $0 >= 49.9 }.count
                        #expect(missed == 0, "swing \(swing) tip \(tip) lens \(focal): \(missed) pixels look past the set")
                        if swing == 25, tip == 0, focal == 50 {
                            // And that today's set, with nothing carried on, does.
                            let before = try #require(try set.shot(lt, quality: Self.quick, carriedOn: false).depth)
                            past += before.filter { $0 >= 49.9 }.count
                        }
                    }
                }
            }
        }
        #expect(past > 1000, "the bar no longer catches a wall that ends (\(past))")
    }

    // MARK: Straight on, the same frame

    @Test(arguments: [0.0, 0.25])
    func theStraightOnFrameIsTheFrameItWas(_ sweep: Double) throws {
        let lt = try #require(LightTransport())
        let card = try Self.picture(60, 60) { _, _ in (0.3, 0.5, 0.8) }
        for (gloss, focal) in [(0.0, 50.0), (0.85, 50), (1, 24)] {
            let set = try Self.set(Self.view(focal: focal),
                                   floor: SceneFloor(gloss: gloss, colorHex: "#6A5038", sweep: sweep > 0 ? sweep : nil),
                                   pieces: [LitStagePiece(name: "c", frame: CGRect(x: 500, y: 260, width: 280, height: 280), lift: 40)],
                                   piecePictures: ["c": card])
            let size = CGSize(width: 480, height: 270)
            let now = try Self.bytes(try set.shot(lt, size: size, quality: .export).image)
            let was = try Self.bytes(try set.shot(lt, size: size, quality: .export, carriedOn: false).image)
            let most = zip(now, was).map { abs(Int($0) - Int($1)) }.max() ?? 255
            print("[backdrop] straight on, gloss \(gloss), sweep \(sweep), \(focal) mm: at most \(most) levels apart")
            #expect(most <= 1, "gloss \(gloss), sweep \(sweep), \(focal) mm: \(most) levels")
        }
    }

    // MARK: No seam

    /// The biggest step in brightness between neighbouring columns (or rows)
    /// across the wall's old edge, against the steps to each side of it.
    static func step(_ image: CGImage, along rows: Range<Int>, at edge: Int, reach: Int = 14) throws -> (edge: Double, near: Double) {
        let b = try bytes(image), w = image.width
        func column(_ x: Int) -> Double {
            rows.reduce(0.0) { $0 + Double(b[($1 * w + x) * 4]) + Double(b[($1 * w + x) * 4 + 1]) + Double(b[($1 * w + x) * 4 + 2]) }
                / Double(rows.count * 3)
        }
        func jump(_ x: Int) -> Double { abs(column(x + 1) - column(x - 1)) }
        let at = (edge - 2...edge + 2).map(jump).max() ?? 0
        let near = (3...reach).flatMap { [jump(edge - $0), jump(edge + $0)] }.max() ?? 0
        return (at, near)
    }

    @Test func thePictureOnTheWallRunsOnPastItsEdgeWithNoSeam() throws {
        let lt = try #require(LightTransport())
        // A gradient that is still changing at every edge.
        let gradient = try Self.picture { x, y in (0.15 + 0.7 * x, 0.35 + 0.3 * y, 0.85 - 0.6 * x) }
        for floor in [nil, SceneFloor(gloss: 0, colorHex: "#B08040", sweep: 0.25)] {
            let set = try Self.set(Self.view(swing: 25), floor: floor, wall: gradient)
            let size = CGSize(width: 640, height: 360)
            let shot = try set.shot(lt, size: size, quality: .export)
            let drop = try #require(set.scene.backdrop)
            let end = try #require(set.scene.camera.project(Vec3(-drop.halfWidth, 0.5, 0), in: size))
            let (edge, near) = try Self.step(shot.image, along: 100..<150, at: Int(end.x))
            print(String(format: "[backdrop] the wall's end at %.0f: a step of %.2f levels, %.2f beside it", end.x, edge, near))
            #expect(edge <= near + 1.5, "a seam of \(edge) levels against \(near)")
        }
    }

    /// A glossy floor past the wall's end: no strip of the floor's own back
    /// shows between it and the wall, and the wall mirrored in it runs on
    /// too. The sky is a hard blue here and the set amber, so any of it seen
    /// is a pixel bluer than it is red.
    @Test func aGlossyFloorMirrorsTheWallCarriedOn() throws {
        let lt = try #require(LightTransport())
        var set = try Self.set(Self.view(swing: 30, tip: 6), floor: SceneFloor(gloss: 1, colorHex: "#3A2A18"), sky: false)
        set.scene.backgroundHex = "#0030FF"
        set.scene.backgroundIntensity = 0.4
        let size = CGSize(width: 640, height: 360)
        func blue(_ carriedOn: Bool) throws -> Int {
            let b = try Self.bytes(try set.shot(lt, size: size, quality: .export, carriedOn: carriedOn).image)
            return stride(from: 0, to: b.count, by: 4).filter { Int(b[$0 + 2]) > Int(b[$0]) + 10 }.count
        }
        let now = try blue(true), was = try blue(false)
        print("[backdrop] a glossy floor: \(now) pixels of sky, \(was) before")
        #expect(was > 5000, "the bar no longer catches a wall that ends")
        #expect(now == 0)
        // And across the mirrored end, no line.
        let shot = try set.shot(lt, size: size, quality: .export)
        let drop = try #require(set.scene.backdrop), top = try #require(drop.floorTop)
        let end = try #require(set.scene.camera.project(Vec3(-drop.halfWidth, top - 0.45, 0), in: size))
        let row = Int(end.y)
        #expect(row > 8 && row < 350)
        let (edge, near) = try Self.step(shot.image, along: row - 4..<row + 4, at: Int(end.x))
        print(String(format: "[backdrop] the mirrored end at %.0f, %d: a step of %.2f levels, %.2f beside it", end.x, row, edge, near))
        #expect(edge <= near + 1.5)
    }

    @Test func thePictureKeepsItsPlaceAndSize() throws {
        let lt = try #require(LightTransport())
        // A white disc's middle, a quarter of the way in.
        let disc = try Self.picture(640, 360) { x, y in
            hypot((x - 0.25) * 16 / 9, y - 0.4) < 0.08 ? (1, 1, 1) : (0.1, 0.1, 0.1)
        }
        let set = try Self.set(Self.view(swing: 25), floor: nil, wall: disc)
        let size = CGSize(width: 640, height: 360)
        // The disc's middle, half way between its ends: the light falls off
        // across it, so its brightest pixels alone lean toward the lamp.
        func middle(_ carriedOn: Bool) throws -> CGPoint {
            let b = try Self.bytes(try set.shot(lt, size: size, quality: .export, carriedOn: carriedOn).image)
            var xs: [Int] = [], ys: [Int] = []
            for y in 60..<240 {
                for x in 100..<280 where b[(y * 640 + x) * 4] > 110 { xs.append(x); ys.append(y) }
            }
            let x = (try #require(xs.min()) + (try #require(xs.max()))), y = (try #require(ys.min()) + (try #require(ys.max())))
            return CGPoint(x: Double(x) / 2, y: Double(y) / 2)
        }
        let drop = try #require(set.scene.backdrop)
        let want = try #require(set.scene.camera.project(Vec3(-drop.halfWidth * 0.5, drop.halfHeight * 0.2, 0), in: size))
        let now = try middle(true), was = try middle(false)
        print("[backdrop] the disc at \(now), \(was) before, \(want) by the camera")
        #expect(abs(now.x - was.x) <= 0.5 && abs(now.y - was.y) <= 0.5)
        #expect(abs(now.x - want.x) < 5 && abs(now.y - want.y) < 5)
    }
}
