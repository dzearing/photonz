import CoreGraphics
import Foundation

// MARK: - The angle a model is left at
//
// Done puts a model begun in the modelling view on the canvas the way it was
// being looked at, not square on. The modelling view's camera walks round an
// upright model and looks down on it (yaw, then pitch); a layer is tipped
// about its own sideways axis first and swung after, then turned flat. So the
// two angles are not carried across one for one, which would leave the model
// leaning: the whole turn is worked out and read back as the layer's three
// (tip, swing and the flat turn), which reach every angle there is.
//
// What is matched is the model along the line of sight to its middle, on both
// sides: a model off to the side of either picture shows some of its flank to
// an eye in the middle, and that is taken off.

/// A turn as a model layer holds it: degrees of `rotationX`, `rotationY` and
/// the flat turn clockwise.
public struct ModelerSeenAngle: Hashable, Codable, Sendable {
    public var tip = 0.0
    public var swing = 0.0
    public var roll = 0.0

    public init(tip: Double = 0, swing: Double = 0, roll: Double = 0) {
        self.tip = tip
        self.swing = swing
        self.roll = roll
    }

    /// How `layer` is turned now; nil is square on.
    public init(_ layer: Layer?) {
        self.init(tip: layer?.modelPose.rotationX ?? 0, swing: layer?.modelPose.rotationY ?? 0, roll: layer?.flatTurnDegrees ?? 0)
    }

    /// Three directions square to each other: across, up and toward the eye.
    private typealias Axes = (across: Vec3, up: Vec3, back: Vec3)

    /// The turn that shows a model from `camera` with its middle at `middle`,
    /// on a canvas whose eye stands `eye` from the layer's middle (across,
    /// up, toward the viewer); nil with no perspective. Nil where a layer's
    /// turns cannot reach it from there: seen all but square on to its side
    /// from well above or below the canvas's middle.
    public init?(seenFrom camera: ModelerCamera, middle: Vec3, eye: Vec3?) {
        let straight: Axes = (camera.right, camera.up, camera.forward * -1)
        let canvas: Axes = (Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1))
        // A flat view straight at a face has no line of sight to match: the
        // face stays square on.
        let isSquare = camera.parallel && camera.standardView?.parallelByDefault == true
        let sight = camera.parallel ? camera.forward : (middle - camera.eye).normalized
        let view = isSquare || sight.length < 0.5 ? straight : Self.facing(sight, straight)
        var seen = canvas
        if !isSquare, let eye, eye.length > 1e-9 { seen = Self.facing(eye.normalized * -1, canvas) }
        // The flat turn is taken last, after the canvas's eye has looked, so
        // the rest must hold no turn of its own about the line of sight: how
        // far round to take it first, so the model's sideways axis comes out
        // level (`across.y` nought), is one angle with two answers.
        let a = Vec3(view.across.x, view.up.x, view.back.x), c = Vec3(seen.across.y, seen.up.y, seen.back.y)
        let p = c.x * a.x + c.y * a.y, q = c.y * a.x - c.x * a.y, size = hypot(p, q), rest = -c.z * a.z
        var round = 0.0
        if size > 1e-9 {
            guard abs(rest) <= size else { return nil }
            let base = atan2(q, p), open = acos(rest / size)
            func near(_ v: Double) -> Double { atan2(sin(v), cos(v)) }
            round = [near(base + open), near(base - open)].min { abs($0) < abs($1) } ?? 0
        } else if abs(rest) > 1e-6 {
            return nil
        }
        func lands(_ v: Vec3) -> Vec3 {
            let x = v.dot(view.across), y = v.dot(view.up)
            return seen.across * (x * cos(round) - y * sin(round)) + seen.up * (x * sin(round) + y * cos(round))
                + seen.back * v.dot(view.back)
        }
        // Level across, all that is left is the swing and the tip under it.
        let x = lands(Vec3(1, 0, 0)), y = lands(Vec3(0, 1, 0)), z = lands(Vec3(0, 0, 1))
        self.init(tip: -atan2(-z.y, y.y) * 180 / .pi, swing: atan2(-x.z, x.x) * 180 / .pi, roll: round * 180 / .pi)
    }

    /// `axes` turned the short way until they look along `sight`.
    private static func facing(_ sight: Vec3, _ axes: Axes) -> Axes {
        let forward = axes.back * -1, axis = forward.cross(sight), s = axis.length, c = forward.dot(sight)
        guard s > 1e-9 else { return axes }
        let k = axis * (1 / s)
        func turn(_ v: Vec3) -> Vec3 { v * c + k.cross(v) * s + k * (k.dot(v) * (1 - c)) }
        return (turn(axes.across), turn(axes.up), turn(axes.back))
    }

    /// To the tenth of a degree the panel shows, and never minus nothing.
    var tidy: ModelerSeenAngle {
        func round(_ v: Double) -> Double { let r = (v * 10).rounded() / 10; return r == 0 ? 0 : r }
        return ModelerSeenAngle(tip: round(tip), swing: round(swing), roll: round(roll))
    }

    var isSquareOn: Bool { abs(tip) < 0.5 && abs(swing) < 0.5 && abs(roll) < 0.5 }

    /// The model standing upright, seen from as far round as it is now.
    var upright: ModelerSeenAngle {
        // Which way the viewer is, in the model's own space.
        let x = apply(Vec3(1, 0, 0)).z, z = apply(Vec3(0, 0, 1)).z
        return ModelerSeenAngle(swing: hypot(x, z) < 1e-6 ? 0 : -atan2(x, z) * 180 / .pi).tidy
    }

    func isAbout(_ other: ModelerSeenAngle) -> Bool {
        abs(tip - other.tip) < 1e-6 && abs(swing - other.swing) < 1e-6 && abs(roll - other.roll) < 1e-6
    }

    /// Where a step `v` in the model (y up) goes, turned: across, up and
    /// toward the viewer.
    public func apply(_ v: Vec3) -> Vec3 {
        let t = -tip * .pi / 180, s = swing * .pi / 180, r = -roll * .pi / 180
        let y = v.y * cos(t) - v.z * sin(t), z = v.y * sin(t) + v.z * cos(t)
        let x = v.x * cos(s) + z * sin(s)
        return Vec3(x * cos(r) - y * sin(r), x * sin(r) + y * cos(r), -v.x * sin(s) + z * cos(s))
    }
}

