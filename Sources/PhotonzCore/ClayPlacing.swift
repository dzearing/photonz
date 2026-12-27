import Foundation

// MARK: - Where pictures of a subject stand round it
//
// Nobody measures a camera. What is known is which side each picture was taken
// from; how big the subject is in it and where its middle lies come from the
// outlines: pictures taken level all show the same top and bottom. A picture
// off by a little is slid into place once there is clay to compare it with.

/// One picture as it was given: its outline and which side it shows.
public struct ClayShot: Sendable {
    public var width: Int
    public var height: Int
    /// 1 on the subject, 0 off it, a pixel each.
    public var mask: [Float]
    public var yaw: Double
    public var pitch: Double
    /// Spots that are the same place on the subject in several pictures, by
    /// name, in pixels from the top left.
    public var points: [String: SIMD2<Float>]
    /// Pixels to a metre and where the model's origin lands, when it is known.
    public var known: (scale: Float, origin: SIMD2<Float>)?

    public init(width: Int, height: Int, mask: [Float], yaw: Double, pitch: Double, points: [String: SIMD2<Float>] = [:],
                known: (scale: Float, origin: SIMD2<Float>)? = nil) {
        (self.width, self.height, self.mask, self.yaw, self.pitch, self.points, self.known) = (width, height, mask, yaw, pitch, points, known)
    }

    var picture: ClayPicture {
        var p = ClayPicture(width: width, height: height, yaw: yaw, pitch: pitch, scale: known?.scale ?? 1, origin: known?.origin ?? .zero)
        p.mask = mask
        return p
    }
}

/// The square of a picture that is read, in the picture's own pixels.
public struct ClayCrop: Hashable, Sendable {
    public var x: Double, y: Double, side: Double
}

public enum ClayPlacing {

