import CoreGraphics
import Foundation

// Compose Shot: a rebuilt screen re-composed for one shot of a launch film.
//
// Launch films never show the same screen pulled apart the same way twice.
// For each shot a designer re-composes it: one control blown up to fill the
// frame, a card lifted out with its neighbours gone soft behind it, the
// panels restaged as a clean stack, a list fanned like cards, the whole
// screen laid flat with the camera skimming over it. Pull Apart (one turn,
// every piece a step forward) is one of those looks; these are the rest.
//
// Every composition is a general technique over whatever pieces a rebuilt
// screen has: its cards (the boxes lying on nothing but the capture), what
// rides on each card, and the piece somebody picked. Nothing here knows any
// app's layout. Each one:
//
// - keeps only what the shot needs and makes the rest go away or go soft
//   (words gone, boxes as faint blurred shapes, pictures gone);
// - enlarges what it keeps no further than its pictures stay sharp: a
//   cut-out is never shown above its own pixels (`sharpScale`), while words
//   and shapes, which redraw at any size, are never what limits it;
// - lands the kept pieces on the 8 point grid;
// - moves the set itself afterwards as the shot's camera (a push, a skim,
//   an orbit, a track), each composition its own, so a reel cut from them
//   never holds the same angle twice.
//
// In a video every value is keyed: the restage from the playhead over
// `restageMS`, the camera move over `holdMS` after it, so it plays as a
// designed shot and every key can be changed afterwards. On a picture the
// pieces simply take the composed values.
//
// Task: re-mocking-the-app-for-an-ad-hero-compositions-t.

/// What the command is called, in every menu and for an agent.
public enum ComposeShot {
    public static let title = "Compose Shot"
}

/// One way to re-compose a rebuilt screen for a shot.
public enum ShotComposition: String, CaseIterable, Codable, Sendable {
    /// One piece alone, centred and enlarged to fill the frame; the camera
    /// pushes in.
    case hero
    /// The piece lifted forward of its screen, seen from above, everything
    /// round it gone to soft shapes; the camera tilts down over it.
    case spotlight
    /// So close the piece runs off the frame, the rest of the screen out of
    /// focus behind it; the camera slides along it.
    case macro
    /// The screen's cards restaged as a cascade going back in depth, the
    /// picked one in front; the camera orbits.
    case stack
    /// The cards fanned like a hand of playing cards; the camera pushes in.
    case fan
    /// The cards laid out in one row; the camera tracks along it.
    case lineUp = "line_up"
    /// The whole screen laid flat on its back; the camera skims over it.
    case flatLay = "flat_lay"
    /// The piece large on the right two thirds, turned toward the empty left
    /// third where the title goes; the camera drifts toward the title.
    case titleRoom = "title_room"
    /// The piece alone turning half way round on its own axis, like a product
    /// on a turntable.
    case turntable

    /// What the menu and an agent call it.
    public var title: String {
        switch self {
        case .hero: "Hero"
        case .spotlight: "Spotlight"
        case .macro: "Macro"
        case .stack: "Stack"
        case .fan: "Fan"
        case .lineUp: "Line Up"
        case .flatLay: "Flat Lay"
        case .titleRoom: "Room for a Title"
        case .turntable: "Turntable"
        }
    }

    /// One line for an agent choosing between them: what the shot shows and
    /// which feature it suits.
    public var summary: String {
        switch self {
        case .hero: "one control or card alone, filling the frame, camera pushing in: a single button or field"
        case .spotlight: "one card lifted forward, its neighbours soft shapes behind: a feature that lives in one panel"
        case .macro: "so close the piece overruns the frame, the rest out of focus: a detail, type, a small control"
        case .stack: "the screen's cards as a cascade in depth, the picked one in front: several panels or steps"
        case .fan: "the cards fanned like playing cards: choices, variants, a list of things"
        case .lineUp: "the cards in one row, camera tracking along: a flow, a sequence, before and after"
        case .flatLay: "the whole screen laid flat, camera skimming over it: the overview, a timeline, a long page"
        case .titleRoom: "the piece on the right two thirds, turned toward the left third left empty for a title"
        case .turntable: "the piece alone turning on its own axis: an object-like control, the end card"
        }
    }

