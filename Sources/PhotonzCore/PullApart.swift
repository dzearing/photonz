import CoreGraphics
import Foundation

// A capture rebuilt as pieces, pulled apart in depth and put back together:
// the exploded view launch films use, where a screen's panels, cards and
// labels float forward off it by how deep they sit and then settle back.
//
// Rebuild as Pieces (`rebuildAsPieces`) lands the repaired capture and every
// piece in ONE group, so the set turns as one. Pull Apart turns that group a
// little toward the viewer and moves each piece forward of the thing it sits
// on by one step; Put Back Together brings them all home. In a video both are
// keys from the playhead to a second later, so they play as a move; on a
// picture they are simply the pieces' values.
//
// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.

/// What the three commands are called, in every menu and for an agent.
public enum RebuildAsPieces {
    public static let title = "Rebuild as Pieces"
    public static let pullApartTitle = "Pull Apart"
    public static let putBackTitle = "Put Back Together"
    public static let simplifyTitle = "Simplify"
    public static let pullOutTitle = "Pull Out"
}

/// Simplify, for a hero shot: launch films show a screen with less on it and
/// bigger type than the real one. The pieces somebody picks go out of sight
/// and every line of words left in the set grows by `typeScale`, from its own
/// left edge and on its own line, in one step.
public enum Simplify {
    /// A quarter bigger: enough to read on a phone in a film, little enough
    /// that a row of labels still fits the row it came from.
    public static let typeScale: Double = 1.25

    /// Runs on one line that are this close, in heights of the shorter one,
    /// are one phrase: a rebuild splits "Capture Full Screen" into two runs
    /// wherever the gap between words is a little wider than the rest.
    static let phraseGap: CGFloat = 0.6
    /// Lines stacked this close, in heights, are one block of words (a label
    /// that wraps onto a second line).
    static let lineGap: CGFloat = 0.5
    /// The least a block grows, or it is left as it was: a label hemmed in
    /// by its neighbours a few per cent bigger reads no better and only risks
    /// its words no longer fitting their box.
    static let leastGrowth: CGFloat = 1.1

    /// One piece Simplify grows: its new box and how much its type grows.
    struct Grown: Equatable {
        let frame: CGRect
        let scale: CGFloat
    }

