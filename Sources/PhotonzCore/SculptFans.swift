import Foundation

// MARK: - Reading a big sculpt fast
//
// A dab reads tens of thousands of points and the triangles round each, many
// times over, and has a few milliseconds to do it in on a sculpt of millions.
// Three things keep it there:
//
// * The triangles round every point stand in one list (`SculptFans`), not in
//   a list for each point: nothing is allocated and nothing counted as they
//   are read.
// * What only reads is shared out over the cores (`sculptSpread`), each piece
//   writing its own places, so the answer is the same however many there are.
// * Those pieces read through plain pointers (`SculptReader`), good only
//   inside the call that hands it out.

/// The live triangles round each point, in the order they came to it.
struct SculptFans {
    struct Slot {
        var start: Int32
        var count: Int32
        var room: Int32
    }

    fileprivate(set) var slots: [Slot]
    fileprivate(set) var list: [Int32]

    init(points: Int, triangles: [SIMD3<UInt32>]) {
        slots = [Slot](repeating: Slot(start: 0, count: 0, room: 0), count: points)
        for t in triangles {
            slots[Int(t.x)].room += 1
            slots[Int(t.y)].room += 1
            slots[Int(t.z)].room += 1
        }
        var at: Int32 = 0
        for p in slots.indices {
            // Room for a few more: a split beside it adds one.
            slots[p].room += 2
            slots[p].start = at
            at += slots[p].room
        }
        list = [Int32](repeating: 0, count: Int(at))
        for (i, t) in triangles.enumerated() {
            append(Int32(i), to: Int(t.x))
            append(Int32(i), to: Int(t.y))
            append(Int32(i), to: Int(t.z))
        }
    }

    /// The triangles round `p`, a copy: for reading while they change.
    subscript(p: Int) -> [Int32] { Array(list[range(p)]) }

    /// Where in `list` they stand.
    @inline(__always)
    func range(_ p: Int) -> Range<Int> {
        let s = slots[p]
        return Int(s.start)..<Int(s.start + s.count)
    }

    @inline(__always)
    func count(_ p: Int) -> Int { Int(slots[p].count) }

    @inline(__always)
    mutating func append(_ t: Int32, to p: Int) {
        let s = slots[p]
        if s.count == s.room { move(p) }
        list[Int(slots[p].start + s.count)] = t
        slots[p].count = s.count + 1
    }

    /// Takes `t` out, the rest closing up in order.
    @inline(__always)
    mutating func remove(_ t: Int32, from p: Int) {
        let all = range(p)
        guard let at = all.first(where: { list[$0] == t }) else { return }
        for i in at..<(all.upperBound - 1) { list[i] = list[i + 1] }
        slots[p].count -= 1
    }

    mutating func clear(_ p: Int) { slots[p].count = 0 }

    /// A new point with nothing round it, or `with`.
    mutating func add(_ with: [Int32] = []) {
        let room = max(8, with.count + 2)
        slots.append(Slot(start: Int32(list.count), count: Int32(with.count), room: Int32(room)))
        list += with
        list += repeatElement(0, count: room - with.count)
    }

    /// Takes the point's triangles to the list's end, with more room.
    private mutating func move(_ p: Int) {
        let s = slots[p], room = s.room + max(4, s.room / 2)
        let start = Int32(list.count)
        for i in range(p) { list.append(list[i]) }
        list += repeatElement(0, count: Int(room - s.count))
        slots[p] = Slot(start: start, count: s.count, room: room)
    }
}

/// Every point's normal as a plain pointer, for the pieces of one read shared
/// out over the cores. Good only inside the call that hands it out.
struct SculptFacing: @unchecked Sendable {
    let each: UnsafeBufferPointer<SIMD3<Float>>
}

/// The open mesh as plain pointers, for the pieces of one read shared out over
/// the cores. Good only inside `SculptEditMesh.reading`.
struct SculptReader: @unchecked Sendable {
    let positions: UnsafeBufferPointer<SIMD3<Float>>
    let triangles: UnsafeBufferPointer<SIMD3<UInt32>>
    let list: UnsafeBufferPointer<Int32>
    let slots: UnsafeBufferPointer<SculptFans.Slot>
    let grain: UnsafeBufferPointer<Float>
    let skinned: UnsafeBufferPointer<UInt8>

    @inline(__always)
    func range(_ p: Int) -> Range<Int> {
        let s = slots[p]
        return Int(s.start)..<Int(s.start + s.count)
    }