    /// Whether the shot is about one piece (picked, or the screen's biggest
    /// card) rather than all of its cards or the whole screen.
    var isAboutOnePiece: Bool {
        switch self {
        case .hero, .spotlight, .macro, .titleRoom, .turntable: true
        case .stack, .fan, .lineUp, .flatLay: false
        }
    }

    /// Whether the shot needs two cards or more.
    var needsCards: Bool { self == .stack || self == .fan || self == .lineUp }

    /// How long the pieces take to get into place, from the playhead.
    public static let restageMS = 900
    /// How much later each card starts than the one before it.
    public static let staggerMS = 90
    /// How long the camera moves once everything is in place.
    public static let holdMS = 3000
    /// The grid every kept piece lands on, in points.
    public static let grid: CGFloat = 8
    /// The most cards a stack, fan or line up shows.
    public static let mostCards = 6

    /// The look the pieces a shot does not need take on.
    static let softBoxOpacity: Double = 35
    static let softBoxBlur: Double = 6
    /// How soft the rest of the screen goes behind a macro, at its sharpest
    /// piece's own size: out of focus, still there.
    static let macroBlur: Double = 14
}

// MARK: - The pieces of a set, as a shot sees them

/// A set's pieces sorted for a shot: the capture at the bottom, its cards and
/// what rides on each, and anything lying on no card.
struct ShotPieces {
    /// The index of the capture at the bottom of the set, if it has one.
    let body: Int?
    /// Each card's index and the indices of the pieces lying on it.
    let cards: [(card: Int, riders: [Int])]
    /// Pieces lying on no card (a heading on the bare capture).
    let loose: [Int]

    init(_ children: [Layer]) {
        let body = children.indices.first { PullApart.isBody(children[$0], at: $0, among: children) }
        self.body = body
        func box(_ i: Int) -> CGRect { children[i].localBounds.standardized }
        let cardIndices = children.indices.filter { i in
            i != body && children[i].isVisible && !children[i].isWords
                && PullApart.restsOn(i, among: children, body: body) == 0
                && box(i).width > 1 && box(i).height > 1
        }
        var riders: [Int: [Int]] = [:]
        var loose: [Int] = []
        for i in children.indices where i != body && !cardIndices.contains(i) {
            let mine = box(i)
            // The smallest card holding it: cards never hold one another, but
            // two can overlap.
            let owner = cardIndices.filter { box($0).insetBy(dx: -1, dy: -1).contains(mine) }
                .min { box($0).width * box($0).height < box($1).width * box($1).height }
            if let owner { riders[owner, default: []].append(i) } else { loose.append(i) }
        }
        cards = cardIndices.map { ($0, riders[$0] ?? []) }
        self.loose = loose
    }

    /// How much a card has to show, for choosing what a shot is about when
    /// nobody picked: the words and controls on it, with a card that is most
    /// of the screen (a canvas, a sidebar holding nothing yet) counted down
    /// hard. A designer frames the card with something on it, not the
    /// biggest empty panel.
    func interest(of card: Int, children: [Layer], screen: CGFloat) -> Double {
        guard let entry = cards.first(where: { $0.card == card }) else { return 0 }
        var words = 0.0, controls = 0.0
        for piece in [children[card]] + entry.riders.map({ children[$0] }) {
            for part in piece.selfAndDescendants where part.isVisible && !part.isGroup && part.id != children[card].id {
                if part.isWords { words += 1 } else { controls += 1 }
            }
        }
        let box = children[card].localBounds.standardized
        let share = screen > 0 ? Double(box.width * box.height / screen) : 0
        let size = share > ShotPieces.mostOfTheScreen ? 0.15 : 1
        return (words + 0.5 * controls) * size + share * 0.01
    }

