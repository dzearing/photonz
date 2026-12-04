import CoreGraphics
import Foundation

// Click It: a click on a rebuilt screen played as a performance, in one step.
//
// In the launch films the user holds ours against (Microsoft Designer's Image
// Creator beat, 2026-12-04) a click is choreographed: the pointer wanders over
// the options, hovering on one and then another, overshoots the button a
// little and settles on it, leans into the press, and the thing it presses
// springs up off its surface toward the camera, its shadow growing and
// softening on the surface it left, while the things like it step back. The
// camera is close: the button fills a sixth of the frame, not a fiftieth.
//
// Every part of it is a general technique over whatever pieces a rebuilt
// screen has, nothing stored and nothing about any one app:
//
// - the camera: the set is moved and grown so the piece fills `frameShare`
//   of the frame by the press, and keeps drifting in after it;
// - the pop: the piece and what rides on it come forward in depth with a
//   spring (past the lift, back under it, onto it), and the scene light
//   throws their shadow onto what they left (`SceneLight.cast`), switched on
//   where the document had none;
// - the neighbours: the siblings like it (about its size, not the surface it
//   lies on, not the words on it) step back the chosen way, one after
//   another from the nearest;
// - the pointer: the document's pointer (or a new one) comes in by a way
//   planned from the pieces on screen (`PointerDance`), hovering over one or
//   two of them, a different way every click, its hovers landing on the
//   music's beats where there are any.
//
// Every value is an ordinary key a person sees on the timeline and can drag;
// the pointer's way in is its record's, so moving a click rebuilds it.
//
// Task: a-click-is-a-performance-the-pointer-dances-and.

/// What the command is called, in every menu and for an agent.
public enum ClickIt {
    public static let title = "Click It"
}

/// What the pieces like the clicked one do as it pops.
public enum ClickNeighbours: String, CaseIterable, Codable, Sendable {
    /// They shrink a little and go, one after another.
    case vanish
    /// They fade back and go soft.
    case dim
    /// They sink back into the screen and fade a little.
    case drop
    /// They stay as they are.
    case stay

    public var title: String {
        switch self {
        case .vanish: "Vanish"
        case .dim: "Dim"
        case .drop: "Drop"
        case .stay: "Stay"
        }
    }
}

/// The numbers a click performance is made of.
public enum ClickPerformance {
    /// From the playhead to the press: the camera's move and the pointer's way in.
    public static let leadMS = 1500
    /// How far a press may move to land on a beat.
    public static let beatReachMS = 260
    /// The camera arrives this long before the press, and drifts on after it
    /// for `driftMS`, growing by `drift`.
    public static let cameraEarlyMS = 220
    public static let driftMS = 1600
    public static let drift = 1.05
    /// How much of the frame the clicked piece fills at the press, its long
    /// way: the reference's button is about a sixth of the frame's width.
    public static let frameShare = 0.24
    /// The most the camera grows the set.
    public static let mostGrowth = 4.5
    /// Where in the frame the piece is brought, as shares of it.
    public static let framePoint = CGPoint(x: 0.5, y: 0.52)
    /// How far the piece comes forward, as a share of the canvas's long side,
    /// and the spring that takes it there: past by `springPeak`, back under
    /// by `springDip`, onto it, at these moments after the press.
    public static let liftShare = 0.07
    public static let springPeak = 1.35
    public static let springDip = 0.88
    public static let springMS = (peak: 170, dip: 330, rest: 480)
    /// The neighbours: the first starts this long after the press, each next
    /// one `staggerMS` later, each taking `stepMS`.
    public static let neighbourDelayMS = 60
    public static let staggerMS = 50
    public static let stepMS = 220
    /// What vanish shrinks them to, dim fades and blurs them to, drop sinks
    /// them by (shares of the lift) and fades them to.
    public static let vanishScale = 0.85
    public static let dimOpacity = 35.0
    public static let dimBlur = 6.0
    public static let dropOpacity = 70.0
    /// A neighbour is about the clicked piece's size: its area within this
    /// factor either way.
    public static let alike = 5.0
}

// MARK: - The way in

/// A pointer's way in to a click, planned from the pieces on screen: it sets
/// off, hovers over one or two of them, and arrives. A general technique: the
/// candidates are whatever is on screen, the choice and the jitter come from
/// a seed, so no two clicks go the same way.
public enum PointerDance {