    @inline(__always)
    func corners(_ k: Int) -> SIMD3<UInt32> { triangles[Int(list[k])] }

    /// The triangle's normal, as long as twice its area.
    @inline(__always)
    func normal(_ tri: SIMD3<UInt32>) -> SIMD3<Float> {
        let a = positions[Int(tri.x)]
        return sculptCross(positions[Int(tri.y)] - a, positions[Int(tri.z)] - a)
    }

    /// As `SculptEditMesh.normal(at:)`.
    @inline(__always)
    func normal(at p: Int) -> SIMD3<Float> {
        var n = SIMD3<Float>.zero
        for k in range(p) { n += normal(corners(k)) }
        let l = sculptLength(n)
        return l > 0 ? n / l : SIMD3(0, 1, 0)
    }

    /// How the surface bends at `p`: how far its normal turns along each edge
    /// from it, one over metres. Over 0 where it stands out, under 0 in a
    /// hollow; of the surface itself, so it is the same from anywhere. Read
    /// off the normals (`facing`, every point's) and not off where the points
    /// stand: a brush finer than the clay splits its triangles where they are
    /// flat, a hundredth of a millimetre off the round, and by their places
    /// each such point was a pit or a pimple nobody could see otherwise.
    /// Where small triangles stand beside big ones it is taken over the points
    /// round it too (`SculptBends.pooled`).
    @inline(__always)
    func bend(at p: Int, _ facing: UnsafeBufferPointer<SIMD3<Float>>) -> Float {
        let (turn, run) = turning(at: p, facing)
        var round = (turn: turn, run: run), least = run, most = run
        eachNeighbour(p) { q in
            let (t, r) = turning(at: q, facing)
            round = (round.turn + t, round.run + r)
            (least, most) = (min(least, r), max(most, r))
        }
        let k = SculptBends.pooled(least, most)
        let all = (turn: turn + (round.turn - turn) * k, run: run + (round.run - run) * k)
        return all.run > 0 ? all.turn / all.run : 0
    }

    /// How far the normal turns along the edges from `p`, and how far they go.
    @inline(__always)
    private func turning(at p: Int, _ facing: UnsafeBufferPointer<SIMD3<Float>>) -> (turn: Float, run: Float) {
        let here = positions[p], n = facing[p]
        var turn: Float = 0, run: Float = 0
        for k in range(p) {
            let tri = corners(k)
            for c in 0..<3 where Int(tri[c]) != p {
                let d = here - positions[Int(tri[c])]
                turn += sculptDot(n - facing[Int(tri[c])], d)
                run += sculptDot(d, d)
            }
        }
        return (turn, run)
    }

    /// As `SculptEditMesh.neighbourMean`.
    @inline(__always)
    func neighbourMean(_ p: Int) -> SIMD3<Float>? {
        let s = slots[p]
        guard s.count > 0 else { return nil }
        var sum = SIMD3<Float>.zero
        for k in range(p) {
            let tri = corners(k)
            sum += positions[Int(tri.x)] + positions[Int(tri.y)] + positions[Int(tri.z)]
        }
        let n = Float(s.count)
        return (sum - positions[p] * n) / (2 * n)
    }

    /// Each point joined to `p` once, in the order `neighbours` gives them.
    @inline(__always)
    func eachNeighbour(_ p: Int, _ body: (Int) -> Void) {
        let all = range(p)
        for k in all {
            let tri = corners(k)
            for c in 0..<3 {
                let q = tri[c]
                if Int(q) == p { continue }
                var isNew = true
                var j = all.lowerBound
                while j < k {
                    let other = corners(j)
                    if other.x == q || other.y == q || other.z == q {
                        isNew = false
                        break
                    }
                    j += 1
                }
                if isNew { body(Int(q)) }
            }
        }
    }

    /// Whether any point joined to `p` passes; one may be asked twice.
    @inline(__always)
    func anyNeighbour(_ p: Int, _ test: (Int) -> Bool) -> Bool {
        for k in range(p) {
            let tri = corners(k)
            if Int(tri.x) != p, test(Int(tri.x)) { return true }
            if Int(tri.y) != p, test(Int(tri.y)) { return true }
            if Int(tri.z) != p, test(Int(tri.z)) { return true }
        }
        return false
    }

