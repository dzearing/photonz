import Foundation

// MARK: - A skeleton of balls drawn by hand
//
// What a press, a drag and a release do to a `SculptSkeleton`. A drag from a
// ball grows the next one, its rim sizes it, Command moves it with all that
// grows from it, and a click on the link between two puts one between. Each
// happens on the plane through the ball that faces the eye, so a limb goes
// where it is drawn. The mirror's copies are worked as if they were the balls
// they copy: the ray that meets one is reflected and works on the original.

public struct SculptSketch: Hashable, Sendable {
    /// What is under the pointer.
    public enum Spot: Hashable, Sendable {
        case ball(Int)
        /// The edge of a ball as seen, which sizes it.
        case rim(Int)
        /// The link from this ball to the one it grows from.
        case link(Int)

        public var ball: Int {
            switch self {
            case .ball(let i), .rim(let i), .link(let i): i
            }
        }
    }

    public struct Hit: Hashable, Sendable {
        public var spot: Spot
        /// Met on the mirror's side.
        public var flipped: Bool
        /// How far along the ray.
        public var distance: Double
        /// Where along the link, 0 at the ball it grows from.
        public var along = 0.0
    }

    /// The eye a press is made from.
    public struct Eye: Hashable, Sendable {
        /// Which way it looks, unit length.
        public var forward: Vec3
        /// Metres a point on the screen is at the thing pressed.
        public var metresPerPoint: Double

        public init(forward: Vec3, metresPerPoint: Double) {
            self.forward = forward
            self.metresPerPoint = metresPerPoint
        }
    }

    private enum Drag: Hashable, Sendable {
        case grow(from: Int, made: Int?)
        case size(Int)
        case move(Int, was: [SculptBall])
    }

    public private(set) var skeleton: SculptSkeleton
    public private(set) var picked: Int?
    private var drag: Drag?
    private var flipped = false
    private var plane = ModelerPlane(origin: .zero, normal: Vec3(0, 0, 1))
    private var from = Vec3.zero
    private var eye = Eye(forward: Vec3(0, 0, -1), metresPerPoint: 0.001)
    private var before: SculptSkeleton?

    /// How near a rim the pointer has to be, in points; how far a drag goes
    /// before it grows a ball; how near the middle one is pulled onto it.
    static let rimReach = 5.0, slop = 4.0, middlePull = 7.0
    /// A new ball is this much of the one it grows from.
    static let taper = 0.8
    public static let mostBalls = 400

    public init(_ skeleton: SculptSkeleton = SculptSkeleton(balls: [])) { self.skeleton = skeleton }

    public var isEmpty: Bool { skeleton.balls.isEmpty }
    public var isDragging: Bool { drag != nil }

    public mutating func pick(_ ball: Int?) { picked = ball.flatMap { skeleton.balls.indices.contains($0) ? $0 : nil } }

    // MARK: Finding

    /// The ball, rim or link `ray` meets first, on either side.
    public func hit(_ ray: ModelerRay, eye: Eye) -> Hit? {
        let near = first(ray, eye, flipped: false)
        guard skeleton.mirror else { return near }
        let far = first(skeleton.plane.over(ray), eye, flipped: true)
        guard let near else { return far }
        guard let far else { return near }
        return far.distance < near.distance - 1e-9 ? far : near
    }

