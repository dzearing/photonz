import CoreGraphics
import Foundation

// MARK: - What the tool in hand can be set to
//
// `modeler.html`, "Tool options": a tool with something to set shows it the
// moment it is picked, in the capsule over the tool bar and in Properties.
// Which settings those are, what they read, and what a change does to the shape
// being drawn are all here; the capsule and the panel only show them.
//
// A size set there holds: the shape stops following the pointer until the click
// (or Return) that lands it, or it would be gone by the time the pointer was
// back on the model. With nothing under way it starts one on what is picked, or
// waits for the next press.

/// One setting of a modelling tool.
public enum ModelerOption: String, CaseIterable, Hashable, Sendable {
    case corners, radius, distance, shape, size, steps, profile, turns, winds, hold

    public var title: String {
        switch self {
        case .corners: "Corners"
        case .radius: "Radius"
        case .distance: "Distance"
        case .shape: "Shape"
        case .size: "Size"
        case .steps: "Steps"
        case .profile: "Profile"
        case .turns: "Turns"
        case .winds: "Winds"
        case .hold: "Hold"
        }
    }

    /// The tip over it.
    public var help: String {
        switch self {
        case .corners: "Sharp or round corners on the copy. \u{2325} switches"
        case .radius: "How round. Clear it to follow the distance"
        case .distance: "How far the copy is. Minus goes the other way"
        case .shape: "A smooth round or a flat cut. \u{2325} switches"
        case .size: "The round's radius, or how far the cut runs"
        case .steps: "How many flat steps the cut has"
        case .profile: "How full the curve is. 50 is a true round"
        case .turns: "How many times it goes round"
        case .winds: "Which way it winds as it rises"
        case .hold: "Stay level, or turn with the path. \u{2325} switches"
        }
    }
}

extension ModelerSession {

    /// What the tool in hand can be set to, in order; none for most.
    public var options: [ModelerOption] {
        switch tool {
        case .offset: roundsCorners ? [.corners, .radius, .distance] : [.corners, .distance]
        case .bevel: bevelShape == .bevel ? [.shape, .size, .steps, .profile] : [.shape, .size]
        case .helix: [.turns, .winds]
        case .followPath: [.hold]
        default: []
        }
    }

    // MARK: Offset

    /// How far the copy is, always 0 or more: the one being drawn, else the
    /// one set for the next press.
    public var offsetAmount: Double {
        if case .offset(_, _, let d, _, _, _)? = draft { return abs(d) }
        return abs(nextOffset ?? 0)
    }

    /// The radius the copy's corners have: held to what fits while one is being
    /// drawn, else the one asked for.
    public var cornerNow: ModelerOffsetCorner {
        if case .offset? = draft, let offsetCorner { return offsetCorner }
        return ModelerOffsetCorner(radius: cornerRadius ?? offsetAmount, isHeld: false)
    }

    public mutating func setRoundCorners(_ on: Bool) {
        guard on != roundsCorners else { return }
        underTyped {
            $0.roundsCorners = on
            $0.redrawOffset()
        }
    }

    /// The corners' own radius from now on; nil follows the distance again.
    public mutating func setCornerRadius(_ radius: Double?) {
        let radius = radius.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        underTyped {
            $0.cornerRadius = radius
            $0.redrawOffset()
        }
    }

    /// The copy this far, the way it was going (inside before it has gone
    /// either way); a minus sign, the other way.
    public mutating func setOffsetDistance(_ distance: Double) {
        guard distance.isFinite else { return }
        if draft == nil { startOnPick() }
        guard case .offset(let face, let plane, let was, let round, _, let to)? = draft else {
            nextOffset = distance == 0 ? nil : distance
            return
        }
        drawOffset(face: face, plane: plane, by: Self.signed(distance, like: was == 0 ? -1 : was), round: round, to: to)
        typed = ""
        holdsSize = true
    }

    private static func signed(_ v: Double, like way: Double) -> Double { way < 0 ? -v : v }