    /// The hovers on the way from `from` to `to`, between `departMS` and
    /// `arriveMS`. `candidates` are the middles of pieces on screen it might
    /// hover over; `beats` are moments a hover may land on.
    public static func stops(from: CGPoint, to: CGPoint, candidates: [CGPoint], departMS: Int, arriveMS: Int,
                             height: Double, frame: CGSize, seed: UInt64, beats: [Int] = []) -> [PointerRigStop] {
        var random = Seeded(seed)
        let window = arriveMS - departMS
        let count = window >= 1300 ? 2 : (window >= 750 ? 1 : 0)
        guard count > 0 else { return [] }
        let h = CGFloat(max(height, 1))
        let dx = to.x - from.x, dy = to.y - from.y
        let length = max(hypot(dx, dy), 1)
        let normal = CGPoint(x: -dy / length, y: dx / length)
        func along(_ p: CGPoint) -> CGFloat { ((p.x - from.x) * dx + (p.y - from.y) * dy) / (length * length) }
        func off(_ p: CGPoint) -> CGFloat { abs((p.x - from.x) * normal.x + (p.y - from.y) * normal.y) }
        let inside = CGRect(origin: .zero, size: frame).insetBy(dx: frame.width * 0.06, dy: frame.height * 0.06)
        // Pieces a hand would pass over: on the way, not on the spot itself,
        // in the frame. Nearest to the way first, with a little chance in it.
        var near = candidates.filter { p in
            hypot(p.x - to.x, p.y - to.y) > h * 0.9 && inside.contains(p) && along(p) > 0.1 && along(p) < 1.05
        }.map { ($0, Double(off($0)) / Double(length) + random.unit() * 0.35) }
        near.sort { $0.1 < $1.1 }
        var picked = near.prefix(count).map(\.0)
        // Where nothing lies on the way, it swings out to one side and back.
        var side: CGFloat = random.unit() < 0.5 ? -1 : 1
        while picked.count < count {
            let t = CGFloat(picked.count + 1) / CGFloat(count + 1)
            let swing = h * CGFloat(1.1 + random.unit() * 0.9) * side
            picked.append(CGPoint(x: from.x + dx * t + normal.x * swing, y: from.y + dy * t + normal.y * swing))
            side = -side
        }
        picked.sort { along($0) < along($1) }
        // A hover is on the piece, never dead on its middle.
        let points = picked.map { p -> CGPoint in
            let q = CGPoint(x: p.x + h * CGFloat(random.unit() - 0.5) * 0.5, y: p.y + h * CGFloat(random.unit() - 0.5) * 0.5)
            return CGPoint(x: min(max(q.x, inside.minX), inside.maxX), y: min(max(q.y, inside.minY), inside.maxY))
        }
        // Time: each run in proportion to its distance, the hovers between.
        let holds = points.map { _ in 130 + Int(random.unit() * 110) }
        let travel = max(200, window - holds.reduce(0, +) - PointerRig.overshootMS - 80)
        var spots = [from] + points + [to]
        if spots.count < 2 { spots = [from, to] }
        let runs = zip(spots, spots.dropFirst()).map { Double(hypot($1.x - $0.x, $1.y - $0.y)) + Double(h) * 0.6 }
        let total = max(runs.reduce(0, +), 1)
        var clock = Double(departMS)
        var stops: [PointerRigStop] = []
        let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }.sorted()
        let beatReach = max(240, gaps.isEmpty ? 0 : 2 * gaps[gaps.count / 2])
        for (n, point) in points.enumerated() {
            clock += Double(travel) * runs[n] / total
            var at = Int(clock.rounded())
            // On a beat: the nearest one, within two beats, that leaves room
            // for the run before it and the rest of the way after it.
            let soonest = stops.last.map { $0.atMS + $0.holdMS + 120 } ?? departMS + 150
            let latest = arriveMS - PointerRig.overshootMS - 200 - holds[n] - (points.count - n - 1) * 200
            if let beat = beats.filter({ $0 > soonest && $0 < latest && abs($0 - at) <= beatReach })
                .min(by: { abs($0 - at) < abs($1 - at) }) {
                at = beat
            }
            stops.append(PointerRigStop(point: point, atMS: at, holdMS: holds[n]))
            clock = Double(at + holds[n])
        }
        return stops
    }

    /// A small, steady random number source: the same seed plays the same way.
    struct Seeded {
        var state: UInt64
        init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func unit() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    /// A seed from a piece and a moment: two clicks on two pieces, or on one
    /// piece at two moments, go different ways.
    public static func seed(_ id: UUID, _ ms: Int) -> UInt64 {
        let bytes = id.uuid
        var seed = UInt64(truncatingIfNeeded: ms) &* 0x100_0000_01B3
        for byte in [bytes.0, bytes.3, bytes.5, bytes.7, bytes.9, bytes.11, bytes.13, bytes.15] {
            seed = (seed ^ UInt64(byte)) &* 0x100_0000_01B3
        }
        return seed
    }
}