    /// A card covering more than this share of the screen is a backdrop to
    /// the shot rather than its subject.
    static let mostOfTheScreen = 0.3

    /// The card holding `index`, or nil for the body or a loose piece.
    func card(holding index: Int) -> Int? {
        cards.first { $0.card == index || $0.riders.contains(index) }?.card
    }
}

// MARK: - What a composition writes

/// One piece's place in a shot, measured in the set's own points: where its
/// middle goes, how much bigger it is drawn, how it is turned, how far
/// forward it stands, and how it looks.
struct ShotPose: Equatable {
    var centre: CGPoint
    var scale: Double = 1
    var rotation: Double = 0
    var depth: Double = 0
    var opacity: Double
    var blur: Double = 0
    /// When it starts moving after the playhead.
    var delayMS = 0
}

/// What the set itself does in a shot: where it is moved by, how big it is
/// drawn, how it is turned. The camera move is a second one of these, keyed
/// after the restage.
struct ShotRig: Equatable {
    var offset: CGPoint = .zero
    var scale: Double = 1
    var rotation: Double = 0
    var tip: Double = 0
    var swing: Double = 0
    var depth: Double = 0
}

/// A whole shot: every top-level piece's pose, the set's restaged rig and
/// where the camera takes it.
struct ShotPlan {
    var poses: [UUID: ShotPose]
    var rig: ShotRig
    var camera: ShotRig
    /// The piece the shot is about, for measuring it.
    var subject: UUID?
}

extension ShotComposition {

    /// The most a piece may be drawn larger before a picture in it shows
    /// above its own pixels: the smallest pixels-per-point among the pictures
    /// it holds. Nil when it holds none (words and shapes redraw sharp).
    static func sharpScale(of layers: [Layer]) -> Double? {
        var least: Double?
        for layer in layers {
            for piece in layer.selfAndDescendants {
                guard let ref = piece.imageRef, piece.frame.width > 0, piece.frame.height > 0 else { continue }
                let density = min(ref.pixelSize.width / piece.frame.width, ref.pixelSize.height / piece.frame.height)
                least = min(least ?? .infinity, Double(density))
            }
        }
        return least
    }

    /// `value` down onto the grid.
    static func onGrid(_ value: CGFloat) -> CGFloat { (value / grid).rounded() * grid }

    /// Where a box of `size` grown by `scale` lands with its middle as near
    /// `centre` as puts its top left corner on the grid.
    static func gridCentre(_ centre: CGPoint, size: CGSize, scale: Double) -> CGPoint {
        let w = size.width * scale, h = size.height * scale
        return CGPoint(x: onGrid(centre.x - w / 2) + w / 2, y: onGrid(centre.y - h / 2) + h / 2)
    }