    /// The copy as it is, drawn again for the corners as they are set.
    mutating func redrawOffset() {
        guard case .offset(let face, let plane, let d, _, _, let to)? = draft else { return }
        drawOffset(face: face, plane: plane, by: d, round: roundsCorners, to: to)
    }

    /// The copy being drawn, `d` from the outline: nothing, and the reason,
    /// where it could not be made.
    mutating func drawOffset(face: Int, plane: ModelerPlane, by d: Double, round: Bool, to: Vec3) {
        let copy = body.offsetCopy(face, hole: offsetHole, by: offsetHole > 0 ? max(d, 0) : d, round: round, radius: cornerRadius,
                                   soft: picker.soft)
        noteOffsetRefusal(face, by: d, round: round, outline: copy?.outline)
        offsetCorner = copy?.corner
        draft = .offset(face: face, plane: plane, distance: d, round: round, outline: refusal == nil ? copy?.outline ?? [] : [], to: to)
    }

    // MARK: Bevel

    public var bevelAmount: Double {
        if case .bevel(let d)? = draft { return min(d.softening.size, d.largest ?? .infinity) }
        return nextBevel ?? 0
    }

    /// The size being drawn was past the largest the edges take.
    public var bevelIsHeld: Bool {
        if case .bevel(let d)? = draft { return d.largest != nil }
        return false
    }

    public mutating func setBevelShape(_ shape: ModelerSoftening.Shape) {
        if shape != bevelShape { toggleBevelShape() }
    }

    public mutating func setBevelSize(_ size: Double) {
        guard size.isFinite, size >= 0 else { return }
        if draft == nil { startOnPick() }
        guard case .bevel(var d)? = draft else {
            nextBevel = size == 0 ? nil : size
            return
        }
        d.softening.size = size
        d.to = d.anchor + d.inward * d.depth(of: size)
        draft = .bevel(d)
        typed = ""
        holdsSize = true
        updateBevelPreview()
    }

    public mutating func setBevelSteps(_ steps: Int) {
        bevelSegments = min(max(steps, 1), 64)
        let steps = bevelSegments
        changeBevel { $0.segments = steps }
    }

    /// 0 to 1, a half a true round.
    public mutating func setBevelProfile(_ profile: Double) {
        guard profile.isFinite else { return }
        bevelProfile = min(max(profile, 0), 1)
        let profile = bevelProfile
        changeBevel { $0.profile = profile }
    }

    private mutating func changeBevel(_ change: (inout ModelerSoftening) -> Void) {
        underTyped {
            guard case .bevel(var d)? = $0.draft else { return }
            change(&d.softening)
            $0.draft = .bevel(d)
            $0.updateBevelPreview()
        }
    }

    // MARK: Helix and Follow Path

    /// The turns a helix has; below 0 it winds left handed.
    public var turnsNow: Double {
        if case .helix(_, _, _, _, let turns)? = draft { return turns }
        return helixTurns
    }

    /// Turns from the box: a minus sign winds it the other way.
    public mutating func setTurns(_ turns: Double) {
        guard turns.isFinite, abs(turns) > 1e-3 else { return }
        setSignedTurns(turnsNow < 0 ? -turns : turns)
    }

    public mutating func setWindsLeft(_ left: Bool) {
        setSignedTurns(left ? -abs(turnsNow) : abs(turnsNow))
    }

    private mutating func setSignedTurns(_ turns: Double) {
        helixTurns = turns
        underTyped {
            guard case .helix(let plane, let centre, let rim, let to, _)? = $0.draft else { return }
            $0.draft = .helix(plane: plane, centre: centre, rim: rim, to: to, turns: turns)
        }
    }

    public mutating func setSweepHold(_ hold: ModelerSweepHold) { sweepHold = hold }

    // MARK: The pointer on its way to the options

