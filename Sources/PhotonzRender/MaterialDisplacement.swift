import Foundation
import Metal
import PhotonzCore
import simd

// MARK: - Relief that moves the surface
//
// A finished frame (`LightTransport.Quality.displaces`) draws a material's
// relief as shape, not shading: the surface wearing it is cut finer and each
// corner moved in by the pattern's own height (`patternHeight`, the same code
// the bump reads its slope from), so the joints between boards sink, the
// outline is notched and a low sun throws each joint's shadow. A preview
// keeps the bump on the surface as it is, which reads the same from the
// front at a fraction of the cost.
//
// Relief cuts in: the tops stay on the surface the model measures and only
// the joints sink, so a 90 cm counter is still 90 cm.
//
// The cut is made edge by edge, each edge split when it is longer than the
// finest step the patterns need, decided by that edge alone; so the two
// triangles either side of it always agree, and nothing opens along it. A
// corner shared by several faces moves once, along their faces' average, so
// a box's edges and corners stay closed. Where a face wearing relief meets
// one without, the shared edge stays where it was.

public enum MaterialDisplacement {

    /// The most triangles a mesh is cut into, as many as a model file may
    /// bring (`LitMesh.mostTriangles`): about 50 MB while it is kept.
    public static let mostTriangles = 400_000

    /// The longest edge, in the model's metres, that still shows `pattern`'s
    /// relief: a fraction of its feature, finer where its joints are narrow.
    static func finest(_ pattern: MaterialPattern) -> Double {
        let p = pattern.bounded
        return switch p.kind {
        case .noise: p.size * 0.08
        case .cells, .stripes: p.size * 0.02
        case .rings: p.size * 0.05
        case .photo: p.size / 96
        case .stone, .built: builtStep(p)
        }
    }

    /// The step a built surface needs: about a third of its joint, or of the
    /// coarse shape a texture as fine as carpet has.
    private static func builtStep(_ p: MaterialPattern) -> Double {
        guard let look = p.built else { return p.size * 0.1 }
        let real = p.size / max(look.surface.size, 1e-9)
        if let joint = look.shownGrout, joint > 0 { return max(joint * 0.36, 0.001) * real }
        return switch look.surface {
        case .loopPile, .shag, .cutPile: 0.001_4 * real
        default: 0.004 * real
        }
    }

    /// The relief `surface` would move, or nil when it has none to move.
    static func relief(of surface: LitMesh.Surface) -> MaterialPattern? {
        guard !surface.isDisplay, let p = surface.layers?.pattern?.bounded, p.relief > 0, p.size > 0 else {
            return nil
        }
        // A wall's texture and a tile's joint are a millimetre or two deep:
        // the bump says all of it, finer than any cut, and an outline shows
        // none.
        if p.built != nil, p.relief < 0.002_4 { return nil }
        if p.kind == .photo {
            guard let path = p.photo, PhotoMaterialLibrary.shared.prepared(path) != nil else { return nil }
        }
        return p
    }

    /// `mesh` with every surface's relief moved into its shape, in at most
    /// `budget` triangles; the mesh as it is when no surface has relief, or
    /// it already has `budget` triangles.
    public static func displaced(_ mesh: LitMesh, budget: Int = mostTriangles) -> LitMesh {
        let reliefs = fitting(mesh.surfaces.map(relief(of:)), on: mesh, budget: budget)
        guard reliefs.contains(where: { $0 != nil }), mesh.triangleCount < budget else { return mesh }
        let moves = (0..<mesh.triangleCount).map { t -> Bool in
            let s = Int(mesh.surfaceOfTriangle[t])
            return s < reliefs.count && reliefs[s] != nil
        }

        // The finest step any pattern needs, eased off until the cut fits.
        var step = reliefs.compactMap { $0.map(finest) }.min() ?? 0.01
        var area = 0.0
        for t in 0..<mesh.triangleCount where moves[t] {
            let a = mesh.positions[t * 3], b = mesh.positions[t * 3 + 1], c = mesh.positions[t * 3 + 2]
            area += Double(simd_length(simd_cross(b - a, c - a))) * 0.5
        }
        let room = Double(budget - mesh.triangleCount)
        // A triangle cut to edges no longer than `step` covers about a
        // seventh of a square that side.
        let expected = area / (0.15 * step * step)
        if expected > room { step *= (expected / room).squareRoot() }
        for _ in 0..<10 {
            if let cut = Cut(mesh, moves: moves, step: Float(step), budget: budget) {
                return cut.displaced(reliefs: reliefs)
            }
            step *= 1.3
        }
        return mesh
    }

