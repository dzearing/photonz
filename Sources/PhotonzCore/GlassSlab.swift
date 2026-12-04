import CoreGraphics
import Foundation

// MARK: - A turned pane's thickness, worked out in space

/// The edges a turned pane shows: the strip between its face and the same
/// face pushed back by its thickness, cut into one flat side per step of its
/// outline, each lit by the scene light at the angle it now stands to it.
///
/// The push back is seen the way a long lens sees it, along the face's own
/// direction, rather than from the eye's place: the strip along an edge is
/// the thickness times how far the face has turned from the camera, grown by
/// the perspective at that corner. That is how a launch film reads a turned
/// window, the edge that came toward you showing its thickness. Seen from
/// the eye's own place a window filling a 45 degree frame shows no side at
/// all until it turns past about 18 degrees, because the eye sits above its
/// lower edge and beside its near one; a product shot is turned less than
/// that and still shows its edge.
///
/// Nothing here is pixels. The renderer asks where the sides land and how
/// lit each is, fills them under the layer's own turned picture, and the
/// picture covers whatever of them the face hides. Seen square on, a pane
/// shows no side at all, so nothing is worked out and nothing is drawn.
public enum GlassSlab {

    /// One side of the pane as the camera sees it: its four corners on the
    /// canvas (front edge first, in the outline's order, then the back edge
    /// the other way), and how the light catches it.
    public struct Side: Hashable, Sendable {
        public var quad: [CGPoint]
        /// How squarely it faces the light, 0 (turned away) to 1 (straight
        /// at it).
        public var diffuse: Double
        /// The glint where it faces halfway between the light and the eye,
        /// 0 to 1.
        public var glint: Double
    }

    /// The whole of what a turned pane adds round its face.
    public struct Shape: Hashable, Sendable {
        /// The sides that face the viewer. A pane's outline is convex, so no
        /// two of them overlap and they may be filled in any order.
        public var sides: [Side]
        /// The face's own outline on the canvas, where the sides meet it.
        public var front: [CGPoint]
        /// The box round everything drawn, on the canvas.
        public var bounds: CGRect
    }

    /// How far a pane must turn before its sides are worked out, as the
    /// cosine of the angle between its face and the camera's axis: about
    /// half a degree. Below it the side is under a hundredth of its
    /// thickness wide, so leaving it out never shows as a pop.
    public static let squareOn: Double = 0.99996

    /// How many flat steps round each rounded corner.
    public static let stepsPerCorner = 8