extension Layer {

    /// The flat turn a person gave it, in degrees: the one Done stood a model
    /// at is part of how it is seen, upright, and nobody turned it.
    public var chosenFlatTurnDegrees: Double {
        guard let left = model?.leftAt, ModelerSeenAngle(self).isAbout(left) else { return flatTurnDegrees }
        return 0
    }

    /// A modelled solid nobody has turned: not in space, not flat, and by no
    /// key.
    public var takesItsAngleFromTheView: Bool {
        guard model?.modeled != nil, turn3D == nil, transform.isIdentity else { return false }
        return !(motions ?? []).contains { [.rotationX, .rotationY, .rotation].contains($0.property) }
    }
}

extension PhotonzDocument {

    /// Turns the modelled solid `id` to the side `camera` was looking at,
    /// and brings it in whole where it is then bigger than the picture.
    /// `bounds` is the model's box in its own metres. False, and nothing
    /// changed, for one turned already, one seen square on, and one in a
    /// picture of a place, which has a camera of its own.
    @discardableResult
    public mutating func standAsSeen(_ id: UUID, from camera: ModelerCamera, bounds: (Vec3, Vec3)) -> Bool {
        guard let layer = layer(id: id), layer.takesItsAngleFromTheView, !hasDaylight,
              let origin = parentOrigin(of: id) else { return false }
        let outline = layer.model?.outline ?? .box(bounds.1 - bounds.0)
        let view = ModelView(projection: projection.unmoved, depth: 0)
        var frame = layer.frame.offsetBy(dx: origin.x, dy: origin.y)
        var angle = ModelerSeenAngle()
        // Where it stands says how much of its flank shows, and which way it
        // is turned says whether it fits there.
        for _ in 0..<3 {
            if hasLitFloor {
                // Tipped, it would stand on the floor on one corner.
                angle = ModelerSeenAngle(swing: -atan2(sin(camera.yaw), cos(camera.yaw)) * 180 / .pi)
            } else {
                let middle = (bounds.0 + bounds.1) * 0.5
                func seen() -> ModelerSeenAngle? {
                    let eye = view.eyeDistance.map { Vec3(Double(view.eye.x - frame.midX), Double(frame.midY - view.eye.y), $0) }
                    return ModelerSeenAngle(seenFrom: camera, middle: middle, eye: eye)
                }
                // From level with the canvas's eye every side can be shown.
                if let found = seen() {
                    angle = found
                } else {
                    frame.origin.y = view.eye.y - frame.height / 2
                    angle = seen() ?? angle
                }
            }
            angle = angle.tidy
            guard !angle.isSquareOn else { return false }
            let fits = whole(outline, angle, in: frame, view)
            if fits == frame { break }
            frame = fits
        }
        updateLayer(id: id) {
            $0.turn3D = LayerTurn3D(rotationX: angle.tip, rotationY: angle.swing)
            $0.transform.rotation = CGFloat(angle.roll * .pi / 180)
            $0.model?.leftAt = angle
            $0.frame = frame.offsetBy(dx: -origin.x, dy: -origin.y)
        }
        return true
    }

