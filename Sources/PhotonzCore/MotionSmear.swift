import CoreGraphics
import Foundation

// Motion blur on what moves fast (`MotionBlurEffect`, task
// `motion-blur-on-titles-that-move-fast`).
//
// A frame of film is not an instant: the shutter is open for part of it, and
// anything moving while it is open is smeared along the way it went. Here that
// is worked out where everything else about a moment is, in the drawn copy of
// the document (`drawn(atTimeMS:)`), and handed to the renderer as a plain
// list: for each part that moved far enough, where it was at evenly spaced
// moments across the shutter, stated relative to where it is drawn. The
// renderer averages the part's own finished picture over those places
// (`MotionSmearFilter`), so a slide smears along its line, a scale-from
// smears outwards about its middle and a turn smears round its pivot, all by
// the one rule. Nothing is baked: the list is only ever on the frame drawn.
//
// The shutter is centred on the frame, so the smear sits on the part rather
// than trailing behind it, and a part that holds still across the whole
// shutter is handed nothing at all: a held frame is pixel for pixel the frame
// it is without motion blur.

/// Where a part was across the shutter, relative to where it is drawn.
public struct MotionSmear: Codable, Sendable {
    /// One per moment, evenly spaced across the shutter from when it opened to
    /// when it closed: each maps a point of the part as it is drawn now to
    /// where that point was at that moment, in canvas points, top-left origin.
    public var samples: [CGAffineTransform]
    /// The farthest any corner of the part travelled while the shutter was
    /// open, along the way it went, in canvas points.
    public var span: CGFloat

    public init(samples: [CGAffineTransform], span: CGFloat) {
        self.samples = samples
        self.span = span
    }

    /// How far a part must travel while the shutter is open before it is
    /// smeared at all, in canvas points. Under it the smear is less than a
    /// pixel and drawing it would only cost time.
    public static let threshold: CGFloat = 1

    /// How many places a smear of `span` points is drawn at: enough that the
    /// copies sit no more than about a point and a half apart, from a short
    /// list, so the renderer only ever builds a handful of shapes of picture.
    public static func sampleCount(forSpan span: CGFloat) -> Int {
        for count in [8, 16, 32] where span / CGFloat(count - 1) <= 1.5 { return count }
        return 64
    }

    /// The same smear, measured in a unit `scale` times smaller: the turns
    /// and growths are the same, the distances are `scale` times as long.
    public func magnified(by scale: CGFloat) -> MotionSmear {
        guard scale > 0, scale != 1, scale.isFinite else { return self }
        return MotionSmear(samples: samples.map {
            CGAffineTransform(a: $0.a, b: $0.b, c: $0.c, d: $0.d, tx: $0.tx * scale, ty: $0.ty * scale)
        }, span: span * scale)
    }
}

extension MotionSmear: Hashable {
    public static func == (lhs: MotionSmear, rhs: MotionSmear) -> Bool {
        lhs.span == rhs.span && lhs.samples.count == rhs.samples.count
            && zip(lhs.samples, rhs.samples).allSatisfy { $0 == $1 }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(span)
        for sample in samples {
            for value in [sample.a, sample.b, sample.c, sample.d, sample.tx, sample.ty] { hasher.combine(value) }
        }
    }
}

// MARK: - Which parts, and how long the shutter is open over them

extension Layer {

    /// Whether this layer or anything inside it asks for a motion blur that
    /// smears, which is what decides whether a frame pays for working any out.
    var carriesMotionBlur: Bool {
        if style.motionBlur?.smears == true { return true }
        guard let group else { return false }
        return group.children.contains { $0.carriesMotionBlur }
    }

    /// How long the shutter is open over this layer, given what holds it: its
    /// own Motion Blur, on or off, where it has one, and otherwise its
    /// container's. Nil where nothing smears it.
    func shutterMS(inheriting inherited: Double?) -> Double? {
        guard let own = style.motionBlur else { return inherited }
        return own.smears ? own.shutterMS : nil
    }

    /// Whether the renderer draws this group's contents straight onto what is
    /// under it rather than into a picture of its own (`DocumentRenderer`'s
    /// compositeLayers asks the same question). A smear is worked out per
    /// picture the renderer makes, so the two have to agree.
    var drawsThrough: Bool {
        guard let group else { return false }
        return !group.isFrame && !clipsToBounds && style.isPlain && transform.isIdentity
    }
}

extension PhotonzDocument {

    /// Whether anything in the document asks for motion blur.
    var hasMotionBlur: Bool { treeFacts.motionBlur }

