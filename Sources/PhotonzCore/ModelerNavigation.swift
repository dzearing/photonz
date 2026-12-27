import CoreGraphics
import Foundation

// MARK: - Moving around the modelling view
//
// How a person turns, slides and zooms the modelling view, kept pure so it is
// tested here: orbiting about the point under the pointer (else the pick, else
// the model) so the model never swings out of view, centring on a point, the
// Zoom tool's drag, the view cube's faces, edges and corners and the camera
// each one asks for, and the one-time card that names the gestures until a
// person has used them. SketchUp's keys and mouse, Shapr3D's calm: the cube is
// the only permanent control, everything else is a gesture or a key.

extension ModelerCamera {

    /// Turns by a drag of `dx`, `dy` points as `orbit(by:_:)` does, about
    /// `pivot` rather than the target: the pivot stays where it is on screen,
    /// so the thing under the pointer when the drag began never swings away.
    /// A pivot behind the eye turns about the target instead.
    public mutating func orbit(by dx: Double, _ dy: Double, about pivot: Vec3?) {
        guard let pivot, (pivot - eye).dot(forward) > 1e-6 else {
            orbit(by: dx, dy)
            return
        }
        // Where the target sits from the pivot, in the camera's own terms:
        // a turn of the camera about the pivot keeps those terms.
        let offset = target - pivot
        let r = offset.dot(right), u = offset.dot(up), f = offset.dot(forward)
        orbit(by: dx, dy)
        target = pivot + right * r + up * u + forward * f
    }

    /// The Zoom tool's drag: up (a negative `dy`, top-left origin) moves in,
    /// down moves out, toward `point`, about 1.6 times per hundred points.
    public mutating func zoomDrag(by dy: Double, toward point: CGPoint?, in size: CGSize) {
        zoom(by: exp(dy * Self.zoomDragRate), toward: point, in: size)
    }

    /// How fast the Zoom tool's drag and Option with two fingers zoom, per point.
    public static let zoomDragRate = 0.005

    /// Looking the same way at `point`, as near to it as the view was to its
    /// target: Option double click, or a double click with the middle button.
    public func centred(on point: Vec3) -> ModelerCamera {
        var camera = self
        let depth = (point - eye).dot(forward)
        camera.target = point
        camera.distance = parallel ? distance : depth > Self.nearest ? min(depth, Self.furthest) : distance
        return camera
    }
}

extension ModelerSession {

    /// What an orbit starting at `ray` turns about: the point of the model
    /// under the pointer, else the middle of what is picked, else the middle
    /// of the model; nil (the camera's target) with no model at all. With no
    /// ray (the view cube's drag) the pick's middle, else the model's.
    /// `sculpt` finds where the ray meets a sculpt, for a view that knows
    /// sooner than reading every triangle of it.
    public func orbitPivot(along ray: ModelerRay?, sculpt: ((ModelerRay) -> SculptHit?)? = nil) -> Vec3? {
        if let ray, let point = modelPoint(along: ray, sculpt: sculpt) { return point }
        if let (lo, hi) = pickedBounds() { return (lo + hi) * 0.5 }
        if let (lo, hi) = body.framingBounds() { return (lo + hi) * 0.5 }
        return nil
    }

    /// Where a double click to centre lands: the model under the pointer,
    /// else the ground.
    public func centrePoint(along ray: ModelerRay, sculpt: ((ModelerRay) -> SculptHit?)? = nil) -> Vec3? {
        modelPoint(along: ray, sculpt: sculpt) ?? picker.surface(along: ray)?.point
    }

    /// The nearest point of the model under `ray`, a face's or a sculpt's.
    private func modelPoint(along ray: ModelerRay, sculpt: ((ModelerRay) -> SculptHit?)?) -> Vec3? {
        let hard = picker.surface(along: ray).flatMap { $0.face == nil ? nil : $0.point }
        guard let soft = sculpt.map({ $0(ray) }) ?? body.sculpt(along: ray)?.hit else { return hard }
        return hard.map { ($0 - ray.origin).length < soft.distance } == true ? hard : soft.point
    }
}

// MARK: The view cube

/// The small cube in each viewport's top right corner: it turns with the
/// camera, a click on a face looks straight at it, on an edge or a corner
/// from between, and a drag orbits. Its coordinates are the model's (x
/// across, y up, z toward the front), each side from -1 to 1.
public enum ModelerViewCube {

