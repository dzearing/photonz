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
    /// The point the camera went round, when one camera took them all.
    public var hub: SIMD3<Float>?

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
                // Taken from in between, it may be tilted a little, whatever was said.
                && (!isLevel(i) || !shots[i].picture.isSquare || abs(tall(i) - tall(first)) < 0.03 * tall(first) && abs(foot(i) - foot(first)) < 0.03 * tall(first))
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
                out[i].hub = turn - ground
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

    /// Which piece of `clay` the pictures show, when the subject runs off
    /// their top or bottom: a sculpt may go on where a picture stops, as a
    /// head has more neck. How tall the piece is and where its foot's middle
    /// is, by the outlines; nil when they show all of it.
    public static func piece(of clay: SculptMesh, shownBy shots: [ClayShot]) -> (height: Float, at: SIMD3<Float>)? {
        let level = shots.filter { $0.known == nil && abs($0.pitch) < 3 && $0.picture.isSquare }
        guard let first = level.first, let seen = first.picture.bounds, let box = clay.bounds else { return nil }
        let isTopOff = seen.y.lowerBound < 2, isFootOff = seen.y.upperBound > first.height - 3
        guard isTopOff || isFootOff else { return nil }
        let low = SIMD3(Float(box.0.x), Float(box.0.y), Float(box.0.z)), high = SIMD3(Float(box.1.x), Float(box.1.y), Float(box.1.z)), tall = high.y - low.y
        let views = level.compactMap { s in crop(s).map { (shot: s, crop: $0, mask: framed(s, $0, side: 128).mask) } }
        guard tall > 0, views.count == level.count else { return nil }

        /// How well the outlines agree with `share` of the clay's height
        /// showing, `up` of what is hidden being under it.
        func look(_ share: Float, _ up: Float) -> (alike: Float, height: Float, at: SIMD3<Float>) {
            let height = tall * share
            var at = SIMD3((low.x + high.x) / 2, low.y + (tall - height) * up, (low.z + high.z) / 2), sum: Float = 0
            guard let placed = try? placed(level, height: height) else { return (0, height, at) }
            for (view, shot) in zip(views, placed) {
                let k = 128 / Float(view.crop.side), known = shot.known ?? (1, .zero)
                var eye = ClayPicture(width: 128, height: 128, yaw: shot.yaw, pitch: shot.pitch, scale: known.scale * k,
                                      origin: SIMD2((known.origin.x - Float(view.crop.x)) * k, (known.origin.y - Float(view.crop.y)) * k))
                let foot = eye.at(at), zero = eye.at(.zero)
                eye.origin -= SIMD2(foot.x - zero.x, foot.y - zero.y)
                let near = clay.nearness(from: eye)
                // Sideways it lies where the two agree best.
                var best = (alike: Float(-1), x: 0)
                for x in -24...24 {
                    var both = 0, either = 0
                    for y in 0..<128 {
                        for c in 0..<128 {
                            let a = view.mask[y * 128 + c] >= 0.5, b = c - x >= 0 && c - x < 128 && near[y * 128 + c - x] > -.infinity
                            both += a && b ? 1 : 0
                            either += a || b ? 1 : 0
                        }
                    }
                    let alike = Float(both) / Float(max(either, 1))
                    if alike > best.alike + (abs(x) < abs(best.x) ? -1e-6 : 1e-6) { best = (alike, x) }
                }
                sum += best.alike
                at -= eye.right * (Float(best.x) / eye.scale)
            }
            return (sum / Float(views.count), height, at)
        }

        let ups: [Float] = isTopOff && isFootOff ? [0, 0.25, 0.5, 0.75, 1] : [isFootOff ? 1 : 0]
        let whole = look(1, 0)
        var best = (share: Float(1), up: Float(0), found: whole)
        for (shares, step) in [(Array(stride(from: Float(0.35), to: 1, by: 0.05)), Float(0)), ([-3, -2, -1, 1, 2, 3], 0.0125)] {
            let from = best
            for s in shares {
                let share = step == 0 ? s : from.share + s * step
                guard share > 0.3, share < 1 else { continue }
                for up in step == 0 || ups.count == 1 ? ups : [from.up] {
                    let found = look(share, up)
                    if found.alike > best.found.alike { best = (share, up, found) }
                }
            }
        }
        return best.found.alike > whole.alike + 0.01 ? (best.found.height, best.found.at) : nil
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

    /// `picture` taken from where it agrees best with `clay`, made from
    /// `sure`. Nobody knows a camera to a few degrees: up to 16 round and 12
    /// up from where it was said to be. What the sure pictures did not see of
    /// the clay is a guess, so only what they did is compared.
    public static func turned(_ picture: ClayPicture, onto clay: SculptMesh, sure: [ClayPicture], hub: SIMD3<Float>?) -> ClayPicture {
        let middle = clay.bounds.map { SIMD3(Float(($0.0.x + $0.1.x) / 2), Float(($0.0.y + $0.1.y) / 2), Float(($0.0.z + $0.1.z) / 2)) }
        // It turns about that point; one nobody knows, it is looked for too.
        let about = hub ?? middle ?? .zero
        var best = (dy: 0.0, dp: 0.0, x: Float(0), y: Float(0))
        // Smaller copies first: how many pixels, the turns tried, and how far
        // it is slid, in pixels.
        var angles = stride(from: -16.0, through: 16, by: 4).flatMap { y in stride(from: -12.0, through: 12, by: 4).map { (y, $0) } }
        for (side, turns, wide) in [(100, [2.0, 1], [(9, 3), (2, 1)]), (200, [1, 0.5], [(2, 1)]), (400, [0.5], [(3, 1)])] {
            let slides = hub == nil ? wide : [(1, 1)]
            guard let level = Level(picture, clay, sure, side: side) else { return picture }
            let k = level.a.scale / picture.scale
            func pick(_ tries: [(Double, Double)]) {
                var all = [(cost: Float, x: Int, y: Int)](repeating: (.infinity, 0, 0), count: tries.count)
                let from = (Int((best.x * k).rounded()), Int((best.y * k).rounded()))
                all.withUnsafeMutableBufferPointer { out in
                    nonisolated(unsafe) let out = out
                    DispatchQueue.concurrentPerform(iterations: tries.count) { out[$0] = level.look(tries[$0].0, tries[$0].1, from: from, slides, about: about) }
                }
                guard let i = all.indices.min(by: { all[$0].cost < all[$1].cost }), all[i].cost.isFinite else { return }
                best = (tries[i].0, tries[i].1, Float(all[i].x) / k, Float(all[i].y) / k)
            }
            if !angles.isEmpty { pick(angles) }
            angles = []
            for step in turns {
                let (y, p) = (best.dy, best.dp)
                pick([-1.0, 0, 1].flatMap { i in [-1.0, 0, 1].map { (y + i * step, p + $0 * step) } })
            }
        }
        var out = picture.from(yaw: picture.yaw + best.dy, pitch: picture.pitch + best.dp, about: about)
        out.origin += SIMD2(best.x, best.y)
        return out
    }

    /// One size of the picture, to try angles at.
    private struct Level: Sendable {
        var a: ClayPicture
        var A: [SIMD3<Float>]
        var known: [(view: ClayPicture, near: [Float])]
        var clay: SculptMesh

        init?(_ picture: ClayPicture, _ clay: SculptMesh, _ sure: [ClayPicture], side: Int) {
            func small(_ p: ClayPicture) -> ClayPicture {
                var p = p
                while min(p.width, p.height) > side { p = p.halved }
                return p
            }
            a = small(picture)
            guard a.width > 20, a.height > 20 else { return nil }
            A = a.normals.indices.map { [a] in a.normals[$0] * a.mask[$0] }
            known = sure.map(small).map { (view: $0, near: clay.nearness(from: $0)) }
            self.clay = clay
        }

        /// How unlike the picture and the clay are from there, at the best
        /// place for it, slid from `from`.
        func look(_ dy: Double, _ dp: Double, from: (Int, Int), _ slides: [(far: Int, step: Int)], about: SIMD3<Float>) -> (cost: Float, x: Int, y: Int) {
            let w = a.width, h = a.height, pixel = 1 / a.scale, thin = max(2, min(w, h) / 48)
            let eye = a.from(yaw: a.yaw + dy, pitch: a.pitch + dp, about: about)
            let (b, near) = clay.drawn(like: eye)
            var spots: [(x: Int, y: Int, n: SIMD3<Float>)] = []
            for y in stride(from: 0, to: h, by: thin) {
                for x in stride(from: y / thin % 2, to: w, by: thin) {
                    let k = y * w + x, n = b.normals[k]
                    guard b.mask[k] >= 0.5, n.z > 0.2 else { continue }
                    let world = eye.right * n.x + eye.up * n.y + eye.toward * n.z
                    let p = eye.right * ((Float(x) + 0.5 - eye.origin.x) * pixel) + eye.up * ((eye.origin.y - Float(y) - 0.5) * pixel) + eye.toward * near[k]
                    let isSeen = known.contains { v in
                        guard sculptDot(world, v.view.toward) > 0.35 else { return false }
                        let q = v.view.at(p), X = Int(q.x), Y = Int(q.y)
                        return X >= 0 && Y >= 0 && X < v.view.width && Y < v.view.height && q.z > v.near[Y * v.view.width + X] - 3 / v.view.scale
                    }
                    if isSeen { spots.append((x, y, n)) }
                }
            }
            guard spots.count > 60 else { return (.infinity, 0, 0) }
            // Clay made from the others can be too full where they do not see
            // it, never too thin: a picture that sticks out of it is wrong.
            var own: [(x: Int, y: Int)] = []
            for y in stride(from: 0, to: h, by: thin) {
                for x in stride(from: y / thin % 2, to: w, by: thin) where a.mask[y * w + x] >= 0.5 { own.append((x, y)) }
            }
            func cost(_ sx: Int, _ sy: Int) -> Float {
                var sum: Float = 0
                for s in spots {
                    let X = s.x + sx, Y = s.y + sy
                    guard X >= 0, Y >= 0, X < w, Y < h else {
                        sum += 0.5
                        continue
                    }
                    let d = A[Y * w + X] - s.n
                    sum += min(sculptDot(d, d), 1)
                }
                for s in own {
                    let X = s.x - sx, Y = s.y - sy
                    if X >= 0, Y >= 0, X < w, Y < h, b.mask[Y * w + X] < 0.5 { sum += 1 }
                }
                return sum / Float(spots.count)
            }
            var best = (cost: cost(from.0, from.1), x: from.0, y: from.1)
            for (far, step) in slides {
                let (x, y) = (best.x, best.y)
                for sy in stride(from: y - far, through: y + far, by: step) {
                    for sx in stride(from: x - far, through: x + far, by: step) {
                        let c = cost(sx, sy)
                        if c < best.cost { best = (c, sx, sy) }
                    }
                }
            }
            // As good either way (a vase looks the same all round), it is where it was said to be.
            return (best.cost + 0.03 * Float((dy * dy + dp * dp) / 256), best.x, best.y)
        }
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