    /// The plan for this composition of the set `set`, about `subjectIndex`
    /// among its children (nil to let the shot choose), for a frame of
    /// `frame` in the set's own points. `moving` says the camera will move
    /// (a video); a still keeps everything it shows inside the frame. Nil
    /// where it does not apply.
    func plan(set: Layer, subjectIndex picked: Int?, frame: CGRect, moving: Bool = true) -> ShotPlan? {
        guard let children = set.group?.children, !children.isEmpty else { return nil }
        let pieces = ShotPieces(children)
        func box(_ i: Int) -> CGRect { children[i].localBounds.standardized }
        func area(_ i: Int) -> CGFloat { box(i).width * box(i).height }
        let screen = pieces.body.map { area($0) } ?? (frame.width * frame.height)
        let richestCard = pieces.cards.map(\.card).max {
            pieces.interest(of: $0, children: children, screen: screen)
                < pieces.interest(of: $1, children: children, screen: screen)
        }
        let mid = CGPoint(x: frame.midX, y: frame.midY)
        let W = frame.width, H = frame.height

        // Every piece starts out home, as it was drawn; a shot then moves
        // what it keeps and fades what it does not.
        var poses: [UUID: ShotPose] = [:]
        for (i, child) in children.enumerated() {
            let b = box(i)
            poses[child.id] = ShotPose(centre: CGPoint(x: b.midX, y: b.midY),
                                       opacity: child.authoredOpacity, blur: child.authoredBlur)
        }
        func hide(_ i: Int) { poses[children[i].id]?.opacity = 0 }
        /// Goes soft: words and pictures go, boxes stay as faint blurred shapes.
        func soften(_ i: Int) {
            let child = children[i]
            if child.isWords || child.imageRef != nil || i == pieces.body {
                hide(i)
            } else {
                poses[child.id]?.opacity = min(child.authoredOpacity, ShotComposition.softBoxOpacity)
                poses[child.id]?.blur = ShotComposition.softBoxBlur
            }
        }
        /// The piece and everything drawn after it that lies inside its box.
        func unit(_ lead: Int) -> [Int] {
            let b = box(lead).insetBy(dx: -1, dy: -1)
            if let card = pieces.cards.first(where: { $0.card == lead }) { return [lead] + card.riders }
            return [lead] + children.indices.filter { $0 > lead && children[$0].isVisible && b.contains(box($0)) }
        }
        /// Moves a unit rigidly: its lead's middle to `centre`, every member
        /// grown by `scale` and turned by `degrees` about it.
        func place(_ members: [Int], centre: CGPoint, scale: Double, degrees: Double = 0,
                   depth: Double = 0, delayMS: Int = 0) {
            guard let lead = members.first else { return }
            let m = CGPoint(x: box(lead).midX, y: box(lead).midY)
            let angle = degrees * .pi / 180
            for i in members {
                let p = CGPoint(x: box(i).midX - m.x, y: box(i).midY - m.y)
                let dx = (p.x * cos(angle) - p.y * sin(angle)) * scale
                let dy = (p.x * sin(angle) + p.y * cos(angle)) * scale
                poses[children[i].id]?.centre = CGPoint(x: centre.x + dx, y: centre.y + dy)
                poses[children[i].id]?.scale = scale
                poses[children[i].id]?.rotation = degrees
                poses[children[i].id]?.depth = depth
                poses[children[i].id]?.delayMS = delayMS
            }
        }
        func members(_ indices: [Int]) -> [Layer] { indices.map { children[$0] } }
        /// The largest scale up to `want` the members stay sharp at, with the
        /// camera growing the set by `camera` on top.
        func sharp(_ want: Double, _ indices: [Int], camera: Double = 1) -> Double {
            guard let cap = ShotComposition.sharpScale(of: members(indices)) else { return want }
            return max(0.05, min(want, cap / camera))
        }

        // The subject: the picked piece (words stand for the box they lie
        // on), or the card with the most on it.
        var subject = picked.flatMap { $0 == pieces.body ? nil : $0 }
        if let s = subject, children[s].isWords {
            subject = PullApart.wordsHolder(s, among: children, body: pieces.body) ?? pieces.card(holding: s) ?? s
        }
        if subject == nil { subject = richestCard }

        var rig = ShotRig()
        var camera = ShotRig()
        switch self {
        case .hero, .titleRoom, .turntable:
            guard let s = subject else { return nil }
            let kept = unit(s)
            for i in children.indices where !kept.contains(i) { hide(i) }
            let b = box(s)
            let push = self == .hero ? 1.05 : 1
            let fill: (w: CGFloat, h: CGFloat, at: CGPoint) = switch self {
            case .titleRoom: (0.52, 0.6, CGPoint(x: frame.minX + W * 0.64, y: mid.y))
            case .turntable: (0.56, 0.56, mid)
            default: (0.72, 0.62, mid)
            }
            let want = Double(min(fill.w * W / max(b.width, 1), fill.h * H / max(b.height, 1)))
            let scale = sharp(want, kept, camera: push)
            place(kept, centre: ShotComposition.gridCentre(fill.at, size: b.size, scale: scale), scale: scale)
            switch self {
            case .hero:
                camera.scale = push
            case .titleRoom:
                // Turned to face the empty third: its right edge nearer.
                rig.swing = -30
                camera.swing = -30
                camera.offset = CGPoint(x: ShotComposition.onGrid(-0.03 * W), y: 0)
            default:
                // A half turn from one side to the other.
                rig.tip = 6
                rig.swing = 30
                camera.tip = 6
                camera.swing = -30
            }
        case .spotlight:
            guard let s = subject else { return nil }
            let kept = unit(s)
            for i in children.indices where !kept.contains(i) { soften(i) }
            let b = box(s)
            // Lifted and a little bigger, in its own place on the screen, the
            // screen moved so it sits in the middle of the frame.
            let scale = sharp(1.12, kept, camera: 1.1)
            place(kept, centre: CGPoint(x: b.midX, y: b.midY), scale: scale,
                  depth: Double(max(W, H)) * 0.12)
            rig.offset = CGPoint(x: ShotComposition.onGrid(mid.x - b.midX), y: ShotComposition.onGrid(mid.y - b.midY))
            // Seen from above, the camera tilting down over it as it holds.
            rig.tip = 18
            camera = rig
            camera.tip = 10
        case .macro:
            guard let s = subject else { return nil }
            let kept = unit(s)
            for i in children.indices where !kept.contains(i) {
                poses[children[i].id]?.blur = ShotComposition.macroBlur
                if children[i].isWords { hide(i) }
            }
            let b = box(s)
            // The whole set comes up round the piece, so it overruns the
            // frame: as close as its pictures allow.
            let want = Double(1.35 * W / max(b.width, 1))
            let scale = sharp(want, kept, camera: 1)
            // Framed on where its words start, the place an eye reads first.
            let words = kept.filter { children[$0].isWords }.min { box($0).minY < box($1).minY }
            let focus = words.map { CGPoint(x: box($0).minX + W * 0.18 / scale, y: box($0).midY) }
                ?? CGPoint(x: b.midX, y: b.midY)
            rig.scale = scale
            rig.offset = rigOffset(for: focus, to: mid, scale: scale, set: set)
            rig.swing = 8
            camera = rig
            camera.offset.x -= 0.06 * W
        case .stack, .fan, .lineUp:
            let cards = Self.cardsInOrder(pieces, children: children, front: subject, screen: screen)
            guard cards.count >= 2 else { return nil }
            let kept = cards.flatMap { unit($0) }
            for i in children.indices where !kept.contains(i) { hide(i) }
            let widest = cards.map { box($0).width }.max() ?? 1
            let tallest = cards.map { box($0).height }.max() ?? 1
            let n = CGFloat(cards.count)
            switch self {
            case .stack:
                let want = Double(min(0.62 * W / widest, 0.5 * H / tallest))
                let scale = sharp(want, kept)
                let step = CGPoint(x: 0.05 * W, y: -0.045 * H)
                let depthStep = Double(max(W, H)) * 0.08
                for (k, card) in cards.enumerated() {
                    let t = CGFloat(k) - (n - 1) / 2
                    let at = CGPoint(x: mid.x + step.x * t, y: mid.y + step.y * t)
                    place(unit(card), centre: ShotComposition.gridCentre(at, size: box(card).size, scale: scale),
                          scale: scale, depth: depthStep * Double(k), delayMS: ShotComposition.staggerMS * k)
                }
                rig.tip = 12
                rig.swing = -28
                rig.depth = -Double(max(W, H)) * 0.1
                camera = rig
                camera.swing = -14
            case .fan:
                let want = Double(min(0.5 * W / widest, 0.42 * H / tallest))
                let scale = sharp(want, kept, camera: 1.05)
                let spread = min(14.0, 56 / Double(max(n - 1, 1)))
                let radius = tallest * CGFloat(scale) * 1.6
                let pivot = CGPoint(x: mid.x, y: mid.y + radius)
                for (k, card) in cards.enumerated() {
                    let degrees = spread * (Double(k) - Double(n - 1) / 2)
                    let a = degrees * .pi / 180
                    let at = CGPoint(x: pivot.x + radius * CGFloat(sin(a)), y: pivot.y - radius * CGFloat(cos(a)))
                    place(unit(card), centre: at, scale: scale, degrees: degrees,
                          delayMS: ShotComposition.staggerMS * k)
                }
                camera.scale = 1.05
            default:
                // A row the camera tracks along may run past the frame; a
                // still one fits inside it.
                let gap = 0.04 * W
                let budget = (moving ? 1.6 : 0.92) * W - gap * (n - 1)
                let natural = cards.map { box($0).width }.reduce(0, +)
                let scale = sharp(Double(min(0.46 * H / tallest, budget / max(natural, 1))), kept)
                let widths = cards.map { box($0).width * CGFloat(scale) }
                let row = widths.reduce(0, +) + gap * (n - 1)
                var x = mid.x - row / 2
                for (k, card) in cards.enumerated() {
                    let at = CGPoint(x: x + widths[k] / 2, y: mid.y)
                    place(unit(card), centre: ShotComposition.gridCentre(at, size: box(card).size, scale: scale),
                          scale: scale, delayMS: ShotComposition.staggerMS * k)
                    x += widths[k] + gap
                }
                // The camera starts on the first card and tracks to the last,
                // or drifts a little where the row fits the frame.
                let travel = moving ? ShotComposition.onGrid(max(0.05 * W, (row - 0.84 * W) / 2)) : 0
                rig.offset = CGPoint(x: travel, y: 0)
                rig.swing = -14
                camera = rig
                camera.offset.x = -travel
            }
        case .flatLay:
            // The whole screen, kept as it is, laid on its back and turned a
            // little off square; the camera skims across it.
            let all = Array(children.indices)
            let scale = sharp(1.2, all)
            rig.scale = scale
            rig.tip = 52
            rig.rotation = -10
            rig.offset = CGPoint(x: 0, y: 0.1 * H)
            camera = rig
            camera.offset.y = -0.1 * H
        }
        return ShotPlan(poses: poses, rig: rig, camera: camera, subject: subject.map { children[$0].id })
    }

