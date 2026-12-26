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
// An angle alone is not the picture: seen from nearer, the same box leans in
// more and shows less of its side. So the model keeps the eye it was seen
// from as well (`ModelLens`), and the canvas draws it through that: the same
// sides in the same proportions, wherever it is slid to and however big it is
// made. In a room with a real light one camera takes the whole picture; there
// only the angle is kept, matched along the line of sight to its middle.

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
    typealias Axes = (across: Vec3, up: Vec3, back: Vec3)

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

    /// The turn that shows a model along `axes`: its flat turn, then its
    /// swing, then its tip read back out of the three directions.
    init(_ axes: Axes) {
        let swing = asin(min(max(-axes.back.x, -1), 1))
        // Seen dead on from one side the tip and the flat turn are one turn.
        let isEdge = hypot(axes.across.x, axes.up.x) < 1e-9
        var turn = (tip: isEdge ? atan2(-axes.up.z, axes.up.y) : atan2(axes.back.y, axes.back.z), swing: swing,
                    roll: isEdge ? 0 : atan2(axes.up.x, axes.across.x))
        // Two sets of three make every turn: the one nearer upright, so a
        // model seen from behind is swung round, not stood on its head.
        if abs(turn.roll) > .pi / 2 {
            func near(_ v: Double) -> Double { atan2(sin(v), cos(v)) }
            turn = (near(turn.tip + .pi), near(.pi - turn.swing), near(turn.roll + .pi))
        }
        self.init(tip: -turn.tip * 180 / .pi, swing: turn.swing * 180 / .pi, roll: -turn.roll * 180 / .pi)
    }

    /// `axes` turned the short way until they look along `sight`.
    static func facing(_ sight: Vec3, _ axes: Axes) -> Axes {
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

/// Where a model on the canvas is seen from: the eye the modelling view had
/// on it when Done was pressed, held to the model rather than to the canvas.
public struct ModelLens: Hashable, Codable, Sendable {
    /// The eye from the model's middle, in the model's own metres: across,
    /// up, and toward the viewer, before the layer's flat turn.
    public var eye: Vec3
    /// Seen flat: what is far is drawn as big as what is near.
    public var parallel: Bool
    /// The modelling view's camera itself, to open there again.
    public var camera: ModelerCamera

    /// How far from the middle of the view a corner may be and count as in
    /// sight, in halves of the view's height: views are wider than high, and
    /// a corner just past the edge is no reason to look from elsewhere.
    static let inSight = (across: 1.5, up: 1.1)
    /// One partly out of sight, or stepped into, has no picture of the whole
    /// of it to keep: it is looked at straight on, from as far off as holds
    /// all of it within this of the line of sight, as a tangent.
    static let steppedBack = 0.6

    /// The angle and the eye that show the whole of a model, `bounds` big,
    /// as `camera` does.
    static func seen(from camera: ModelerCamera, bounds: (Vec3, Vec3)) -> (angle: ModelerSeenAngle, lens: ModelLens) {
        let middle = (bounds.0 + bounds.1) * 0.5
        let corners = [bounds.0.x, bounds.1.x].flatMap { x in
            [bounds.0.y, bounds.1.y].flatMap { y in [bounds.0.z, bounds.1.z].map { Vec3(x, y, $0) - middle } }
        }
        var axes: ModelerSeenAngle.Axes = (camera.right, camera.up, camera.forward * -1)
        let away = camera.eye - middle
        var eye = Vec3(away.dot(axes.across), away.dot(axes.up), away.dot(axes.back))
        if camera.parallel {
            eye = Vec3(0, 0, max(camera.distance, ModelerCamera.nearest))
        } else {
            let high = tan(camera.fieldOfView * .pi / 360)
            let isWhole = corners.allSatisfy { corner in
                let depth = eye.z - corner.dot(axes.back)
                return depth > 1e-6 && abs(corner.dot(axes.across) - eye.x) <= high * inSight.across * depth
                    && abs(corner.dot(axes.up) - eye.y) <= high * inSight.up * depth
            }
            if !isWhole {
                // Straight at its middle, from outside it.
                if away.length > (bounds.1 - bounds.0).length / 2 { axes = ModelerSeenAngle.facing(away.normalized * -1, axes) }
                eye = Vec3(0, 0, corners.reduce(away.length) { far, corner in
                    max(far, corner.dot(axes.back) + hypot(corner.dot(axes.across), corner.dot(axes.up)) / steppedBack)
                })
            }
        }
        let angle = ModelerSeenAngle(axes).tidy
        // The flat turn is taken last, so the eye stands where that brings it
        // back to where it was.
        let r = angle.roll * .pi / 180
        func tidy(_ v: Double) -> Double { let t = (v * 10_000).rounded() / 10_000; return t == 0 ? 0 : t }
        let local = Vec3(tidy(eye.x * cos(r) - eye.y * sin(r)), tidy(eye.x * sin(r) + eye.y * cos(r)), tidy(eye.z))
        return (angle, ModelLens(eye: local, parallel: camera.parallel, camera: camera))
    }

    /// The same eye straight in front of the model, for one stood upright.
    var straight: ModelLens {
        var lens = self
        lens.eye = Vec3(0, 0, max(eye.length, ModelerCamera.nearest))
        return lens
    }
}

extension ModelView {

    /// Where `layer`'s model is seen from in `box`: through its own lens
    /// (`ModelLens`) if Done gave it one, else from the document's camera.
    ///
    /// A camera that slides, pushes in or changes its angle of view moves
    /// the model's own eye by the same share of its distance, so a model
    /// still turns past it; left alone it sees exactly what was left.
    public init(projection: Projection3D, layer: Layer, box: CGRect) {
        self.init(projection: projection, depth: layer.turn3D?.depth ?? 0)
        guard let model = layer.model, let lens = model.seenThrough, let extent = model.outline?.extent else { return }
        self.look(through: lens, extent: extent, box: box, projection: projection)
    }

    mutating func look(through lens: ModelLens, extent: Vec3, box: CGRect, projection: Projection3D) {
        guard let fit = PosedSolid.fit(extent, in: box) else { return }
        if lens.parallel {
            eyeDistance = nil
            return
        }
        guard let away = eyeDistance, projection.centre.y > 0 else { return }
        let rest = Double(projection.centre.y) / tan(SceneCamera.default.perspective * .pi / 360)
        let share = lens.eye.z * fit / rest
        eye = CGPoint(x: Double(box.midX) + lens.eye.x * fit + projection.offset.x * share,
                      y: Double(box.midY) - lens.eye.y * fit + projection.offset.y * share)
        eyeDistance = max(away * share, Projection3D.nearest)
        standoff = Self.ownStandoff
    }
}

extension Layer {

    /// The flat turn a person gave it, in degrees: the one Done stood a model
    /// at is part of how it is seen, upright, and nobody turned it.
    public var chosenFlatTurnDegrees: Double {
        guard let left = model?.leftAt, ModelerSeenAngle(self).isAbout(left) else { return flatTurnDegrees }
        return 0
    }

    /// A modelled solid whose angle nobody has chosen: one just begun in the
    /// modelling view (`isNew`) and turned neither by hand nor by a key, or
    /// one still at the angle Done last left it at.
    public func takesItsAngleFromTheView(isNew: Bool) -> Bool {
        guard let model, model.modeled != nil,
              !(motions ?? []).contains(where: { [.rotationX, .rotationY, .rotation].contains($0.property) }) else { return false }
        if let left = model.leftAt { return ModelerSeenAngle(self).isAbout(left) }
        return isNew && turn3D == nil && transform.isIdentity
    }
}

extension PhotonzDocument {

    /// Shows the modelled solid `id` as `camera` was looking at it, and
    /// brings it in whole where it is then bigger than the picture. `bounds`
    /// is the model's box in its own metres, `isNew` whether it was begun in
    /// the modelling view now closing. False, and nothing changed, for one
    /// already seen so, one at an angle somebody chose, and one in a picture
    /// of a place, which has a camera of its own.
    @discardableResult
    public mutating func standAsSeen(_ id: UUID, from camera: ModelerCamera, bounds: (Vec3, Vec3), isNew: Bool = true) -> Bool {
        guard let layer = layer(id: id), layer.takesItsAngleFromTheView(isNew: isNew), !hasDaylight,
              let origin = parentOrigin(of: id) else { return false }
        let outline = layer.model?.outline ?? .box(bounds.1 - bounds.0)
        var frame = layer.frame.offsetBy(dx: origin.x, dy: origin.y)
        var (angle, lens) = ModelLens.seen(from: camera, bounds: bounds)
        // One somebody has slid partly off the picture stays where it is.
        let picture = CGRect(origin: .zero, size: canvasSize)
        let staysPut = layer.model?.leftAt != nil && drawnSolidBox(of: id).map { !picture.contains($0) } ?? false
        if light?.real == nil {
            if !staysPut { frame = whole(outline, angle, lens, in: frame) }
        } else {
            // One camera takes the whole picture. Where the model stands in
            // it says how much of its flank shows, and which way it is turned
            // says whether it fits there.
            let view = ModelView(projection: projection.unmoved, depth: 0), middle = (bounds.0 + bounds.1) * 0.5
            for _ in 0..<3 {
                if hasLitFloor {
                    // Tipped, it would stand on the floor on one corner.
                    angle = ModelerSeenAngle(swing: -atan2(sin(camera.yaw), cos(camera.yaw)) * 180 / .pi)
                    lens = lens.straight
                } else {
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
                let fits = staysPut ? frame : whole(outline, angle, nil, in: frame)
                if fits == frame { break }
                frame = fits
            }
        }
        guard layer.model?.leftAt != angle || layer.model?.seenThrough != lens
                || frame != layer.frame.offsetBy(dx: origin.x, dy: origin.y) else { return false }
        updateLayer(id: id) {
            if !angle.isSquareOn || $0.turn3D != nil {
                var turn = $0.turn3D ?? LayerTurn3D()
                turn.rotationX = angle.tip
                turn.rotationY = angle.swing
                $0.turn3D = turn
                $0.transform.rotation = CGFloat(angle.roll * .pi / 180)
            } else {
                angle = ModelerSeenAngle()
            }
            $0.model?.leftAt = angle
            $0.model?.seenThrough = lens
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
            guard let left = layer.model?.leftAt, let lens = layer.model.map(\.seenThrough), ModelerSeenAngle(layer).isAbout(left),
                  !(layer.motions ?? []).contains(where: { [.rotationX, .rotationY, .rotation].contains($0.property) }) else { continue }
            let up = left.upright
            guard !up.isAbout(left) else { continue }
            updateLayer(id: layer.id) {
                $0.turn3D?.rotationX = 0
                $0.turn3D?.rotationY = up.swing
                $0.transform.rotation = 0
                $0.model?.leftAt = up
                $0.model?.seenThrough = lens?.straight
            }
        }
    }

    /// `frame`, or where a model of `outline` turned by `angle` runs off the
    /// picture from there, the nearest place that holds all of it: its own
    /// size if that goes, else four fifths of the picture.
    private func whole(_ outline: SolidOutline, _ angle: ModelerSeenAngle, _ lens: ModelLens?, in frame: CGRect) -> CGRect {
        let picture = CGRect(origin: .zero, size: canvasSize)
        guard picture.width > 0, picture.height > 0 else { return frame }
        let projection = projection.unmoved
        var frame = frame
        for go in 0..<12 {
            let pose = ModelPose(rotationX: angle.tip, rotationY: angle.swing)
            guard let solid = PosedSolid(outline, box: frame, pose: pose) else { return frame }
            var view = ModelView(projection: projection, depth: 0)
            if let lens { view.look(through: lens, extent: outline.extent, box: frame, projection: projection) }
            let flat = CGAffineTransform(translationX: frame.midX, y: frame.midY)
                .rotated(by: CGFloat(angle.roll * .pi / 180)).translatedBy(x: -frame.midX, y: -frame.midY)
            guard let box = SolidPlacement.bounds(solid.onPlane(view).map { $0.applying(flat) }),
                  box.width > 0, box.height > 0, !picture.insetBy(dx: -0.01, dy: -0.01).contains(box) else { return frame }
            var k = min(picture.width / box.width, picture.height / box.height)
            k = k < 1 ? k * 0.8 : go > 6 ? 0.9 : 1
            // Sized about its own middle, then slid in no further than it must.
            let size = CGSize(width: box.width * k, height: box.height * k)
            let x = min(max(box.midX - size.width / 2, 0), picture.width - size.width)
            let y = min(max(box.midY - size.height / 2, 0), picture.height - size.height)
            frame = CGRect(x: x + size.width / 2 - (box.midX - frame.midX) * k - frame.width * k / 2,
                           y: y + size.height / 2 - (box.midY - frame.midY) * k - frame.height * k / 2,
                           width: frame.width * k, height: frame.height * k)
        }
        return frame
    }
}
