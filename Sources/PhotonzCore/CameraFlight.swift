import CoreGraphics
import Foundation

// One take: a camera flight through stops (`a-reel-that-flies-one-seamless-path-through-a-3d`).
//
// A launch film's one-take move does not cut from box to box: the camera
// glides, arcs and banks from one highlighted thing to the next, slows to
// show each and speeds between them. A flight is that move as one thing on
// the camera: a list of stops, each a target in the set (a layer's middle and
// its size) seen from a side and a height at a framing (how much of the frame
// it fills), held for a while. Between them the app works the path out: one
// smooth spline through every stop's eye (curved arcs, never a straight
// dolly), travelled at constant speed except where it eases into and out of
// a stop, lifted toward the viewer wherever it would pass through a piece,
// and banked into its turns. A stop with no hold is not one it comes to rest
// at: the path turns no corner there and the camera keeps its speed.
//
// It is read on the same clock as the camera's keys (`SceneCamera.shown`):
// at every moment the flight sets where the camera is (x, y, depth), which
// way it looks (tip, swing) and its roll; the lens (focal length, zoom,
// aperture, focus) stays the camera's own, keyed or not, so a lens change or
// a focus pull rides along the flight.
//
// The camera model is an orbit about a point on the canvas plane (x, y),
// pushed in by depth and turned by tip and swing (`Projection3D`); a flight
// works in eye and target positions in the set and turns each moment back
// into those values, so every renderer that reads the camera (the canvas,
// the export, the lit room) draws it as it draws any camera.

/// One place a flight stops: what it looks at and how it frames it.
public struct CameraStop: Hashable, Codable, Sendable {
    /// When the camera arrives, on the document's clock.
    public var atMS: Int
    /// How long it stays (creeping slowly in) before it leaves.
    public var holdMS: Int
    /// The middle of what it looks at, in document points: x right, y down,
    /// z toward the viewer, in the set as the renderer stands it (a lit room's
    /// pieces already stood off the wall).
    public var x: Double
    public var y: Double
    public var z: Double
    /// The size of what it frames, in points.
    public var width: Double
    public var height: Double
    /// How much of the frame it fills, 0.05 to 1: its width of the frame's
    /// width or its height of the frame's height, whichever is larger.
    public var fill: Double
    /// From which side, in degrees: positive from the right.
    public var swing: Double
    /// From which height, in degrees: positive from above.
    public var tip: Double
    /// The camera's roll here, in degrees: positive turns the picture clockwise.
    public var roll: Double
    /// The layer it looks at, when it was asked for by a layer.
    public var layer: UUID?
    /// What the stop is called, for reading back: the layer's name or "a point".
    public var name: String?

    public static let fills: ClosedRange<Double> = 0.05...1
    public static let angles: ClosedRange<Double> = -80...80

    public init(atMS: Int, holdMS: Int = 0, x: Double, y: Double, z: Double = 0,
                width: Double, height: Double, fill: Double = 0.6, swing: Double = 0, tip: Double = 0,
                roll: Double = 0, layer: UUID? = nil, name: String? = nil) {
        self.atMS = atMS
        self.holdMS = max(0, holdMS)
        self.x = x
        self.y = y
        self.z = z
        self.width = max(1, width)
        self.height = max(1, height)
        self.fill = min(max(fill, Self.fills.lowerBound), Self.fills.upperBound)
        self.swing = min(max(swing, Self.angles.lowerBound), Self.angles.upperBound)
        self.tip = min(max(tip, Self.angles.lowerBound), Self.angles.upperBound)
        self.roll = roll
        self.layer = layer
        self.name = name
    }

    /// When it leaves.
    public var leaveMS: Int { atMS + holdMS }

    /// The middle of what it looks at.
    public var target: Point3D { Point3D(x: x, y: y, z: z) }

    /// Which way the eye is from the target: a unit vector, y down.
    public var back: Point3D {
        let s = swing * .pi / 180, t = tip * .pi / 180
        return Point3D(x: sin(s) * cos(t), y: -sin(t), z: cos(s) * cos(t))
    }
}

