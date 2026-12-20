import Foundation
import Metal
import PhotonzCore
import simd

// MARK: - A lamp on a model flares the lens
//
// The lens's flare answers the lights placed in a scene. A lamp on a model is
// a surface that gives off light, not one of those, so it says how much of a
// beam it has (`MaterialTuning.beam`) and is read here as points over its
// surface, each shining along its own facing. `lensLights` then asks, for
// each lamp, how squarely the camera looks into those points and how many it
// can see: the flare comes up as the camera lines up with the beam and fades
// as it passes, and a lamp behind a wall or a wheel has none.

extension LightTransport {
    /// One lamp: its points in the list (first, how many), and its colour
    /// with how strong its flare is looking straight into it.
    struct GPULamp {
        var span: SIMD4<UInt32>
        var color: SIMD4<Float>
    }
    /// A point on a lamp, in the room: where (w its share of the lamp), and
    /// which way it faces.
    struct GPULampPoint {
        var at: SIMD4<Float>
        var facing: SIMD4<Float>
    }

    /// The most lamps that flare at once, brightest first.
    static let mostLamps = 24
    /// Points read over one lamp.
    static let lampPoints = 64
    /// How narrow a beam is: a power of the cosine off its axis, half as
    /// bright 11 degrees to the side, as a headlamp's is.
    static let lampLobe: Float = 40
    /// The light, in lit panels, whose full beam flares as a bare bulb does.
    static let lampBrightness = 10.0

    /// The lamps with a beam among `solids`' surfaces, placed in the room.
    static func lamps(_ solids: [(LitSolid, LitMesh)]) -> (lamps: [GPULamp], points: [GPULampPoint]) {
        var found: [(strength: Float, lamp: GPULamp, points: [GPULampPoint])] = []
        for (solid, mesh) in solids {
            guard case let .mesh(_, size) = solid.shape else { continue }
            let strengths = mesh.surfaces.map { surface -> Float in
                guard !surface.isDisplay, let layers = surface.layers?.bounded,
                      let beam = layers.beam, beam > 0, let light = layers.emission, light > 0 else { return 0 }
                // Its colour is how much of that light it gives: a dipped
                // lamp flares as little as it lights.
                let given = Double(min(max(surface.color.max(), 0), 1))
                return Float(beam * min(light * given / lampBrightness, 1.5))
            }
            guard strengths.contains(where: { $0 > 0 }) else { continue }
            let scale = Float(meshScale(extent: mesh.extent, size: size))
            guard scale > 0 else { continue }
            var triangles = [[Int]](repeating: [], count: mesh.surfaces.count)
            mesh.surfaceOfTriangle.withUnsafeBufferPointer { of in
                for t in of.indices {
                    let s = Int(of[t])
                    if s < strengths.count, strengths[s] > 0 { triangles[s].append(t) }
                }
            }
            let (r0, r1, r2) = solid.rotationRows
            let rows = [v4(r0), v4(r1), v4(r2)].map { SIMD3($0.x, $0.y, $0.z) }
            let stands = v4(solid.position)
            func turned(_ v: SIMD3<Float>) -> SIMD3<Float> {
                SIMD3(simd_dot(rows[0], v), simd_dot(rows[1], v), simd_dot(rows[2], v))
            }
            for (s, own) in triangles.enumerated() where !own.isEmpty {
                let points = spread(over: own, of: mesh).map { at, facing in
                    GPULampPoint(at: SIMD4(turned(at) * scale + SIMD3(stands.x, stands.y, stands.z), 0),
                                 facing: SIMD4(turned(facing), 0))
                }
                guard let most = strongest(points), most > 0 else { continue }
                let weighed = points.map { p in
                    var p = p
                    p.at.w = 1 / (most * Float(points.count))
                    return p
                }
                let c = mesh.surfaces[s].color
                found.append((strengths[s], GPULamp(span: .zero, color: SIMD4(c.x, c.y, c.z, strengths[s])), weighed))
            }
        }
        // Brightest first; ties keep the order they were made in, so the
        // same lamps flare on every frame.
        let kept = found.enumerated().sorted { ($1.element.strength, $0.offset) < ($0.element.strength, $1.offset) }
            .prefix(mostLamps).map(\.element)
        var lamps: [GPULamp] = [], points: [GPULampPoint] = []
        for (_, lamp, own) in kept {
            var lamp = lamp
            lamp.span = SIMD4(UInt32(points.count), UInt32(own.count), 0, 0)
            lamps.append(lamp)
            points += own
        }
        return (lamps, points)
    }

    /// `lampPoints` points spread evenly by area over `triangles`, each with
    /// the way the surface faces there. The same points every frame.
    private static func spread(over triangles: [Int], of mesh: LitMesh) -> [(SIMD3<Float>, SIMD3<Float>)] {
        func corners(_ t: Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
            (mesh.positions[t * 3], mesh.positions[t * 3 + 1], mesh.positions[t * 3 + 2])
        }
        var areas: [Float] = [], total: Float = 0
        for t in triangles {
            let (a, b, c) = corners(t)
            total += simd_length(simd_cross(b - a, c - a)) / 2
            areas.append(total)
        }
        guard total > 0 else { return [] }
        var out: [(SIMD3<Float>, SIMD3<Float>)] = [], k = 0
        for i in 0..<lampPoints {
            let want = (Float(i) + 0.5) / Float(lampPoints) * total
            while k < areas.count - 1, areas[k] < want { k += 1 }
            let t = triangles[k]
            let (a, b, c) = corners(t)
            let n = mesh.normals[t * 3] + mesh.normals[t * 3 + 1] + mesh.normals[t * 3 + 2]
            guard simd_length_squared(n) > 1e-12 else { continue }
            out.append(((a + b + c) / 3, simd_normalize(n)))
        }
        return out
    }

    /// How much of the beam goes the way most of it does, so a lamp flares
    /// alike whatever its shape.
    private static func strongest(_ points: [GPULampPoint]) -> Float? {
        points.map { p in
            points.reduce(Float(0)) { $0 + pow(max(simd_dot($1.facing, p.facing), 0), lampLobe) } / Float(points.count)
        }.max()
    }
}