    /// The reliefs that fit: a built surface too big to be cut as fine as its
    /// joints keeps the bump alone, since a coarser cut would miss half of
    /// them. (A pattern without joints eases off instead.)
    private static func fitting(_ reliefs: [MaterialPattern?], on mesh: LitMesh, budget: Int) -> [MaterialPattern?] {
        guard reliefs.contains(where: { $0?.built != nil }) else { return reliefs }
        var areas = [Double](repeating: 0, count: reliefs.count)
        for t in 0..<mesh.triangleCount where Int(mesh.surfaceOfTriangle[t]) < areas.count {
            let a = mesh.positions[t * 3], b = mesh.positions[t * 3 + 1], c = mesh.positions[t * 3 + 2]
            areas[Int(mesh.surfaceOfTriangle[t])] += Double(simd_length(simd_cross(b - a, c - a))) * 0.5
        }
        var out = reliefs
        // The smallest first, so a sill keeps its shape beside a long wall.
        var room = Double(budget - mesh.triangleCount)
        var finest: Double?
        for s in reliefs.indices.sorted(by: { areas[$0] < areas[$1] }) {
            guard let p = reliefs[s], p.built != nil else { continue }
            let step = min(self.finest(p), finest ?? .infinity)
            let needs = areas[s] / (0.15 * step * step)
            if needs > room { out[s] = nil } else { room -= needs; finest = step }
        }
        return out
    }

    // MARK: Heights, on the graphics chip

    nonisolated(unsafe) private static var pipe: MTLComputePipelineState?
    private static let pipeLock = NSLock()

    static let kernelSource = """
    #include <metal_stdlib>
    using namespace metal;
    \(MaterialPatternShader.source)
    kernel void patternHeights(device const float4 *points [[buffer(0)]],
                               device const float4 *facing [[buffer(1)]],
                               constant float4 *e [[buffer(2)]],
                               device float *out [[buffer(3)]],
                               constant uint &count [[buffer(4)]],
                               texture2d<float> photo [[texture(0)]],
                               uint id [[thread_position_in_grid]]) {
        if (id >= count) return;
        out[id] = patternHeight(e[0], e[1], e[2], e[3], e[4], e[5], e[6], e[7], e[8], e[9], e[10], e[11], photo, points[id].xyz,
                                facing[id].xyz);
    }
    """

    private static func heightsPipe(_ device: MTLDevice) -> MTLComputePipelineState? {
        pipeLock.lock()
        defer { pipeLock.unlock() }
        if let pipe, pipe.device === device { return pipe }
        guard let lib = try? device.makeLibrary(source: kernelSource, options: nil),
              let fn = lib.makeFunction(name: "patternHeights"),
              let made = try? device.makeComputePipelineState(function: fn) else { return nil }
        pipe = made
        return made
    }

