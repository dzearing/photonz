import Foundation

// MARK: - A smooth surface kept up to date while its cage is dragged
//
// Working out a subdivision (`ModelerSubdivision`) is the slow part, and it
// depends only on the cage's shape: its faces, its creases and the level.
// Moving points leaves that alone. So the last few plans are kept by shape,
// and with each the surface last made from it, level by level. When the same
// shape is asked for again with some points moved (a drag, frame after
// frame), only the surface points those points reach are worked out again,
// level by level, then the normals of the faces round them: a cage point
// reaches a few hundred surface points at level 3, not hundreds of
// thousands. Many points moved (a third or more) works the whole surface out
// again, which is then quicker.
//
// Level 0 is not kept: there a many-sided face is cut into triangles in its
// own plane, which depends on where its points are, and it costs nothing.

/// A cage's shape for a plan: everything but where its points are.
struct ModelerCageShapeKey: Hashable, Sendable {
    let pointCount: Int
    let faces: [[Int]]
    let creases: [ModelerCage.Crease]
    let cornerCreases: [ModelerCage.CornerCrease]
    let level: Int

    init(_ cage: ModelerCage, level: Int) {
        pointCount = cage.points.count
        faces = cage.faces
        creases = cage.creases
        cornerCreases = cage.cornerCreases
        self.level = level
    }
}

/// A plan's surface as last made, every level kept, and what is needed to
/// change only part of it.
struct ModelerCageLive: Sendable {
    /// `levels[0]` the cage's points, the last the surface's.
    var levels: [[Vec3]]
    /// Each fine face's normal, scaled by its size, and each normal group's
    /// sum of them.
    var faceNormals: [Vec3]
    var groupSums: [Vec3]
    /// The revision each corner was last changed at, so a corner four faces
    /// share is written once a frame.
    var groupStamp: [Int]
    var mesh: ModelerCageMesh

    /// The surface made whole from `points`.
    init(_ plan: ModelerSubdivision, _ points: [Vec3], plan number: Int = -1, revision: Int = -1) {
        var ls = [points]
        for s in plan.levels { ls.append(s.apply(ls[ls.count - 1])) }
        levels = ls
        let p = ls[ls.count - 1]
        var fns = [Vec3](repeating: .zero, count: plan.faces.count)
        var sums = [Vec3](repeating: .zero, count: plan.groupPoint.count)
        for f in plan.faces.indices {
            let fn = plan.faceNormal(f, p)
            fns[f] = fn
            let s = plan.cornerStart[f]
            for i in plan.faces[f].indices { sums[plan.cornerGroup[s + i]] = sums[plan.cornerGroup[s + i]] + fn }
        }
        faceNormals = fns
        groupSums = sums
        groupStamp = [Int](repeating: -2, count: sums.count)
        var m = ModelerCageMesh()
        m.positions = plan.groupPoint.map { p[$0] }
        m.normals = sums.map { $0.normalized }
        m.triangles = plan.triangles
        m.triangleFace = plan.triangleCageFace
        m.surfacePoints = p
        m.plan = number
        m.revision = revision
        mesh = m
    }