// MARK: - The document's side

extension PhotonzDocument {

    /// The piece Click It presses for the layer `id`: the piece itself when
    /// it is a piece of a set, the box a line of words lies on, or the card a
    /// card's fill belongs to. Nil on a picture, for a set, for the capture
    /// at the bottom of one, and for a layer in no group.
    public func clickItPiece(for id: UUID) -> UUID? {
        guard hasTime, let parent = parentID(of: id), let siblings = layer(id: parent)?.group?.children,
              let index = siblings.firstIndex(where: { $0.id == id }) else { return nil }
        let body = siblings.indices.first { PullApart.isBody(siblings[$0], at: $0, among: siblings) }
        if index == body { return parentID(of: parent) == nil ? nil : parent }
        if siblings[index].isWords {
            if let holder = PullApart.wordsHolder(index, among: siblings, body: body) { return siblings[holder].id }
            // Words on nothing but a card's own fill: the card is what is clicked.
            if body != nil, parentID(of: parent) != nil { return parent }
        }
        return id
    }

    /// Whether Click It applies to the layer `id`.
    public func canClickIt(_ id: UUID) -> Bool { clickItPiece(for: id) != nil }

    /// The pieces that ride on `piece` (lie inside its box, above it, among
    /// its siblings) and the siblings like it, each with the pieces riding on
    /// it, nearest first.
    func clickItCompany(of piece: UUID) -> (riders: [UUID], neighbours: [[UUID]]) {
        guard let parent = parentID(of: piece), let siblings = layer(id: parent)?.group?.children,
              let index = siblings.firstIndex(where: { $0.id == piece }) else { return ([], []) }
        let body = siblings.indices.first { PullApart.isBody(siblings[$0], at: $0, among: siblings) }
        func box(_ i: Int) -> CGRect { siblings[i].localBounds.standardized }
        func riders(of i: Int) -> [UUID] {
            let holder = box(i).insetBy(dx: -1, dy: -1)
            return siblings.indices.filter { $0 > i && siblings[$0].isVisible && holder.contains(box($0)) }
                .map { siblings[$0].id }
        }
        let mine = box(index)
        let area = max(mine.width * mine.height, 1)
        let riding = riders(of: index)
        let riderSet = Set(riding)
        let alike = siblings.indices.filter { i in
            guard i != index, i != body, siblings[i].isVisible, !riderSet.contains(siblings[i].id),
                  !siblings[i].isWords else { return false }
            let b = box(i)
            // The surface it lies on stays; so do the pieces it is a part of.
            if b.insetBy(dx: -1, dy: -1).contains(mine) { return false }
            let ratio = Double(b.width * b.height / area)
            return ratio >= 1 / ClickPerformance.alike && ratio <= ClickPerformance.alike
        }
        // A piece riding on another neighbour goes with that one, not alone.
        let alikeRiding = Set(alike.flatMap { riders(of: $0) })
        let lead = alike.filter { !alikeRiding.contains(siblings[$0].id) }
            .sorted { hypot(box($0).midX - mine.midX, box($0).midY - mine.midY)
                < hypot(box($1).midX - mine.midX, box($1).midY - mine.midY) }
        return (riding, lead.map { [siblings[$0].id] + riders(of: $0) })
    }

    /// The neighbours that step back for a press at `ms`: the pieces like it
    /// that are in the frame then. One out of the shot stays as it is, so a
    /// later click can still find it there.
    func clickItNeighbours(of piece: UUID, atDocumentTimeMS ms: Int) -> [[UUID]] {
        let drawnThen = drawn(atTimeMS: ms)
        let frame = CGRect(origin: .zero, size: canvasSize).insetBy(dx: canvasSize.width * 0.02,
                                                                    dy: canvasSize.height * 0.02)
        return clickItCompany(of: piece).neighbours.filter { ids in
            guard let id = ids.first, let box = drawnThen.seenBox(of: id) else { return false }
            return box.intersects(frame)
        }
    }