    /// As `SculptEditMesh.isThin`, given the square of the cosine.
    @inline(__always)
    func isThin(_ tri: SIMD3<UInt32>, _ k2: Float) -> Bool {
        SculptEditMesh.isThin(positions[Int(tri.x)], positions[Int(tri.y)], positions[Int(tri.z)], k2)
    }

    /// The edge's two triangles: the one that walks a to b, then the other.
    @inline(__always)
    func pair(_ a: Int, _ b: Int) -> (Int, Int)? {
        let ua = UInt32(truncatingIfNeeded: a), ub = UInt32(truncatingIfNeeded: b)
        var one = -1, two = -1
        for k in range(a) {
            let t = Int(list[k]), tri = triangles[t]
            guard tri.x == ub || tri.y == ub || tri.z == ub else { continue }
            if (tri.x == ua && tri.y == ub) || (tri.y == ua && tri.z == ub) || (tri.z == ua && tri.x == ub) {
                if one >= 0 { return nil }
                one = t
            } else {
                if two >= 0 { return nil }
                two = t
            }
        }
        return one >= 0 && two >= 0 ? (one, two) : nil
    }

    /// Whether hard edges part the triangles round `p` into two sides or
    /// more, as `SculptHardEdge.sides` does.
    func isHard(_ p: Int, _ normal: SIMD3<Float>) -> Bool {
        let all = range(p), n = all.count
        var maybe = false
        for k in all {
            let f = self.normal(corners(k))
            if sculptDot(f, normal) < sculptLength(f) * SculptHardEdge.near {
                maybe = true
                break
            }
        }
        guard maybe else { return false }
        return withUnsafeTemporaryAllocation(of: SIMD4<Float>.self, capacity: n) { facing in
            withUnsafeTemporaryAllocation(of: SIMD3<UInt32>.self, capacity: n) { ends in
                // The corner after `p`, the one before it, and its side.
                for i in 0..<n {
                    let c = corners(all.lowerBound + i), f = self.normal(c), u = UInt32(truncatingIfNeeded: p)
                    facing.initializeElement(at: i, to: SIMD4(f, sculptLength(f)))
                    let (next, last) = c.x == u ? (c.y, c.z) : c.y == u ? (c.z, c.x) : (c.x, c.y)
                    ends.initializeElement(at: i, to: SIMD3(next, last, UInt32(i)))
                }
                for i in 0..<n {
                    for j in 0..<n where ends[j].x == ends[i].y {
                        let a = facing[i], b = facing[j]
                        let dot = sculptDot(SIMD3(a.x, a.y, a.z), SIMD3(b.x, b.y, b.z))
                        guard dot >= SculptHardEdge.turn * a.w * b.w else { continue }
                        let to = ends[i].z, from = ends[j].z
                        if to != from { for k in 0..<n where ends[k].z == from { ends[k].z = to } }
                    }
                }
                for i in 1..<max(n, 1) where ends[i].z != ends[0].z { return true }
                return false
            }
        }
    }
}

extension SculptReader {
    /// Hands out the mesh as it is now to be read fast.
    @inline(__always)
    static func reading<T>(_ positions: [SIMD3<Float>], _ triangles: [SIMD3<UInt32>], _ fans: SculptFans, grain: [Float] = [],
                           skinned: [UInt8] = [], _ body: (SculptReader) -> T) -> T {
        positions.withUnsafeBufferPointer { positions in
            triangles.withUnsafeBufferPointer { triangles in
                fans.list.withUnsafeBufferPointer { list in
                    fans.slots.withUnsafeBufferPointer { slots in
                        grain.withUnsafeBufferPointer { grain in
                            skinned.withUnsafeBufferPointer { skinned in
                                body(SculptReader(positions: positions, triangles: triangles, list: list, slots: slots, grain: grain, skinned: skinned))
                            }
                        }
                    }
                }
            }
        }
    }
}

extension SculptEditMesh {
    /// Hands out the mesh as it is now to be read fast.
    @inline(__always)
    func reading<T>(_ body: (SculptReader) -> T) -> T {
        SculptReader.reading(positions, triangles, around, grain: grain, skinned: skinned, body)
    }
}

// MARK: Sharing work out

/// How many cores a read is shared over: all but two, which draw and listen.
private let sculptCores = max(1, ProcessInfo.processInfo.activeProcessorCount - 2)