    /// A face, an edge or a corner: which way it points, each part -1, 0 or 1
    /// (a face has one part set, an edge two, a corner three).
    public struct Spot: Hashable, Sendable {
        public var x: Int, y: Int, z: Int

        public init(_ x: Int, _ y: Int, _ z: Int) {
            self.x = x
            self.y = y
            self.z = z
        }

        public var direction: Vec3 { Vec3(Double(x), Double(y), Double(z)) }

        /// How many parts are set: 1 a face, 2 an edge, 3 a corner.
        public var order: Int { [x, y, z].filter { $0 != 0 }.count }

        /// The standard view a face is, nil for an edge or a corner.
        public var standardView: ModelerStandardView? {
            switch (x, y, z) {
            case (0, 0, 1): .front
            case (0, 0, -1): .back
            case (1, 0, 0): .right
            case (-1, 0, 0): .left
            case (0, 1, 0): .top
            case (0, -1, 0): .bottom
            default: nil
            }
        }

        /// Its name as a tooltip or a walk says it: "Front", "Top Front
        /// Right".
        public var name: String {
            let parts = [y == 1 ? "Top" : y == -1 ? "Bottom" : nil,
                         z == 1 ? "Front" : z == -1 ? "Back" : nil,
                         x == 1 ? "Right" : x == -1 ? "Left" : nil]
            return parts.compactMap { $0 }.joined(separator: " ")
        }

        /// All twenty six: six faces, twelve edges, eight corners.
        public static let all: [Spot] = {
            var spots: [Spot] = []
            for x in -1...1 { for y in -1...1 { for z in -1...1 where (x, y, z) != (0, 0, 0) {
                spots.append(Spot(x, y, z))
            } } }
            return spots
        }()
    }

    /// One face of the cube as the camera sees it.
    public struct Face: Sendable {
        /// The face's own spot (one part set).
        public var spot: Spot
        /// The face's label: Front, Back, Right, Left, Top, Bottom.
        public var label: String
        /// Maps the face's own square (-1...1 across and up, as seen from
        /// outside it, up the right way) to the picture, in points from the
        /// cube's middle, y down.
        public var transform: CGAffineTransform
        /// How square on it is seen, 0 edge on to 1 facing the camera.
        public var facing: Double
    }

    /// The share of a face from its edge that clicks as the edge or the
    /// corner rather than the face.
    public static let rim = 0.3

    /// The faces, with each one's way across and up as seen from outside.
    static let sides: [(spot: Spot, across: Vec3, up: Vec3, label: String)] = [
        (Spot(0, 0, 1), Vec3(1, 0, 0), Vec3(0, 1, 0), "Front"),
        (Spot(1, 0, 0), Vec3(0, 0, -1), Vec3(0, 1, 0), "Right"),
        (Spot(0, 0, -1), Vec3(-1, 0, 0), Vec3(0, 1, 0), "Back"),
        (Spot(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 1, 0), "Left"),
        (Spot(0, 1, 0), Vec3(1, 0, 0), Vec3(0, 0, -1), "Top"),
        (Spot(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1), "Bottom"),
    ]

    /// Where a point of the cube shows, in points from the cube's middle (y
    /// down), drawn flat at `scale` points per unit, turned as `camera` is.
    public static func project(_ p: Vec3, camera: ModelerCamera, scale: Double) -> CGPoint {
        CGPoint(x: p.dot(camera.right) * scale, y: -p.dot(camera.up) * scale)
    }

    /// The faces the camera sees, furthest first, so the nearest is drawn
    /// last.
    public static func faces(camera: ModelerCamera, scale: Double) -> [Face] {
        let toEye = camera.forward * -1
        return sides.compactMap { side -> Face? in
            let facing = side.spot.direction.dot(toEye)
            guard facing > 1e-3 else { return nil }
            let centre = project(side.spot.direction, camera: camera, scale: scale)
            let a = project(side.across, camera: camera, scale: scale)
            let b = project(side.up * -1, camera: camera, scale: scale)
            // (u, v) in the face's square, v down as a picture's is: u along
            // across, v against up.
            let t = CGAffineTransform(a: a.x, b: a.y, c: b.x, d: b.y, tx: centre.x, ty: centre.y)
            return Face(spot: side.spot, label: side.label, transform: t, facing: facing)
        }
        .sorted { $0.facing < $1.facing }
    }