    /// Brought up to `points`, working out again only what the moved points
    /// reach. False (nothing changed) when so many moved that making it
    /// whole is quicker.
    mutating func update(_ plan: ModelerSubdivision, _ reach: ModelerCageReach, to points: [Vec3]) -> Bool {
        guard points.count == levels[0].count else { return false }
        var dirty: [Int32] = []
        for i in points.indices where points[i] != levels[0][i] { dirty.append(Int32(i)) }
        if dirty.isEmpty { return true }
        if dirty.count * 3 > points.count { return false }
        levels[0] = points
        var stamp: [Int32] = []
        for (l, s) in plan.levels.enumerated() {
            let r = reach.readers[l]
            stamp = [Int32](repeating: 0, count: s.starts.count - 1)
            var next: [Int32] = []
            for c in dirty {
                for k in Int(r.starts[Int(c)])..<Int(r.starts[Int(c) + 1]) {
                    let fi = r.list[k]
                    if stamp[Int(fi)] == 0 {
                        stamp[Int(fi)] = 1
                        next.append(fi)
                    }
                }
            }
            let coarse = levels[l]
            levels[l + 1].withUnsafeMutableBufferPointer { fine in
                s.sources.withUnsafeBufferPointer { src in
                    s.weights.withUnsafeBufferPointer { w in
                        coarse.withUnsafeBufferPointer { c in
                            for fi in next {
                                let i = Int(fi)
                                var x = 0.0, y = 0.0, z = 0.0
                                for k in Int(s.starts[i])..<Int(s.starts[i + 1]) {
                                    let p = c[Int(src[k])], wk = w[k]
                                    x += p.x * wk; y += p.y * wk; z += p.z * wk
                                }
                                fine[i] = Vec3(x, y, z)
                            }
                        }
                    }
                }
            }
            dirty = next
        }
        let p = levels[levels.count - 1]
        // The faces round every moved surface point: their normals again,
        // and every corner of them drawn again.
        var faceStamp = [Bool](repeating: false, count: plan.faces.count)
        var faces: [Int] = []
        for q in dirty {
            for k in Int(reach.pointFaces.starts[Int(q)])..<Int(reach.pointFaces.starts[Int(q) + 1]) {
                let f = Int(reach.pointFaces.list[k])
                if !faceStamp[f] {
                    faceStamp[f] = true
                    faces.append(f)
                }
            }
        }
        for f in faces {
            let fn = plan.faceNormal(f, p)
            let change = fn - faceNormals[f]
            faceNormals[f] = fn
            let s = plan.cornerStart[f]
            for i in plan.faces[f].indices { groupSums[plan.cornerGroup[s + i]] = groupSums[plan.cornerGroup[s + i]] + change }
        }
        mesh.changed.removeAll(keepingCapacity: true)
        for f in faces {
            let s = plan.cornerStart[f]
            for i in plan.faces[f].indices {
                let g = plan.cornerGroup[s + i]
                if groupStamp[g] == mesh.revision { continue }
                groupStamp[g] = mesh.revision
                mesh.positions[g] = p[plan.groupPoint[g]]
                mesh.normals[g] = groupSums[g].normalized
                mesh.changed.append(Int32(g))
            }
        }
        for q in dirty { mesh.surfacePoints[Int(q)] = p[Int(q)] }
        mesh.basis = mesh.revision
        mesh.revision += 1
        return true
    }
}

/// Which fine points read each coarse point, level by level, and which
/// surface faces each surface point is a corner of: the plan read
/// backwards, to know what a moved point reaches.
struct ModelerCageReach: Sendable {
    struct Table: Sendable {
        var starts: [Int32]
        var list: [Int32]
    }

    let readers: [Table]
    let pointFaces: Table

    init(_ plan: ModelerSubdivision, cagePoints: Int) {
        var rs: [Table] = []
        var coarse = cagePoints
        for s in plan.levels {
            var counts = [Int32](repeating: 0, count: coarse + 1)
            for src in s.sources { counts[Int(src) + 1] += 1 }
            for i in 0..<coarse { counts[i + 1] += counts[i] }
            var fill = counts
            var list = [Int32](repeating: 0, count: s.sources.count)
            for i in 0..<(s.starts.count - 1) {
                for k in Int(s.starts[i])..<Int(s.starts[i + 1]) {
                    let c = Int(s.sources[k])
                    list[Int(fill[c])] = Int32(i)
                    fill[c] += 1
                }
            }
            rs.append(Table(starts: counts, list: list))
            coarse = s.starts.count - 1
        }
        readers = rs
        var counts = [Int32](repeating: 0, count: coarse + 1)
        for f in plan.faces { for p in f { counts[p + 1] += 1 } }
        for i in 0..<coarse { counts[i + 1] += counts[i] }
        var fill = counts
        var list = [Int32](repeating: 0, count: Int(counts[coarse]))
        for (fi, f) in plan.faces.enumerated() {
            for p in f {
                list[Int(fill[p])] = Int32(fi)
                fill[p] += 1
            }
        }
        pointFaces = Table(starts: counts, list: list)
    }
}