    /// `shown`, the document's top-level layers as drawn at `moment`, with
    /// every part that moved far enough while the shutter was open told where
    /// it went (`Layer.motionSmear`), and every revealing text under a motion
    /// blur told how long the shutter is open (`TextContent.revealShutterMS`).
    ///
    /// Each top-level layer that asks for it is read again at every whole
    /// millisecond the widest shutter over it covers, by the same motion path
    /// that drew it, and the places in between are read off those in a
    /// straight line: a 180 degree shutter is under seventeen milliseconds,
    /// and keys are read on whole ones.
    func withMotionSmears(_ shown: [Layer], atMS moment: Int, cycleMS cycle: Int) -> [Layer] {
        // A camera moving fast smears everything it sees, by its own shutter
        // (`SceneCamera.shutterAngle`), read at the same whole milliseconds.
        // Under a real light the frame is traced whole, so the camera's smear
        // is the frame's (`frameSmear`), never baked into a piece's picture.
        let camera = light?.real == nil ? cameraSmear(atMS: moment, cycleMS: cycle) : nil
        return shown.map { drawn in
            guard drawn.isVisible, let authored = layer(id: drawn.id) else { return drawn }
            let own = authored.carriesMotionBlur ? authored.widestShutterMS(inheriting: nil) : 0
            let widest = max(own, camera?.shutterMS ?? 0)
            guard widest > 0 else { return drawn }
            let from = Int((Double(moment) - widest / 2).rounded(.down))
            let to = Int((Double(moment) + widest / 2).rounded(.up))
            // Only a layer that asks for a blur of its own is read again at
            // every millisecond; under the camera alone it holds still.
            let reads = own > 0
                ? (from...to).map { authored.movedTree(atDocumentTimeMS: $0, documentCycleMS: cycle) }
                : (from...to).map { _ in drawn }
            let clock = SmearClock(fromMS: from, moment: moment)
            let projections = camera.map { smear in
                (from...to).map { smear.projection(atMS: $0) }
            }
            return drawn.smeared(reads: reads, origins: reads.map { _ in .zero },
                                 clock: clock, inherited: camera?.shutterMS, projection: projection,
                                 projections: projections)
        }
    }

    /// How the camera is read across a shutter: its shutter, and where it
    /// is at each whole millisecond the shutter covers.
    struct CameraSmear {
        let shutterMS: Double
        let fromMS: Int
        /// One per whole millisecond from `fromMS`, seen from the moment
        /// drawn: a camera that JUMPS inside the shutter (the middle of a
        /// whip, a hold key) has made a cut, and nothing smears across a cut,
        /// so the far side of the jump reads as the camera just before it.
        let projections: [Projection3D]

        init(shutterMS: Double, camera: SceneCamera, canvas: CGSize, cycleMS: Int, moment: Int) {
            self.shutterMS = shutterMS
            let from = Int((Double(moment) - shutterMS / 2).rounded(.down))
            let to = Int((Double(moment) + shutterMS / 2).rounded(.up))
            fromMS = from
            var seen = (from...to).map {
                Projection3D(camera: camera.shown(atMS: $0, cycleMS: cycleMS), canvas: canvas)
            }
            let now = moment - from
            if seen.indices.contains(now) {
                for index in stride(from: now + 1, to: seen.count, by: 1)
                where Self.jumps(from: seen[index - 1], to: seen[index], canvas: canvas) {
                    for rest in index..<seen.count { seen[rest] = seen[index - 1] }
                    break
                }
                for index in stride(from: now - 1, through: 0, by: -1)
                where Self.jumps(from: seen[index + 1], to: seen[index], canvas: canvas) {
                    for rest in 0...index { seen[rest] = seen[index + 1] }
                    break
                }
            }
            projections = seen
        }

        /// The camera at `ms`, held at the shutter's ends outside it.
        func projection(atMS ms: Int) -> Projection3D {
            projections[min(max(ms - fromMS, 0), projections.count - 1)]
        }

        /// Whether the camera moved further in one millisecond than any move
        /// a person could mean: a tenth of the frame.
        static func jumps(from a: Projection3D, to b: Projection3D, canvas: CGSize) -> Bool {
            abs(a.offset.x - b.offset.x) > Double(canvas.width) / 10
                || abs(a.offset.y - b.offset.y) > Double(canvas.height) / 10
        }
    }