    /// How far a set drawn `scale` times larger about its middle has to move
    /// for its point `focus` to land on `target`.
    func rigOffset(for focus: CGPoint, to target: CGPoint, scale: Double, set: Layer) -> CGPoint {
        let bounds = set.localBounds.standardized
        let m = CGPoint(x: bounds.midX, y: bounds.midY)
        let s = CGFloat(scale)
        return CGPoint(x: target.x - (m.x + (focus.x - m.x) * s), y: target.y - (m.y + (focus.y - m.y) * s))
    }

    /// The cards a stack, fan or line up shows, in reading order, the one
    /// holding the subject last (in front, or in the middle of a fan).
    static func cardsInOrder(_ pieces: ShotPieces, children: [Layer], front subject: Int?, screen: CGFloat) -> [Int] {
        func box(_ i: Int) -> CGRect { children[i].localBounds.standardized }
        // The cards with the most on them, never one with nothing on it while
        // two with something are left.
        let scored = pieces.cards.map(\.card).map { ($0, pieces.interest(of: $0, children: children, screen: screen)) }
        let full = scored.filter { $0.1 >= 1 }
        let byArea = (full.count >= 2 ? full : scored).sorted { $0.1 > $1.1 }.map(\.0)
        let front = subject.flatMap { s in pieces.card(holding: s) ?? (byArea.contains(s) ? s : nil) }
        var chosen = Array(byArea.prefix(mostCards))
        if let front, !chosen.contains(front) { chosen[chosen.count - 1] = front }
        var reading = chosen.sorted { box($0).minY == box($1).minY ? box($0).minX < box($1).minX : box($0).minY < box($1).minY }
        if let front, let at = reading.firstIndex(of: front) {
            reading.remove(at: at)
            reading.append(front)
        }
        return reading
    }
}