/// A camera's flight through its stops: the one-take move.
public struct CameraFlight: Hashable, Codable, Sendable {
    /// In the order they are reached.
    public var stops: [CameraStop]
    /// The most the camera banks into a turn, in degrees; 0 never banks.
    public var bank: Double
    /// How much nearer the camera creeps over a hold, as a share of the way
    /// to the target: a held stop never sits dead still.
    public var creep: Double
    /// How much of each leg is spent speeding up and slowing down, each end,
    /// as a share of the leg: 0.5 eases the whole way, lower cruises longer.
    public var ramp: Double
    /// How far the eye rises away through the middle of a leg, as a share of
    /// the distance between its stops' targets: 0 keeps its distance, so a
    /// long leg is a low skim; 0.15 lifts it the way a flight climbs and
    /// comes back down.
    public var arc: Double
    /// How far each leg's middle is pulled toward the viewer to clear what
    /// stands between its stops, in points: worked out when it is made.
    public var lifts: [Double]
    /// The canvas the stops were placed on.
    public var canvasWidth: Double
    public var canvasHeight: Double
    /// Whether the set is a lit room, whose camera stands at the room's own
    /// eye when the lens has no focal length (`LitStage.camera(seenAs:)`).
    public var lit: Bool

    /// The camera's values a flight sets; the rest stay the camera's own.
    public static let flown: Set<MotionProperty> = [.cameraX, .cameraY, .cameraDepth, .cameraTip, .cameraSwing, .cameraRoll]

    /// What a flight's diamond on the Camera row stands for, in the panel's order.
    public static let rowProperties: [MotionProperty] = [.cameraDepth, .cameraX, .cameraY, .cameraRoll, .cameraTip, .cameraSwing]

    public static let standardBank: Double = 6
    public static let standardCreep: Double = 0.05
    public static let standardRamp: Double = 0.4
    public static let banks: ClosedRange<Double> = 0...30
    public static let creeps: ClosedRange<Double> = 0...0.3
    public static let ramps: ClosedRange<Double> = 0.1...0.5
    public static let standardArc: Double = 0.15
    public static let arcs: ClosedRange<Double> = 0...1

    public init(stops: [CameraStop], bank: Double = CameraFlight.standardBank,
                creep: Double = CameraFlight.standardCreep, ramp: Double = CameraFlight.standardRamp,
                arc: Double = CameraFlight.standardArc,
                lifts: [Double] = [], canvas: CGSize, lit: Bool = false) {
        self.arc = min(max(arc.isFinite ? arc : 0, Self.arcs.lowerBound), Self.arcs.upperBound)
        self.stops = stops.sorted { $0.atMS < $1.atMS }
        self.bank = min(max(bank.isFinite ? bank : 0, Self.banks.lowerBound), Self.banks.upperBound)
        self.creep = min(max(creep.isFinite ? creep : 0, Self.creeps.lowerBound), Self.creeps.upperBound)
        self.ramp = min(max(ramp.isFinite ? ramp : Self.standardRamp, Self.ramps.lowerBound), Self.ramps.upperBound)
        self.lifts = lifts
        canvasWidth = Double(canvas.width)
        canvasHeight = Double(canvas.height)
        self.lit = lit
    }

    /// When it starts moving and when it comes to rest for good.
    public var spanMS: ClosedRange<Int>? {
        guard let first = stops.first, let last = stops.last else { return nil }
        return first.atMS...max(first.atMS, last.leaveMS)
    }

    // MARK: Reading it at a moment

    /// Where the camera is and what it looks at, at one moment.
    public struct Pose: Hashable, Sendable {
        public var eye: Point3D
        public var target: Point3D
        public var roll: Double
    }