    /// How high `pattern` laid by `placement` stands at each of `points`
    /// (the mesh's own frame, its `middle` where the model's origin is
    /// offset) facing `facing`: 0 in a joint, 1 on a top. Nil when the
    /// graphics chip cannot work it out.
    static func heights(_ points: [SIMD3<Float>], facing: [SIMD3<Float>], pattern: MaterialPattern,
                        placement: MaterialPlacement?, middle: SIMD3<Float>) -> [Float]? {
        guard !points.isEmpty else { return [] }
        guard points.count == facing.count, let device = MaterialPatternShader.device,
              let pipe = heightsPipe(device), let queue = device.makeCommandQueue() else { return nil }
        var photo: MaterialPatternShader.PhotoPlace?
        var texture: MTLTexture?
        if pattern.kind == .photo, let path = pattern.bounded.photo,
           let prepared = PhotoMaterialLibrary.shared.prepared(path) {
            photo = MaterialPatternShader.PhotoPlace(prepared)
            texture = PhotoMaterialLibrary.shared.texture(path, device: device)
        }
        let entries = MaterialPatternShader.entries(
            pattern, placement: placement, scale: 1,
            middle: Vec3(Double(middle.x), Double(middle.y), Double(middle.z)),
            photo: texture == nil ? nil : photo)
        let n = points.count
        let p4 = points.map { SIMD4<Float>($0, 0) }, f4 = facing.map { SIMD4<Float>($0, 0) }
        guard let pb = device.makeBuffer(bytes: p4, length: n * 16, options: .storageModeShared),
              let fb = device.makeBuffer(bytes: f4, length: n * 16, options: .storageModeShared),
              let eb = device.makeBuffer(bytes: entries, length: entries.count * 16, options: .storageModeShared),
              let ob = device.makeBuffer(length: n * 4, options: .storageModeShared),
              let tex = texture ?? MaterialPatternShader.blank(device),
              let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { return nil }
        var count = UInt32(n)
        enc.setComputePipelineState(pipe)
        enc.setBuffer(pb, offset: 0, index: 0)
        enc.setBuffer(fb, offset: 0, index: 1)
        enc.setBuffer(eb, offset: 0, index: 2)
        enc.setBuffer(ob, offset: 0, index: 3)
        enc.setBytes(&count, length: 4, index: 4)
        enc.setTexture(tex, index: 0)
        let w = pipe.threadExecutionWidth
        enc.dispatchThreadgroups(MTLSize(width: (n + w - 1) / w, height: 1, depth: 1),
                                 threadsPerThreadgroup: MTLSize(width: w, height: 1, depth: 1))
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        guard cb.status == .completed else { return nil }
        let out = ob.contents().bindMemory(to: Float.self, capacity: n)
        return Array(UnsafeBufferPointer(start: out, count: n))
    }

    // MARK: The cut

    /// A mesh's moving triangles cut finer, every corner shared by the
    /// triangles that meet there.
    struct Cut {
        let mesh: LitMesh
        /// Each corner's place, by number.
        var points: [SIMD3<Float>] = []
        /// Corners that stay where they are: on a face without relief.
        var pinned: [Bool] = []
        /// The sum of the facings of the moving corners there.
        var facing: [SIMD3<Float>] = []
        /// The surfaces moving there (one, or several where they meet).
        var surfaces: [[UInt16]] = []
        /// The cut triangles: three corner numbers, three facings, three
        /// texture places and a surface each.
        var corners: [Int32] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var surfaceOf: [UInt16] = []
        /// The triangles left as they were.
        var kept: [Int] = []

        private var weld: [SIMD3<Int32>: Int32] = [:]
        private var middles: [UInt64: Int32] = [:]
        private var pinnedEdges: Set<UInt64> = []