    /// Every picture with its scale and origin. `height`: how tall the
    /// subject is, metres; it stands on y = 0 about x = 0, z = 0.
    public static func placed(_ shots: [ClayShot], height: Float) throws -> [ClayShot] {
        var out = shots
        let bounds = try shots.enumerated().map { i, s in
            guard let b = s.picture.bounds, b.x.count > 7, b.y.count > 7 else { throw SculptError("picture \(i + 1) shows nothing to match: the subject has to stand clear of its background") }
            return b
        }
        guard !shots.allSatisfy({ $0.known != nil }) else { return out }
        func isLevel(_ i: Int) -> Bool { abs(shots[i].pitch) < 3 }
        guard let first = shots.indices.first(where: isLevel) else { throw SculptError("one picture has to be taken level, such as front") }
        func tall(_ i: Int) -> Float { Float(bounds[i].y.count) }
        func middle(_ i: Int) -> Float { Float(bounds[i].x.lowerBound + bounds[i].x.upperBound + 1) / 2 }
        func foot(_ i: Int) -> Float { Float(bounds[i].y.upperBound + 1) }
        // The same camera went round it: the pictures are one size and agree
        // on where the top and the bottom are.
        let isOneCamera = shots.indices.allSatisfy { i in
            shots[i].width == shots[first].width && shots[i].height == shots[first].height
                && (!isLevel(i) || abs(tall(i) - tall(first)) < 0.03 * tall(first) && abs(foot(i) - foot(first)) < 0.03 * tall(first))
        }
        let scale = tall(first) / height
        out[first].known = (scale, SIMD2(middle(first), foot(first)))
        if isOneCamera {
            // Its middle, from two pictures across from each other, or else
            // the middle of the picture.
            let half = Float(shots[first].width) / 2
            var shift = SIMD3<Float>.zero
            let straight = shots.indices.filter { isLevel($0) && abs(sin($0.yawOf(shots))) < 0.05 }, side = shots.indices.filter { isLevel($0) && abs(cos($0.yawOf(shots))) < 0.05 }
            if let i = straight.first { shift.x = (middle(i) - half) / scale * (cos(i.yawOf(shots)) > 0 ? 1 : -1) }
            if let i = side.first { shift.z = (middle(i) - half) / scale * (sin(i.yawOf(shots)) > 0 ? -1 : 1) }
            // The model's origin is under the subject's middle, on its foot.
            for i in shots.indices {
                var p = out[i].picture
                p.scale = scale
                p.origin = .zero
                let ground = SIMD3(shift.x, 0, shift.z), at = p.at(ground), level = Float(shots[i].height) / 2
                // The camera turns about the middle of the picture, level with
                // the first one's.
                let turn = SIMD3<Float>(0, -(level - foot(first)) / scale, 0), hub = p.at(turn)
                out[i].known = (scale, SIMD2(half - hub.x + at.x, level - hub.y + at.y))
            }
            // A picture tilted or turned some other way may still not fit.
            guard shots.count > 1 else { return out }
        }
        for i in shots.indices where !isOneCamera && i != first && isLevel(i) {
            let names = shots[i].points.keys.filter { shots[first].points[$0] != nil }.sorted()
            var s = tall(i) / height, y = foot(i)
            if names.count > 1 {
                // The same spots at the same heights: as a line through them.
                let a = names.compactMap { shots[first].points[$0]?.y }, b = names.compactMap { shots[i].points[$0]?.y }
                let ma = a.reduce(0, +) / Float(a.count), mb = b.reduce(0, +) / Float(b.count)
                let aa = a.reduce(0) { $0 + ($1 - ma) * ($1 - ma) }, ab = zip(a, b).reduce(0) { $0 + ($1.0 - ma) * ($1.1 - mb) }
                if aa > 0.01 * tall(first) * tall(first), ab > 0 {
                    s = scale * ab / aa
                    y = mb + (foot(first) - ma) * ab / aa
                }
            }
            out[i].known = (s, SIMD2(middle(i), y))
        }
        // The rest by the hull of those: as big and as centred as it is there.
        let rest = shots.indices.filter { out[$0].known == nil }
        let turned = isOneCamera ? [] : shots.indices.filter { i in i != first && isLevel(i) && abs(sin(2 * i.yawOf(shots))) > 0.1 }
        guard !rest.isEmpty || !turned.isEmpty else { return out }
        let sure = shots.indices.filter { !rest.contains($0) && !turned.contains($0) }
        let hull = try ClayMatcher(pictures: sure.map { small(out[$0].picture) }, symmetric: false).start(cells: 56)
        for i in rest + turned {
            var eye = ClayPicture(width: 256, height: 256, yaw: shots[i].yaw, pitch: shots[i].pitch, scale: 100 / height, origin: SIMD2(128, 178))
            eye.mask = hull.drawn(like: eye).picture.mask
            guard let b = eye.bounds else { continue }
            let s = out[i].known.map { $0.scale } ?? eye.scale * tall(i) / Float(b.y.count), k = s / eye.scale
            let x = Float(b.x.lowerBound + b.x.upperBound + 1) / 2, y = Float(b.y.upperBound + 1)
            out[i].known = (s, SIMD2(middle(i) + (eye.origin.x - x) * k, out[i].known?.origin.y ?? foot(i) + (eye.origin.y - y) * k))
        }
        return out
    }

    /// No more than about 300 pixels a side.
    private static func small(_ p: ClayPicture) -> ClayPicture {
        var p = p
        while max(p.width, p.height) > 500 { p = p.halved }
        return p
    }

    /// The square round the subject. Where the subject runs off the picture
    /// the square ends there too, so it is known to go on.
    public static func crop(_ shot: ClayShot) -> ClayCrop? {
        guard let b = shot.picture.bounds else { return nil }
        let w = Double(shot.width), h = Double(shot.height)
        let (x0, x1, y0, y1) = (Double(b.x.lowerBound), Double(b.x.upperBound + 1), Double(b.y.lowerBound), Double(b.y.upperBound + 1))
        let off = (left: x0 < 2, right: x1 > w - 2, top: y0 < 2, bottom: y1 > h - 2)
        var side = max(x1 - x0, y1 - y0) * 1.14
        if off.top && off.bottom { side = h } else if off.left && off.right { side = w }
        var x = (x0 + x1 - side) / 2, y = (y0 + y1 - side) / 2
        if off.left { x = 0 } else if off.right { x = w - side }
        if off.top { y = 0 } else if off.bottom { y = h - side }
        return ClayCrop(x: x, y: y, side: side)
    }