    /// `camera` with the flight's place, aim and roll at `ms`; its lens is
    /// left as it is. The camera that comes back carries no flight: it is the
    /// camera at that moment.
    public func applied(to camera: SceneCamera, atMS ms: Int) -> SceneCamera {
        var moved = camera
        moved.flight = nil
        guard !stops.isEmpty, canvasHeight > 0 else { return moved }
        if !(moved.perspective > 1e-3) { moved.perspective = SceneCamera.defaultPerspective }
        let geometry = Geometry(camera: moved, flight: self)
        let pose = pose(atMS: ms, geometry: geometry)
        geometry.write(pose, into: &moved, canvasWidth: canvasWidth, canvasHeight: canvasHeight)
        return moved
    }

    /// The pose at `ms` for the camera's lens as it is now.
    public func pose(atMS ms: Int, camera: SceneCamera) -> Pose {
        var lens = camera
        if !(lens.perspective > 1e-3) { lens.perspective = SceneCamera.defaultPerspective }
        return pose(atMS: ms, geometry: Geometry(camera: lens, flight: self))
    }

    /// What a lens makes of the flight's distances.
    struct Geometry {
        /// The document's eye: where the canvas fills the angle of view.
        let eye: Double
        /// How far the eye really stands per point of the document's eye: 1
        /// but for a lit room seen without a focal length.
        let scale: Double
        let zoom: Double

        init(camera: SceneCamera, flight: CameraFlight) {
            let angle = min(max(camera.perspective, 1e-3), SceneCamera.widestPerspective) * .pi / 180
            eye = flight.canvasHeight / 2 / tan(angle / 2)
            if flight.lit, camera.lens == nil {
                let room = flight.canvasHeight / 2 / tan(LitStage.fieldOfView * .pi / 360)
                scale = room / eye
            } else {
                scale = 1
            }
            zoom = camera.zoom.isFinite ? max(camera.zoom, SceneCamera.narrowestZoom) / 100 : 1
        }

        /// How far from its target the eye stands to frame `stop`.
        func distance(for stop: CameraStop, canvasWidth: Double, canvasHeight: Double) -> Double {
            let share = max(stop.width / max(canvasWidth, 1), stop.height / max(canvasHeight, 1))
            return eye * scale * zoom * share / stop.fill
        }

        /// The camera's values for a pose.
        func write(_ pose: Pose, into camera: inout SceneCamera, canvasWidth: Double, canvasHeight: Double) {
            var back = (pose.eye - pose.target)
            let length = back.length
            guard length > 1e-9, length.isFinite else { return }
            back = back / length
            // The camera stays in front of the canvas: it looks at a point on
            // the canvas plane from the viewer's side.
            if back.z < 0.08 {
                back.z = 0.08
                back = back / back.length
            }
            let tip = asin(min(max(-back.y, -1), 1)) * 180 / .pi
            let swing = atan2(back.x, back.z) * 180 / .pi
            // The point on the canvas plane the line of sight goes through.
            let along = -pose.target.z / back.z
            let look = pose.target + back * along
            let away = (pose.eye - look).dot(back)
            camera.x = look.x - canvasWidth / 2
            camera.y = look.y - canvasHeight / 2
            camera.depth = eye - away / scale
            camera.tip = tip
            camera.swing = swing
            camera.roll = pose.roll
        }
    }

    /// The distances each stop is framed from, as the eye arrives and as it
    /// leaves (nearer by the creep).
    struct Path {
        var arrive: [Double]
        var leave: [Double]
    }

    func path(_ geometry: Geometry) -> Path {
        var arrive: [Double] = [], leave: [Double] = []
        for stop in stops {
            let d = geometry.distance(for: stop, canvasWidth: canvasWidth, canvasHeight: canvasHeight)
            arrive.append(d)
            leave.append(d * (1 - (stop.holdMS > 0 ? creep : 0)))
        }
        return Path(arrive: arrive, leave: leave)
    }

    /// One leg as a curve in its own parameter, 0 at the stop it leaves and
    /// 1 at the one it reaches, and a table to travel it at an even speed.
    struct Leg {
        let points: [(eye: Point3D, target: Point3D)]
        let lengths: [Double]