        /// Nil when the cut would pass `budget` triangles.
        init?(_ mesh: LitMesh, moves: [Bool], step: Float, budget: Int) {
            self.mesh = mesh
            let e = mesh.extent
            let grain = max(max(e.x, max(e.y, e.z)), 1e-6) * 1e-6
            let longest = step * step
            // Every corner of every triangle, the same place one number.
            func id(_ p: SIMD3<Float>) -> Int32 {
                let k = SIMD3<Int32>(Int32((p.x / grain).rounded()), Int32((p.y / grain).rounded()),
                                     Int32((p.z / grain).rounded()))
                if let hit = weld[k] { return hit }
                let n = Int32(points.count)
                weld[k] = n
                points.append(p)
                pinned.append(false)
                facing.append(.zero)
                surfaces.append([])
                return n
            }
            func key(_ a: Int32, _ b: Int32) -> UInt64 {
                let lo = UInt64(UInt32(min(a, b))), hi = UInt64(UInt32(max(a, b)))
                return lo << 32 | hi
            }
            var triangles: [(ids: SIMD3<Int32>, t: Int)] = []
            for t in 0..<mesh.triangleCount {
                let ids = SIMD3(id(mesh.positions[t * 3]), id(mesh.positions[t * 3 + 1]),
                                id(mesh.positions[t * 3 + 2]))
                if moves[t] {
                    triangles.append((ids, t))
                } else {
                    kept.append(t)
                    for k in 0..<3 {
                        pinned[Int(ids[k])] = true
                        pinnedEdges.insert(key(ids[k], ids[(k + 1) % 3]))
                    }
                }
            }
            let room = budget - kept.count
            var made = 0

            func middle(_ a: Int32, _ b: Int32) -> Int32 {
                let k = key(a, b)
                if let hit = middles[k] { return hit }
                let lo = Int(min(a, b)), hi = Int(max(a, b))
                let n = Int32(points.count)
                points.append((points[lo] + points[hi]) * 0.5)
                let onPinned = pinnedEdges.contains(k)
                pinned.append(onPinned)
                facing.append(.zero)
                surfaces.append([])
                if onPinned {
                    pinnedEdges.insert(key(Int32(lo), n))
                    pinnedEdges.insert(key(n, Int32(hi)))
                }
                middles[k] = n
                return n
            }

            struct Piece {
                var c: SIMD3<Int32>
                var n: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
                var uv: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)
            }
            func mid(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
                let m = a + b
                let l = simd_length(m)
                return l > 1e-12 ? m / l : a
            }
            for (ids, t) in triangles {
                let surface = mesh.surfaceOfTriangle[t]
                var stack = [Piece(c: ids, n: (mesh.normals[t * 3], mesh.normals[t * 3 + 1], mesh.normals[t * 3 + 2]),
                                   uv: (mesh.uvs[t * 3], mesh.uvs[t * 3 + 1], mesh.uvs[t * 3 + 2]))]
                while let piece = stack.popLast() {
                    let c = piece.c
                    let long = SIMD3<Int32>(
                        simd_length_squared(points[Int(c.x)] - points[Int(c.y)]) > longest ? 1 : 0,
                        simd_length_squared(points[Int(c.y)] - points[Int(c.z)]) > longest ? 1 : 0,
                        simd_length_squared(points[Int(c.z)] - points[Int(c.x)]) > longest ? 1 : 0)
                    let splits = Int(long.x + long.y + long.z)
                    if splits == 0 {
                        made += 1
                        if made > room { return nil }
                        let ns = [piece.n.0, piece.n.1, piece.n.2], us = [piece.uv.0, piece.uv.1, piece.uv.2]
                        for k in 0..<3 {
                            let v = Int(c[k])
                            corners.append(c[k])
                            normals.append(ns[k])
                            uvs.append(us[k])
                            facing[v] += ns[k]
                            if !surfaces[v].contains(surface) { surfaces[v].append(surface) }
                        }
                        surfaceOf.append(surface)
                        continue
                    }
                    // Turned so the first long edge (or, of two, the one
                    // after the short) runs from the first corner.
                    var r = 0
                    if splits == 1 { r = long.x == 1 ? 0 : (long.y == 1 ? 1 : 2) }
                    if splits == 2 { r = long.z == 0 ? 0 : (long.x == 0 ? 1 : 2) }
                    let order = [r, (r + 1) % 3, (r + 2) % 3]
                    let ci = order.map { c[$0] }
                    let all = [piece.n.0, piece.n.1, piece.n.2], uvAll = [piece.uv.0, piece.uv.1, piece.uv.2]
                    let ni = order.map { all[$0] }, ui = order.map { uvAll[$0] }
                    let (a, b, d) = (ci[0], ci[1], ci[2])
                    let (na, nb, nd) = (ni[0], ni[1], ni[2])
                    let (ua, ub, ud) = (ui[0], ui[1], ui[2])
                    let ab = middle(a, b), nab = mid(na, nb), uab = (ua + ub) * 0.5
                    switch splits {
                    case 1:
                        stack.append(Piece(c: SIMD3(a, ab, d), n: (na, nab, nd), uv: (ua, uab, ud)))
                        stack.append(Piece(c: SIMD3(ab, b, d), n: (nab, nb, nd), uv: (uab, ub, ud)))
                    case 2:
                        // Long: a to b and b to d.
                        let bd = middle(b, d), nbd = mid(nb, nd), ubd = (ub + ud) * 0.5
                        stack.append(Piece(c: SIMD3(ab, b, bd), n: (nab, nb, nbd), uv: (uab, ub, ubd)))
                        stack.append(Piece(c: SIMD3(a, ab, bd), n: (na, nab, nbd), uv: (ua, uab, ubd)))
                        stack.append(Piece(c: SIMD3(a, bd, d), n: (na, nbd, nd), uv: (ua, ubd, ud)))
                    default:
                        let bd = middle(b, d), nbd = mid(nb, nd), ubd = (ub + ud) * 0.5
                        let da = middle(d, a), nda = mid(nd, na), uda = (ud + ua) * 0.5
                        stack.append(Piece(c: SIMD3(a, ab, da), n: (na, nab, nda), uv: (ua, uab, uda)))
                        stack.append(Piece(c: SIMD3(ab, b, bd), n: (nab, nb, nbd), uv: (uab, ub, ubd)))
                        stack.append(Piece(c: SIMD3(da, bd, d), n: (nda, nbd, nd), uv: (uda, ubd, ud)))
                        stack.append(Piece(c: SIMD3(ab, bd, da), n: (nab, nbd, nda), uv: (uab, ubd, uda)))
                    }
                }
            }
        }