    /// The face, edge or corner under `point` (points from the cube's
    /// middle, y down); nil off the cube.
    public static func spot(at point: CGPoint, camera: ModelerCamera, scale: Double) -> Spot? {
        guard scale > 0 else { return nil }
        // A flat view: every ray runs along the camera's forward, from the
        // plane through the cube's middle.
        let origin = camera.right * (Double(point.x) / scale) + camera.up * (-Double(point.y) / scale)
            - camera.forward * 10
        let d = camera.forward
        var best: (t: Double, hit: Vec3, axis: Int)?
        for axis in 0..<3 {
            let dc = part(d, axis)
            guard abs(dc) > 1e-9 else { continue }
            // The face on that axis the ray reaches from outside.
            let side: Double = dc > 0 ? -1 : 1
            let t = (side - part(origin, axis)) / dc
            let hit = origin + d * t
            let inside = (0..<3).allSatisfy { $0 == axis || abs(part(hit, $0)) <= 1 + 1e-9 }
            if inside, t < (best?.t ?? .infinity) { best = (t, hit, axis) }
        }
        guard let best else { return nil }
        func sign(_ i: Int) -> Int {
            let c = part(best.hit, i)
            if i == best.axis { return c > 0 ? 1 : -1 }
            return abs(c) > 1 - 2 * rim ? (c > 0 ? 1 : -1) : 0
        }
        return Spot(sign(0), sign(1), sign(2))
    }

    /// A way on to a side the cube does not show: seen straight on it is a flat
    /// square, with no other side to click, so a small arrow stands by each
    /// edge of it.
    public struct Turn: Hashable, Sendable {
        public var spot: Spot
        /// Its middle, points from the cube's middle (y down), and which way it
        /// points.
        public var at: CGPoint
        public var way: CGVector
    }

    /// The four arrows round a cube seen straight on, in a box `half` as wide;
    /// none when it is turned, where the sides themselves can be clicked.
    public static func turns(camera: ModelerCamera, scale: Double, half: Double) -> [Turn] {
        let toEye = camera.forward * -1
        guard half > scale, max(abs(toEye.x), abs(toEye.y), abs(toEye.z)) > 0.995 else { return [] }
        let far = (scale + half) / 2
        return [(camera.right, 1.0, 0.0), (camera.right * -1, -1, 0), (camera.up, 0, -1), (camera.up * -1, 0, 1)].map { way, x, y in
            Turn(spot: Spot(Int(way.x.rounded()), Int(way.y.rounded()), Int(way.z.rounded())), at: CGPoint(x: x * far, y: y * far), way: CGVector(dx: x, dy: y))
        }
    }

    /// The arrow under `point`.
    public static func turn(at point: CGPoint, camera: ModelerCamera, scale: Double, half: Double) -> Turn? {
        turns(camera: camera, scale: scale, half: half).first { abs($0.at.x - point.x) <= 9 && abs($0.at.y - point.y) <= 9 }
    }

    /// One part of `v`: 0 x, 1 y, 2 z.
    private static func part(_ v: Vec3, _ axis: Int) -> Double {
        axis == 0 ? v.x : axis == 1 ? v.y : v.z
    }

    /// The tiles of the face `face` that belong to `spot` (each face is cut
    /// three by three: a middle, four edge strips, four corners), as squares
    /// in the face's own -1...1 terms, so a highlight lights every face it
    /// shows on.
    public static func tiles(of spot: Spot, on face: Spot) -> [CGRect] {
        guard let side = sides.first(where: { $0.spot == face }) else { return [] }
        let inner = 1 - 2 * rim
        var tiles: [CGRect] = []
        for i in -1...1 {
            for j in -1...1 {
                // i across, j up on the face; its spot is the face's own plus
                // the strip it lies on.
                let d = side.spot.direction + side.across * Double(i) + side.up * Double(j)
                let s = Spot(Int(d.x.rounded()), Int(d.y.rounded()), Int(d.z.rounded()))
                guard s == spot else { continue }
                let x0 = i == -1 ? -1 : i == 0 ? -inner : inner
                let x1 = i == -1 ? -inner : i == 0 ? inner : 1
                // v runs down the picture, against up.
                let v0 = j == 1 ? -1 : j == 0 ? -inner : inner
                let v1 = j == 1 ? -inner : j == 0 ? inner : 1
                tiles.append(CGRect(x: x0, y: v0, width: x1 - x0, height: v1 - v0))
            }
        }
        return tiles
    }