        init(sample: (Double) -> (eye: Point3D, target: Point3D), samples: Int = 96) {
            var points: [(eye: Point3D, target: Point3D)] = []
            var lengths: [Double] = [0]
            for i in 0...samples {
                let p = sample(Double(i) / Double(samples))
                if let last = points.last {
                    // Travel is the eye's distance and the target's together,
                    // so a turn in place is still travelled at an even speed.
                    let step = (p.eye - last.eye).length + (p.target - last.target).length
                    lengths.append((lengths.last ?? 0) + step)
                }
                points.append(p)
            }
            self.points = points
            self.lengths = lengths
        }

        /// The point `share` of the way along it by travel.
        func at(share: Double) -> (eye: Point3D, target: Point3D) {
            guard let total = lengths.last, total > 1e-9, points.count > 1 else {
                return points.first ?? (Point3D(x: 0, y: 0, z: 0), Point3D(x: 0, y: 0, z: 0))
            }
            let want = min(max(share, 0), 1) * total
            var low = 0, high = lengths.count - 1
            while high - low > 1 {
                let mid = (low + high) / 2
                if lengths[mid] < want { low = mid } else { high = mid }
            }
            let span = lengths[high] - lengths[low]
            let f = span > 1e-12 ? (want - lengths[low]) / span : 0
            let a = points[low], b = points[high]
            return (a.eye + (b.eye - a.eye) * f, a.target + (b.target - a.target) * f)
        }
    }

    /// The eased share of a leg travelled at `u` of its time: still at both
    /// ends, speeding up over `ramp` of it, cruising, slowing over `ramp`.
    /// The speed rises and falls on a half sine, so it never steps. A leg
    /// flown through an end sets off or arrives at a speed (`setsOff`,
    /// `lands`, in legs per leg's time) and cruises at what is left.
    public static func travelled(_ u: Double, ramp: Double, setsOff: Double = 0, lands: Double = 0) -> Double {
        let u = min(max(u, 0), 1)
        let r = min(max(ramp, 0.01), 0.5)
        let top = (1 - r * (setsOff + lands) / 2) / (1 - r)
        /// How far it goes in the first `x` of a ramp from `slow` to `top`.
        func ramped(_ x: Double, from slow: Double) -> Double {
            r * (slow * x + (top - slow) * (x / 2 - sin(.pi * x) / (2 * .pi)))
        }
        if u < r { return ramped(u / r, from: setsOff) }
        if u > 1 - r { return 1 - ramped((1 - u) / r, from: lands) }
        return ramped(1, from: setsOff) + top * (u - r)
    }

    /// Whether the camera flies through stop `k` rather than resting there:
    /// one between two others, with no hold.
    func passes(_ k: Int) -> Bool {
        k > 0 && k + 1 < stops.count && stops[k].holdMS == 0
    }

    /// How fast leg `k` sets off and lands, in legs per leg's time: nought at
    /// an end it rests at. A stop flown through is passed at the pace of the
    /// slower of its two legs, so neither has to dip below it.
    func speeds(_ k: Int, _ legs: LegBook) -> (setsOff: Double, lands: Double) {
        guard passes(k) || passes(k + 1) else { return (0, 0) }
        func time(_ j: Int) -> Double { Double(max(1, stops[j + 1].atMS - stops[j].leaveMS)) }
        /// The pace leg `j` would cruise at, from rest only where it rests.
        func cruise(_ j: Int) -> Double {
            let rests = (passes(j) ? 0 : 1) + (passes(j + 1) ? 0 : 1)
            return (legs.leg(j).lengths.last ?? 0) / time(j) / (1 - ramp * Double(rests) / 2)
        }
        guard let length = legs.leg(k).lengths.last, length > 1e-9 else { return (0, 0) }
        let share = time(k) / length
        return (passes(k) ? min(cruise(k - 1), cruise(k)) * share : 0,
                passes(k + 1) ? min(cruise(k), cruise(k + 1)) * share : 0)
    }

