import Foundation
import PhotonzCore
import SceneKit
import simd

extension LitMesh {
    /// A model file read once, which gives its mesh with its parts wherever
    /// a moment of the timeline has them (`ModelerPartKeys.swift`) without
    /// reading the file again: the same mesh `make(modelData:posed:)` reads,
    /// in a hundredth of the time for a car of 277 parts.
    public struct Posable: Sendable {
        /// The model at rest, about `rest.middle`.
        let rest: LitMesh
        /// The middle of the model's box at rest, which its mesh is about.
        let middle: SIMD3<Float>
        /// Triangles next to each other in one part.
        struct Run: Sendable {
            let part: UUID?
            let start: Int
            let count: Int
        }
        let runs: [Run]

        /// Nil for a file this cannot pose: one not made per part, or whose
        /// part nodes sit inside another or are moved at rest.
        public init?(modelData data: Data, fileExtension: String) {
            let read: (LitMesh, SIMD3<Float>)? = autoreleasepool {
                guard let scene = LitMesh.scene(of: data, fileExtension: fileExtension) else { return nil }
                let root = scene.rootNode
                var parts = 0, plain = true
                root.enumerateHierarchy { node, _ in
                    guard PrimitiveModel.part(ofNode: node.name) != nil else { return }
                    parts += 1
                    if node.parent !== root || node.isHidden
                        || !simd_almost_equal_elements(node.simdTransform, matrix_identity_float4x4, 1e-6) { plain = false }
                }
                guard parts > 0, plain, let rest = LitMesh.make(from: root) else { return nil }
                let (lo, hi) = root.boundingBox
                return (rest, SIMD3(Float(lo.x + hi.x) / 2, Float(lo.y + hi.y) / 2, Float(lo.z + hi.z) / 2))
            }
            guard let (rest, middle) = read else { return nil }
            self.rest = rest
            self.middle = middle
            var runs: [Run] = [], start = 0
            func part(_ t: Int) -> UUID? {
                let s = Int(rest.surfaceOfTriangle[t])
                return s < rest.surfaceParts.count ? rest.surfaceParts[s] : nil
            }
            while start < rest.triangleCount {
                let own = part(start)
                var end = start + 1
                while end < rest.triangleCount, part(end) == own { end += 1 }
                runs.append(Run(part: own, start: start, count: end - start))
                start = end
            }
            self.runs = runs
        }

        /// The mesh with each part in `poses` where its pose has it. A part
        /// faded right out is left out.
        public func posed(_ poses: [UUID: ModelerPartPose]) -> LitMesh {
            // Where each run goes, and by what.
            var moves: [(run: Run, to: Int, by: simd_float4x4?)] = [], total = 0
            for run in runs {
                let pose = run.part.flatMap { poses[$0] }
                if let pose, LitFade(opacity: pose.opacity).isGone { continue }
                moves.append((run, total, pose.map(ModelRenderer.matrix)))
                total += run.count
            }
            var mesh = rest
            mesh.middle = .zero
            mesh.partOpacities = poses.mapValues(\.opacity).filter { !LitFade(opacity: $0.value).isSolid }
            mesh.pose = LitMesh.poseKey(poses)
            guard total > 0 else {
                mesh.positions = []
                mesh.normals = []
                mesh.uvs = []
                mesh.surfaceOfTriangle = []
                mesh.surfaces = []
                mesh.surfaceNames = []
                mesh.surfaceParts = []
                return mesh
            }
            let back = rest.middle - middle, about = rest.middle, corners = total * 3
            mesh.positions = [SIMD3<Float>](unsafeUninitializedCapacity: corners) { out, filled in
                for (run, to, by) in moves {
                    for i in 0..<(run.count * 3) {
                        let p = rest.positions[run.start * 3 + i]
                        guard let by else { out[to * 3 + i] = p + back; continue }
                        let w = by * SIMD4(p + about, 1)
                        out[to * 3 + i] = SIMD3(w.x, w.y, w.z) - middle
                    }
                }
                filled = corners
            }
            mesh.normals = [SIMD3<Float>](unsafeUninitializedCapacity: corners) { out, filled in
                for (run, to, by) in moves {
                    let turn = by.map { m in
                        simd_transpose(simd_inverse(simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                                                  SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                                                  SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))))
                    }
                    for i in 0..<(run.count * 3) {
                        let n = rest.normals[run.start * 3 + i]
                        guard let turn else { out[to * 3 + i] = n; continue }
                        let m = simd_normalize(turn * n)
                        out[to * 3 + i] = m.x.isFinite ? m : n
                    }
                }
                filled = corners
            }
            if total < rest.triangleCount {
                var uvs: [SIMD2<Float>] = [], surfaces: [UInt16] = []
                uvs.reserveCapacity(corners)
                surfaces.reserveCapacity(total)
                for (run, _, _) in moves {
                    uvs.append(contentsOf: rest.uvs[(run.start * 3)..<((run.start + run.count) * 3)])
                    surfaces.append(contentsOf: rest.surfaceOfTriangle[run.start..<(run.start + run.count)])
                }
                mesh.uvs = uvs
                mesh.surfaceOfTriangle = surfaces
            }
            return mesh
        }
    }
}

extension LitMesh {
    /// The middle and half size of `parts` in the model's own units, and the
    /// middle of the whole model this mesh is about. Nil where it has none
    /// of them.
    func box(ofParts parts: Set<UUID>) -> (middle: Vec3, half: Vec3, modelMiddle: Vec3)? {
        let wanted = surfaceParts.map { $0.map(parts.contains) ?? false }
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        for t in 0..<triangleCount {
            let s = Int(surfaceOfTriangle[t])
            guard s < wanted.count, wanted[s] else { continue }
            for i in (t * 3)..<(t * 3 + 3) {
                lo = simd_min(lo, positions[i])
                hi = simd_max(hi, positions[i])
            }
        }
        guard lo.x <= hi.x else { return nil }
        func v(_ p: SIMD3<Float>) -> Vec3 { Vec3(Double(p.x), Double(p.y), Double(p.z)) }
        return (v((lo + hi) / 2 + middle), v((hi - lo) / 2), v(middle))
    }
}