extension Layer {
    /// Its own opacity as drawn, in percent, whatever keys say.
    var authoredOpacity: Double { style.opacity * 100 }
    /// Its own layer blur as drawn, in points.
    var authoredBlur: Double {
        style.effects.contains { $0.blur?.kind == .layer } ? Double(style.blurRadius) : 0
    }
}

// MARK: - The document's side

extension PhotonzDocument {

    /// The set a shot is composed from for the layer `id`, and the piece of
    /// it `id` stands for (nil for the set itself): the outermost group
    /// holding it, or the group picked.
    public func shotSet(for id: UUID) -> (set: UUID, piece: UUID?)? {
        var root = id
        var piece: UUID?
        while let up = parentID(of: root) { piece = root; root = up }
        guard let set = layer(id: root), let children = set.group?.children, !children.isEmpty else { return nil }
        return (root, piece)
    }

    /// Whether `composition` applies to the layer `id`: a set with the piece
    /// the shot is about, or two cards for one that shows several.
    public func canComposeShot(_ composition: ShotComposition, for id: UUID) -> Bool {
        shotPlan(composition, for: id) != nil
    }

    func shotPlan(_ composition: ShotComposition, for id: UUID) -> (set: Layer, plan: ShotPlan)? {
        guard let target = shotSet(for: id), let set = layer(id: target.set),
              let children = set.group?.children else { return nil }
        let index = target.piece.flatMap { piece in children.firstIndex { $0.id == piece } }
        let frame = CGRect(x: -set.frame.minX, y: -set.frame.minY, width: canvasSize.width, height: canvasSize.height)
        guard let plan = composition.plan(set: set, subjectIndex: index, frame: frame, moving: hasTime) else {
            return nil
        }
        return (set, plan)
    }