    /// The legs of one flight seen through one lens, each worked out the
    /// first time it is asked for: a moment near a stop flown through reads
    /// the legs either side of it as well.
    final class LegBook {
        let flight: CameraFlight
        let path: Path
        private var made: [Int: Leg] = [:]

        init(_ flight: CameraFlight, _ geometry: Geometry) {
            self.flight = flight
            path = flight.path(geometry)
        }

        func leg(_ k: Int) -> Leg {
            if let known = made[k] { return known }
            let leg = flight.leg(k, path)
            made[k] = leg
            return leg
        }
    }

    /// Leg `k`, from stop `k` to the next.
    func leg(_ k: Int, _ path: Path) -> Leg {
        let targets = stops.map(\.target)
        let a = stops[k], b = stops[k + 1]
        let from = a.back, to = b.back
        let d0 = max(path.leave[k], 1e-6), d1 = max(path.arrive[k + 1], 1e-6)
        let span = (b.target - a.target).length
        let lift = k < lifts.count ? lifts[k] : 0
        let rise = arc * span
        if passes(k) || passes(k + 1) { return flownThrough(k, path, rise: rise, lift: lift) }
        return Leg { s in
            // What it looks at glides on a curve through every stop's
            // target; the eye swings round it from the way it saw the last
            // stop to the way it sees the next, stands off it at a distance
            // that changes evenly by ratio, and rises away through the
            // middle of the leg (more on a longer leg), so the move is a
            // flight in an arc, not a dolly on a rail.
            let target = Self.catmullRom(targets, span: k, t: s)
            let back = Self.slerp(from, to, s)
            let bump = sin(.pi * s)
            let distance = exp(log(d0) + (log(d1) - log(d0)) * s) + rise * bump
            let eye = target + back * distance + Point3D(x: 0, y: 0, z: lift * bump)
            return (eye, target)
        }
    }

    /// Leg `k` where the camera flies through one of its ends: what it looks
    /// at, the way it looks and how far off it stands each run on one curve
    /// through the stops either side, all with the same spacing, so the eye's
    /// path turns no corner at the stop. The rise and the lift start and end
    /// level there for the same reason.
    private func flownThrough(_ k: Int, _ path: Path, rise: Double, lift: Double) -> Leg {
        /// The eye's place at a stop, read off as it leaves or arrives.
        func eye(_ j: Int, leaving: Bool) -> Point3D {
            stops[j].target + stops[j].back * max(leaving ? path.leave[j] : path.arrive[j], 1e-6)
        }
        /// The spacing of leg `j`: the root of how far it goes, as a
        /// centripetal spline spaces its knots.
        func gap(_ j: Int) -> Double {
            let moved = (eye(j + 1, leaving: false) - eye(j, leaving: true)).length
                + (stops[j + 1].target - stops[j].target).length
            return max(sqrt(moved), 1e-3)
        }
        let here = gap(k)
        /// The slope at stop `j` per whole of this leg, of a value that is
        /// `at(j)` there; straight along this leg at an end it rests at.
        func slope(_ j: Int, _ at: (Int) -> Point3D) -> Point3D {
            guard passes(j) else { return at(k + 1) - at(k) }
            let before = gap(j - 1), after = gap(j)
            let one = (at(j) - at(j - 1)) / before, two = (at(j + 1) - at(j)) / after
            return (one * after + two * before) * (here / (before + after))
        }
        func run(_ at: (Int) -> Point3D) -> (Double) -> Point3D {
            let a = at(k), b = at(k + 1), m0 = slope(k, at), m1 = slope(k + 1, at)
            return { t in
                let t2 = t * t, t3 = t2 * t
                return a * (2 * t3 - 3 * t2 + 1) + m0 * (t3 - 2 * t2 + t) + b * (3 * t2 - 2 * t3) + m1 * (t3 - t2)
            }
        }
        let target = run { self.stops[$0].target }
        let back = run { self.stops[$0].back }
        let off = run { j in
            Point3D(x: log(max(j <= k ? path.leave[j] : path.arrive[j], 1e-6)), y: 0, z: 0)
        }
        let levelStart = passes(k), levelEnd = passes(k + 1)
        return Leg { s in
            let up = sin(.pi * s)
            let bump = (s < 0.5 ? levelStart : levelEnd) ? up * up : up
            let way = back(s)
            let at = target(s)
            let unit = way.length > 1e-9 ? way / way.length : stops[k].back
            let eye = at + unit * (exp(off(s).x) + rise * bump) + Point3D(x: 0, y: 0, z: lift * bump)
            return (eye, at)
        }
    }