    private func first(_ ray: ModelerRay, _ eye: Eye, flipped: Bool) -> Hit? {
        let reach = Self.rimReach * eye.metresPerPoint
        var best: Hit?
        func keep(_ hit: Hit) { if best.map({ hit.distance < $0.distance }) ?? true { best = hit } }
        for (i, b) in skeleton.balls.enumerated() where !flipped || skeleton.hasCopy(i) {
            let t = (b.center - ray.origin).dot(ray.direction)
            guard t > 0 else { continue }
            let miss = (ray.point(at: t) - b.center).length
            // The rim is a band round the outline, never more than a third
            // of the ball, so a small ball still has a middle to take.
            if miss > b.radius - min(reach, b.radius / 3) {
                if miss < b.radius + reach { keep(Hit(spot: .rim(i), flipped: flipped, distance: t)) }
            } else {
                keep(Hit(spot: .ball(i), flipped: flipped, distance: t - (b.radius * b.radius - miss * miss).squareRoot()))
            }
        }
        if let best { return best }
        // Nothing round under it: the link between two.
        for (i, b) in skeleton.balls.enumerated() where !flipped || skeleton.hasCopy(i) {
            guard let p = b.parent else { continue }
            var a = skeleton.balls[p]
            // A copy grows from the ball itself where that has none.
            if flipped, !skeleton.hasCopy(p) { a.center = skeleton.plane.over(a.center) }
            guard let (t, s, gap) = Self.closest(ray, a.center, b.center) else { continue }
            let wide = max(0.45 * (a.radius + (b.radius - a.radius) * s), reach)
            if gap < wide { keep(Hit(spot: .link(i), flipped: flipped, distance: t, along: s)) }
        }
        return best
    }

    /// Where `ray` passes nearest the segment `a` to `b`: along the ray,
    /// along the segment (0 to 1) and how far apart.
    static func closest(_ ray: ModelerRay, _ a: Vec3, _ b: Vec3) -> (Double, Double, Double)? {
        let run = b - a, w = a - ray.origin
        let rr = run.dot(run), rd = run.dot(ray.direction), wd = w.dot(ray.direction), wr = w.dot(run)
        guard rr > 1e-18 else { return nil }
        let den = rr - rd * rd
        let s = den > 1e-12 * rr ? max(0, min(1, (rd * wd - wr) / den)) : 0.5
        let t = (a + run * s - ray.origin).dot(ray.direction)
        guard t > 0 else { return nil }
        return (t, s, (ray.point(at: t) - (a + run * s)).length)
    }

    // MARK: Drawing

    /// Puts the first ball where `ray` meets the plane through `target`
    /// facing the eye, never sunk in the ground, and on the middle when it is
    /// near it. `radius` is in points.
    public mutating func placeFirst(_ ray: ModelerRay, target: Vec3, eye: Eye, radius: Double = 46) -> Bool {
        guard isEmpty else { return false }
        let r = radius * eye.metresPerPoint
        guard r > 0, let t = ray.hit(ModelerPlane(origin: target, normal: eye.forward)) else { return false }
        var at = ray.point(at: t)
        if at.y < r, let low = ray.hit(ModelerPlane(origin: Vec3(0, r, 0), normal: Vec3(0, 1, 0))) { at = ray.point(at: low) }
        at.y = max(at.y, r)
        if abs(at.x) < r { at.x = 0 }
        // Its two sides meet where it is put.
        if skeleton.mirror { skeleton.middle = at.x == 0 ? nil : SculptMiddle(x: at.x) }
        skeleton.balls = [SculptBall(center: at, radius: r)]
        picked = 0
        return true
    }

    /// The button goes down on `hit`. With `moving` (Command) the ball is
    /// carried rather than grown from.
    public mutating func press(_ hit: Hit, ray: ModelerRay, eye: Eye, moving: Bool = false) {
        before = skeleton
        flipped = hit.flipped
        self.eye = eye
        let ray = flipped ? skeleton.plane.over(ray) : ray
        let facing = flipped ? skeleton.plane.flipped(eye.forward) : eye.forward
        var i = hit.spot.ball
        if case .link(let child) = hit.spot, let made = insert(before: child, along: hit.along) { i = made }
        guard skeleton.balls.indices.contains(i) else { return }
        picked = i
        plane = ModelerPlane(origin: skeleton.balls[i].center, normal: facing)
        from = ray.hit(plane).map(ray.point(at:)) ?? skeleton.balls[i].center
        drag = switch hit.spot {
        case .rim where !moving: .size(i)
        case .ball where !moving: .grow(from: i, made: nil)
        default: .move(i, was: skeleton.balls)
        }
    }