    /// Compose Shot: the set holding `id` re-composed as `composition`, about
    /// the piece `id` is (or the card with the most on it when `id` is the set).
    /// In a video the pieces move into place from `ms` over `restageMS` and
    /// the camera moves over `holdMS` after that, every value keyed; on a
    /// picture they take the composed values. Any composition from another
    /// one goes from wherever the pieces are at `ms`.
    public mutating func composeShot(_ composition: ShotComposition, for id: UUID, atDocumentTimeMS ms: Int) {
        guard let (set, plan) = shotPlan(composition, for: id), let children = set.group?.children else { return }
        let restage = ShotComposition.restageMS
        for child in children {
            guard let pose = plan.poses[child.id] else { continue }
            let b = child.localBounds.standardized
            let start = ms + pose.delayMS
            writePlace(child.id, by: CGPoint(x: pose.centre.x - b.midX, y: pose.centre.y - b.midY),
                       scale: pose.scale, about: CGPoint(x: b.midX, y: b.midY), from: start, over: restage)
            writeValue(child.id, .rotation, pose.rotation, from: start, over: restage)
            writeValue(child.id, .opacity, pose.opacity, from: start, over: restage)
            writeValue(child.id, .blur, pose.blur, from: start, over: restage)
            writeValue(child.id, .depth, pose.depth, from: start, over: restage)
        }
        let needsSpace = plan.rig.tip != 0 || plan.rig.swing != 0 || plan.camera.tip != 0 || plan.camera.swing != 0
            || plan.poses.values.contains { $0.depth != 0 } || plan.rig.depth != 0
        if needsSpace { keepSetInSpace(set.id) }
        let bounds = set.localBounds.standardized
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        writeRig(set.id, plan.rig, about: middle, from: ms, over: restage)
        // The camera: only where there is time to move it in.
        if hasTime {
            let settled = ms + restage + ShotComposition.staggerMS * (ShotComposition.mostCards - 1)
            writeRig(set.id, plan.camera, about: middle, from: settled, over: ShotComposition.holdMS)
        }
    }

