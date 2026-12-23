import CoreGraphics
import Foundation
import Metal
import simd
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Small forms seen close up are lit as big ones are. A ray leaving a mesh
/// starts a hair off it, so it does not meet the face it left; that hair is
/// a share of the triangle it left, not a fixed few millimetres. Until
/// 2026-12-23 it was fixed at about 4 mm, so the cracks between a creature's
/// scales neither cast nor caught a shadow and a sculpt drawn close up looked
/// like flat chips.
@Suite("Shadows between small forms", .serialized)
struct FineShadowTests {
    /// A slab of tiles, 5 across, a crack `0.2` of a tile wide and as deep
    /// between each and the next, fine triangles all over. One wide.
    static func tiles(_ steps: Int = 150) -> LitMesh {
        func height(_ x: Float) -> Float {
            let f = x * 5 - (x * 5).rounded(.down), side = min(f, 1 - f)
            return side < 0.1 ? 0 : min(1, (side - 0.1) / 0.03) * 0.05
        }
        func at(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let x = Float(i) / Float(steps), y = Float(j) / Float(steps)
            return SIMD3(x - 0.5, y - 0.5, height(x))
        }
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        for i in 0..<steps {
            for j in 0..<steps {
                let a = at(i, j), b = at(i + 1, j), c = at(i + 1, j + 1), d = at(i, j + 1)
                let n = simd_normalize(simd_cross(b - a, d - a))
                positions += [a, b, c, a, c, d]
                normals += Array(repeating: n, count: 6)
            }
        }
        return LitMesh(positions: positions, normals: normals, uvs: Array(repeating: .zero, count: positions.count),
                       surfaceOfTriangle: Array(repeating: 0, count: positions.count / 3),
                       surfaces: [LitMesh.Surface(color: SIMD3(0.6, 0.6, 0.6), roughness: 0.9, metalness: 0,
                                                  clearcoat: 0, emission: 0, picture: nil, isDisplay: false)],
                       surfaceNames: ["Clay"], extent: SIMD3(1, 1, 0.05))
    }

    /// How light the picture is along a line across the tiles, `wide` metres
    /// of them, a low sun from the left.
    static func across(_ wide: Double, with lt: LightTransport) throws -> [Double] {
        let camera = LitCamera(position: Vec3(0, 0, wide * 3), target: .zero, fieldOfView: 16)
        let scene = LitScene(camera: camera,
                             lights: [.sun(from: Vec3(-2, 0.3, 1.1), intensity: 3, angularSize: 1)],
                             solids: [LitSolid(name: "Tiles", shape: .mesh("tiles", size: Vec3(wide, wide, wide * 0.05)),
                                               position: .zero, material: LitStudio.card)],
                             air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0), ambient: 0.004)
        let quality = LightTransport.Quality(samples: 24, airSteps: 1, bounces: 1, samplesPerPass: 8)
        let frame = try #require(lt.render(scene, size: LightTransportMeasureTests.size, quality: quality,
                                           meshes: ["tiles": tiles()]))
        let s = LightTransportMeasureTests.Shot(frame.image)
        return try stride(from: -0.38, through: 0.38, by: 0.01).map { x in
            s.mean(try LightTransportMeasureTests.onScreen(Vec3(x * wide, 0, wide * 0.02), camera))
        }
    }

    @Test("Cracks a millimetre wide are as dark as the same cracks a hand wide")
    func smallCracksHoldTheirShadows() throws {
        // Its own renderer: another suite drawing with a shared one while its
        // shaders are still being made gets a picture with no meshes in it.
        let lt = try #require(LightTransport())
        let big = try Self.across(4, with: lt), small = try Self.across(0.03, with: lt)
        let light = big.max() ?? 0, dark = big.min() ?? 0
        #expect(dark < light * 0.5, "a big tile's crack is in shadow: \(dark) of \(light)")
        let apart = zip(big, small).map { abs($0 - $1) }
        #expect((apart.max() ?? 1) < light * 0.2, "furthest apart \(apart.max() ?? 0) of \(light)")
        #expect((small.min() ?? 1) < light * 0.5, "a small tile's crack is in shadow: \(small.min() ?? 0) of \(light)")
    }

    /// A shader the mesh passes cannot be made from is not an error anywhere
    /// else: the meshes are simply missing from the picture.
    @Test("The shaders that meet meshes are made, by the chip's ray tracing and in software",
          arguments: ["#define HAS_MESH 1\n", "#define HAS_MESH 1\n#define SOFT_MESH 1\n"])
    func meshShadersCompile(defines: String) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        guard defines.contains("SOFT_MESH") || device.supportsRaytracing else { return }
        _ = try device.makeLibrary(source: defines + LightTransport.source, options: nil)
    }
}
