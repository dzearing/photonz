import Foundation
import PhotonzCore
import simd

extension LitMesh {
    /// How much of the light on a lampshade's inside comes out of its cloth.
    static let shadeLetsThrough = 0.55

    /// The mesh with its lamps (`ModeledSolid.lamps`) lit as real lamps are,
    /// and their lights, in the mesh's own place: a lamp's box (its part's
    /// triangles' bounds, wherever its keys have moved it) says where its
    /// bulb is. A glowing bulb's own faces go, as the light is seen as the
    /// bulb and must not stand in its own way; a cloth shade lets its light
    /// through; nothing else of a lamp glows.
    public func lighting(_ lamps: [UUID: LampSpec]) -> (mesh: LitMesh, lights: [LitLight]) {
        guard !lamps.isEmpty, !surfaceParts.isEmpty else { return (self, []) }
        let owner: [UUID?] = surfaceParts.map { $0.flatMap { lamps[$0] == nil ? nil : $0 } }
        guard owner.contains(where: { $0 != nil }) else { return (self, []) }
        func part(_ t: Int) -> UUID? {
            let s = Int(surfaceOfTriangle[t])
            return s < owner.count ? owner[s] : nil
        }
        var lo: [UUID: SIMD3<Float>] = [:], hi: [UUID: SIMD3<Float>] = [:]
        for t in 0..<triangleCount {
            guard let id = part(t) else { continue }
            var a = lo[id] ?? SIMD3(repeating: .infinity), b = hi[id] ?? SIMD3(repeating: -.infinity)
            for k in 0..<3 {
                a = simd_min(a, positions[t * 3 + k])
                b = simd_max(b, positions[t * 3 + k])
            }
            lo[id] = a
            hi[id] = b
        }
        var made = self
        var bulbs: [UUID: [(at: SIMD3<Float>, reach: Float)]] = [:], lights: [LitLight] = []
        for (id, a) in lo.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let b = hi[id], let lamp = lamps[id] else { continue }
            let give = lamp.lights(Vec3(Double(a.x), Double(a.y), Double(a.z)), Vec3(Double(b.x), Double(b.y), Double(b.z)))
            let fade = min(max(partOpacities[id] ?? 1, 0), 1)
            lights += give.map { l in
                var l = l
                l.intensity *= fade
                return l
            }
            bulbs[id] = give.filter { $0.kind == .omni }.map {
                (SIMD3(Float($0.position.x), Float($0.position.y), Float($0.position.z)), Float($0.size) / 2 * 1.3)
            }
        }
        for (i, id) in owner.enumerated() where id != nil && i < made.surfaces.count {
            made.surfaces[i].emission = 0
            made.surfaces[i].layers?.emission = nil
            made.surfaces[i].layers?.beam = nil
            if made.surfaces[i].layers?.sheen ?? 0 > 0, let id, let kind = lamps[id]?.kind, kind == .table || kind == .floor {
                made.surfaces[i].layers?.translucency = Self.shadeLetsThrough
            }
        }
        guard bulbs.values.contains(where: { !$0.isEmpty }) else { return (made, lights) }
        let sunk = sinks.count == positions.count
        made.positions = []; made.normals = []; made.uvs = []; made.surfaceOfTriangle = []; made.sinks = []
        var t = 0
        while t < triangleCount {
            // Whether a triangle is part of a lit bulb.
            func inBulb(_ t: Int) -> Bool {
                guard let id = part(t), let list = bulbs[id], !list.isEmpty else { return false }
                return list.contains { bulb in
                    (0..<3).allSatisfy { simd_distance(positions[t * 3 + $0], bulb.at) <= bulb.reach }
                }
            }
            if inBulb(t) { t += 1; continue }
            var end = t + 1
            while end < triangleCount, !inBulb(end) { end += 1 }
            made.positions += positions[t * 3..<end * 3]
            made.normals += normals[t * 3..<end * 3]
            made.uvs += uvs[t * 3..<end * 3]
            made.surfaceOfTriangle += surfaceOfTriangle[t..<end]
            if sunk { made.sinks += sinks[t * 3..<end * 3] }
            t = end
        }
        return (made, lights)
    }
}