    /// The unit direction `t` of the way from `a` to `b` round the arc
    /// between them.
    static func slerp(_ a: Point3D, _ b: Point3D, _ t: Double) -> Point3D {
        let cosine = min(max(a.dot(b), -1), 1)
        let angle = acos(cosine)
        guard angle > 1e-6 else { return a }
        let sa = sin((1 - t) * angle) / sin(angle), sb = sin(t * angle) / sin(angle)
        return a * sa + b * sb
    }

    /// A centripetal Catmull-Rom spline through `knots`, on the span from
    /// knot `i` to the next, at `t` (0 to 1). An end is mirrored, so the
    /// curve leaves its first knot and lands on its last along its chord.
    static func catmullRom(_ knots: [Point3D], span i: Int, t: Double) -> Point3D {
        guard knots.count > 1 else { return knots.first ?? Point3D(x: 0, y: 0, z: 0) }
        let p1 = knots[i], p2 = knots[min(i + 1, knots.count - 1)]
        let p0 = i > 0 ? knots[i - 1] : p1 + (p1 - p2)
        let p3 = i + 2 < knots.count ? knots[i + 2] : p2 + (p2 - p1)
        guard (p2 - p1).length > 1e-6 else { return p1 }
        func knot(_ ti: Double, _ x: Point3D, _ y: Point3D) -> Double { ti + max(sqrt((y - x).length), 1e-4) }
        let t0 = 0.0
        let t1 = knot(t0, p0, p1), t2 = knot(t1, p1, p2), t3 = knot(t2, p2, p3)
        let tt = t1 + (t2 - t1) * t
        func lerp(_ x: Point3D, _ y: Point3D, _ ta: Double, _ tb: Double) -> Point3D {
            let span = tb - ta
            guard abs(span) > 1e-12 else { return x }
            return x * ((tb - tt) / span) + y * ((tt - ta) / span)
        }
        let a1 = lerp(p0, p1, t0, t1), a2 = lerp(p1, p2, t1, t2), a3 = lerp(p2, p3, t2, t3)
        let b1 = lerp(a1, a2, t0, t2), b2 = lerp(a2, a3, t1, t3)
        return lerp(b1, b2, t1, t2)
    }

    func pose(atMS ms: Int, geometry: Geometry) -> Pose {
        pose(atMS: ms, legs: LegBook(self, geometry))
    }

    func pose(atMS ms: Int, legs: LegBook) -> Pose {
        let path = legs.path
        guard let first = stops.first, let last = stops.last else {
            return Pose(eye: Point3D(x: 0, y: 0, z: 0), target: Point3D(x: 0, y: 0, z: 0), roll: 0)
        }
        func hold(_ index: Int, _ ms: Int) -> Pose {
            let stop = stops[index]
            let share = stop.holdMS > 0 ? Double(ms - stop.atMS) / Double(stop.holdMS) : 1
            let f = Self.travelled(min(max(share, 0), 1), ramp: 0.5)
            let distance = path.arrive[index] + (path.leave[index] - path.arrive[index]) * f
            return Pose(eye: stop.target + stop.back * distance, target: stop.target, roll: stop.roll)
        }
        if ms <= first.atMS { return hold(0, first.atMS) }
        if ms >= last.leaveMS { return hold(stops.count - 1, last.leaveMS) }
        for index in stops.indices where ms >= stops[index].atMS && ms <= stops[index].leaveMS && !passes(index) {
            return hold(index, ms)
        }
        guard let leg = stops.indices.dropLast().first(where: { ms >= stops[$0].leaveMS && ms <= stops[$0 + 1].atMS })
        else { return hold(stops.count - 1, ms) }
        let roll = bankedRoll(leg: leg, atMS: ms, legs: legs)
        let place = place(leg: leg, atMS: ms, curve: legs.leg(leg), speeds: speeds(leg, legs))
        return Pose(eye: place.eye, target: place.target, roll: roll)
    }