    /// How every line of words among `siblings` grows (`ids` the ones that
    /// do), each block of them as one: a phrase split into runs and a label
    /// wrapped onto two lines grow like one piece of type, so the space
    /// between their parts grows with them and they never run into each other.
    /// A block grows by `scale` from its left edge, about its middle line, as
    /// far as it can up to `scale` without running into anything beside it
    /// that it was clear of, or out of the piece it sits on.
    ///
    /// `measure` is how wide a line of words is set at a size, where the
    /// caller can say (the app measures with the face itself): a grown line
    /// that stays on one line is never narrower than its words, so it is never
    /// cut short, and the runs after it on its line move along to make room.
    ///
    /// `isPlain` says whether the capture under a box is plain page, nothing
    /// lifted from it counted (`excluding`): a line never grows over words or
    /// edges the rebuild left painted on the capture.
    static func layout(_ siblings: [Layer], growing ids: Set<UUID>, ignoring: Set<UUID>,
                       scale: CGFloat, measure: ((TextContent) -> CGFloat)? = nil,
                       isPlain: ((CGRect, [CGRect]) -> Bool)? = nil) -> [UUID: Grown] {
        let words = siblings.filter { ids.contains($0.id) }
        guard !words.isEmpty else { return [:] }
        let blocks = Self.blocks(words.map(\.frame))
        let others = siblings.filter { !ids.contains($0.id) && !ignoring.contains($0.id) && $0.isVisible }
        func grown(_ block: [Int], _ s: CGFloat) -> [CGRect] {
            let union = block.reduce(CGRect.null) { $0.union(words[$1].frame) }
            let (ax, ay) = (union.minX, union.midY)
            var out = block.map { index -> CGRect in
                let f = words[index].frame
                let midY = ay + (f.midY - ay) * s
                var width = f.width * s
                if let measure, var text = words[index].text {
                    text.fontSize *= s
                    width = max(width, measure(text))
                }
                return CGRect(x: ax + (f.minX - ax) * s, y: midY - f.height * s / 2,
                              width: width, height: f.height * s)
            }
            // A run that came out wider than it scaled pushes the runs after
            // it on its line along, keeping the gap between them.
            let order = block.indices.sorted { words[block[$0]].frame.minX < words[block[$1]].frame.minX }
            for (place, b) in order.enumerated() {
                let next = words[block[b]].frame
                for a in order[..<place] {
                    let was = words[block[a]].frame
                    let rise = min(was.maxY, next.maxY) - max(was.minY, next.minY)
                    guard rise >= min(was.height, next.height) * 0.5 else { continue }
                    let gap = (next.minX - was.maxX) * s
                    out[b].origin.x = max(out[b].minX, out[a].maxX + gap)
                }
            }
            return out
        }
        func area(_ a: CGRect, _ b: CGRect) -> CGFloat {
            let i = a.intersection(b)
            return i.isNull ? 0 : i.width * i.height
        }
        // Where pieces were lifted, the capture is patched plain already.
        let lifted = siblings.filter { !ignoring.contains($0.id) }.map(\.frame)
        var out: [UUID: Grown] = [:]
        for (number, block) in blocks.enumerated() {
            let before = block.reduce(CGRect.null) { $0.union(words[$1].frame) }
            // The pieces it sits on: it stays on them.
            let holders = others.filter { $0.frame.insetBy(dx: -1, dy: -1).contains(before) }.map(\.frame)
            let obstacles = others.filter { other in
                !other.frame.insetBy(dx: -1, dy: -1).contains(before)
            }.map(\.frame)
            let otherBlocks = blocks.enumerated().filter { $0.offset != number }.map(\.element)
            func fits(_ s: CGFloat) -> Bool {
                let mine = grown(block, s)
                let box = mine.reduce(CGRect.null) { $0.union($1) }
                for holder in holders where !holder.insetBy(dx: -1, dy: -1).contains(box) { return false }
                for obstacle in obstacles where area(box, obstacle) > area(before, obstacle) + 0.5 { return false }
                for other in otherBlocks {
                    let theirs = grown(other, s).reduce(CGRect.null) { $0.union($1) }
                    let was = other.reduce(CGRect.null) { $0.union(words[$1].frame) }
                    if area(box, theirs) > area(before, was) * s * s + 0.5 { return false }
                }
                // Last, as it is the one that reads pixels.
                if let isPlain, !mine.allSatisfy({ isPlain($0, lifted) }) { return false }
                return true
            }
            var s = scale
            while s >= leastGrowth, !fits(s) { s -= 0.01 }
            guard s >= leastGrowth else { continue }
            for (index, frame) in zip(block, grown(block, s)) {
                out[words[index].id] = Grown(frame: frame, scale: s)
            }
        }
        return out
    }

