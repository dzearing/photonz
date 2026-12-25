import Foundation

/// Corners sorted into boxes of space, to find the ones along an edge without
/// asking every corner of the model. On a body of 24,000 faces, asking them
/// all took a push of one face 18 seconds (`ModelerBody.weldOverlaps`).
struct ModelerCornerGrid {
    private var low = Vec3.zero
    private var size = 1.0
    private var count = SIMD3<Int>(1, 1, 1)
    /// Where each box's corners begin in `corners`; one more at the end.
    private var starts: [Int] = [0, 0]
    private var corners: [(id: Int, at: Vec3)] = []

    init(_ all: [(Int, Vec3)]) {
        guard let first = all.first?.1 else { return }
        var lo = first, hi = first
        for (_, p) in all {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        low = lo
        let e = hi - lo, widest = max(e.x, e.y, e.z)
        // About a box for each corner of a flat model, and never more than a
        // few for each of a deep one.
        size = max(widest / Double(all.count).squareRoot(), 1e-9)
        func boxes() -> SIMD3<Int> {
            SIMD3(Int(e.x / size) + 1, Int(e.y / size) + 1, Int(e.z / size) + 1)
        }
        count = boxes()
        while Double(count.x) * Double(count.y) * Double(count.z) > Double(all.count * 8 + 64) {
            size *= 1.3
            count = boxes()
        }
        let homes = all.map { box($0.1) }.map { $0.x + count.x * ($0.y + count.y * $0.z) }
        starts = [Int](repeating: 0, count: count.x * count.y * count.z + 1)
        for h in homes { starts[h + 1] += 1 }
        for i in starts.indices.dropFirst() { starts[i] += starts[i - 1] }
        var fill = starts
        corners = [(id: Int, at: Vec3)](repeating: (0, .zero), count: all.count)
        for (h, c) in zip(homes, all) {
            corners[fill[h]] = (c.0, c.1)
            fill[h] += 1
        }
    }

    private func box(_ p: Vec3) -> SIMD3<Int> {
        func at(_ v: Double, _ n: Int) -> Int { min(max(Int((v / size).rounded(.down)), 0), n - 1) }
        let d = p - low
        return SIMD3(at(d.x, count.x), at(d.y, count.y), at(d.z, count.z))
    }

    /// The lowest numbered corner `fits` takes, of those in the box round the
    /// line from `a` to `b`, `air` wider each way.
    func lowest(near a: Vec3, _ b: Vec3, within air: Double, _ fits: (Int, Vec3) -> Bool) -> Int? {
        guard !corners.isEmpty else { return nil }
        let pad = Vec3(air, air, air)
        let from = box(Vec3(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z)) - pad)
        let to = box(Vec3(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z)) + pad)
        var best: Int?
        for z in from.z...to.z {
            for y in from.y...to.y {
                let row = count.x * (y + count.y * z)
                for i in starts[row + from.x]..<starts[row + to.x + 1] where corners[i].id < best ?? .max {
                    if fits(corners[i].id, corners[i].at) { best = corners[i].id }
                }
            }
        }
        return best
    }
}