    /// Where a layer is SEEN on the canvas at `ms`, turns, depth and the
    /// camera included: the box round its drawn corners.
    public func seenBox(of id: UUID, atDocumentTimeMS ms: Int) -> CGRect? {
        let drawn = drawn(atTimeMS: ms)
        return drawn.seenBox(of: id)
    }

    /// Where a layer is seen in this (drawn) document.
    func seenBox(of id: UUID) -> CGRect? {
        if let quad = drawnQuad(of: id) { return Space3D.bounds(of: quad) }
        guard let layer = layer(id: id), let origin = parentOrigin(of: id) else { return nil }
        let corners = layer.transformedCorners.map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }
        let box = Space3D.bounds(of: corners)
        return box.isNull ? nil : box
    }

    /// Click It: the piece `id` stands for is clicked, as a performance. From
    /// `ms` the camera moves in until the piece fills `frameShare` of the
    /// frame, the pointer comes in by a way of its own and presses it at
    /// `ms + leadMS` (on the nearest beat of `beatsMS` within reach), the
    /// piece springs up off its surface with its shadow, and its neighbours
    /// step back as `neighbours` says. Returns the pointer's id.
    @discardableResult
    public mutating func clickIt(_ id: UUID, atDocumentTimeMS ms: Int, neighbours: ClickNeighbours = .vanish,
                                 beatsMS: [Int] = []) -> Result<UUID, AgentToolError> {
        guard let piece = clickItPiece(for: id), let setID = parentID(of: piece) else {
            return .failure(AgentToolError("Click It needs a piece of a rebuilt screen picked, in a video: "
                                           + "rebuild a screenshot as pieces first."))
        }
        var root = setID
        while let up = parentID(of: root) { root = up }
        guard let rootTime = layer(id: root)?.time else {
            return .failure(AgentToolError("Click It needs the set to be on the timeline."))
        }
        // The press: the lead after the playhead, on a beat where one is near.
        var press = ms + ClickPerformance.leadMS
        if let beat = beatsMS.min(by: { abs($0 - press) < abs($1 - press) }),
           abs(beat - press) <= ClickPerformance.beatReachMS {
            press = beat
        }
        let rest = press + ClickPerformance.springMS.rest
        guard press - ms >= 900, rest + 200 <= rootTime.outMS, ms >= rootTime.inMS else {
            return .failure(AgentToolError("Click It needs about \(Double(ClickPerformance.leadMS + 700) / 1000) s "
                                           + "of the set on the timeline after the playhead."))
        }
        let before = self
        if light == nil { light = .standard }
        keepClickSetInSpace(root: root, set: setID)
        frameClick(on: piece, root: root, from: ms, press: press)
        let company = clickItCompany(of: piece)
        pop([piece] + company.riders, at: press)
        stepBack(clickItNeighbours(of: piece, atDocumentTimeMS: press), neighbours, at: press)
        switch pointClick(on: piece, from: ms, press: press, company: company, beatsMS: beatsMS) {
        case .success(let pointer): return .success(pointer)
        case .failure(let error):
            self = before
            return .failure(error)
        }
    }

    private mutating func keepClickSetInSpace(root: UUID, set: UUID) {
        for id in Set([root, set]) {
            updateLayer(id: id) { layer in
                guard var group = layer.group, group.keeps3D != true else { return }
                group.keeps3D = true
                layer.content = .group(group)
            }
        }
    }

    /// Keys on `id` for `property`, adding to any it has: the first holding
    /// what it shows then. Nothing where the layer cannot key it.
    private mutating func keyClick(_ id: UUID, _ property: MotionProperty, _ keys: [AgentKey]) {
        guard !keys.isEmpty else { return }
        _ = agentSetKeys(AgentSetKeys(layer: id.uuidString, property: property, keys: keys))
    }

    private func numberShown(_ id: UUID, _ property: MotionProperty, at ms: Int) -> Double? {
        if property.isSpace { return spaceValue(property, layerID: id, atDocumentTimeMS: ms) }
        guard case let .number(n)? = keyedValue(layerID: id, .motion(property), atDocumentTimeMS: ms) else { return nil }
        return n
    }

    /// The camera: the set grows and moves so the piece fills its share of
    /// the frame at the press, centred on the frame point, and drifts in after.
    private mutating func frameClick(on piece: UUID, root: UUID, from ms: Int, press: Int) {
        let arrive = press - ClickPerformance.cameraEarlyMS
        guard let rootLayer = layer(id: root), rootLayer.time.map({ press + ClickPerformance.driftMS <= $0.outMS }) != nil,
              case let .point(origin)? = keyedValue(layerID: root, .motion(.position), atDocumentTimeMS: ms),
              let scale0 = numberShown(root, .scale, at: ms),
              let seen = seenBox(of: piece, atDocumentTimeMS: arrive),
              let whole = seenBox(of: root, atDocumentTimeMS: arrive) else { return }
        let W = canvasSize.width, H = canvasSize.height
        let share = max(seen.width / W, seen.height / H)
        guard share > 0 else { return }
        let grow = min(ClickPerformance.mostGrowth, max(1, ClickPerformance.frameShare / Double(share)))
        let target = CGPoint(x: W * ClickPerformance.framePoint.x, y: H * ClickPerformance.framePoint.y)
        let middle = CGPoint(x: whole.midX, y: whole.midY)
        var offset = CGPoint(x: target.x - middle.x - CGFloat(grow) * (seen.midX - middle.x),
                             y: target.y - middle.y - CGFloat(grow) * (seen.midY - middle.y))
        let endMS = min(press + ClickPerformance.driftMS, (rootLayer.time?.outMS ?? press) - 1)
        func write(_ offset: CGPoint) {
            let home = CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)
            // The drift carries on toward the piece, so the push holds it framed.
            let driftGrow = ClickPerformance.drift
            // Grown further about the set's middle, the piece would slide
            // away from the frame point; this much keeps it there.
            let mid = CGPoint(x: middle.x + offset.x, y: middle.y + offset.y)
            let drifted = CGPoint(x: home.x + (target.x - mid.x) * CGFloat(1 - driftGrow),
                                  y: home.y + (target.y - mid.y) * CGFloat(1 - driftGrow))
            keyClick(root, .position, [AgentKey(atMS: ms, value: .point(origin), curve: .easeInOut),
                                       AgentKey(atMS: arrive, value: .point(home), curve: .linear),
                                       AgentKey(atMS: endMS, value: .point(drifted))])
            keyClick(root, .scale, [AgentKey(atMS: ms, value: .number(scale0), curve: .easeInOut),
                                    AgentKey(atMS: arrive, value: .number(scale0 * grow), curve: .linear),
                                    AgentKey(atMS: endMS, value: .number(scale0 * grow * driftGrow))])
        }
        write(offset)
        // The set may be turned and deep, so the first guess is read back
        // where it is seen and corrected.
        for _ in 0..<2 {
            guard let now = seenBox(of: piece, atDocumentTimeMS: arrive) else { break }
            let miss = CGPoint(x: target.x - now.midX, y: target.y - now.midY)
            guard hypot(miss.x, miss.y) > 2 else { break }
            offset.x += miss.x
            offset.y += miss.y
            write(offset)
        }
    }

    /// The pop: forward with a spring, past, back under, onto the lift.
    private mutating func pop(_ ids: [UUID], at press: Int) {
        let lift = liftInPlace(of: ids.first, at: press)
        let (peak, dip, rest) = ClickPerformance.springMS
        for id in ids {
            guard let d = spaceValue(.depth, layerID: id, atDocumentTimeMS: press) else { continue }
            keyClick(id, .depth, [AgentKey(atMS: press, value: .number(d), curve: .easeOut),
                                  AgentKey(atMS: press + peak, value: .number(d + lift * ClickPerformance.springPeak),
                                           curve: .easeInOutSine),
                                  AgentKey(atMS: press + dip, value: .number(d + lift * ClickPerformance.springDip),
                                           curve: .easeInOutSine),
                                  AgentKey(atMS: press + rest, value: .number(d + lift))])
        }
    }

    /// How far forward a lift is, in the space of the piece `id`: the
    /// camera grows the set, and a depth inside a grown set is seen grown with
    /// it, so the lift is divided by everything above the piece is grown by
    /// at `ms`, and is seen the same however close the camera is.
    func liftInPlace(of id: UUID?, at ms: Int) -> Double {
        var grown = 1.0
        var up = id.flatMap { parentID(of: $0) }
        while let holder = up {
            if case let .number(n)? = keyedValue(layerID: holder, .motion(.scale), atDocumentTimeMS: ms), n > 0 {
                grown *= n / 100
            }
            up = parentID(of: holder)
        }
        return ClickPerformance.liftShare * Double(max(canvasSize.width, canvasSize.height)) / max(grown, 0.01)
    }

    /// The neighbours step back, nearest first.
    private mutating func stepBack(_ groups: [[UUID]], _ way: ClickNeighbours, at press: Int) {
        guard way != .stay else { return }
        let lift = liftInPlace(of: groups.first?.first, at: press)
        for (n, ids) in groups.enumerated() {
            let start = press + ClickPerformance.neighbourDelayMS + n * ClickPerformance.staggerMS
            let end = start + ClickPerformance.stepMS
            for id in ids {
                func move(_ property: MotionProperty, to value: Double) {
                    guard let now = numberShown(id, property, at: start) else { return }
                    keyClick(id, property, [AgentKey(atMS: start, value: .number(now), curve: .easeIn),
                                            AgentKey(atMS: end, value: .number(value))])
                }
                let opacity = numberShown(id, .opacity, at: start) ?? 100
                switch way {
                case .vanish:
                    move(.opacity, to: 0)
                    move(.scale, to: (numberShown(id, .scale, at: start) ?? 100) * ClickPerformance.vanishScale)
                case .dim:
                    move(.opacity, to: min(opacity, ClickPerformance.dimOpacity))
                    move(.blur, to: ClickPerformance.dimBlur)
                case .drop:
                    move(.depth, to: (numberShown(id, .depth, at: start) ?? 0) - lift)
                    move(.opacity, to: min(opacity, ClickPerformance.dropOpacity))
                case .stay: break
                }
            }
        }
    }

    /// The pointer: the document's own where it is free by then, or a new
    /// one, coming in by a way planned over the pieces on screen.
    private mutating func pointClick(on piece: UUID, from ms: Int, press: Int,
                                     company: (riders: [UUID], neighbours: [[UUID]]),
                                     beatsMS: [Int]) -> Result<UUID, AgentToolError> {
        guard let seen = seenBox(of: piece, atDocumentTimeMS: press) else {
            return .failure(AgentToolError("Click It could not find where the piece is seen at the press."))
        }
        // A hand presses inside a button, a little below and right of its middle.
        let spot = CGPoint(x: seen.midX + seen.width * 0.12, y: seen.midY + seen.height * 0.14)
        let height = max(PointerRig.smallestHeight, Double(canvasSize.height) * PointerRig.heightShare)
        let existing = pointerLayers.first { layer in
            guard let last = layer.pointer?.clicks.last else { return false }
            return last.atMS + PointerRig.closestClicksMS <= press
                && !(layer.pointer?.clicks.contains { $0.atMS > press } ?? false)
        }
        let rig = existing?.pointer
        let previous = rig?.clicks.last
        let from = previous?.point ?? CGPoint(x: spot.x + height * 2.6, y: spot.y + height * 3.4)
        let depart = max(PointerRig.earliestDeparture(after: previous), ms)
        // What it might hover over: the neighbours, the siblings and the
        // pieces riding on the surface, where they are seen at the press.
        var candidates: [CGPoint] = []
        var seenIDs = Set<UUID>([piece])
        if let parent = parentID(of: piece), let siblings = layer(id: parent)?.group?.children {
            let drawnThen = drawn(atTimeMS: press)
            for sibling in siblings where !seenIDs.contains(sibling.id) && sibling.isVisible {
                seenIDs.insert(sibling.id)
                if let box = drawnThen.seenBox(of: sibling.id), box.width > 4, box.height > 4,
                   box.width < canvasSize.width * 0.8 {
                    candidates.append(CGPoint(x: box.midX, y: box.midY))
                }
            }
        }
        let rigHeight = rig?.height ?? height
        let stops = PointerDance.stops(from: from, to: spot, candidates: candidates, departMS: depart,
                                       arriveMS: press - PointerRig.settleMS, height: rigHeight,
                                       frame: canvasSize, seed: PointerDance.seed(piece, press), beats: beatsMS)
        let click = PointerRigClick(atMS: press, point: spot, via: stops, departMS: depart)
        if let existing {
            return setPointer(existing.id) { $0.clicks.append(click) }.map { existing.id }
        }
        return addPointer(clicks: [click], height: height, enterFrom: from)
    }
}

