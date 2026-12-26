import CoreGraphics
import Foundation

// MARK: - Where a 3D model is drawn
//
// A model is not a flat picture in a box. Its frame says how big its front is
// on its own plane and where its middle stands; what a person sees is the
// solid itself, turned about that middle, its near end standing toward them
// and drawn bigger. So its frame is neither the box round it nor the room its
// picture needs: the selection box drawn on the frame sat inside the object,
// and a picture cut to the frame's neighbourhood cut the object's ends off.
//
// Here the model's own outermost points (`SolidOutline`, read from its file
// by the renderer) are carried the way the renderer carries them, turned,
// seen through the camera, stood in the lit room, and everything else asks
// for the answer: the room its picture is drawn with, the selection box and
// its handles, the click, the snap. And back again: the frame whose drawn
// object fills a box a person dragged out (`solidFrame(of:drawnIn:)`).

/// The outermost points of a model at rest, in its file's own space (x right,
/// y up, z toward the viewer), enough of them that a box round them is the
/// box round the model from any side.
public struct SolidOutline: Hashable, Sendable {

    /// Points that move together: a keyed part's, or everything else's.
    public struct Piece: Hashable, Sendable {
        /// The part these belong to, nil for what no key moves.
        public var part: UUID?
        /// In the piece's own space.
        public var points: [Vec3]
        /// What carries the piece's space into the model's; nil for nothing.
        public var carrier: ModelerPartPose?

        public init(part: UUID? = nil, points: [Vec3], carrier: ModelerPartPose? = nil) {
            self.part = part
            self.points = points
            self.carrier = carrier
        }
    }

    public var pieces: [Piece]
    /// The middle and size of the box the renderer centres and fits the
    /// model by, at rest.
    public var middle: Vec3
    public var extent: Vec3
    /// The middle and size of the points themselves at rest: what a real
    /// light's mesh is centred and fitted by.
    public private(set) var bodyMiddle: Vec3
    public private(set) var bodyExtent: Vec3

    public init(pieces: [Piece], middle: Vec3? = nil, extent: Vec3? = nil) {
        self.pieces = pieces
        var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)
        for p in Self.placed(pieces, posed: [:]) {
            lo = Vec3(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y), Swift.min(lo.z, p.z))
            hi = Vec3(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y), Swift.max(hi.z, p.z))
        }
        let found = lo.x.isFinite && hi.x.isFinite
        bodyMiddle = found ? (lo + hi) * 0.5 : .zero
        bodyExtent = found ? hi - lo : .zero
        self.middle = middle ?? bodyMiddle
        self.extent = extent ?? bodyExtent
    }

    /// Every corner of a box `size` big, for a model nothing more is known of.
    public static func box(_ size: Vec3) -> SolidOutline {
        var points: [Vec3] = []
        for x in [-0.5, 0.5] { for y in [-0.5, 0.5] { for z in [-0.5, 0.5] {
            points.append(Vec3(size.x * x, size.y * y, size.z * z))
        } } }
        return SolidOutline(pieces: [Piece(points: points)])
    }

    /// The same model with other points (a keyed shape at a moment), still
    /// centred and fitted as it is at rest.
    public func wearing(_ pieces: [Piece]) -> SolidOutline {
        var other = self
        other.pieces = pieces
        return other
    }

    /// The model's own box at rest, nil for one with nothing drawn.
    public var box: (Vec3, Vec3)? {
        pieces.isEmpty ? nil : (middle - extent * 0.5, middle + extent * 0.5)
    }

    /// The box one part is drawn in, nil for a part the file does not draw
    /// (a hidden one).
    public func box(of part: UUID) -> (Vec3, Vec3)? {
        let mine = SolidOutline(pieces: pieces.filter { $0.part == part })
        return mine.pieces.isEmpty ? nil : mine.box
    }

    /// The points with each keyed part where `posed` has it, in the model's
    /// own space. A part faded out is not drawn, so it is not there.
    public func points(posed: [UUID: ModelerPartPose] = [:]) -> [Vec3] { Self.placed(pieces, posed: posed) }

    private static func placed(_ pieces: [Piece], posed: [UUID: ModelerPartPose]) -> [Vec3] {
        var out: [Vec3] = []
        out.reserveCapacity(pieces.reduce(0) { $0 + $1.points.count })
        for piece in pieces {
            let pose = piece.part.flatMap { posed[$0] }
            if let pose, pose.opacity < 0.01 { continue }
            for point in piece.points {
                var p = pose?.apply(point) ?? point
                if let carrier = piece.carrier { p = carrier.apply(p) }
                out.append(p)
            }
        }
        return out
    }
}