/// `work` done over 0..<count, in pieces of `least` or more on the cores there
/// are. The pieces run at once: each may write only places of its own.
func sculptSpread(_ count: Int, least: Int = 512, _ work: (Range<Int>) -> Void) {
    let pieces = min(count / max(least, 1), sculptCores * 2)
    guard pieces > 1, sculptCores > 1 else {
        if count > 0 { work(0..<count) }
        return
    }
    let each = (count + pieces - 1) / pieces
    withoutActuallyEscaping(work) { work in
        // Run to its end inside this call.
        nonisolated(unsafe) let work = work
        DispatchQueue.concurrentPerform(iterations: pieces) { k in
            let from = k * each
            if from < count { work(from..<min(count, from + each)) }
        }
    }
}

/// What `make` says of each of 0..<count, in order.
func sculptMap<T>(_ count: Int, least: Int = 512, _ make: (Int) -> T) -> [T] {
    [T](unsafeUninitializedCapacity: count) { out, made in
        let to = out
        sculptSpread(count, least: least) { part in for i in part { to.initializeElement(at: i, to: make(i)) } }
        made = count
    }
}

/// Everything `find` appends for each piece of 0..<count, in order.
func sculptGather<T>(_ count: Int, least: Int = 512, _ find: (Range<Int>, inout [T]) -> Void) -> [T] {
    let pieces = min(count / max(least, 1), sculptCores * 2)
    guard pieces > 1 else {
        var out: [T] = []
        if count > 0 { find(0..<count, &out) }
        return out
    }
    let each = (count + pieces - 1) / pieces
    var found = [[T]](repeating: [], count: pieces)
    found.withUnsafeMutableBufferPointer { found in
        let to = found
        sculptSpread(pieces, least: 1) { part in
            for k in part where k * each < count {
                var own: [T] = []
                find((k * each)..<min(count, (k + 1) * each), &own)
                to[k] = own
            }
        }
    }
    var out: [T] = []
    out.reserveCapacity(found.reduce(0) { $0 + $1.count })
    for own in found { out += own }
    return out
}

/// Point numbers in order: many times quicker than comparing them two by two.
func sculptSorted(_ all: [Int]) -> [Int] {
    guard all.count > 256, let most = all.max(), most < 1 << 33, (all.min() ?? 0) >= 0 else { return all.sorted() }
    var from = all, to = all, shift = 0
    while most >> shift > 0 {
        var at = [Int](repeating: 0, count: 2049)
        for v in from { at[((v >> shift) & 2047) + 1] += 1 }
        for k in 0..<2048 { at[k + 1] += at[k] }
        for v in from {
            let k = (v >> shift) & 2047
            to[at[k]] = v
            at[k] += 1
        }
        swap(&from, &to)
        shift += 11
    }
    return from
}

/// The points under a brush, in the order of their numbers.
func sculptSorted(_ all: [(Int, Int, Float)]) -> [(Int, Int, Float)] {
    // Sorted as one number each, the place they came from below the point's.
    guard all.count > 256, all.count < 1 << 24 else { return all.sorted { $0.0 < $1.0 } }
    var keys = [UInt64](unsafeUninitializedCapacity: all.count) { out, made in
        for i in all.indices { out.initializeElement(at: i, to: UInt64(all[i].0) << 24 | UInt64(i)) }
        made = all.count
    }
    keys.sort()
    return keys.map { all[Int($0 & 0xff_ffff)] }
}

/// Edges by their squared lengths, alike ones left as they stood.
func sculptSorted(_ edges: [(Int, Int, Float)], longestFirst: Bool) -> [(Int, Int, Float)] {
    guard edges.count > 256 else { return edges.sorted { longestFirst ? $0.2 > $1.2 : $0.2 < $1.2 } }
    // A length's own bits are in the order of the lengths.
    var from = edges.enumerated().map { i, e in (key: longestFirst ? ~e.2.bitPattern : e.2.bitPattern, at: UInt32(i)) }, to = from
    for shift in [0, 11, 22] as [UInt32] {
        var at = [Int](repeating: 0, count: 2049)
        for v in from { at[Int((v.key >> shift) & 2047) + 1] += 1 }
        for k in 0..<2048 { at[k + 1] += at[k] }
        for v in from {
            let k = Int((v.key >> shift) & 2047)
            to[at[k]] = v
            at[k] += 1
        }
        swap(&from, &to)
    }
    return from.map { edges[Int($0.at)] }
}