// MARK: - Reading one back

/// A click performance measured from the document, in the terms the
/// reference was measured in (`ClickPerformanceBar`).
public struct ClickPerformanceReading: Hashable, Sendable {
    /// How often the pointer's way in changes direction (by 40 degrees or
    /// more), per second, over the 1.4 s before it settles.
    public var directionChangesPerSecond: Double
    /// How often it hovers (stops for a tenth of a second or more) per second.
    public var hoversPerSecond: Double
    /// How far it swings round in the picture's plane as it presses, degrees.
    public var pressTurn: Double
    /// How far it tips into the press, degrees.
    public var pressTip: Double
    /// How much smaller it is at the bottom of the press, 0 to 1.
    public var squash: Double
    /// How much bigger the clicked piece is seen at its highest than at the
    /// press, 0 is none.
    public var lift: Double
    /// How far past its lift it springs, as a share of the lift.
    public var overshoot: Double
    /// From the press until it rests within 5% of its lift.
    public var settleMS: Int
    /// How far the scene light throws its shadow once it rests, as a share
    /// of the frame's height, and how soft (blur over the canvas's height).
    public var shadowOffset: Double
    public var shadowBlur: Double
    /// The pieces like it, and how many of them stepped back.
    public var neighbours: Int
    public var neighboursSteppedBack: Int
    /// How long after the press the first one starts to go, nil where none does.
    public var neighbourStartMS: Int?
    /// How much of the frame the piece fills at the press, its long way.
    public var frameShare: Double
}