/// The outlines of the models read so far, by the file they were read from.
///
/// A model's file never changes once it has an id (an edit makes a new file),
/// so this is a record of facts the document refers to and cannot hold. The
/// renderer writes a model down the first time it reads it
/// (`ModelRenderer.outline(of:data:)`); one nobody has read yet is treated as
/// its frame, which is all anything could know.
public final class SolidOutlineBook: @unchecked Sendable {
    public static let shared = SolidOutlineBook()

    struct Key: Hashable {
        var asset: UUID
        var shifts: [Int: Int]
    }

    private let lock = NSLock()
    private var kept: [Key: SolidOutline] = [:]
    private var order: [Key] = []
    /// A few hundred models of a few thousand points: a few megabytes.
    static let capacity = 400

    public func keep(_ outline: SolidOutline, for asset: UUID, shifts: [Int: Double]? = nil) {
        let key = Self.key(asset, shifts)
        lock.lock()
        defer { lock.unlock() }
        if kept[key] == nil { order.append(key) }
        kept[key] = outline
        while order.count > Self.capacity { kept[order.removeFirst()] = nil }
    }

    public func outline(of asset: UUID, shifts: [Int: Double]? = nil) -> SolidOutline? {
        let key = Self.key(asset, shifts)
        lock.lock()
        defer { lock.unlock() }
        return kept[key]
    }

    /// A keyed shape to a tenth of a millimetre, as its meshes are kept.
    private static func key(_ asset: UUID, _ shifts: [Int: Double]?) -> Key {
        Key(asset: asset, shifts: (shifts ?? [:]).mapValues { Int(($0 * 10_000).rounded()) })
    }
}

extension ModelContent {
    /// The model's outermost points as it is now, where its file has been read.
    public var outline: SolidOutline? {
        let book = SolidOutlineBook.shared
        if let shifts = modeled?.shownShifts, !shifts.isEmpty,
           let shifted = book.outline(of: asset.id, shifts: shifts) { return shifted }
        return book.outline(of: asset.id)
    }
}

/// A model in its box, turned: its outline's points where the renderer stands
/// them, in the document's space with z toward the viewer.
public struct PosedSolid: Sendable {
    public var points: [Point3D]
    /// How far the nearest of it stands in front of its box's plane.
    public var nearest: Double

    /// `layer`'s model fitted in `box` and turned as it is now. Nil where its
    /// file has not been read, or it has no size.
    public init?(_ layer: Layer, box: CGRect) {
        guard let model = layer.model, let outline = model.outline else { return nil }
        self.init(outline, posed: model.modeled?.shownPoses ?? [:], box: box, pose: layer.modelPose)
    }

    public init?(_ outline: SolidOutline, posed: [UUID: ModelerPartPose] = [:], box: CGRect, pose: ModelPose) {
        guard let fit = Self.fit(outline.extent, in: box) else { return nil }
        let tip = -pose.rotationX * .pi / 180, swing = pose.rotationY * .pi / 180
        let ct = cos(tip), st = sin(tip), cs = cos(swing), ss = sin(swing)
        let mx = Double(box.midX), my = Double(box.midY)
        var near = 0.0
        let raw = outline.points(posed: posed)
        guard !raw.isEmpty else { return nil }
        points = raw.map { point in
            let p = (point - outline.middle) * fit
            let y = p.y * ct - p.z * st
            let z = p.y * st + p.z * ct
            let out = Point3D(x: mx + p.x * cs + z * ss, y: my - y, z: -p.x * ss + z * cs)
            near = max(near, out.z)
            return out
        }
        nearest = near
    }

    /// How many points of the document a metre of a model `extent` big is in
    /// `box`, as the renderer fits it: as big as its front goes in.
    static func fit(_ e: Vec3, in box: CGRect) -> Double? {
        let widest = max(e.x, e.y, e.z)
        guard widest > 0, widest.isFinite, box.width > 0, box.height > 0 else { return nil }
        let fit = min(Double(box.width) / max(e.x, widest * 1e-6), Double(box.height) / max(e.y, widest * 1e-6))
        return fit.isFinite ? fit : nil
    }