    /// Under a sun and sky a model is a photograph taken from a camera of its
    /// own, so the flat turn Done gave it would only tilt the photograph: it
    /// is taken off while the sky is on, and put back when that goes. A turn
    /// a person has given it since is theirs, and stays.
    mutating func layPlacesFlat(_ flat: Bool) {
        for layer in placeLayers {
            guard let left = layer.model?.leftAt, left.roll != 0 else { continue }
            var turned = left
            if !flat { turned.roll = 0 }
            guard ModelerSeenAngle(layer).isAbout(turned) else { continue }
            updateLayer(id: layer.id) { $0.transform.rotation = flat ? 0 : CGFloat(left.roll * .pi / 180) }
        }
    }

    /// Stands every model still at the angle Done left it at upright, for a
    /// floor just put under it: tipped, it would balance on one corner.
    mutating func standModelsUpright() {
        for layer in allLayers {
            guard let left = layer.model?.leftAt, ModelerSeenAngle(layer).isAbout(left),
                  !(layer.motions ?? []).contains(where: { [.rotationX, .rotationY, .rotation].contains($0.property) }) else { continue }
            let up = left.upright
            guard !up.isAbout(left) else { continue }
            updateLayer(id: layer.id) {
                $0.turn3D?.rotationX = 0
                $0.turn3D?.rotationY = up.swing
                $0.transform.rotation = 0
                $0.model?.leftAt = up
            }
        }
    }

    /// `frame`, or where a model of `outline` turned by `angle` runs off the
    /// picture from there, one in the middle that holds all of it: its own
    /// size if that goes, else four fifths of the picture.
    private func whole(_ outline: SolidOutline, _ angle: ModelerSeenAngle, in frame: CGRect, _ view: ModelView) -> CGRect {
        let picture = CGRect(origin: .zero, size: canvasSize)
        guard picture.width > 0, picture.height > 0 else { return frame }
        var frame = frame
        for go in 0..<12 {
            let pose = ModelPose(rotationX: angle.tip, rotationY: angle.swing)
            guard let solid = PosedSolid(outline, box: frame, pose: pose) else { return frame }
            let flat = CGAffineTransform(translationX: frame.midX, y: frame.midY)
                .rotated(by: CGFloat(angle.roll * .pi / 180)).translatedBy(x: -frame.midX, y: -frame.midY)
            guard let box = SolidPlacement.bounds(solid.onPlane(view).map { $0.applying(flat) }),
                  box.width > 0, box.height > 0, !picture.contains(box) else { return frame }
            var k = min(picture.width / box.width, picture.height / box.height)
            k = k < 1 ? k * 0.8 : go > 6 ? 0.9 : 1
            frame = CGRect(x: picture.midX - (box.midX - frame.midX) * k - frame.width * k / 2,
                           y: picture.midY - (box.midY - frame.midY) * k - frame.height * k / 2,
                           width: frame.width * k, height: frame.height * k)
        }
        return frame
    }
}