/// The reference's ranges, read off the Designer Image Creator beat at 12 and
/// 15 frames a second on 2026-12-04 (the task's audit has the frames).
public struct ClickPerformanceBar: Sendable {
    public var directionChangesPerSecond: ClosedRange<Double> = 1.5...5
    public var pressTurn: ClosedRange<Double> = 8...35
    public var squash: ClosedRange<Double> = 0.08...0.25
    public var lift: ClosedRange<Double> = 0.03...0.3
    public var overshoot: ClosedRange<Double> = 0.1...0.6
    public var settleMS: ClosedRange<Int> = 200...700
    public var shadowOffset: ClosedRange<Double> = 0.012...0.08
    public var neighbourStartMS: ClosedRange<Int> = 0...250
    public var frameShare: ClosedRange<Double> = 0.14...0.6

    public static let reference = ClickPerformanceBar()

    /// What falls outside the reference's ranges, in words; empty passes.
    public func misses(_ r: ClickPerformanceReading) -> [String] {
        var out: [String] = []
        func check<T: Comparable>(_ name: String, _ value: T, _ range: ClosedRange<T>) {
            if !range.contains(value) { out.append("\(name) \(value) outside \(range.lowerBound)...\(range.upperBound)") }
        }
        check("direction changes per second", r.directionChangesPerSecond, directionChangesPerSecond)
        check("press turn", r.pressTurn, pressTurn)
        check("squash", r.squash, squash)
        check("lift", r.lift, lift)
        check("overshoot", r.overshoot, overshoot)
        check("settle ms", r.settleMS, settleMS)
        check("shadow offset", r.shadowOffset, shadowOffset)
        check("frame share", r.frameShare, frameShare)
        if r.neighbours == 0 || r.neighboursSteppedBack < r.neighbours {
            out.append("neighbours stepped back \(r.neighboursSteppedBack) of \(r.neighbours)")
        }
        if let start = r.neighbourStartMS { check("neighbour start ms", start, neighbourStartMS) } else {
            out.append("no neighbour moves")
        }
        return out
    }
}