    /// Where the points land on the box's plane, seen from `view`, stood back
    /// (`ModelView.clear(of:)`) as the renderer stands it.
    public func onPlane(_ view: ModelView) -> [CGPoint] {
        let view = view.clear(of: nearest)
        return points.compactMap { view.projectOntoPlane($0) }
    }

    /// How much room past `box` on every side the model's picture needs so
    /// that nothing of it is cut off, whatever way it is turned and however
    /// deep it is.
    public func room(past box: CGRect, _ view: ModelView) -> CGFloat {
        guard let bounds = SolidPlacement.bounds(onPlane(view)) else { return 0 }
        let reach = max(box.minX - bounds.minX, bounds.maxX - box.maxX, box.minY - bounds.minY,
                        bounds.maxY - box.maxY, 0)
        return reach.rounded(.up) + Self.roomMargin
    }

    /// Room for the smoothed edge past the outline.
    static let roomMargin: CGFloat = 4
}

extension ModelView {
    /// How much further the eye stands from the model's plane than its
    /// nearest point, at the least.
    static let standoff = 1.6
    /// The same for an eye the model was really seen from (`ModelLens`): it
    /// was in front of all of it, so it only has to stay so.
    static let ownStandoff = 1.05

    /// This view with the eye far enough back that a model reaching `nearest`
    /// points toward it is in front of it, all of it. A deep model scaled up
    /// used to grow through the eye, and what passed it was not drawn. Where
    /// the model is comfortably in front of the eye nothing changes.
    public func clear(of nearest: Double) -> ModelView {
        guard let distance = eyeDistance, nearest.isFinite, distance < nearest * standoff else { return self }
        var view = self
        view.eyeDistance = nearest * standoff
        return view
    }
}

public enum SolidPlacement {
    /// The box round some points, nil for none.
    public static func bounds(_ points: [CGPoint]) -> CGRect? {
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points {
            lo.x = min(lo.x, p.x); lo.y = min(lo.y, p.y)
            hi.x = max(hi.x, p.x); hi.y = max(hi.y, p.y)
        }
        guard lo.x.isFinite, lo.y.isFinite, hi.x.isFinite, hi.y.isFinite else { return nil }
        return CGRect(x: lo.x, y: lo.y, width: hi.x - lo.x, height: hi.y - lo.y)
    }

    /// The outline round some points, as a rubber band would take it.
    public static func hull(_ points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard sorted.count > 2 else { return sorted }
        func half(_ list: [CGPoint]) -> [CGPoint] {
            var out: [CGPoint] = []
            for p in list {
                while out.count >= 2 {
                    let a = out[out.count - 2], b = out[out.count - 1]
                    guard (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) <= 0 else { break }
                    out.removeLast()
                }
                out.append(p)
            }
            return Array(out.dropLast())
        }
        return half(sorted) + half(sorted.reversed())
    }

    /// Whether `point` is inside `hull`, or within `slop` of its edge.
    public static func contains(_ point: CGPoint, in hull: [CGPoint], slop: CGFloat) -> Bool {
        guard hull.count > 2 else { return false }
        var inside = true
        for (i, a) in hull.enumerated() {
            let b = hull[(i + 1) % hull.count]
            if (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x) < 0 { inside = false }
            if Geometry.distance(from: point, toSegmentFrom: a, to: b) <= slop { return true }
        }
        return inside
    }
}

extension PhotonzDocument {