    private mutating func writeRig(_ id: UUID, _ rig: ShotRig, about middle: CGPoint, from start: Int, over lasts: Int) {
        writePlace(id, by: rig.offset, scale: rig.scale, about: middle, from: start, over: lasts)
        writeValue(id, .rotation, rig.rotation, from: start, over: lasts)
        writeValue(id, .rotationX, rig.tip, from: start, over: lasts)
        writeValue(id, .rotationY, rig.swing, from: start, over: lasts)
        writeValue(id, .depth, rig.depth, from: start, over: lasts)
    }

    private mutating func keepSetInSpace(_ id: UUID) {
        updateLayer(id: id) { layer in
            guard var group = layer.group, group.keeps3D != true else { return }
            group.keeps3D = true
            layer.content = .group(group)
        }
    }

    /// Moves a layer `offset` from where it was drawn and draws it `scale`
    /// times larger about its middle: keyed in a video, written on a picture.
    private mutating func writePlace(_ id: UUID, by offset: CGPoint, scale: Double, about middle: CGPoint,
                                     from start: Int, over lasts: Int) {
        guard let layer = layer(id: id) else { return }
        let origin = layer.frame.origin
        let home = CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)
        guard hasTime else {
            updateLayer(id: id) { edited in
                if abs(scale - 1) > 1e-6 {
                    let drawn = edited.localBounds.standardized
                    edited = edited.drawnLarger(by: CGFloat(scale), about: CGPoint(x: drawn.midX, y: drawn.midY))
                }
                edited.frame.origin.x += offset.x
                edited.frame.origin.y += offset.y
            }
            return
        }
        writeKeyed(id, .position, .point(home), from: start, over: lasts)
        writeKeyed(id, .scale, .number(scale * 100), from: start, over: lasts)
    }

    private mutating func writeValue(_ id: UUID, _ property: MotionProperty, _ value: Double,
                                     from start: Int, over lasts: Int) {
        guard hasTime else {
            if property.isSpace {
                guard let now = spaceValue(property, layerID: id, atDocumentTimeMS: start),
                      abs(now - value) > 1e-9 else { return }
                setSpaceValue(property, value, layerIDs: [id], atDocumentTimeMS: start)
                return
            }
            guard let now = keyedValue(layerID: id, .motion(property), atDocumentTimeMS: start),
                  !now.isNear(.number(value)) else { return }
            updateLayer(id: id) { $0.setKeyStill(property, .number(value)) }
            return
        }
        writeKeyed(id, property, .number(value), from: start, over: lasts)
    }

    /// A move from what the value shows at `start` to `value` at `start +
    /// lasts`, eased in and out; nothing where it already is and stays there.
    private mutating func writeKeyed(_ id: UUID, _ property: MotionProperty, _ value: MotionValue,
                                     from start: Int, over lasts: Int) {
        let keyed = KeyedProperty.motion(property)
        let later = start + lasts
        guard let now = keyedValue(layerID: id, keyed, atDocumentTimeMS: start) else { return }
        let after = keyedValue(layerID: id, keyed, atDocumentTimeMS: later) ?? now
        guard !now.isNear(value) || !after.isNear(value) else { return }
        if !startKeying(layerID: id, keyed, atDocumentTimeMS: start, ease: .easeInAndOut) {
            setKeyedValue(now, layerID: id, keyed, atDocumentTimeMS: start, ease: .easeInAndOut)
        }
        setKeyedValue(value, layerID: id, keyed, atDocumentTimeMS: later, ease: .easeInAndOut)
    }
}

extension MotionValue {
    /// The same value, give or take what no eye could see.
    func isNear(_ other: MotionValue) -> Bool {
        switch (self, other) {
        case let (.number(a), .number(b)): abs(a - b) < 1e-6
        case let (.point(a), .point(b)): abs(a.x - b.x) < 1e-6 && abs(a.y - b.y) < 1e-6
        default: self == other
        }
    }
}
