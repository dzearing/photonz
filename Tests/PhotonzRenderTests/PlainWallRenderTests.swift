import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A plain painted wall is one even colour at final quality, in straight
/// light and in light bounced off the room
/// (`architectural-surfaces-textured-painted-walls-ma`).
@Suite("Plain walls render", .serialized)
struct PlainWallRenderTests {
    static let paint = LitMaterial(colorHex: "#EDEAE4", roughness: 0.9)

    /// The mean colour of each `side` pixel block of a picture, linear.
    static func blocks(_ image: CGImage, _ side: Int = 16) throws -> [SIMD3<Double>] {
        let l = try #require(PhotoMaterialLibrary.linearPixels(image))
        let across = image.width / side, down = image.height / side
        var out: [SIMD3<Double>] = []
        for y in 0..<down {
            for x in 0..<across {
                var total = SIMD3<Double>.zero
                for j in 0..<side {
                    for k in 0..<side {
                        let i = ((y * side + j) * image.width + x * side + k) * 3
                        total += SIMD3(Double(l.rgb[i]), Double(l.rgb[i + 1]), Double(l.rgb[i + 2]))
                    }
                }
                out.append(total / Double(side * side))
            }
        }
        return out
    }

    static func spread(_ v: [Double]) -> Double {
        let m = v.reduce(0, +) / Double(v.count)
        return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot() / max(m, 1e-9)
    }

    static func quality(_ samples: Int) -> LightTransport.Quality {
        var q = LightTransport.Quality.still
        q.samples = samples
        return q
    }

    static func scene(_ solids: [LitSolid], camera: LitCamera, lights: [LitLight], sky: LitEnvironment?) -> LitScene {
        var s = LitScene(camera: camera, lights: lights, solids: solids, air: LitAir(density: 0, dust: 0),
                         ambient: 0, environment: sky)
        s.lens = LitLens(bloom: 0, flare: 0)
        return s
    }

    @Test func anEvenlyLitWallIsOneColourAllOver() throws {
        let lt = try #require(LightTransport())
        let wall = LitSolid.box(size: Vec3(40, 40, 0.2), at: Vec3(0, 0, -0.1), material: Self.paint, name: "wall")
        let s = Self.scene([wall], camera: LitCamera(position: Vec3(0, 0, 4), target: .zero, fieldOfView: 30),
                           lights: [.sun(from: Vec3(0, 0.6, 1), intensity: 0.8)], sky: nil)
        let image = try #require(lt.render(s, size: CGSize(width: 384, height: 384), quality: Self.quality(16))).image
        // Beside the eight round it, so a sheen easing across the wall is no
        // mottle.
        let b = try Self.blocks(image).map(\.y), across = 384 / 16
        var off: [Double] = []
        for y in 1..<(across - 1) {
            for x in 1..<(across - 1) {
                var near = 0.0
                for j in -1...1 { for k in -1...1 where j != 0 || k != 0 { near += b[(y + j) * across + x + k] / 8 } }
                off.append((b[y * across + x] - near) / near)
            }
        }
        let uneven = (off.map { $0 * $0 }.reduce(0, +) / Double(off.count)).squareRoot()
        print("[wall] evenly lit, unevenness \(uneven)")
        #expect(uneven < 0.004, "a plain wall is mottled: \(uneven)")
    }

    @Test func bouncedLightKeepsOneHueHoweverManySamples() throws {
        // A white wall over a tan floor, all its light bounced. Kept as half
        // floats, the average drifted a different way for each colour and
        // the wall went pink here and green there.
        let lt = try #require(LightTransport())
        let solids: [LitSolid] = [
            .box(size: Vec3(40, 40, 0.2), at: Vec3(0, 0, -0.1), material: Self.paint, name: "wall"),
            .box(size: Vec3(40, 0.2, 40), at: Vec3(0, -1.6, 20), material: LitMaterial(colorHex: "#D8C4AC", roughness: 0.9), name: "floor"),
        ]
        let s = Self.scene(solids, camera: LitCamera(position: Vec3(0, 0, 4), target: .zero, fieldOfView: 24),
                           lights: [.sun(from: Vec3(0, 1, -0.001), intensity: 3)], sky: nil)
        func rows(_ samples: Int) throws -> Double {
            let image = try #require(lt.render(s, size: CGSize(width: 256, height: 128), quality: Self.quality(samples))).image
            let b = try Self.blocks(image)
            // Along each row the light is the same, so its hue should be.
            let across = 256 / 16
            return (0..<(b.count / across)).map { y in
                Self.spread((0..<across).map { b[y * across + $0].x / max(b[y * across + $0].z, 1e-6) })
            }.max() ?? 0
        }
        let few = try rows(64), many = try rows(1536)
        print("[wall] hue unevenness in bounced light: \(few) at 64 samples, \(many) at 1536")
        #expect(many < 0.006, "bounced light changes hue across the wall: \(many)")
        #expect(many < few + 0.002)
    }
}