    /// Where the outermost points of the model layer `id` land on the canvas
    /// as it is drawn now: turned, seen through the camera, carried by every
    /// group round it, and, under a real light, where it stands in the lit
    /// room. Nil for any other layer, and for a model whose file has not been
    /// read (`SolidOutlineBook`).
    public func drawnSolidPoints(of id: UUID) -> [CGPoint]? {
        guard let layer = layer(id: id), let outline = layer.model?.outline,
              let origin = parentOrigin(of: id) else { return nil }
        if let lit = litSolidPoints(of: layer, outline: outline) { return lit }
        let stands = layer.frame.offsetBy(dx: origin.x, dy: origin.y)
        guard let solid = PosedSolid(layer, box: stands) else { return nil }
        // Inside a group that draws as one card it is seen through the camera
        // put back where it started, and the card takes the camera's move.
        let seen = isInsideACard(id) ? projection.unmoved : projection
        let view = ModelView(projection: seen, layer: layer, box: stands)
        // Under a sun and sky it is a photograph from its own camera, edge to
        // edge in its frame, however the model stands without one.
        let box = solidPhotoBox(of: layer, at: origin)
        var points = box.map { [$0.origin, CGPoint(x: $0.maxX, y: $0.minY), CGPoint(x: $0.maxX, y: $0.maxY), CGPoint(x: $0.minX, y: $0.maxY)] }
            ?? solid.onPlane(view)
        if let reshape = layer.shownReshape,
           let map = Homography(box: layer.turnBox, to: reshape.corners(of: layer.turnBox)) {
            points = points.compactMap { p in
                map.apply(CGPoint(x: p.x - origin.x, y: p.y - origin.y)).map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }
            }
        }
        if !layer.transform.isIdentity {
            let pivot = CGPoint(x: layer.turnPivot.x + origin.x, y: layer.turnPivot.y + origin.y)
            let flat = layer.transform.affineTransform(around: pivot)
            points = points.map { $0.applying(flat) }
        }
        if let chain = spaceChain(of: id) { return chain.carry(points) }
        let turn = inheritedTurn(of: id)
        return turn.isIdentity ? points : points.map { $0.applying(turn) }
    }

    /// The edges of the photograph a modelled solid shows as under a sun and
    /// sky, or nil when it shows as a model.
    private func solidPhotoBox(of layer: Layer, at origin: CGPoint) -> CGRect? {
        guard hasDaylight, layer.model?.modeled != nil else { return nil }
        return layer.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// The box round the model layer `id` as it is drawn: the box a person
    /// sees, which its selection, its handles and its size speak for.
    public func drawnSolidBox(of id: UUID) -> CGRect? {
        drawnSolidPoints(of: id).flatMap(SolidPlacement.bounds)
    }

    /// Whether a group above `id` draws as one picture.
    func isInsideACard(_ id: UUID) -> Bool {
        var walk = parentID(of: id)
        while let up = walk {
            if let group = layer(id: up), !group.drawsStraightThrough { return true }
            walk = parentID(of: up)
        }
        return false
    }

    /// How big each model in the document is at rest, as a real light's room
    /// wants it (`StageFloors.litRoom(of:sizes:)`), for every one whose file
    /// has been read.
    var readSolidSizes: [UUID: Vec3] {
        var sizes: [UUID: Vec3] = [:]
        for layer in allLayers { if let outline = layer.model?.outline { sizes[layer.id] = outline.bodyExtent } }
        return sizes
    }

    private func litSolidPoints(of layer: Layer, outline: SolidOutline) -> [CGPoint]? {
        guard light?.real != nil else { return nil }
        var shown = self
        if !layer.isVisible { shown.updateLayer(id: layer.id) { $0.isVisible = true } }
        guard let room = StageFloors.litRoom(of: shown, sizes: readSolidSizes),
              let solid = room.scene.solids.first(where: { $0.name == layer.id.uuidString }),
              case let .mesh(_, size) = solid.shape else { return nil }
        let e = outline.bodyExtent
        let k = [e.x > 0 ? size.x / e.x : .infinity, e.y > 0 ? size.y / e.y : .infinity,
                 e.z > 0 ? size.z / e.z : .infinity].min() ?? .infinity
        guard k.isFinite, k > 0 else { return nil }
        let points = outline.points(posed: layer.model?.modeled?.shownPoses ?? [:])
            .compactMap { room.scene.camera.project(solid.toWorld(($0 - outline.bodyMiddle) * k), in: canvasSize) }
        return points.isEmpty ? nil : points
    }

    /// The frame to store (in canvas space) so that the model layer `id` is
    /// drawn filling `target`, the box a person dragged its drawn box out to.
    ///
    /// A model keeps its proportions, so one number and a place decide it:
    /// its size from whichever side of the box changed most, and its place
    /// from the edges that did not move (the opposite corner of a resize) or,
    /// where none held still, the middle. Every point of it goes through the
    /// same turn, camera and room the renderer takes it through, so the edge
    /// a person is not holding stays exactly where it was.
    ///
    /// Nil for anything with no drawn solid box.
    public func solidFrame(of id: UUID, drawnIn target: CGRect) -> CGRect? {
        guard let layer = layer(id: id), let origin = parentOrigin(of: id),
              let start = drawnSolidBox(of: id), start.width > 0.01, start.height > 0.01,
              target.width > 0.01, target.height > 0.01 else { return nil }
        let frame = layer.frame.offsetBy(dx: origin.x, dy: origin.y)
        // Near enough to be the same edge: a target worked out from a box
        // drawn where an earlier answer put it is a hair off.
        let still = 0.05
        func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(Double(a - b)) < still }
        if same(start.minX, target.minX), same(start.maxX, target.maxX),
           same(start.minY, target.minY), same(start.maxY, target.maxY) { return frame }
        // Where on each side the drawn box is held: 0 its near edge, 1 its
        // far one, a half its middle.
        func hold(_ a0: CGFloat, _ a1: CGFloat, _ b0: CGFloat, _ b1: CGFloat) -> CGFloat {
            if same(a0, b0), !same(a1, b1) { return 0 }
            if same(a1, b1), !same(a0, b0) { return 1 }
            return 0.5
        }
        let hx = hold(start.minX, start.maxX, target.minX, target.maxX)
        let hy = hold(start.minY, start.maxY, target.minY, target.maxY)
        let wide = target.width / start.width, high = target.height / start.height
        let byWidth = abs(log(Double(wide))) >= abs(log(Double(high)))
        let grows = !same(start.width, target.width) || !same(start.height, target.height)
        let ratio = grows ? Double(byWidth ? wide : high) : 1
        let goal = CGPoint(x: target.minX + target.width * hx, y: target.minY + target.height * hy)

        func candidate(_ u: [Double]) -> CGRect {
            let s = CGFloat(exp(u[2]))
            let size = CGSize(width: frame.width * s, height: frame.height * s)
            return CGRect(x: frame.midX + CGFloat(u[0]) - size.width / 2, y: frame.midY + CGFloat(u[1]) - size.height / 2,
                          width: size.width, height: size.height)
        }
        var moved = self
        func miss(_ u: [Double]) -> [Double]? {
            let box = candidate(u)
            moved.updateLayer(id: id) { $0.frame = box.offsetBy(dx: -origin.x, dy: -origin.y) }
            guard let drawn = moved.drawnSolidBox(of: id), drawn.width > 0, drawn.height > 0 else { return nil }
            let size = byWidth ? Double(drawn.width / target.width) : Double(drawn.height / target.height)
            return [Double(drawn.minX + drawn.width * hx - goal.x), Double(drawn.minY + drawn.height * hy - goal.y),
                    grows ? log(size) * Double(max(target.width, target.height)) : 0]
        }
        // As a flat picture would be: right to a few points, and the answer
        // for a side the room decides (a model standing on a floor).
        let heldAt = CGPoint(x: start.minX + start.width * hx, y: start.minY + start.height * hy)
        let k = CGFloat(ratio)
        var u = [Double(goal.x - heldAt.x + (frame.midX - heldAt.x) * (k - 1)),
                 Double(goal.y - heldAt.y + (frame.midY - heldAt.y) * (k - 1)), log(ratio)]
        guard var r = miss(u) else { return candidate(u) }
        let count = grows ? 3 : 2
        func off(_ r: [Double]) -> Double { r.map(abs).max() ?? 0 }
        var best = (u: u, off: off(r))
        for _ in 0..<10 where best.off > 0.005 {
            let steps = [0.5, 0.5, 0.01]
            var j = [[Double]](repeating: [Double](repeating: 0, count: count), count: 3)
            for c in 0..<count {
                var nudged = u
                nudged[c] += steps[c]
                guard let there = miss(nudged) else { return candidate(best.u) }
                for row in 0..<3 { j[row][c] = (there[row] - r[row]) / steps[c] }
            }
            // Least squares with a little damping: a side that does not
            // answer (the floor holds it) is left where it is.
            var a = [[Double]](repeating: [Double](repeating: 0, count: count), count: count)
            var b = [Double](repeating: 0, count: count)
            for c in 0..<count {
                for d in 0..<count { a[c][d] = (0..<3).reduce(0) { $0 + j[$1][c] * j[$1][d] } }
                b[c] = -(0..<3).reduce(0) { $0 + j[$1][c] * r[$1] }
            }
            for c in 0..<count { a[c][c] += c == 2 ? 1 : 1e-3 }
            guard let delta = Self.solve(a, b) else { break }
            // All of the step, or as much of it as brings it nearer: where a
            // growing model starts to stand the eye back the way bends.
            var nearer = false
            for share in [1, 0.5, 0.25, 0.1] {
                let next = u.enumerated().map { $0.offset < count ? $0.element + delta[$0.offset] * share : $0.element }
                guard let there = miss(next), off(there) < best.off else { continue }
                u = next
                r = there
                best = (next, off(there))
                nearer = true
                break
            }
            guard nearer else { break }
        }
        return candidate(best.u)
    }
}