    /// The camera a click on `spot` moves to, from `camera`: a face is its
    /// standard view (flat, as the header picks it), an edge or a corner
    /// looks from between its faces in perspective. Same target, same
    /// distance.
    public static func camera(for spot: Spot, from camera: ModelerCamera) -> ModelerCamera {
        if let standard = spot.standardView { return camera.looking(from: standard) }
        var next = camera
        let d = spot.direction.normalized
        let level = (d.x * d.x + d.z * d.z).squareRoot()
        next.yaw = level < 1e-9 ? camera.yaw : atan2(d.x, d.z)
        next.pitch = min(max(atan2(d.y, level), -ModelerCamera.pitchLimit), ModelerCamera.pitchLimit)
        next.parallel = false
        return next
    }
}

// MARK: Naming the gestures, once

/// The ways to move the view a person is taught.
public enum ModelerMove: String, CaseIterable, Codable, Sendable, Hashable {
    case orbit, pan, zoom
}

/// What moves the view: two fingers on a trackpad, or a mouse.
public enum ModelerPointerKind: String, CaseIterable, Codable, Sendable, Hashable {
    case trackpad, mouse

    public var title: String { self == .trackpad ? "Trackpad" : "Mouse" }
}

/// The one-time card naming orbit, pan and zoom, and the reminder the tool
/// bar's tips end with until each has been used once. Kept with the app's
/// settings, not the document: it is about the person, not the model.
public struct ModelerNavigationHint: Hashable, Codable, Sendable {
    /// The moves this person has made at least once.
    public var used: Set<ModelerMove> = []
    /// The card was closed, or a move was made: it never opens by itself
    /// again (Help ▸ Modelling Controls still shows it).
    public var dismissed = false
    /// The device the card and the reminder speak of: the last one used.
    public var pointer: ModelerPointerKind = .trackpad

    public init(used: Set<ModelerMove> = [], dismissed: Bool = false, pointer: ModelerPointerKind = .trackpad) {
        self.used = used
        self.dismissed = dismissed
        self.pointer = pointer
    }

    /// The card shows by itself the first time the view opens, until it is
    /// closed or a move is made.
    public var showsCard: Bool { !dismissed }

    /// A move was made with `pointer`: the card goes, and the reminder
    /// forgets that move.
    public mutating func moved(_ move: ModelerMove, with pointer: ModelerPointerKind? = nil) {
        used.insert(move)
        dismissed = true
        if let pointer { self.pointer = pointer }
    }

    /// The tool bar's tips end with this until every move has been made; nil
    /// after.
    public var reminder: String? {
        guard used.count < ModelerMove.allCases.count else { return nil }
        return Self.reminder(for: pointer)
    }

    public static func reminder(for pointer: ModelerPointerKind) -> String {
        switch pointer {
        case .trackpad: "Two fingers orbit, \u{21E7} pans, pinch zooms"
        case .mouse: "Middle drag orbits, \u{21E7} pans, wheel zooms"
        }
    }

    /// The card's rows: what, and how, for `pointer`; with `everything` the
    /// keys and the rest too (Help ▸ Modelling Controls).
    public static func rows(for pointer: ModelerPointerKind, everything: Bool) -> [(label: String, how: String)] {
        var rows: [(String, String)]
        switch pointer {
        case .trackpad:
            rows = [("Orbit", "Two fingers"), ("Pan", "\u{21E7} two fingers"), ("Zoom", "Pinch")]
        case .mouse:
            rows = [("Orbit", "Middle drag"), ("Pan", "\u{21E7} middle drag"), ("Zoom", "Wheel")]
        }
        guard everything else { return rows }
        rows = [("Orbit", (pointer == .trackpad ? "Two fingers" : "Middle drag") + " or O"),
                ("Pan", (pointer == .trackpad ? "\u{21E7} two fingers" : "\u{21E7} middle drag") + " or H"),
                ("Zoom", (pointer == .trackpad ? "Pinch, \u{2325} two fingers" : "Wheel") + " or Z"),
                ("Orbit with any tool", "\u{2303} drag"),
                ("Centre on a point", pointer == .trackpad ? "\u{2325} double click" : "Middle double click"),
                ("Frame all", "\u{21E7}Z or \u{2318}0"),
                ("A view", "Click the cube"),
                ("Brush size, strength", SculptBrushDrag.keys),
                ("Brush size", "[ and ]")]
        return rows
    }
}