    /// The pointer went to the options: the shape waits as `rested` had it (where
    /// the pointer last stopped, before it set off), not wherever the way
    /// there dragged it.
    public mutating func waitForOptions(as rested: ModelerDraft?) {
        guard draft != nil else { return }
        waits = true
        guard !holdsSize, typed.isEmpty, let rested else { return }
        switch (draft, rested) {
        case (.offset(let now, _, _, _, _, _)?, .offset(let face, let plane, let d, _, _, let to)) where now == face:
            drawOffset(face: face, plane: plane, by: d, round: roundsCorners, to: to)
        case (.bevel(let now)?, .bevel(let was)) where now.edges == was.edges:
            draft = rested
            updateBevelPreview()
        case (.helix(_, let now, let rim, _, let turns)?, .helix(let plane, let centre, let wasRim, let to, _)) where now == centre && rim == wasRim:
            draft = .helix(plane: plane, centre: centre, rim: rim, to: to, turns: turns)
        default: break
        }
        inference = nil
    }

    /// The pointer is back on the model.
    public mutating func optionsLeft() { waits = false }

    /// What is picked taken up by the tool in hand, for a size set with nothing
    /// under way.
    private mutating func startOnPick() {
        switch tool {
        case .offset:
            guard let source = body.offsetSource(for: worked), case .plane(let plane)? = body.faces[source.face]?.surface,
                  let run = body.outline(of: source.face), let first = run.first else { return }
            offsetHole = source.hole
            let middle = run.dropFirst().reduce(first, +) * (1 / Double(run.count))
            draft = .offset(face: source.face, plane: plane, distance: 0, round: roundsCorners, outline: [], to: plane.project(middle))
        case .bevel:
            let edges = bevelEdges(from: worked)
            guard let lead = edges.first, let edge = body.edges[lead] else { return }
            startBevel(edges, lead: lead, at: (body.position(edge.start) + body.position(edge.end)) * 0.5)
        default: return
        }
        inference = nil
    }

    /// A press began a shape: at the size set for it, when one was.
    mutating func takeSizeSet() {
        switch draft {
        case .offset?:
            guard let set = nextOffset else { return }
            nextOffset = nil
            setOffsetDistance(set)
        case .bevel?:
            guard let set = nextBevel else { return }
            nextBevel = nil
            setBevelSize(set)
        default: return
        }
    }

    // MARK: What the options keep clear of

    /// What is in hand, as runs of points in the model: the outline of each
    /// picked face and of the face being worked on (closed: what is inside one is
    /// covered too), each such edge, and the grip under the pointer.
    public var inHand: [ModelerInHand] {
        var faces: [Int] = [], edges: [Int] = [], grips: [Vec3] = []
        for pick in picks {
            switch pick {
            case .face(let f): faces.append(f)
            case .edge(let e): edges.append(e)
            case .vertex, .roundPoint: if let p = picker.place(of: pick) { grips.append(p) }
            }
        }
        switch draft {
        case .offset(let face, _, _, _, _, _)?: faces.append(face)
        case .bevel(let d)?:
            edges += d.edges
            grips += [d.anchor, d.to]
        case .helix(_, let centre, let rim, let to, _)?: grips += [centre, to] + (rim.map { [$0] } ?? [])
        default: break
        }
        var seen = Set<Int>(), seenEdges = Set<Int>()
        return faces.filter { seen.insert($0).inserted }.compactMap { body.outline(of: $0) }.map { ModelerInHand(points: $0, isArea: true) }
            + edges.filter { seenEdges.insert($0).inserted && body.edges[$0] != nil }.map { ModelerInHand(points: body.points(ofEdge: $0), isArea: false) }
            + grips.map { ModelerInHand(points: [$0], isArea: false) }
    }
}

/// Something in hand the options stay clear of.
public struct ModelerInHand: Hashable, Sendable {
    public var points: [Vec3]
    /// A face's outline: all of what is inside it counts.
    public var isArea: Bool

    public init(points: [Vec3], isArea: Bool) {
        self.points = points
        self.isArea = isArea
    }