    /// Where the eye and target are on leg `leg` at `ms`.
    func place(leg: Int, atMS ms: Int, curve: Leg,
               speeds: (setsOff: Double, lands: Double) = (0, 0)) -> (eye: Point3D, target: Point3D) {
        let from = stops[leg].leaveMS, to = stops[leg + 1].atMS
        let u = to > from ? Double(ms - from) / Double(to - from) : 1
        return curve.at(share: Self.travelled(u, ramp: ramp, setsOff: speeds.setsOff, lands: speeds.lands))
    }

    /// The roll on a leg: the stops' own rolls eased across it, and a bank
    /// into the turn the eye is making, read over a short window so it
    /// swells and settles rather than stepping where the path's curve does.
    func bankedRoll(leg: Int, atMS ms: Int, legs: LegBook) -> Double {
        let from = stops[leg].leaveMS, to = stops[leg + 1].atMS
        let u = to > from ? Double(ms - from) / Double(to - from) : 1
        let base: Double
        if passes(leg) || passes(leg + 1) {
            // Through a stop it passes, the roll keeps turning: the slope
            // from the stop before to the stop after, by time.
            func slope(_ k: Int) -> Double {
                guard passes(k) else { return 0 }
                let time = Double(max(1, stops[k + 1].atMS - stops[k - 1].leaveMS))
                return (stops[k + 1].roll - stops[k - 1].roll) / time * Double(to - from)
            }
            base = LayerMotion.hermite(stops[leg].roll, stops[leg + 1].roll, slope(leg), slope(leg + 1), min(max(u, 0), 1))
        } else {
            base = stops[leg].roll + (stops[leg + 1].roll - stops[leg].roll) * Self.travelled(u, ramp: 0.5)
        }
        guard bank > 0 else { return base }
        func eye(_ t: Int) -> Point3D {
            var k = leg
            if t < from, passes(leg) { k -= 1 }
            if t > to, passes(leg + 1) { k += 1 }
            let t = min(max(t, stops[k].leaveMS), stops[k + 1].atMS)
            return place(leg: k, atMS: t, curve: legs.leg(k), speeds: speeds(k, legs)).eye
        }
        let h = 33
        var lateral = 0.0
        let window = [-120, -60, 0, 60, 120]
        for offset in window {
            let t = ms + offset
            let a = eye(t - h), b = eye(t), c = eye(t + h)
            let seconds = Double(h) / 1000
            let accel = (a + c - b * 2) / (seconds * seconds)
            let velocity = (c - a) / (2 * seconds)
            // Sideways is across the way the eye is heading, level.
            let level = Point3D(x: velocity.x, y: 0, z: velocity.z)
            guard level.length > 1e-6 else { continue }
            let heading = level / level.length
            let side = Point3D(x: heading.z, y: 0, z: -heading.x)
            lateral += accel.dot(side)
        }
        lateral /= Double(window.count)
        let g = 2 * canvasHeight
        let banked = bank * tanh(lateral / max(g, 1))
        // Banked into the turn: the picture turns against it.
        return base - banked
    }

    /// This flight with every length multiplied by `scale`, for a document
    /// stated in a bigger unit. Angles and shares have no size.
    public func magnified(by scale: Double) -> CameraFlight {
        var moved = self
        moved.stops = stops.map {
            var stop = $0
            stop.x *= scale
            stop.y *= scale
            stop.z *= scale
            stop.width *= scale
            stop.height *= scale
            return stop
        }
        moved.lifts = lifts.map { $0 * scale }
        moved.canvasWidth *= scale
        moved.canvasHeight *= scale
        return moved
    }