    /// Whether the capture `plate`, drawn at `frame`, is plain page inside
    /// `rect` (both in the set's points), leaving out what lies in `excluding`:
    /// no more than a few pixels standing out from the rest, where a letter
    /// or a control still painted there is a crowd of them.
    static func isPlain(_ plate: LumaField, drawnAt frame: CGRect, inside rect: CGRect,
                        excluding: [CGRect]) -> Bool {
        guard plate.width > 0, frame.width > 0, frame.height > 0 else { return true }
        let sx = CGFloat(plate.width) / frame.width, sy = CGFloat(plate.height) / frame.height
        let area = rect.intersection(frame)
        guard !area.isNull, area.width > 0, area.height > 0 else { return true }
        let x0 = max(0, Int(((area.minX - frame.minX) * sx).rounded(.down)))
        let x1 = min(plate.width, Int(((area.maxX - frame.minX) * sx).rounded(.up)))
        let y0 = max(0, Int(((area.minY - frame.minY) * sy).rounded(.down)))
        let y1 = min(plate.height, Int(((area.maxY - frame.minY) * sy).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return true }
        let excluding = excluding.filter { $0.intersects(area) }
        var values: [UInt8] = []
        values.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 {
            let py = frame.minY + (CGFloat(y) + 0.5) / sy
            for x in x0..<x1 {
                let point = CGPoint(x: frame.minX + (CGFloat(x) + 0.5) / sx, y: py)
                if excluding.contains(where: { $0.contains(point) }) { continue }
                values.append(plate.samples[y * plate.width + x])
            }
        }
        guard values.count > 8 else { return true }
        var counts = [Int](repeating: 0, count: 256)
        for value in values { counts[Int(value)] += 1 }
        var seen = 0, median = 0
        for (value, count) in counts.enumerated() {
            seen += count
            if seen * 2 >= values.count { median = value; break }
        }
        let standing = values.reduce(0) { $0 + (abs(Int($1) - median) > plainSpread ? 1 : 0) }
        return standing <= max(3, values.count / 100)
    }

    /// How far a pixel's brightness may stand from the page's before it is
    /// something painted there: well over the step between a panel and the
    /// page behind it, well under any word.
    static let plainSpread = 48

    /// `frames` gathered into blocks of words that read as one: runs on one
    /// line with a word's gap between them, and lines stacked a line's gap
    /// apart that start together or overlap.
    static func blocks(_ frames: [CGRect]) -> [[Int]] {
        var parent = Array(frames.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        for i in frames.indices {
            for j in frames.indices where j > i {
                let (a, b) = (frames[i], frames[j])
                let height = min(a.height, b.height)
                guard height > 0 else { continue }
                let rise = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                let span = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                let oneLine = rise >= height * 0.5 && -span <= height * phraseGap
                let stacked = span >= min(a.width, b.width) * 0.5 && -rise <= height * lineGap
                    && rise < height * 0.5
                if oneLine || stacked { parent[root(j)] = root(i) }
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in frames.indices { groups[root(i), default: []].append(i) }
        return groups.keys.sorted().compactMap { groups[$0] }
    }
}

public enum PullApart {
    /// How far the set tips (top edge away), in degrees, so depth reads.
    /// Kept small: tipped further, every piece standing forward rides up the
    /// screen over the one above it (22 put each card's first row on top of
    /// the heading over the card).
    public static let tip: Double = 10
    /// And swings (right edge away), in degrees: the turn that shows the
    /// layers stacking up, since a sideways turn slides a forward piece
    /// along its own row rather than onto the next one.
    public static let swing: Double = 26
    /// How long the move takes in a video.
    public static let durationMS = 1000

    /// The step between one level and the next, in points: eight per cent of
    /// the canvas's long side, so a 2x capture comes apart as far as a 1x one
    /// looks, and never under twelve points. Four per cent (the first build)
    /// moved a piece about fifteen pixels against the screen behind it once
    /// the set was turned and pushed back: on a 1080p reel the set read as
    /// one tilted sheet with nothing coming off it.
    public static func spacing(for canvas: CGSize) -> Double {
        max(12, (0.08 * Double(max(canvas.width, canvas.height))).rounded())
    }

    /// How far the whole set moves back while it is apart, in points: a
    /// third of the canvas's long side, so the turned set and the pieces
    /// standing off it still fit in the frame.
    public static func pushBack(for canvas: CGSize) -> Double {
        -(Double(max(canvas.width, canvas.height)) / 3).rounded()
    }

    /// Whether `child` is the body of the group holding `siblings`: the
    /// bottom layer, not a group, covering most of what the group covers. A
    /// card's fill and the capture under a rebuilt screen are bodies; they
    /// stay where the group is rather than coming forward off themselves.
    static func isBody(_ child: Layer, at index: Int, among siblings: [Layer]) -> Bool {
        guard index == 0, !child.isGroup, siblings.count > 1 else { return false }
        let union = siblings.dropFirst().reduce(child.frame) { $0.union($1.frame) }
        let covered = child.frame.width * child.frame.height
        let whole = union.width * union.height
        return whole > 0 && covered / whole >= 0.8
    }

    /// How long one piece takes to come off (or go home) in a video.
    public static let pieceMS = 700
    /// How much later each level starts than the one it sits on: the card
    /// comes off, then the row on it, then the row's words.
    public static let levelDelayMS = 150
    /// How much later the bottom of the screen starts than the top, so a
    /// level comes off as a wave down the screen rather than as one slab.
    public static let sweepMS = 300
    /// The most levels that wait on one another; deeper ones keep the last
    /// one's start so the move never outgrows `wholeMoveMS`.
    static let staggeredLevels = 4
    /// From the playhead to the last piece settling, in a video.
    public static let wholeMoveMS = pieceMS + sweepMS + levelDelayMS * (staggeredLevels - 1)

    /// One piece in the plan: where it stands off what holds it, how deep it
    /// sits in the screen (1 for a piece on the screen itself), and how far
    /// down the screen its middle is, 0 at the top to 1 at the bottom.
    struct Step {
        let id: UUID
        let depth: Double
        let level: Int
        let down: Double

        /// When this piece starts coming off, after the playhead.
        var outDelayMS: Int {
            PullApart.levelDelayMS * min(max(level - 1, 0), PullApart.staggeredLevels - 1)
                + Int((down * Double(PullApart.sweepMS)).rounded())
        }
        /// When it starts going home: the deepest first, so it is the
        /// reverse of coming off and a card never lands over its own words.
        func backDelayMS(deepest: Int) -> Int {
            let levels = min(max(deepest - 1, 0), PullApart.staggeredLevels - 1)
            return PullApart.levelDelayMS * (levels - min(max(level - 1, 0), levels))
                + Int((down * Double(PullApart.sweepMS)).rounded())
        }
    }

    /// How many of `siblings` (other than the body) this child lies on: a
    /// sibling whose box holds its box and is bigger. In a set rebuilt from
    /// pixels alone every piece is a sibling of every other, so this is the
    /// only way the words on a row on a card can know they sit three deep.
    static func restsOn(_ index: Int, among siblings: [Layer], body: Int?) -> Int {
        let box = siblings[index].localBounds.standardized
        let area = box.width * box.height
        guard area > 0 else { return 0 }
        var count = 0
        for (other, sibling) in siblings.enumerated() where other != index && other != body && sibling.isVisible
            && !sibling.isWords {
            let holder = sibling.localBounds.standardized.insetBy(dx: -1, dy: -1)
            guard holder.width * holder.height > area * 1.05 || holder.width * holder.height > area + 4 else { continue }
            if holder.contains(box) { count += 1 }
        }
        return count
    }

    /// Every layer inside `group` with the depth it takes when pulled apart,
    /// measured from the layer holding it, and every group inside that has to
    /// keep its pieces in space for the nesting to show (only one that draws
    /// straight through can; any other comes forward whole). A piece stands one
    /// step forward of the piece it lies on, whether that piece holds it (a
    /// card that is a group) or only lies under it (a flat set).
    static func plan(_ group: Layer, spacing: Double, canvas: CGSize) -> (steps: [Step], groups: [UUID]) {
        var steps: [Step] = []
        var groups: [UUID] = [group.id]
        let height = max(Double(canvas.height), 1)
        func walk(_ holder: Layer, level: Int, origin: CGPoint) {
            guard let children = holder.group?.children else { return }
            let body = children.indices.first { isBody(children[$0], at: $0, among: children) }
            let inside = CGPoint(x: origin.x + holder.frame.minX, y: origin.y + holder.frame.minY)
            var stepAt: [Int: Step] = [:]
            // When the screen came apart into panels, words on none of them
            // (a heading on the window itself) stand level with the panels:
            // left on the screen, the panels riding up as the set tips cover
            // them. When only words came off, they stay on the screen.
            let standsWithThePanels = Self.cameApartIntoPanels(children, body: body)
            // Boxes first, so a line of words can take the step of the box it
            // lies on, whichever order the two were stacked in.
            let order = children.indices.filter { !children[$0].isWords } + children.indices.filter { children[$0].isWords }
            for index in order {
                let child = children[index]
                let midY = Double(child.localBounds.midY + inside.y)
                let step: Step
                if child.isWords {
                    // Words ride the piece they lie on: same depth, same moment.
                    // A label a step forward of its button is seen beside it
                    // once the set is turned, and words lifted off a panel that
                    // stayed in the capture float off a row still painted there.
                    let rider = wordsHolder(index, among: children, body: body).flatMap { stepAt[$0] }
                    let own = min(max(midY / height, 0), 1)
                    if let rider {
                        step = Step(id: child.id, depth: rider.depth, level: rider.level, down: rider.down)
                    } else if standsWithThePanels {
                        step = Step(id: child.id, depth: spacing, level: level + 1, down: own)
                    } else {
                        step = Step(id: child.id, depth: 0, level: level, down: own)
                    }
                } else {
                    let rests = index == body ? 0 : 1 + restsOn(index, among: children, body: body)
                    step = Step(id: child.id, depth: Double(rests) * spacing, level: level + rests,
                                down: min(max(midY / height, 0), 1))
                }
                stepAt[index] = step
                steps.append(step)
                guard child.isGroup else { continue }
                // A card with a look of its own (a shadow, a corner, an edge)
                // is drawn as ONE flat picture before it is turned, so what it
                // holds cannot stand off it: pushed forward inside it, its
                // words came out enlarged and cut off at its edge. It comes
                // forward whole, everything on it riding along flat.
                guard child.drawsStraightThrough else {
                    for piece in child.selfAndDescendants.dropFirst() {
                        steps.append(Step(id: piece.id, depth: 0, level: step.level, down: step.down))
                    }
                    continue
                }
                groups.append(child.id)
                walk(child, level: step.level, origin: inside)
            }
        }
        walk(group, level: 0, origin: .zero)
        return (steps, groups)
    }

    /// Whether `siblings` came apart into panels: the boxes lying on nothing
    /// but the body cover at least `panelShare` of it (of the group, with no
    /// body).
    static func cameApartIntoPanels(_ siblings: [Layer], body: Int?) -> Bool {
        let whole: CGRect = body.map { siblings[$0].localBounds.standardized }
            ?? siblings.reduce(CGRect.null) { $0.union($1.localBounds) }
        let area = whole.width * whole.height
        guard area > 0 else { return false }
        var covered: CGFloat = 0
        for (index, sibling) in siblings.enumerated() where index != body && sibling.isVisible && !sibling.isWords
            && restsOn(index, among: siblings, body: body) == 0 {
            let box = sibling.localBounds.standardized.intersection(whole)
            if !box.isNull { covered += box.width * box.height }
        }
        return covered / area >= panelShare
    }

    /// How much of a screen its panels cover for it to count as having come
    /// apart into panels.
    static let panelShare: CGFloat = 0.2

    /// The box a line of words lies on among its siblings: the smallest one,
    /// other than the body, whose box holds its box. Nil for words on nothing
    /// but the body.
    static func wordsHolder(_ index: Int, among siblings: [Layer], body: Int?) -> Int? {
        let box = siblings[index].localBounds.standardized
        var best: (index: Int, area: CGFloat)?
        for (other, sibling) in siblings.enumerated() where other != index && other != body
            && sibling.isVisible && !sibling.isWords {
            let holder = sibling.localBounds.standardized
            guard holder.insetBy(dx: -1, dy: -1).contains(box) else { continue }
            let area = holder.width * holder.height
            if area < (best?.area ?? .infinity) { best = (other, area) }
        }
        return best?.index
    }

    /// How many steps a pulled out piece stands forward of its screen: two,
    /// so it reads as lifted clear rather than as one more level of the set.
    public static let pullOutSteps = 2
}

extension PhotonzDocument {

    /// Whether Pull Apart and Put Back Together apply: a group with something
    /// in it.
    public func canPullApart(groupID: UUID) -> Bool {
        guard let layer = layer(id: groupID), let group = layer.group else { return false }
        return !group.children.isEmpty
    }

    /// Whether the set shows pulled apart at `ms`: turned, or any piece in it
    /// standing off the thing it sits on.
    public func isPulledApart(groupID: UUID, atDocumentTimeMS ms: Int) -> Bool {
        guard let layer = layer(id: groupID) else { return false }
        let moved = layer.selfAndDescendants.contains { piece in
            MotionProperty.spaceProperties.contains { property in
                guard property != .pivotDepth else { return false }
                return abs(spaceValue(property, layerID: piece.id, atDocumentTimeMS: ms) ?? 0) > 1e-6
            }
        }
        return moved
    }

    /// Pull Apart: the set turns toward the viewer and every piece comes
    /// forward of what it sits on by `spacing`. Keyed from `ms` to a second
    /// later in a document with time.
    public mutating func pullApart(groupID: UUID, atDocumentTimeMS ms: Int, spacing: Double? = nil) {
        guard canPullApart(groupID: groupID), let group = layer(id: groupID) else { return }
        let step = spacing ?? PullApart.spacing(for: canvasSize)
        let plan = PullApart.plan(group, spacing: step, canvas: canvasSize)
        for id in plan.groups { keepInSpace(groupID: id) }
        var targets: [Target] = [
            Target(groupID, .rotationX, PullApart.tip), Target(groupID, .rotationY, PullApart.swing),
            Target(groupID, .depth, PullApart.pushBack(for: canvasSize)),
        ]
        targets += plan.steps.map {
            Target($0.id, .depth, $0.depth, delayMS: $0.outDelayMS, lastsMS: PullApart.pieceMS)
        }
        move(targets, atDocumentTimeMS: ms)
    }

    /// Put Back Together: every piece flat on the canvas again and the set
    /// facing the viewer. Keyed from `ms` to a second later with time.
    public mutating func putBackTogether(groupID: UUID, atDocumentTimeMS ms: Int) {
        guard let group = layer(id: groupID), group.isGroup else { return }
        // The set turns back to face the viewer as the last pieces land.
        let turnStart = PullApart.wholeMoveMS - PullApart.durationMS
        var targets: [Target] = [
            Target(groupID, .rotationX, 0, delayMS: turnStart), Target(groupID, .rotationY, 0, delayMS: turnStart),
            Target(groupID, .depth, 0, delayMS: turnStart),
        ]
        let plan = PullApart.plan(group, spacing: 1, canvas: canvasSize)
        let deepest = plan.steps.map(\.level).max() ?? 1
        targets += plan.steps.map {
            Target($0.id, .depth, 0, delayMS: $0.backDelayMS(deepest: deepest), lastsMS: PullApart.pieceMS)
        }
        move(targets, atDocumentTimeMS: ms)
    }

    /// One value Pull Apart or Put Back Together moves: from `delayMS` after
    /// the playhead, over `lastsMS`, in a video.
    private struct Target {
        let id: UUID
        let property: MotionProperty
        let value: Double
        var delayMS = 0
        var lastsMS = PullApart.durationMS

        init(_ id: UUID, _ property: MotionProperty, _ value: Double,
             delayMS: Int = 0, lastsMS: Int = PullApart.durationMS) {
            self.id = id; self.property = property; self.value = value
            self.delayMS = delayMS; self.lastsMS = lastsMS
        }
    }

    /// Writes each value: its own value on a picture, a move from what it
    /// shows when it starts to the value at its end where there is time.
    private mutating func move(_ targets: [Target], atDocumentTimeMS ms: Int) {
        for target in targets {
            let (id, property, value) = (target.id, target.property, target.value)
            guard hasTime else {
                guard let now = spaceValue(property, layerID: id, atDocumentTimeMS: ms) else { continue }
                if abs(now - value) > 1e-9 { setSpaceValue(property, value, layerIDs: [id], atDocumentTimeMS: ms) }
                continue
            }
            let start = ms + target.delayMS
            let later = start + target.lastsMS
            guard let now = spaceValue(property, layerID: id, atDocumentTimeMS: start) else { continue }
            let after = spaceValue(property, layerID: id, atDocumentTimeMS: later) ?? now
            guard abs(now - value) > 1e-9 || abs(after - value) > 1e-9 else { continue }
            let keyed = KeyedProperty.motion(property)
            if !startKeying(layerID: id, keyed, atDocumentTimeMS: start, ease: .easeInAndOut) {
                setKeyedValue(.number(now), layerID: id, keyed, atDocumentTimeMS: start, ease: .easeInAndOut)
            }
            setKeyedValue(.number(value), layerID: id, keyed, atDocumentTimeMS: later, ease: .easeInAndOut)
        }
    }

    private mutating func keepInSpace(groupID: UUID) {
        updateLayer(id: groupID) { layer in
            guard var group = layer.group, group.keeps3D != true else { return }
            group.keeps3D = true
            layer.content = .group(group)
        }
    }

    /// The piece Pull Out brings forward for the layer `id`: the piece of its
    /// set that holds it (a card, for a row inside a card), or, for a line of
    /// words lying on a box, that box, since words standing out alone are
    /// what Pull Apart stopped doing. Nil for a set, the capture at the bottom
    /// of one, or a layer in no group.
    public func pullOutPiece(for id: UUID) -> UUID? {
        var piece = id
        guard var parent = parentID(of: id) else { return nil }
        while let up = parentID(of: parent) { piece = parent; parent = up }
        guard let set = layer(id: parent), let children = set.group?.children,
              let index = children.firstIndex(where: { $0.id == piece }) else { return nil }
        let body = children.indices.first { PullApart.isBody(children[$0], at: $0, among: children) }
        guard index != body else { return nil }
        if children[index].isWords, let holder = PullApart.wordsHolder(index, among: children, body: body) {
            return children[holder].id
        }
        return piece
    }

    /// Whether Pull Out applies to `pieceID`.
    public func canPullOut(pieceID: UUID) -> Bool { pullOutPiece(for: pieceID) != nil }

    /// Pull Out: one piece of the set (a card, a panel, a button) comes
    /// forward whole, everything lying on it riding along at the same depth,
    /// while the rest of the screen stays where it is; the set turns as Pull
    /// Apart turns it so the piece reads as standing off it. Keyed from `ms`
    /// to a second later in a document with time.
    public mutating func pullOut(pieceID: UUID, atDocumentTimeMS ms: Int, spacing: Double? = nil) {
        guard let piece = pullOutPiece(for: pieceID), let setID = parentID(of: piece),
              let set = layer(id: setID), let children = set.group?.children,
              let index = children.firstIndex(where: { $0.id == piece }) else { return }
        var root = setID
        while let up = parentID(of: root) { root = up }
        let step = spacing ?? PullApart.spacing(for: canvasSize)
        let depth = step * Double(PullApart.pullOutSteps)
        let box = children[index].localBounds.standardized.insetBy(dx: -1, dy: -1)
        let riding = children.enumerated().filter { other, sibling in
            other > index && sibling.isVisible && box.contains(sibling.localBounds.standardized)
        }.map(\.element.id)
        keepInSpace(groupID: root)
        if setID != root { keepInSpace(groupID: setID) }
        var targets: [Target] = [
            Target(root, .rotationX, PullApart.tip), Target(root, .rotationY, PullApart.swing),
            Target(root, .depth, PullApart.pushBack(for: canvasSize)),
        ]
        targets += ([piece] + riding).map { Target($0, .depth, depth, lastsMS: PullApart.pieceMS) }
        move(targets, atDocumentTimeMS: ms)
    }

    /// Whether Simplify applies: a group with something in it.
    public func canSimplify(groupID: UUID) -> Bool { canPullApart(groupID: groupID) }

    /// Simplify: every piece in `hiding` that sits inside the set goes out of
    /// sight (never the set itself or the capture at its bottom), and every
    /// line of words still showing grows by `typeScale` from its left edge,
    /// keeping the line it sits on.
    public mutating func simplify(groupID: UUID, hiding: Set<UUID>,
                                  typeScale: Double = Simplify.typeScale,
                                  measure: ((TextContent) -> CGFloat)? = nil,
                                  plate: LumaField? = nil) {
        guard canSimplify(groupID: groupID), let group = layer(id: groupID),
              let children = group.group?.children else { return }
        let body = children.first.flatMap {
            PullApart.isBody($0, at: 0, among: children) ? $0.id : nil
        }
        let inside = group.selfAndDescendants.dropFirst()
        var hidden = Set<UUID>()
        for piece in inside where hiding.contains(piece.id) && piece.id != body {
            hidden.formUnion(piece.selfAndDescendants.map(\.id))
            updateLayer(id: piece.id) { $0.isVisible = false }
        }
        // Every group of siblings in the set, the set's own included, lays
        // its words out together, so no line grows into the one beside it.
        guard let now = layer(id: groupID) else { return }
        let holders = [now] + now.selfAndDescendants.dropFirst().filter(\.isGroup)
        let scale = CGFloat(typeScale)
        let capture = body.flatMap { id in children.first { $0.id == id } }?.frame
        for holder in holders {
            // The capture is read in the set's own points; a group inside the
            // set has its pieces' frames measured from its own corner.
            var corner = CGPoint.zero
            var up: UUID? = holder.id
            while let id = up, id != groupID, let layer = layer(id: id) {
                corner.x += layer.frame.minX; corner.y += layer.frame.minY
                up = parentID(of: id)
            }
            let plain: ((CGRect, [CGRect]) -> Bool)? = plate.flatMap { plate in
                capture.map { frame in
                    { rect, lifted in
                        Simplify.isPlain(plate, drawnAt: frame, inside: rect.offsetBy(dx: corner.x, dy: corner.y),
                                         excluding: lifted.map { $0.offsetBy(dx: corner.x, dy: corner.y) })
                    }
                }
            }
            guard let siblings = layer(id: holder.id)?.group?.children else { continue }
            let growing = Set(siblings.filter { $0.text != nil && $0.isVisible }.map(\.id))
            let ignoring: Set<UUID> = holder.id == groupID ? Set(body.map { [$0] } ?? []) : []
            let plan = Simplify.layout(siblings, growing: growing, ignoring: ignoring, scale: scale,
                                       measure: measure, isPlain: plain)
            for (id, grown) in plan {
                updateLayer(id: id) { layer in
                    guard var text = layer.text else { return }
                    text.fontSize *= grown.scale
                    layer.content = .text(text)
                    layer.frame = grown.frame
                }
            }
        }
    }

    /// Rebuild as Pieces, as ONE mutation: Separate into Layers with every
    /// piece gathered into a group named `name`, and the repaired capture
    /// moved in at the bottom of it, so the screen and its pieces are one set
    /// that moves, turns and comes apart together. Nil, and nothing changed,
    /// when there is nothing to rebuild.
    @discardableResult
    public mutating func rebuildAsPieces(id: UUID, patched: ImageRef, pieces: [SeparatedPiece],
                                         named name: String) -> (group: UUID, pieces: [UUID])? {
        guard !pieces.isEmpty, layer(id: id)?.imageRef != nil else { return nil }
        let made = separateIntoLayers(id: id, patched: patched, pieces: pieces, gatheredAs: name)
        guard let first = made.first, let groupID = parentID(of: first),
              let source = layer(id: id) else { return nil }
        // The group's corner is its parent's origin (`separateIntoLayers`), so
        // the capture's frame means the same inside it as it did beside it.
        // In a video the capture was a clip on a track; the set is the clip
        // now, so its stretch of time and its track go with the set.
        var inside = source
        inside.time = nil
        inside.trackID = nil
        withSiblings(of: id) { siblings, index in siblings.remove(at: index) }
        updateLayer(id: groupID) { layer in
            guard var group = layer.group else { return }
            group.children.insert(inside, at: 0)
            layer.content = .group(group)
            layer.time = source.time
            layer.trackID = source.trackID
        }
        return (groupID, made)
    }
}

extension Layer {
    /// Whether this piece is a line of words: real text, or a run of text a
    /// rebuild lifted and has not read yet. Words ride the box they lie on
    /// when a set comes apart, rather than standing off it.
    var isWords: Bool { text != nil || isARunOfText == true }
}