    /// Where `camera` shows it in a view `size` big, cut where it passes
    /// behind the eye.
    public func seen(by camera: ModelerCamera, in size: CGSize) -> [CGPoint] {
        guard points.count > 1 else { return points.compactMap { camera.project($0, in: size) } }
        let near = max(1e-3, camera.distance * 1e-3)
        func depth(_ p: Vec3) -> Double { (p - camera.eye).dot(camera.forward) - near }
        var out: [Vec3] = []
        for i in 0..<(isArea ? points.count : points.count - 1) {
            let a = points[i], b = points[(i + 1) % points.count], da = depth(a), db = depth(b)
            if da >= 0 { out.append(a) }
            if (da >= 0) != (db >= 0) { out.append(a + (b - a) * (da / (da - db))) }
        }
        if !isArea, let last = points.last, depth(last) >= 0 { out.append(last) }
        return out.compactMap { camera.project($0, in: size) }
    }
}

// MARK: - Where the options stand

/// The options' place in the modelling view: over the tool bar, else in
/// whichever clear corner is nearest it, else, when what is in hand fills the
/// view, a strip across the top that the view then starts below.
public enum ModelerOptionsPlace: String, CaseIterable, Hashable, Sendable {
    case overBar, bottomLeft, bottomRight, top, topLeft, strip

    /// The strip's height.
    public static let stripHeight = 38.0
    /// Air between the options and the bar, and round the view's edges.
    static let gap = 10.0, edge = 12.0
    /// How far the options keep from what is in hand.
    static let air = 6.0

    /// What is in the way, in the view's points.
    public struct Shape: Hashable, Sendable {
        public var points: [CGPoint]
        public var isArea: Bool

        public init(points: [CGPoint], isArea: Bool) {
            self.points = points
            self.isArea = isArea
        }

        /// What of it lies in `rect`: a viewport of four shows no more.
        public func clipped(to rect: CGRect) -> [Shape] {
            guard points.count > 1 else { return points.contains(where: rect.contains) ? [self] : [] }
            guard isArea else {
                return zip(points, points.dropFirst()).compactMap { a, b in
                    guard let (low, high) = Self.span(a, b, rect) else { return nil }
                    func at(_ t: Double) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
                    return Shape(points: [at(low), at(high)], isArea: false)
                }
            }
            var ring = points
            let sides: [(CGPoint) -> Double] = [{ $0.x - rect.minX }, { rect.maxX - $0.x }, { $0.y - rect.minY }, { rect.maxY - $0.y }]
            for side in sides {
                var kept: [CGPoint] = []
                for i in ring.indices {
                    let a = ring[i], b = ring[(i + 1) % ring.count], da = side(a), db = side(b)
                    if da >= 0 { kept.append(a) }
                    if (da >= 0) != (db >= 0) {
                        let t = da / (da - db)
                        kept.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                    }
                }
                ring = kept
            }
            return ring.count > 2 ? [Shape(points: ring, isArea: true)] : []
        }

        /// Any of it lies in `rect`.
        public func meets(_ rect: CGRect) -> Bool {
            if points.contains(where: rect.contains) { return true }
            let n = points.count
            guard n > 1 else { return false }
            for i in 0..<(isArea ? n : n - 1) where Self.span(points[i], points[(i + 1) % n], rect) != nil { return true }
            return isArea && holds(CGPoint(x: rect.midX, y: rect.midY))
        }

        private func holds(_ p: CGPoint) -> Bool {
            var inside = false
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            }
            return inside
        }