    /// Under a real light, where the camera's move carried the whole frame
    /// while the shutter was open at `moment`: the part of the set the frame
    /// shows at `moment` (its four corners traced back onto the plane the
    /// camera holds in focus, or the canvas's own where it has no focus),
    /// seen through the camera at each whole millisecond. Nil where nothing
    /// is lit by a real light, the shutter is shut, or the camera holds still.
    ///
    /// Until 2026-12-09 this followed the canvas's own corners. Pushed in
    /// with a swing, those sit far outside the frame on a steep trapezoid,
    /// and the straight-line fit through them carried what is on screen 1.4
    /// to 2.3 times as far as it went (`FrameSmearTravelTests`): every close
    /// pan of The room follows the screen came out smeared.
    func frameSmear(atMS moment: Int, cycleMS cycle: Int) -> MotionSmear? {
        guard light?.real != nil, let camera = cameraSmear(atMS: moment, cycleMS: cycle) else { return nil }
        let from = camera.fromMS
        let to = Int((Double(moment) + camera.shutterMS / 2).rounded(.up))
        guard to >= from else { return nil }
        let box = [CGPoint.zero, CGPoint(x: canvasSize.width, y: 0),
                   CGPoint(x: canvasSize.width, y: canvasSize.height), CGPoint(x: 0, y: canvasSize.height)]
        let plane = self.camera?.shown(atMS: moment, cycleMS: cycle).focus?.depth ?? 0
        let now = camera.projection(atMS: moment)
        let seenNow = box.compactMap { now.unproject($0, atDepth: plane) }
        let shown = seenNow.count == 4 ? seenNow : box.map { Point3D($0) }
        let quads = (from...to).map { ms -> [CGPoint] in
            let seen = camera.projection(atMS: ms)
            let landed = shown.compactMap { seen.project($0) }
            return landed.count == 4 ? landed : box
        }
        return MotionSmear.across(quads: quads, clock: SmearClock(fromMS: from, moment: moment),
                                  shutterMS: camera.shutterMS)
    }

    /// The camera's smear at `moment`, or nil where its shutter is shut or
    /// it holds still across the shutter.
    func cameraSmear(atMS moment: Int, cycleMS cycle: Int) -> CameraSmear? {
        guard let camera, let motions = camera.motions, motions.contains(where: { $0.isOn && $0.keyframes.count > 1 })
        else { return nil }
        let shutter = camera.shutterMS
        guard shutter > 0 else { return nil }
        let from = Int((Double(moment) - shutter / 2).rounded(.down))
        let to = Int((Double(moment) + shutter / 2).rounded(.up))
        let first = camera.shown(atMS: from, cycleMS: cycle)
        let last = camera.shown(atMS: to, cycleMS: cycle)
        let middle = camera.shown(atMS: moment, cycleMS: cycle)
        guard first != middle || last != middle else { return nil }
        return CameraSmear(shutterMS: shutter, camera: camera, canvas: canvasSize, cycleMS: cycle, moment: moment)
    }
}

/// The whole milliseconds a layer was read at, and the moment being drawn.
struct SmearClock {
    let fromMS: Int
    let moment: Int
    var nowIndex: Int { moment - fromMS }
}

extension Layer {

    /// The longest shutter anywhere in this layer.
    func widestShutterMS(inheriting inherited: Double?) -> Double {
        let mine = shutterMS(inheriting: inherited)
        var widest = mine ?? 0
        for child in group?.children ?? [] {
            widest = max(widest, child.widestShutterMS(inheriting: mine))
        }
        return widest
    }

    /// This drawn layer with its smear worked out, and its contents'.
    ///
    /// `reads` is this same layer read at each whole millisecond of the
    /// clock, and `origins` where its space starts on the canvas in each.
    ///
    /// `projection` is the camera the layer is seen through: a layer turned
    /// in space is measured where the camera sees it, so a swing or a flip
    /// smears along the way its corners actually went on the screen.
    func smeared(reads: [Layer], origins: [CGPoint], clock: SmearClock, inherited: Double?,
                 projection: Projection3D? = nil, projections: [Projection3D]? = nil) -> Layer {
        // This calls itself once for every level of nesting, on whatever
        // thread is drawing, and a background task's thread has 512 KB of
        // stack. A Layer's size is only known when the app runs (it holds a
        // UUID, which Foundation keeps free to change), so every Layer held
        // in a function is a stack allocation of its own, about 3.4 KB, that
        // the optimiser cannot share: written as one function this held 45 of
        // them, about 65 KB a level, and a saved name card's Library tile ran
        // a background thread out of stack (`MotionSmearStackTests`). So this
        // part, the part that recurses, holds the layer it hands back and the
        // child list and nothing more; everything that needs a Layer of its
        // own is done in the helpers below, which have returned before the
        // next level starts.
        guard isVisible else { return self }
        let shutter = shutterMS(inheriting: inherited)
        var out = ownSmeared(reads: reads, origins: origins, clock: clock, shutter: shutter,
                             projection: projection, projections: projections)
        guard let inside = insideSmear(reads: reads, origins: origins, clock: clock, shutter: shutter,
                                       projection: projection, projections: projections)
        else { return out }
        var kids = Self.childList(of: out)
        for index in kids.indices {
            let childReads = Self.reads(ofChild: index, in: kids, from: reads)
            kids[index] = kids[index].smeared(reads: childReads, origins: inside.origins, clock: clock,
                                              inherited: inside.inherited, projection: inside.projection,
                                              projections: inside.projections)
        }
        Self.setChildList(kids, of: &out)
        return out
    }

