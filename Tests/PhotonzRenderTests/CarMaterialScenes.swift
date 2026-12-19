import CoreGraphics
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import simd

/// A sphere and a car-like body under the studio preset
/// (`SceneLight.studio`): what the car materials are judged on, traced
/// (`CarMaterialRenderTests`) and in the modelling view's Textured mode
/// (`TexturedStudioTests`), from one camera.
enum CarStudio {
    static let size = CGSize(width: 1280, height: 640)

    /// The body is 2.2 m long, the ball 0.7 m across, both on the ground.
    static let camera = LitCamera(position: Vec3(1.1, 1.15, 4.4), target: Vec3(0.15, 0.33, 0), fieldOfView: 24)
    static let ballAt = Vec3(-1.35, 0.35, 0.25)
    static let ballRadius = 0.35
    static let bodyAt = Vec3(0.62, 0, -0.1)

    static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Adds a grid of points (closed round `across`) as `name`.
    static func add(_ name: String, to mesh: inout PrimitiveMesh, rows: Int, across: Int,
                    _ point: (Int, Int) -> SIMD3<Float>) {
        let base = UInt32(mesh.positions.count)
        var p = [[SIMD3<Float>]]()
        for j in 0...rows { p.append((0...across).map { point(j, $0 % across) }) }
        for j in 0...rows {
            for i in 0...across {
                let a = p[min(j + 1, rows)][i] - p[max(j - 1, 0)][i]
                let b = p[j][(i + 1) % across] - p[j][(i + across - 1) % across]
                var n = simd_cross(a, b)
                let l = simd_length(n)
                n = l > 1e-9 ? n / l : SIMD3(j == 0 ? -1 : 1, 0, 0)
                mesh.positions.append(p[j][i])
                mesh.normals.append(n)
                mesh.uvs.append(SIMD2(Float(i) / Float(across), Float(j) / Float(rows)))
            }
        }
        var indices: [UInt32] = []
        let w = UInt32(across + 1)
        for j in 0..<UInt32(rows) {
            for i in 0..<UInt32(across) {
                let a = base + j * w + i
                indices += [a, a + w, a + 1, a + 1, a + w, a + w + 1]
            }
        }
        mesh.surfaces.append(PrimitiveMesh.Surface(name: name, indices: indices))
    }

    /// A lofted tube: at each station `(x, half width, bottom, top)` a
    /// superellipse, closed to a rounded nose at both ends.
    static func loft(_ name: String, to mesh: inout PrimitiveMesh, from x0: Double, to x1: Double, power: Double = 2.8,
                     half: @escaping (Double) -> Double, low: @escaping (Double) -> Double,
                     high: @escaping (Double) -> Double) {
        add(name, to: &mesh, rows: 160, across: 160) { j, i in
            // Stations bunch at the ends, so the noses are round.
            let t = 0.5 - 0.5 * cos(Double(j) / 160 * .pi)
            let x = x0 + (x1 - x0) * t
            let end = pow(max(1 - pow(abs(2 * t - 1), 3), 0), 1 / 2.6)
            let a = Double(i) / 160 * 2 * .pi
            let c = cos(a), s = sin(a)
            func se(_ v: Double) -> Double { (v < 0 ? -1 : 1) * pow(abs(v), 2 / power) }
            let mid = (low(x) + high(x)) / 2, tall = (high(x) - low(x)) / 2
            return SIMD3(Float(x), Float(mid + tall * se(s) * end), Float(half(x) * se(c) * end))
        }
    }

    static func ballMesh() -> PrimitiveMesh {
        var mesh = PrimitiveMesh()
        add("Ball", to: &mesh, rows: 96, across: 160) { j, i in
            let v = Double(j) / 96 * .pi, u = -Double(i) / 160 * 2 * .pi
            return SIMD3(Float(ballAt.x + ballRadius * sin(v) * cos(u)), Float(ballAt.y + ballRadius * cos(v)),
                         Float(ballAt.z + ballRadius * sin(v) * sin(u)))
        }
        return mesh
    }

    /// A low body with a hood, a cabin and haunches, wearing one material.
    static func bodyMesh() -> PrimitiveMesh {
        var mesh = PrimitiveMesh()
        loft("Body", to: &mesh, from: bodyAt.x - 1.1, to: bodyAt.x + 1.1,
             half: { x in
                 let l = x - bodyAt.x
                 return 0.44 + 0.035 * smooth(0.3, 0.75, abs(l))
             },
             low: { _ in 0.05 },
             high: { x in
                 let l = x - bodyAt.x
                 return 0.36 + 0.05 * smooth(-1.0, -0.5, l) + 0.2 * smooth(-0.62, -0.15, l) * (1 - smooth(0.2, 0.85, l))
             })
        // The body's middle stands at `bodyAt.z`.
        for k in mesh.positions.indices { mesh.positions[k].z += Float(bodyAt.z) }
        return mesh
    }