/// The last few plans by shape, each with the surface last made from it,
/// behind a lock: the view asks from the main thread and agents and the
/// renderer from theirs. A surface being brought up to date is taken out of
/// its place while that happens, so it is changed where it lies rather than
/// copied; a second ask meanwhile makes its own.
public final class ModelerCagePlanCache: @unchecked Sendable {
    public static let shared = ModelerCagePlanCache()

    /// One of its own, for a test that counts what is worked out again while
    /// others ask the shared one.
    public init() {}

    private struct Entry {
        let key: ModelerCageShapeKey
        let plan: ModelerSubdivision
        /// The plan's number (`ModelerCageMesh.plan`).
        let number: Int
        var reach: ModelerCageReach?
        var live: ModelerCageLive?
    }

    private let lock = NSLock()
    private var kept: [Entry] = []
    private let size = 6
    private var made = 0
    private var wholes = 0

    private func nextNumber() -> Int {
        lock.lock()
        defer { lock.unlock() }
        made += 1
        return made
    }

    /// The surface of `cage` at `level`, from a kept plan and surface when
    /// there is one.
    public func mesh(_ cage: ModelerCage, level: Int) throws -> ModelerCageMesh {
        // Level 0 costs nothing and is never kept.
        if level < 1 { return try ModelerSubdivision(cage, level: level).mesh(cage.points) }
        let key = ModelerCageShapeKey(cage, level: level)
        lock.lock()
        var found: Entry?
        if let k = kept.firstIndex(where: { $0.key == key }) {
            found = kept[k]
            // Taken out while it is brought up to date.
            kept[k].live = nil
        }
        lock.unlock()

        guard var entry = found else {
            let plan = try ModelerSubdivision(cage, level: level)
            let number = nextNumber()
            let live = ModelerCageLive(plan, cage.points, plan: number, revision: 0)
            keep(Entry(key: key, plan: plan, number: number, reach: nil, live: live))
            return live.mesh
        }
        if var live = entry.live {
            entry.live = nil
            if entry.reach == nil { entry.reach = ModelerCageReach(entry.plan, cagePoints: cage.points.count) }
            if let reach = entry.reach, live.update(entry.plan, reach, to: cage.points) {
                let mesh = live.mesh
                entry.live = live
                keep(entry)
                return mesh
            }
        }
        // Made whole: a state of its own, changed from none. A second ask
        // while the kept surface is out makes one too, and starts a count far
        // from the first one's, so neither is ever taken for the other.
        let live = ModelerCageLive(entry.plan, cage.points, plan: entry.number, revision: wholeRevision())
        entry.live = live
        keep(entry)
        return live.mesh
    }

    private func keep(_ entry: Entry) {
        lock.lock()
        defer { lock.unlock() }
        kept.removeAll { $0.key == entry.key }
        kept.append(entry)
        if kept.count > size { kept.removeFirst(kept.count - size) }
    }

    /// A revision no surface has had, a million past the last one given.
    private func wholeRevision() -> Int {
        lock.lock()
        defer { lock.unlock() }
        wholes += 1
        return wholes * 1_000_000
    }

    /// Forgets every plan (tests).
    func clear() {
        lock.lock()
        kept = []
        lock.unlock()
    }
}

extension ModelerSubdivision {
    /// Fine face `f`'s normal, scaled by its size, from surface points `p`.
    func faceNormal(_ f: Int, _ p: [Vec3]) -> Vec3 {
        let face = faces[f]
        if face.count == 4 {
            return (p[face[2]] - p[face[0]]).cross(p[face[3]] - p[face[1]])
        }
        return ModelerCage.newell(face.map { p[$0] }) * (p[face[1]] - p[face[0]]).cross(p[face[2]] - p[face[0]]).length
    }
}