    /// How a layer's contents are smeared: where their space starts in each
    /// read, the shutter they inherit and the camera they are seen through.
    private struct InsideSmear {
        let origins: [CGPoint]
        let inherited: Double?
        let projection: Projection3D?
        let projections: [Projection3D]?
    }

    /// This layer with its own part of the smear: a revealing text told how
    /// long the shutter is open, and a part drawn as one picture told where it
    /// went while the shutter was open.
    @inline(never)
    private func ownSmeared(reads: [Layer], origins: [CGPoint], clock: SmearClock, shutter: Double?,
                            projection: Projection3D?, projections: [Projection3D]?) -> Layer {
        var out = self
        if case .text(var text) = content, text.reveal != nil, let shutter {
            text.revealShutterMS = shutter
            out.content = .text(text)
        }
        // A group drawn straight through has no picture of its own to smear:
        // each of its contents is smeared by its own move instead.
        if !drawsThrough, let shutter, clock.nowIndex < reads.count {
            let quads = zip(reads, origins).enumerated().map { index, pair in
                let seen = projections.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? projection
                return pair.0.drawnQuad(origin: pair.1, sizedLike: reads[clock.nowIndex], projection: seen)
            }
            out.motionSmear = MotionSmear.across(quads: quads, clock: clock, shutterMS: shutter)
        }
        return out
    }

    /// How this layer's contents are smeared, or nil where it has none to
    /// smear.
    @inline(never)
    private func insideSmear(reads: [Layer], origins: [CGPoint], clock: SmearClock, shutter: Double?,
                             projection: Projection3D?, projections: [Projection3D]?) -> InsideSmear? {
        if drawsThrough {
            // Its contents draw straight onto the canvas, each its own picture,
            // so each is smeared by its own move, measured from wherever the
            // group has carried them at that moment.
            let inner = zip(reads, origins).map { read, origin in
                CGPoint(x: origin.x + read.frame.origin.x, y: origin.y + read.frame.origin.y)
            }
            return InsideSmear(origins: inner, inherited: shutter, projection: projection, projections: projections)
        }
        guard isGroup, clock.nowIndex < reads.count else { return nil }
        // A group drawn as one picture: what moves inside it is smeared
        // inside that picture, measured from where the group is NOW. The
        // group's own move is its own smear (`ownSmeared`).
        let now = reads[clock.nowIndex].frame.origin
        let anchor = CGPoint(x: origins[clock.nowIndex].x + now.x, y: origins[clock.nowIndex].y + now.y)
        // The camera's move is the group's card's, taken once.
        return InsideSmear(origins: reads.map { _ in anchor },
                           inherited: projections == nil ? shutter : shutterMS(inheriting: nil),
                           projection: projection?.unmoved, projections: nil)
    }

    /// The same child in every read: in the same place in the list where
    /// nothing has rearranged it, and found by name where it has.
    @inline(never)
    private static func reads(ofChild index: Int, in kids: [Layer], from reads: [Layer]) -> [Layer] {
        let id = kids[index].id
        return reads.map { read -> Layer in
            let theirs = read.children
            if index < theirs.count, theirs[index].id == id { return theirs[index] }
            return theirs.first { $0.id == id } ?? kids[index]
        }
    }

    /// The four corners of what this layer draws, on the canvas, clockwise
    /// from top left, where its space starts at `origin`.
    ///
    /// A leaf is the box you can see, turned the way it is turned. A group is
    /// measured by the box its contents make NOW (`reference`), carried by
    /// its own anchor and turned the way it is turned: what moves inside it is
    /// that thing's own smear, not the group's.
    ///
    /// Seen through `projection`, a layer turned in space (or under a camera
    /// that has moved) is measured where the camera sees it.
    func drawnQuad(origin: CGPoint, sizedLike reference: Layer, projection: Projection3D? = nil) -> [CGPoint] {
        let corners: [CGPoint]
        if isGroup {
            let box = reference.localBounds.offsetBy(dx: frame.origin.x - reference.frame.origin.x,
                                                     dy: frame.origin.y - reference.frame.origin.y)
            let plain = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                         CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
            corners = transform.isIdentity
                ? plain : plain.map { $0.applying(transform.affineTransform(around: turnPivot)) }
        } else {
            corners = transformedCorners
        }
        let placed = corners.map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }
        guard let projection else { return placed }
        guard let move = spaceAffine(offset: origin) ?? (projection.leavesTheCanvasAlone ? nil : .identity)
        else { return placed }
        let landed = placed.compactMap { projection.project(move.apply(Point3D($0))) }
        return landed.count == 4 ? landed : placed
    }
}