    public mutating func move(_ ray: ModelerRay) {
        guard let drag else { return }
        let ray = flipped ? skeleton.plane.over(ray) : ray
        guard let t = ray.hit(plane) else { return }
        let to = ray.point(at: t)
        let slop = Self.slop * eye.metresPerPoint
        switch drag {
        case .size(let i):
            let r = (to - skeleton.balls[i].center).length
            skeleton.balls[i].radius = max(r, 2 * eye.metresPerPoint)
        case .grow(let parent, let made):
            let center = onTheMiddle(to)
            if let made {
                skeleton.balls[made].center = center
            } else if (to - from).length > slop, skeleton.balls.count < Self.mostBalls {
                var ball = SculptBall(center: center, radius: skeleton.balls[parent].radius * Self.taper, parent: parent)
                if skeleton.mirror, !skeleton.growsBothSides(parent) { ball.alone = true }
                skeleton.balls.append(ball)
                picked = skeleton.balls.count - 1
                self.drag = .grow(from: parent, made: picked)
            }
        case .move(let i, let was):
            let by = onTheMiddle(was[i].center + (to - from)) - was[i].center
            guard (to - from).length > slop || skeleton.balls != was else { return }
            for k in descendants(of: i) { skeleton.balls[k].center = was[k].center + by }
        }
    }

    /// The button comes up. True when the skeleton is not as it was.
    public mutating func release() -> Bool {
        defer { (drag, before) = (nil, nil) }
        return before.map { $0 != skeleton } ?? false
    }

    /// Escape: as it was before the press.
    public mutating func cancel() {
        if let before { skeleton = before }
        (drag, before) = (nil, nil)
        pick(picked)
    }

    /// A ball near the middle goes onto it, where the two sides share it.
    private func onTheMiddle(_ p: Vec3) -> Vec3 {
        skeleton.mirror && abs(skeleton.plane.distance(p)) < Self.middlePull * eye.metresPerPoint ? skeleton.plane.onto(p) : p
    }

    // MARK: Changing

    /// Puts a ball on the link from `child` to its parent; returns its number.
    /// Every ball grows from an earlier one, so it takes the child's place in
    /// the list and the rest move along by one.
    private mutating func insert(before child: Int, along: Double) -> Int? {
        guard skeleton.balls.indices.contains(child), let p = skeleton.balls[child].parent else { return nil }
        let a = skeleton.balls[p], b = skeleton.balls[child]
        var new = SculptBall(center: a.center + (b.center - a.center) * along, radius: a.radius + (b.radius - a.radius) * along, parent: p)
        new.alone = b.alone
        for i in skeleton.balls.indices {
            if let q = skeleton.balls[i].parent, q >= child { skeleton.balls[i].parent = q + 1 }
        }
        skeleton.balls[child].parent = child
        skeleton.balls.insert(new, at: child)
        return child
    }

    /// `ball` and everything that grows from it.
    public func descendants(of ball: Int) -> [Int] {
        var out = [ball], inside: Set<Int> = [ball]
        for (i, b) in skeleton.balls.enumerated() where b.parent.map(inside.contains) == true && inside.insert(i).inserted {
            out.append(i)
        }
        return out
    }

    /// Takes the picked ball away with everything that grows from it. False
    /// with nothing picked, or when nothing would be left.
    public mutating func deletePicked() -> Bool {
        guard let picked else { return false }
        let gone = Set(descendants(of: picked))
        guard gone.count < skeleton.balls.count else { return false }
        let parent = skeleton.balls[picked].parent
        var now: [Int: Int] = [:]
        var left: [SculptBall] = []
        for (i, b) in skeleton.balls.enumerated() where !gone.contains(i) {
            now[i] = left.count
            left.append(b)
        }
        for i in left.indices { left[i].parent = left[i].parent.flatMap { now[$0] } }
        skeleton.balls = left
        self.picked = parent.flatMap { now[$0] }
        return true
    }

    public mutating func setRadius(_ metres: Double) -> Bool {
        guard let picked, metres > 0, metres.isFinite, skeleton.balls[picked].radius != metres else { return false }
        skeleton.balls[picked].radius = metres
        return true
    }

    /// Symmetry on or off, every ball where it was.
    public mutating func setSymmetry(_ on: Bool) {
        let (next, now) = skeleton.symmetric(on)
        picked = picked.map { now[$0] }
        skeleton = next
    }
}