    // MARK: Measuring it

    /// The eye at every frame from the first stop to the last, at `fps`.
    public func eyes(fps: Double = 30, camera: SceneCamera = .default) -> [Point3D] {
        guard let span = spanMS, fps > 0 else { return [] }
        var lens = camera
        if !(lens.perspective > 1e-3) { lens.perspective = SceneCamera.defaultPerspective }
        let geometry = Geometry(camera: lens, flight: self)
        let step = 1000 / fps
        let count = Int(Double(span.upperBound - span.lowerBound) / step)
        let legs = LegBook(self, geometry)
        return (0...max(0, count)).map {
            pose(atMS: span.lowerBound + Int((Double($0) * step).rounded()), legs: legs).eye
        }
    }

    /// How rough the flight is: the largest change in the eye's velocity
    /// from one frame to the next, as a share of its fastest frame. A cut is
    /// 1 or more; a flight that only eases stays well under a fifth.
    public func roughness(fps: Double = 30, camera: SceneCamera = .default) -> Double {
        let eyes = eyes(fps: fps, camera: camera)
        guard eyes.count > 2 else { return 0 }
        let steps = zip(eyes.dropFirst(), eyes).map { $0 - $1 }
        let fastest = steps.map(\.length).max() ?? 0
        guard fastest > 1e-9 else { return 0 }
        let change = zip(steps.dropFirst(), steps).map { ($0 - $1).length }.max() ?? 0
        return change / fastest
    }

    /// How far the eye travels in all, in points.
    public func travel(fps: Double = 30, camera: SceneCamera = .default) -> Double {
        let eyes = eyes(fps: fps, camera: camera)
        return zip(eyes.dropFirst(), eyes).map { ($0 - $1).length }.reduce(0, +)
    }

    /// How far the eye travels toward and away from the wall in all, in
    /// points: the depth a flight moves through, as opposed to sliding along.
    public func depthTravel(fps: Double = 30, camera: SceneCamera = .default) -> Double {
        let eyes = eyes(fps: fps, camera: camera)
        return zip(eyes.dropFirst(), eyes).map { abs($0.z - $1.z) }.reduce(0, +)
    }

    /// How far the camera turns in all, in degrees: the angle between where
    /// it looks on one frame and the next, added up.
    public func turn(fps: Double = 30, camera: SceneCamera = .default) -> Double {
        guard let span = spanMS, fps > 0 else { return 0 }
        var lens = camera
        if !(lens.perspective > 1e-3) { lens.perspective = SceneCamera.defaultPerspective }
        let geometry = Geometry(camera: lens, flight: self)
        let step = 1000 / fps
        let count = Int(Double(span.upperBound - span.lowerBound) / step)
        let legs = LegBook(self, geometry)
        let looks: [Point3D] = (0...max(0, count)).compactMap {
            let pose = pose(atMS: span.lowerBound + Int((Double($0) * step).rounded()), legs: legs)
            let look = pose.target - pose.eye
            return look.length > 1e-9 ? look / look.length : nil
        }
        return zip(looks.dropFirst(), looks).map { pair in
            acos(min(max(pair.0.dot(pair.1), -1), 1)) * 180 / .pi
        }.reduce(0, +)
    }
}

// MARK: - Vector arithmetic the flight uses

extension Point3D {
    static func + (a: Point3D, b: Point3D) -> Point3D { Point3D(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    static func - (a: Point3D, b: Point3D) -> Point3D { Point3D(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    static func * (a: Point3D, s: Double) -> Point3D { Point3D(x: a.x * s, y: a.y * s, z: a.z * s) }
    static func / (a: Point3D, s: Double) -> Point3D { Point3D(x: a.x / s, y: a.y / s, z: a.z / s) }
    var length: Double { sqrt(x * x + y * y + z * z) }
    func dot(_ o: Point3D) -> Double { x * o.x + y * o.y + z * o.z }
}