        /// The share of the way from `a` to `b` that lies in `rect`.
        private static func span(_ a: CGPoint, _ b: CGPoint, _ rect: CGRect) -> (Double, Double)? {
            var low = 0.0, high = 1.0
            for (from, step, least, most) in [(a.x, b.x - a.x, rect.minX, rect.maxX), (a.y, b.y - a.y, rect.minY, rect.maxY)] {
                if abs(step) < 1e-12 {
                    if from < least || from > most { return nil }
                    continue
                }
                let t = (least - from) / step, u = (most - from) / step
                low = max(low, min(t, u))
                high = min(high, max(t, u))
            }
            return low <= high ? (low, high) : nil
        }
    }

    /// The options' box there, `size` big in a view `view` big, over a bar
    /// `bar` high standing `foot` off the view's bottom. `room` is the widest
    /// the tool's options get: they grow to the right from where they
    /// stand, so a choice that shows another box never slides out from under
    /// the pointer that made it. `top` is what the view's header takes.
    public func frame(_ size: CGSize, room: Double, in view: CGSize, bar: Double, foot: Double, top: Double) -> CGRect {
        let wide = max(room, size.width)
        let low = view.height - foot - bar - Self.gap - size.height, high = top + Self.gap
        // Centred as it is now, and never so far right that it could not grow.
        let middle = min((view.width - size.width) / 2, view.width - Self.edge - wide)
        let x: Double, y: Double
        switch self {
        case .overBar: (x, y) = (middle, low)
        case .bottomLeft: (x, y) = (Self.edge, low)
        case .bottomRight: (x, y) = (view.width - Self.edge - wide, low)
        case .top: (x, y) = (middle, high)
        case .topLeft: (x, y) = (Self.edge, high)
        case .strip: return CGRect(x: 0, y: 0, width: view.width, height: Self.stripHeight)
        }
        return CGRect(x: max(Self.edge, x), y: y, width: size.width, height: size.height)
    }

    /// The first place clear of `inHand` and of `taken` (the view cube, a card),
    /// `was` before any other while it is still clear.
    public static func clear(_ size: CGSize, room: Double, in view: CGSize, bar: Double, foot: Double, top: Double,
                             of inHand: [Shape], taken: [CGRect] = [], was: ModelerOptionsPlace? = nil) -> ModelerOptionsPlace {
        let order: [ModelerOptionsPlace] = [.overBar, .bottomLeft, .bottomRight, .top, .topLeft]
        func isClear(_ place: ModelerOptionsPlace) -> Bool {
            var box = place.frame(size, room: room, in: view, bar: bar, foot: foot, top: top)
            box.size.width = max(room, size.width)
            guard box.maxX <= view.width, box.minY >= top, box.maxY <= view.height else { return false }
            return !taken.contains { $0.intersects(box) } && !inHand.contains { $0.meets(box.insetBy(dx: -air, dy: -air)) }
        }
        if let was, was != .strip, was != .overBar, isClear(was), !isClear(.overBar) { return was }
        return order.first(where: isClear) ?? .strip
    }
}

// MARK: - A tap of Option

/// Whether a press of Option was a tap: down and up again with nothing else
/// pressed, clicked or scrolled between, soon enough to be meant. Option held
/// for a click, for another key or to leave the app is none.
public struct ModelerOptionTap: Hashable, Sendable {
    /// The longest a tap takes, in seconds.
    public static let longest = 0.6
    private var since: Double?

    public init() {}

    /// The modifiers changed: `option` is Option now, `others` any other of
    /// them. True when that finished a tap.
    public mutating func changed(option: Bool, others: Bool, at time: Double) -> Bool {
        if option {
            if others { spoil() } else if !isDown { since = time }
            isDown = true
            return false
        }
        defer {
            since = nil
            isDown = false
        }
        guard isDown, !others, let since else { return false }
        return time - since <= Self.longest
    }

    /// Something else happened: whatever Option is down for, it is no tap.
    public mutating func spoil() { since = nil }

    /// The window lost the keyboard, so Option coming up will not be seen.
    public mutating func lost() { (since, isDown) = (nil, false) }

    private var isDown = false
}

extension ModelerSession {
    /// The flat faces turned to `camera`: what Offset could be pressed on next.
    /// None on a model of so many that no one of them fills a view.
    public func facesTowards(_ camera: ModelerCamera) -> [ModelerInHand] {
        guard body.faces.count <= 1500 else { return [] }
        return body.faces.compactMap { id, face in
            guard case .plane(let plane) = face.surface, let run = body.outline(of: id), let first = run.first,
                  camera.parallel ? plane.normal.dot(camera.forward) < 0 : (camera.eye - first).dot(plane.normal) > 0 else { return nil }
            return ModelerInHand(points: run, isArea: true)
        }
    }
}