        /// The mesh with each moving corner sunk by its surfaces' relief.
        func displaced(reliefs: [MaterialPattern?]) -> LitMesh {
            let middle = mesh.middle
            var depth = [Float](repeating: 0, count: points.count)
            var counted = [Float](repeating: 0, count: points.count)
            var direction = facing.map { f -> SIMD3<Float> in
                let l = simd_length(f)
                return l > 1e-9 ? f / l : .zero
            }
            for (s, pattern) in reliefs.enumerated() {
                guard let pattern else { continue }
                let at = (0..<points.count).filter { !pinned[$0] && surfaces[$0].contains(UInt16(s)) }
                guard !at.isEmpty else { continue }
                let placement = mesh.surfaces[s].layers?.placement
                guard let h = MaterialDisplacement.heights(at.map { points[$0] }, facing: at.map { direction[$0] },
                                                           pattern: pattern, placement: placement, middle: middle)
                else { continue }
                let relief = Float(pattern.relief)
                for (k, v) in at.enumerated() {
                    depth[v] += (min(max(h[k], 0), 1) - 1) * relief
                    counted[v] += 1
                }
            }
            var sink = [Float](repeating: 0, count: points.count)
            for v in 0..<points.count where counted[v] > 0 && !pinned[v] {
                let d = depth[v] / counted[v]
                direction[v] *= d
                sink[v] = max(-d, 0)
            }
            var out = mesh
            let n = kept.count + surfaceOf.count
            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var uvs: [SIMD2<Float>] = []
            var surfaceOfTriangle: [UInt16] = []
            var sinks: [Float] = []
            positions.reserveCapacity(n * 3)
            sinks.reserveCapacity(n * 3)
            normals.reserveCapacity(n * 3)
            uvs.reserveCapacity(n * 3)
            surfaceOfTriangle.reserveCapacity(n)
            for t in kept {
                for k in 0..<3 {
                    positions.append(mesh.positions[t * 3 + k])
                    normals.append(mesh.normals[t * 3 + k])
                    uvs.append(mesh.uvs[t * 3 + k])
                    sinks.append(0)
                }
                surfaceOfTriangle.append(mesh.surfaceOfTriangle[t])
            }
            for (i, v) in corners.enumerated() {
                let v = Int(v)
                positions.append(pinned[v] ? points[v] : points[v] + direction[v])
                normals.append(self.normals[i])
                uvs.append(self.uvs[i])
                sinks.append(sink[v])
            }
            surfaceOfTriangle += surfaceOf
            out.positions = positions
            out.normals = normals
            out.uvs = uvs
            out.surfaceOfTriangle = surfaceOfTriangle
            out.sinks = sinks
            return out
        }
    }
}