    /// The picture as read: its square, `side` pixels, its outline in it and
    /// its surface still to come.
    public static func framed(_ shot: ClayShot, _ crop: ClayCrop, side: Int = ClayReading.side) -> ClayPicture {
        let k = Float(side) / Float(crop.side), known = shot.known ?? (1, .zero)
        var p = ClayPicture(width: side, height: side, yaw: shot.yaw, pitch: shot.pitch, scale: known.scale * k,
                            origin: SIMD2((known.origin.x - Float(crop.x)) * k, (known.origin.y - Float(crop.y)) * k))
        // Each pixel the average of what it covers, or between what it falls among.
        let step = 1 / k, n = max(1, Int(step.rounded(.up)))
        for y in 0..<side {
            for x in 0..<side {
                var s: Float = 0
                for j in 0..<n {
                    for i in 0..<n {
                        let X = Float(crop.x) + (Float(x) + (Float(i) + 0.5) / Float(n)) * step - 0.5
                        let Y = Float(crop.y) + (Float(y) + (Float(j) + 0.5) / Float(n)) * step - 0.5
                        guard X > -1, Y > -1, X < Float(shot.width), Y < Float(shot.height) else { continue }
                        let x0 = Int(X.rounded(.down)), y0 = Int(Y.rounded(.down)), a = X - Float(x0), b = Y - Float(y0)
                        func at(_ x: Int, _ y: Int) -> Float { x >= 0 && y >= 0 && x < shot.width && y < shot.height ? shot.mask[y * shot.width + x] : 0 }
                        s += (at(x0, y0) * (1 - a) + at(x0 + 1, y0) * a) * (1 - b) + (at(x0, y0 + 1) * (1 - a) + at(x0 + 1, y0 + 1) * a) * b
                    }
                }
                p.mask[y * side + x] = s / Float(n * n)
            }
        }
        return p
    }

    /// `picture` slid and sized a little so it lies on `clay`, the clay drawn
    /// like it: up to 5 parts in 100 of the picture.
    public static func nudged(_ picture: ClayPicture, onto clay: ClayPicture) -> ClayPicture {
        var a = picture, b = clay
        while min(a.width, a.height) > 260 { (a, b) = (a.halved, b.halved) }
        let w = a.width, h = a.height, scale = picture.scale / a.scale
        let A = (0..<w * h).map { a.normals[$0] * a.mask[$0] }, B = (0..<w * h).map { b.normals[$0] * b.mask[$0] }
        /// How unlike they are with the picture's pixels moved.
        func cost(_ s: Float, _ dx: Float, _ dy: Float) -> Float {
            var sum: Float = 0, n: Float = 1
            for y in stride(from: 1, to: h - 1, by: 2) {
                for x in stride(from: 1, to: w - 1, by: 2) {
                    // Which of the picture's pixels falls here.
                    let X = Int(((Float(x) - a.origin.x - dx) / s + a.origin.x).rounded()), Y = Int(((Float(y) - a.origin.y - dy) / s + a.origin.y).rounded())
                    guard X >= 0, Y >= 0, X < w, Y < h else { continue }
                    let k = y * w + x, q = Y * w + X
                    if b.mask[k] < 0.5 && a.mask[q] < 0.5 { continue }
                    let d = A[q] - B[k]
                    sum += min(sculptDot(d, d), 1)
                    n += 1
                }
            }
            return sum / n
        }
        var best = (cost: cost(1, 0, 0), s: Float(1), x: Float(0), y: Float(0))
        let start = best.cost
        for step in [Float(4), 2, 1] {
            var isBetter = true
            while isBetter {
                isBetter = false
                for (ds, dx, dy) in [(0, step, 0), (0, -step, 0), (0, 0, step), (0, 0, -step), (step / Float(w), 0, 0), (-step / Float(w), 0, 0)] as [(Float, Float, Float)] {
                    let s = best.s + ds, x = best.x + dx, y = best.y + dy
                    guard abs(s - 1) < 0.06, abs(x) < 0.05 * Float(w), abs(y) < 0.05 * Float(h) else { continue }
                    let c = cost(s, x, y)
                    if c < best.cost * 0.998 { (best, isBetter) = ((c, s, x, y), true) }
                }
            }
        }
        guard best.cost < start * 0.97 else { return picture }
        // The pixels stay where they are; what they stand for moves.
        var out = picture
        out.scale = picture.scale / best.s
        out.origin.x = picture.origin.x - best.x * scale / best.s
        out.origin.y = picture.origin.y - best.y * scale / best.s
        return out
    }
}

private extension Int {
    func yawOf(_ shots: [ClayShot]) -> Double { shots[self].yaw * .pi / 180 }
}
