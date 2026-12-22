import Foundation
import PhotonzCore
import simd

extension LitMesh {
    /// The mesh with every plant part in `plants` moved by the wind as it is
    /// `seconds` into the scene (`PlantSway`): its own box (the part's
    /// triangles' bounds) says where its foot is and how tall it stands.
    /// The same mesh at the clock's start, or with no plant in it.
    public func swaying(_ plants: [UUID: PlantSpec], seconds: Double) -> LitMesh {
        guard !plants.isEmpty, seconds != 0, seconds.isFinite, !surfaceParts.isEmpty else { return self }
        // Which plant each surface is part of.
        let owner: [UUID?] = surfaceParts.map { $0.flatMap { plants[$0] == nil ? nil : $0 } }
        guard owner.contains(where: { $0 != nil }) else { return self }
        let n = triangleCount
        var lo: [UUID: SIMD3<Float>] = [:], hi: [UUID: SIMD3<Float>] = [:]
        for t in 0..<n {
            let s = Int(surfaceOfTriangle[t])
            guard s < owner.count, let part = owner[s] else { continue }
            var a = lo[part] ?? SIMD3(repeating: .infinity), b = hi[part] ?? SIMD3(repeating: -.infinity)
            for k in 0..<3 {
                let p = positions[t * 3 + k]
                a = simd_min(a, p)
                b = simd_max(b, p)
            }
            lo[part] = a
            hi[part] = b
        }
        var sways: [UUID: PlantSway] = [:]
        for (part, a) in lo {
            guard let b = hi[part], let spec = plants[part], spec.windNow > 0 else { continue }
            let foot = SIMD3<Float>((a.x + b.x) / 2, a.y, (a.z + b.z) / 2)
            sways[part] = spec.sway(foot: foot, size: b - a, variant: PlantSpec.variant(of: part))
        }
        guard !sways.isEmpty else { return self }
        // Which sway each triangle takes, then every corner moved, across
        // the cores: a garden of fifty trees is millions of corners a frame.
        let list = Array(sways.values)
        let index = Dictionary(uniqueKeysWithValues: sways.keys.enumerated().map { ($1, $0) })
        let bySurface: [Int32] = owner.map { $0.flatMap { index[$0] }.map(Int32.init) ?? -1 }
        var moved = self
        let surfaces = surfaceOfTriangle
        moved.positions.withUnsafeMutableBufferPointer { out in
            let corners = UnsafeMutablePointer(mutating: out.baseAddress)
            let chunks = max(1, min(32, n / 4096))
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                guard let corners else { return }
                for t in (n * c / chunks)..<(n * (c + 1) / chunks) {
                    let s = Int(surfaces[t])
                    guard s < bySurface.count, bySurface[s] >= 0 else { continue }
                    let sway = list[Int(bySurface[s])]
                    for k in 0..<3 {
                        corners[t * 3 + k] += sway.offset(of: corners[t * 3 + k], seconds: seconds)
                    }
                }
            }
        }
        // A moment of its own for every cache keyed on its shape.
        var key = Hasher()
        key.combine(pose)
        key.combine(Int((seconds * 1000).rounded()))
        moved.pose = key.finalize()
        return moved
    }
}