    static func joined(_ a: PrimitiveMesh, _ b: PrimitiveMesh) -> PrimitiveMesh {
        var m = a
        let base = UInt32(a.positions.count)
        m.positions += b.positions
        m.normals += b.normals
        m.uvs += b.uvs
        m.surfaces += b.surfaces.map { PrimitiveMesh.Surface(name: $0.name, indices: $0.indices.map { $0 + base }) }
        let (lo, hi) = m.bounds
        m.extent = hi - lo
        return m
    }

    static let both = joined(ballMesh(), bodyMesh())

    /// As the tracer takes it, centred on its bounds.
    static func lit(_ mesh: PrimitiveMesh, color: SIMD3<Float> = SIMD3(1, 1, 1)) -> LitMesh {
        let (lo, hi) = mesh.bounds
        let middle = (lo + hi) / 2
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = []
        var of: [UInt16] = []
        for (k, surface) in mesh.surfaces.enumerated() {
            for i in surface.indices {
                positions.append(mesh.positions[Int(i)] - middle)
                normals.append(mesh.normals[Int(i)])
                uvs.append(mesh.uvs[Int(i)])
            }
            of += [UInt16](repeating: UInt16(k), count: surface.indices.count / 3)
        }
        var out = LitMesh(positions: positions, normals: normals, uvs: uvs, surfaceOfTriangle: of,
                          surfaces: mesh.surfaces.map { _ in LitMesh.Surface(color: color) },
                          surfaceNames: mesh.surfaces.map(\.name), extent: hi - lo)
        out.middle = middle
        return out
    }

    /// Where `mesh` stands so its points are where they were made.
    static func standing(_ name: String, _ mesh: PrimitiveMesh) -> LitSolid {
        let (lo, hi) = mesh.bounds
        let m = (lo + hi) / 2, e = hi - lo
        return LitSolid(name: name, shape: .mesh(name, size: Vec3(Double(e.x), Double(e.y), Double(e.z))),
                        position: Vec3(Double(m.x), Double(m.y), Double(m.z)))
    }
}

extension CarStudio {
    /// The same two bodies in the room the app itself builds for the studio
    /// preset: its paper sweep running up behind them, nothing of a corner.
    static func tracedOnSweep(_ lt: LightTransport, _ material: NaturalMaterial, hex: String,
                              quality: LightTransport.Quality, size: CGSize) -> CGImage? {
        let light = SceneLight.studio
        // The app's own scene, empty: its wall, its sweep and its lights.
        var made = LitStage.scene(canvas: CGSize(width: 6400, height: 1600), light: light, setPicture: nil, pieces: [],
                                  seconds: 0)
        guard let floor = made.solids.first(where: { $0.name == LitStage.floorName }), let shape = light.floor,
              let swept = DocumentRenderer.sweptFloor(floor, floor: shape) else { return nil }
        // Its floor at the bodies' feet, its wall behind them.
        let lift = Vec3(0, -LitStage.floorTop(floor), -2.2)
        for i in made.solids.indices { made.solids[i].position = made.solids[i].position + lift }
        for i in made.lights.indices { made.lights[i].position = made.lights[i].position + lift }
        made.solids.append(standing("Both", both))
        made.camera = camera
        made.lens = LitLens(bloom: 0, flare: 0, exposure: 0)
        let mesh = lit(both, color: LightTransport.linear(LitMaterial(colorHex: hex).rgb)).wearing(material)
        return lt.render(made, size: size, quality: quality, meshes: ["Both": mesh, LitStage.sweepMeshName: swept])?.image
    }

    /// The test scene as it is traced: the two bodies wearing `mesh`'s
    /// surfaces on the studio preset's floor, under its lights.
    static func scene(light: SceneLight = .studio) -> LitScene {
        let floor = light.floor ?? SceneFloor()
        let gloss = floor.gloss
        let made = LitStage.light(light, width: LitStage.wallHeight * 2, height: LitStage.wallHeight)
        return LitScene(
            camera: camera, lights: [made],
            solids: [.box(size: Vec3(14, 0.1, 14), at: Vec3(0, -0.05, 0),
                          material: LitMaterial(colorHex: floor.colorHex, roughness: 0.9 - 0.87 * gloss, clearcoat: gloss),
                          name: "Floor"),
                     standing("Both", both)],
            air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0, exposure: 0),
            ambient: 0.015 + 0.1 * (1 - light.strength), environment: light.environment)
    }

    static func traced(_ lt: LightTransport, _ material: NaturalMaterial?, hex: String,
                       quality: LightTransport.Quality, size: CGSize = size, light: SceneLight = .studio) -> CGImage? {
        var mesh = lit(both, color: LightTransport.linear(LitMaterial(colorHex: hex).rgb))
        if let material { mesh = mesh.wearing(material) }
        return lt.render(scene(light: light), size: size, quality: quality, meshes: ["Both": mesh])?.image
    }
}