    /// The outline of `box` with its corners rounded by `radius`, clockwise
    /// on a y-down canvas from the top of the left side.
    public static func outline(of box: CGRect, radius: CGFloat, stepsPerCorner: Int = GlassSlab.stepsPerCorner) -> [CGPoint] {
        let r = max(0, min(radius, min(box.width, box.height) / 2))
        guard r > 0.5 else {
            return [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                    CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
        }
        let steps = max(1, stepsPerCorner)
        // Each corner's middle, and the angle its arc starts at (y down, so
        // a growing angle runs clockwise on screen).
        let corners: [(CGPoint, Double)] = [
            (CGPoint(x: box.minX + r, y: box.minY + r), .pi),
            (CGPoint(x: box.maxX - r, y: box.minY + r), .pi * 1.5),
            (CGPoint(x: box.maxX - r, y: box.maxY - r), 0),
            (CGPoint(x: box.minX + r, y: box.maxY - r), .pi * 0.5),
        ]
        var points: [CGPoint] = []
        for (middle, start) in corners {
            for step in 0...steps {
                let angle = start + Double(step) / Double(steps) * .pi / 2
                points.append(CGPoint(x: Double(middle.x) + cos(angle) * Double(r),
                                      y: Double(middle.y) + sin(angle) * Double(r)))
            }
        }
        return points
    }

    /// The sides of the pane `box` (top-left canvas space, rounded by
    /// `radius`) shows once its picture is turned on screen by `flat` and in
    /// space by `turn`, seen through `projection`, `thickness` points deep,
    /// lit by `light`. Nil where it shows none: no thickness, seen square on,
    /// or any part of it at or behind the eye.
    public static func shape(box: CGRect, radius: CGFloat, thickness: Double,
                             flat: CGAffineTransform = .identity, turn: Affine3D,
                             projection: Projection3D, light: SceneLight) -> Shape? {
        guard thickness > 0.01, thickness.isFinite, box.width > 0, box.height > 0 else { return nil }
        // The face's own direction: a pane square on to the camera shows no side.
        let normal = unit(turn.m.apply(Point3D(x: 0, y: 0, z: 1)))
        guard let normal, normal.z < squareOn else { return nil }

        var outline = outline(of: box, radius: radius).map { $0.applying(flat) }
        // A mirrored flat turn runs the outline the other way round, which
        // would turn every side's outside in.
        if flat.a * flat.d - flat.b * flat.c < 0 { outline.reverse() }

        // The push back, on the canvas, before perspective grows it.
        let push = CGPoint(x: -normal.x * thickness, y: -normal.y * thickness)
        var front: [CGPoint] = []
        var back: [CGPoint] = []
        for point in outline {
            let near = turn.apply(Point3D(point))
            guard let seen = projection.project(near) else { return nil }
            var grown = 1.0
            if projection.hasPerspective {
                let away = projection.eyeDistance - projection.offset.z - near.z
                guard away >= Projection3D.nearest else { return nil }
                grown = projection.eyeDistance / away
            }
            front.append(seen)
            back.append(CGPoint(x: Double(seen.x) + Double(push.x) * grown, y: Double(seen.y) + Double(push.y) * grown))
        }

        let toLight = MaterialEffect.sceneLightDirection(light)
        let lightVector = Point3D(x: toLight.x, y: toLight.y, z: toLight.z)
        // Seen along the camera's axis, as the push back is.
        let view = Point3D(x: 0, y: 0, z: 1)

        var sides: [Side] = []
        let count = outline.count
        for index in 0..<count {
            let next = (index + 1) % count
            let along = CGPoint(x: outline[next].x - outline[index].x, y: outline[next].y - outline[index].y)
            guard hypot(along.x, along.y) > 1e-6 else { continue }
            // Clockwise on a y-down canvas, the outside of a step is its
            // direction turned a quarter counter-clockwise.
            guard let outward = unit(turn.m.apply(Point3D(x: Double(along.y), y: Double(-along.x), z: 0))) else { continue }
            guard dot(outward, view) > 1e-6 else { continue }
            let diffuse = max(0, dot(outward, lightVector))
            let half = unit(Point3D(x: lightVector.x + view.x, y: lightVector.y + view.y, z: lightVector.z + view.z))
            let glint = half.map { pow(max(0, dot(outward, $0)), 24) } ?? 0
            sides.append(Side(quad: [front[index], front[next], back[next], back[index]],
                              diffuse: diffuse, glint: glint))
        }
        guard !sides.isEmpty else { return nil }
        let everything = sides.flatMap(\.quad) + front
        let xs = everything.map(\.x), ys = everything.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        return Shape(sides: sides, front: front,
                     bounds: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }

    /// Where the face's sheen sits, from 0 (the corner nearest the light) to
    /// 1 (the corner furthest from it), across the face along the light's
    /// direction: about a third of the way in on a pane square on, sliding
    /// across it as the pane turns under the light, the way a reflection
    /// moves over a tilted sheet of glass. `local` is the light in the
    /// pane's own frame and `eye` the camera's axis in it (`lightDirection(_:
    /// layerRotationDegrees:turn:)`, z out of the picture).
    public static func sheenCentre(light local: (x: Double, y: Double, z: Double),
                                   eye: (x: Double, y: Double, z: Double),
                                   squareOn: (x: Double, y: Double, z: Double)) -> Double {
        func slant(_ l: (x: Double, y: Double, z: Double), _ v: (x: Double, y: Double, z: Double)) -> Double {
            let h = (x: l.x + v.x, y: l.y + v.y, z: l.z + v.z)
            let length = (h.x * h.x + h.y * h.y + h.z * h.z).squareRoot()
            guard length > 1e-9 else { return 0 }
            let across = (x: squareOn.x, y: squareOn.y)
            let acrossLength = (across.x * across.x + across.y * across.y).squareRoot()
            guard acrossLength > 1e-9 else { return 0 }
            // How far the half-way direction leans toward the light, across the face.
            return (h.x * across.x + h.y * across.y) / (length * acrossLength)
        }
        let resting = slant(squareOn, (0, 0, 1))
        let now = slant(local, eye)
        let centre = 0.32 - (now - resting) * 0.6
        return min(max(centre, 0.08), 0.62)
    }

    // MARK: Vectors

    static func unit(_ p: Point3D) -> Point3D? {
        let length = (p.x * p.x + p.y * p.y + p.z * p.z).squareRoot()
        guard length > 1e-12, length.isFinite else { return nil }
        return Point3D(x: p.x / length, y: p.y / length, z: p.z / length)
    }

    static func dot(_ a: Point3D, _ b: Point3D) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
}
