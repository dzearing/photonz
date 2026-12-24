import Foundation
import PhotonzCore
import simd

// MARK: - A place's glowing surfaces
//
// A surface that gives off light (the `light` finish: a frosted bulb, a neon
// tube, a lit panel) was only found by a bounce that happened to land on it,
// so a small bright one lit its room in a few wild specks and the camera's
// meter missed it. In a place they are aimed at like its lamps
// (`sampleGlow` in the shader): their triangles as they stand in the world,
// each picked as often as the light it gives.

extension LightTransport {
    /// The most triangles aimed at: the ones that give the most.
    static let mostGlowTriangles = 65_536

    /// Four `float4`s a triangle, its corners (the first's w the running
    /// total up to 1) and its light, and all their light together (each
    /// one's brightness times its area).
    static func glowTriangles(_ solids: [(LitSolid, LitMesh)]) -> (list: [SIMD4<Float>], total: Float) {
        var found: [(gives: Float, a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>, light: SIMD3<Float>)] = []
        for (solid, mesh) in solids {
            guard case let .mesh(_, size) = solid.shape else { continue }
            let lights = mesh.surfaces.map { surface -> SIMD3<Float> in
                guard !surface.isDisplay, surface.transmission <= 0 else { return .zero }
                let own = emissionEntry(surface.layers, color: surface.color)
                return surface.color * max(surface.emission, 0) + SIMD3(own.x, own.y, own.z)
            }
            guard lights.contains(where: { $0.max() > 0 }) else { continue }
            let scale = Float(meshScale(extent: mesh.extent, size: size))
            let (r0, r1, r2) = solid.rotationRows
            let rows = [v4(r0), v4(r1), v4(r2)].map { SIMD3($0.x, $0.y, $0.z) }, p = v4(solid.position)
            func placed(_ v: SIMD3<Float>) -> SIMD3<Float> {
                SIMD3(simd_dot(rows[0], v), simd_dot(rows[1], v), simd_dot(rows[2], v)) * scale + SIMD3(p.x, p.y, p.z)
            }
            for t in mesh.surfaceOfTriangle.indices {
                let s = Int(mesh.surfaceOfTriangle[t])
                guard s < lights.count, lights[s].max() > 0 else { continue }
                let a = placed(mesh.positions[t * 3]), b = placed(mesh.positions[t * 3 + 1]), c = placed(mesh.positions[t * 3 + 2])
                let gives = simd_dot(lights[s], SIMD3(0.2126, 0.7152, 0.0722)) * simd_length(simd_cross(b - a, c - a)) / 2
                if gives > 0, gives.isFinite { found.append((gives, a, b, c, lights[s])) }
            }
        }
        if found.count > mostGlowTriangles { found = Array(found.sorted { $0.gives > $1.gives }.prefix(mostGlowTriangles)) }
        let total = found.reduce(Float(0)) { $0 + $1.gives }
        guard total > 0 else { return ([], 0) }
        var list: [SIMD4<Float>] = [], run: Float = 0
        list.reserveCapacity(found.count * 4)
        for (i, f) in found.enumerated() {
            run += f.gives / total
            list += [SIMD4(f.a, i == found.count - 1 ? 1 : run), SIMD4(f.b, 0), SIMD4(f.c, 0), SIMD4(f.light, 0)]
        }
        return (list, total)
    }
}