extension MotionSmear {

    /// The smear of a part whose corners were at `quads`, one per whole
    /// millisecond of `clock`, under a shutter open for `shutterMS` centred on
    /// the moment drawn. Nil where it moved less than `threshold`.
    static func across(quads: [[CGPoint]], clock: SmearClock, shutterMS: Double) -> MotionSmear? {
        guard shutterMS > 0, clock.nowIndex < quads.count, quads.allSatisfy({ $0.count == 4 }) else {
            return nil
        }
        let now = quads[clock.nowIndex]
        let opens = Double(clock.moment) - shutterMS / 2
        let closes = Double(clock.moment) + shutterMS / 2

        /// The corners at any moment inside the reads, in a straight line
        /// between the two whole milliseconds either side.
        func quad(at ms: Double) -> [CGPoint] {
            let at = min(max(ms - Double(clock.fromMS), 0), Double(quads.count - 1))
            let below = Int(at.rounded(.down))
            let above = min(below + 1, quads.count - 1)
            let part = CGFloat(at - Double(below))
            return zip(quads[below], quads[above]).map { a, b in
                CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
            }
        }

        // How far each corner went, along the way it went: through every
        // whole millisecond inside the shutter, from where it opened to where
        // it closed.
        var stops = [opens]
        var whole = opens.rounded(.down) + 1
        while whole < closes {
            stops.append(whole)
            whole += 1
        }
        stops.append(closes)
        let path = stops.map(quad(at:))
        var span: CGFloat = 0
        for corner in 0..<4 {
            var length: CGFloat = 0
            for (a, b) in zip(path, path.dropFirst()) {
                length += hypot(b[corner].x - a[corner].x, b[corner].y - a[corner].y)
            }
            span = max(span, length)
        }
        guard span > threshold, span.isFinite else { return nil }

        let count = sampleCount(forSpan: span)
        let samples = (0..<count).map { index -> CGAffineTransform in
            let ms = opens + shutterMS * Double(index) / Double(count - 1)
            return mapping(now, onto: quad(at: ms))
        }
        return MotionSmear(samples: samples, span: span)
    }

    /// The transform taking the corners `from` onto the corners `to`: exact
    /// for any slide, growth, turn or lean, which is everything a layer's
    /// motion can do to its box. A box with no area left to measure by (a
    /// line seen edge on) is carried by its middle instead.
    public static func mapping(_ from: [CGPoint], onto to: [CGPoint]) -> CGAffineTransform {
        let u = CGPoint(x: from[1].x - from[0].x, y: from[1].y - from[0].y)
        let v = CGPoint(x: from[3].x - from[0].x, y: from[3].y - from[0].y)
        let determinant = u.x * v.y - v.x * u.y
        guard abs(determinant) > 0.5 else {
            let a = middle(from), b = middle(to)
            return CGAffineTransform(translationX: b.x - a.x, y: b.y - a.y)
        }
        let uu = CGPoint(x: to[1].x - to[0].x, y: to[1].y - to[0].y)
        let vv = CGPoint(x: to[3].x - to[0].x, y: to[3].y - to[0].y)
        // M [u v] = [uu vv], so M = [uu vv] [u v]^-1.
        let inverse = (a: v.y / determinant, b: -u.y / determinant,
                       c: -v.x / determinant, d: u.x / determinant)
        // Columns of [u v]^-1 laid out as x' = a x + c y, y' = b x + d y.
        let a = uu.x * inverse.a + vv.x * inverse.b
        let c = uu.x * inverse.c + vv.x * inverse.d
        let b = uu.y * inverse.a + vv.y * inverse.b
        let d = uu.y * inverse.c + vv.y * inverse.d
        let tx = to[0].x - (a * from[0].x + c * from[0].y)
        let ty = to[0].y - (b * from[0].x + d * from[0].y)
        return CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
    }

    private static func middle(_ quad: [CGPoint]) -> CGPoint {
        CGPoint(x: quad.map(\.x).reduce(0, +) / 4, y: quad.map(\.y).reduce(0, +) / 4)
    }
}