extension PhotonzDocument {

    /// Click `index` of the pointer `pointerID`, on the piece `pieceID`,
    /// measured. Nil where either is missing.
    public func readClickPerformance(pointer pointerID: UUID, click index: Int,
                                     piece pieceID: UUID) -> ClickPerformanceReading? {
        guard let pointer = layer(id: pointerID), let rig = pointer.pointer, rig.clicks.indices.contains(index),
              layer(id: pieceID) != nil else { return nil }
        let press = rig.clicks[index].atMS
        let h = rig.height
        let tipInBox = PointerRig.tipInBox(height: h)
        func tip(_ ms: Int) -> CGPoint? {
            guard case let .point(corner)? = keyedValue(layerID: pointerID, .motion(.position), atDocumentTimeMS: ms)
            else { return nil }
            return CGPoint(x: corner.x + tipInBox.x, y: corner.y + tipInBox.y)
        }
        func number(_ id: UUID, _ property: MotionProperty, _ ms: Int) -> Double {
            if property.isSpace { return spaceValue(property, layerID: id, atDocumentTimeMS: ms) ?? 0 }
            if case let .number(n)? = keyedValue(layerID: id, .motion(property), atDocumentTimeMS: ms) { return n }
            return property == .scale || property == .opacity ? 100 : 0
        }
        // The way in, sampled at 30 a second.
        let settled = press - PointerRig.settleMS
        let from = max(settled - 1400, rig.span?.inMS ?? 0)
        let step = 33
        let samples = stride(from: from, through: settled, by: step).compactMap(tip)
        let moving = h * 0.02
        var changes = 0, hovers = 0
        var stillRun = 0
        var everMoved = false
        // The way it is heading wherever it is moving; a hover between two
        // runs is no heading at all, so a turn taken during a hover counts.
        var heading: Double?
        for (a, b) in zip(samples, samples.dropFirst()) {
            let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
            let speed = hypot(dx, dy)
            if speed < h * 0.008 {
                stillRun += 1
                if stillRun == 3 && everMoved { hovers += 1 }
            } else {
                stillRun = 0
                everMoved = true
            }
            guard speed > moving else { continue }
            let now = atan2(dy, dx) * 180 / .pi
            if let was = heading {
                var turn = abs(now - was).truncatingRemainder(dividingBy: 360)
                if turn > 180 { turn = 360 - turn }
                if turn >= 40 { changes += 1; heading = now }
            } else {
                heading = now
            }
        }
        let seconds = max(Double(settled - from) / 1000, 0.1)
        // The press.
        let pressTurn = abs(number(pointerID, .rotation, press) - number(pointerID, .rotation, press - PointerRig.pressDownMS))
        let pressTip = abs(number(pointerID, .rotationX, press) - number(pointerID, .rotationX, press - PointerRig.pressDownMS))
        let squash = 1 - number(pointerID, .scale, press) / max(number(pointerID, .scale, press - PointerRig.pressDownMS), 1)
        // The pop.
        let d0 = number(pieceID, .depth, press)
        let depths = stride(from: press, through: press + 900, by: 10).map { ($0, number(pieceID, .depth, $0)) }
        let final = depths.last?.1 ?? d0
        let peak = depths.map(\.1).max() ?? d0
        let liftDepth = final - d0
        let overshoot = liftDepth > 0.5 ? (peak - final) / liftDepth : 0
        let settle = liftDepth > 0.5
            ? (depths.last { abs($0.1 - final) > 0.05 * liftDepth }.map { $0.0 - press } ?? 0) : 0
        let peakMS = depths.max { $0.1 < $1.1 }?.0 ?? press
        var lift = 0.0
        if let a = seenBox(of: pieceID, atDocumentTimeMS: press), let b = seenBox(of: pieceID, atDocumentTimeMS: peakMS),
           a.width > 0 {
            lift = Double(b.width / a.width) - 1
        }
        let shadow = liftDepth > 0.5 ? (light?.cast(gap: liftDepth).last) : nil
        let H = Double(max(canvasSize.height, 1))
        let shadowOffset = shadow.map { Double(hypot($0.offset.width, $0.offset.height)) / H } ?? 0
        let shadowBlur = shadow.map { $0.blur / H } ?? 0
        // The neighbours.
        let groups = clickItNeighbours(of: pieceID, atDocumentTimeMS: press)
        var stepped = 0
        var firstMove: Int?
        for ids in groups {
            guard let id = ids.first else { continue }
            let o0 = number(id, .opacity, press - 100), o1 = number(id, .opacity, press + 700)
            let b0 = number(id, .blur, press - 100), b1 = number(id, .blur, press + 700)
            let z0 = number(id, .depth, press - 100), z1 = number(id, .depth, press + 700)
            if o0 - o1 >= 40 || b1 - b0 >= 3 || z0 - z1 >= 10 { stepped += 1 }
            for t in stride(from: press - 100, through: press + 700, by: 10) {
                let moved = abs(number(id, .opacity, t) - o0) > 2 || abs(number(id, .blur, t) - b0) > 0.3
                    || abs(number(id, .depth, t) - z0) > 1
                if moved { firstMove = min(firstMove ?? .max, t - press); break }
            }
        }
        var share = 0.0
        if let box = seenBox(of: pieceID, atDocumentTimeMS: press) {
            share = max(Double(box.width / canvasSize.width), Double(box.height / canvasSize.height))
        }
        return ClickPerformanceReading(
            directionChangesPerSecond: Double(changes) / seconds, hoversPerSecond: Double(hovers) / seconds,
            pressTurn: pressTurn, pressTip: pressTip, squash: squash, lift: lift, overshoot: overshoot,
            settleMS: settle, shadowOffset: shadowOffset, shadowBlur: shadowBlur, neighbours: groups.count,
            neighboursSteppedBack: stepped, neighbourStartMS: firstMove.map { max(0, $0) }, frameShare: share)
    }
}
