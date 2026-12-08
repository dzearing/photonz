import CoreGraphics
import Foundation

// The match cut (task `match-cuts-and-morphs-one-shot-s-element-becomes`,
// `docs/design/video-transitions.md`, "The match cut").
//
// Every other transition treats both shots as whole pictures. A match cut
// carries ONE THING across the join: a button grows into the panel it opens, a
// card flies into its place in the next shot, a word on one title page slides
// and grows into the same word on the next. The rest of the frame dissolves
// softly underneath while the element stays solid the whole way.
//
// What is carried is said one of two ways:
//
// - **A region of each shot** (`TransitionMatch.from` and `to`), as shares of
//   the shot's own box: the part of the outgoing picture at `from` is lifted
//   out, flown and grown to `to`, and becomes the part of the incoming picture
//   there. Each side is drawn through a window that travels between the two
//   regions, the picture inside grown to cover it, so neither side is ever
//   stretched out of shape.
// - **Layers by name**, Keynote's Magic Move: between two title pages (or any
//   two shots made of layers), every layer with the same name on both sides
//   moves and grows from where it was to where it is, and the layers with no
//   partner fade out or in where they stand. `fromLayer` and `toLayer` narrow
//   it to one pair, with different names on each side if need be.
//
// **The element is never see-through.** Its two sides are cross-faded inside a
// card of their own with the incoming side ADDED (the plus-lighter cross fade
// `crossFaded` uses), so where both cover the same pixels their shares sum to
// the whole: at the midpoint, with each side at half, the element is fully
// opaque while the frame around it is half way through its dissolve.
//
// **Two clocks.** The element travels on the transition's curve (a spring by
// default, `ClipTransitionKind.defaultCurve`), so it leaves fast and lands
// soft, and hands over from its outgoing side to its incoming one along that
// path, while the box is still near the size it left (`handOver`); the frame
// around it runs on plain time, so the dissolve is half way at the midpoint
// whatever the curve does.

/// What a match cut carries from one shot to the next.
///
/// Regions are shares of each shot's own box, top-left origin, nought to one:
/// `CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1)` is the part of the
/// picture a tenth of the way in and a fifth of the way down, three tenths
/// wide. A side left out takes the other side's region, so a region said once
/// stays where it is and morphs in place.
public struct TransitionMatch: Hashable, Codable, Sendable {
    /// Where the element is in the outgoing shot.
    public var from: CGRect?
    /// Where it lands in the incoming shot.
    public var to: CGRect?
    /// The layer carried out of the outgoing shot, by name.
    public var fromLayer: String?
    /// The layer it becomes in the incoming one. The same name as `fromLayer`
    /// when left out.
    public var toLayer: String?

    public init(from: CGRect? = nil, to: CGRect? = nil, fromLayer: String? = nil, toLayer: String? = nil) {
        self.from = from.map(Self.clamped)
        self.to = to.map(Self.clamped)
        self.fromLayer = fromLayer.flatMap(Self.named)
        self.toLayer = toLayer.flatMap(Self.named)
    }

    /// Whether this says a region rather than layers.
    public var isRegion: Bool { from != nil || to != nil }

    /// Whether it says anything at all. One that says nothing is Magic Move
    /// over every name the two shots share.
    public var isEmpty: Bool { !isRegion && fromLayer == nil && toLayer == nil }

    /// The two regions, each side taking the other's when it was left out.
    public var regions: (from: CGRect, to: CGRect)? {
        guard let either = from ?? to else { return nil }
        return (from ?? either, to ?? either)
    }

    /// The two names, the incoming side taking the outgoing one's when it
    /// was left out.
    public var names: (from: String, to: String)? {
        guard let from = fromLayer ?? toLayer, let to = toLayer ?? fromLayer else { return nil }
        return (from, to)
    }

    /// A region held inside the shot and never thinner than a hundredth of it.
    static func clamped(_ rect: CGRect) -> CGRect {
        let r = rect.standardized
        let x = min(max(r.minX, 0), 0.99), y = min(max(r.minY, 0), 0.99)
        let w = min(max(r.width, 0.01), 1 - x), h = min(max(r.height, 0.01), 1 - y)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func named(_ word: String) -> String? {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private enum CodingKeys: String, CodingKey { case from, to, fromLayer, toLayer }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(from: try c.decodeIfPresent(CGRect.self, forKey: .from),
                  to: try c.decodeIfPresent(CGRect.self, forKey: .to),
                  fromLayer: try c.decodeIfPresent(String.self, forKey: .fromLayer),
                  toLayer: try c.decodeIfPresent(String.self, forKey: .toLayer))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(from, forKey: .from)
        try c.encodeIfPresent(to, forKey: .to)
        try c.encodeIfPresent(fromLayer, forKey: .fromLayer)
        try c.encodeIfPresent(toLayer, forKey: .toLayer)
    }
}

/// What a match cut needs at one moment beyond its eased progress: what it
/// carries, and how far through it is on plain time (`ClipTransition.progress`),
/// which the dissolve round the element runs on.
public struct MatchCutMoment: Hashable, Sendable {
    public var match: TransitionMatch?
    public var time: Double

    public init(match: TransitionMatch?, time: Double) {
        self.match = match
        self.time = min(max(time, 0), 1)
    }
}

/// One element a match cut carries: where it starts and where it lands, on
/// the canvas.
public struct MatchCutElement: Hashable, Sendable {
    public var from: CGRect
    public var to: CGRect

    /// Where it is `t` of the way along its path: its middle and its size each
    /// going straight from one end to the other.
    public func box(at t: Double) -> CGRect {
        let k = CGFloat(t)
        let w = from.width + (to.width - from.width) * k
        let h = from.height + (to.height - from.height) * k
        let x = from.midX + (to.midX - from.midX) * k
        let y = from.midY + (to.midY - from.midY) * k
        return CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
    }
}

extension ClipTransition {

    /// What a match cut on a cut at `cutAtMS` needs at `ms` beyond its eased
    /// progress, or nil for any other kind.
    public func matchingMoment(atMS ms: Int, cutAtMS: Int) -> MatchCutMoment? {
        guard kind.carriesAnElement else { return nil }
        return MatchCutMoment(match: match, time: ClipTransition.progress(atMS: ms, cutAtMS: cutAtMS, self))
    }
}

extension ClipTransitionKind {

    /// The kinds that carry one element across the join rather than whole
    /// pictures, in the order the picker lists them after the modern set.
    public static let element: [ClipTransitionKind] = [.matchCut]

    /// Whether this one carries an element across.
    public var carriesAnElement: Bool { Self.element.contains(self) }
}

extension Layer {

    // MARK: - Where the element is

    /// The elements a match cut between these two shots carries, on the
    /// canvas: the two regions placed in each shot's box, or every pair of
    /// layers it matches by name (`matchedPairs`). Empty where it finds
    /// nothing to carry.
    public static func matchCutElements(_ outgoing: Layer, _ incoming: Layer,
                                        match: TransitionMatch?) -> [MatchCutElement] {
        if let regions = match?.regions {
            return [MatchCutElement(from: placed(regions.from, in: outgoing.frame),
                                    to: placed(regions.to, in: incoming.frame))]
        }
        return matchedPairs(outgoing, incoming, match: match).map {
            MatchCutElement(from: $0.out.drawnBox, to: $0.into.drawnBox)
        }
    }

    /// A region said as shares of `box`, on the canvas.
    static func placed(_ share: CGRect, in box: CGRect) -> CGRect {
        let b = box.standardized
        return CGRect(x: b.minX + share.minX * b.width, y: b.minY + share.minY * b.height,
                      width: share.width * b.width, height: share.height * b.height)
    }

    /// What a layer covers on the canvas: a group the box its pieces make, a
    /// layer its own box.
    var drawnBox: CGRect { (isGroup ? localBounds : frame).standardized }

    /// This shot's own layers, each placed on the canvas, with where each
    /// sits among them.
    var placedChildren: [Layer] {
        guard isGroup else { return [] }
        return children.map { child in
            var placed = child
            placed.frame = child.frame.offsetBy(dx: frame.minX, dy: frame.minY)
            return placed
        }
    }

    /// The pairs of layers a match cut carries by name, each placed on the
    /// canvas: the one pair `match` names, or, when it names none, every name
    /// both shots hold exactly once (Magic Move). A name held twice on one
    /// side is ambiguous and is not carried.
    static func matchedPairs(_ outgoing: Layer, _ incoming: Layer,
                             match: TransitionMatch?) -> [(out: Layer, into: Layer)] {
        let outs = outgoing.placedChildren, intos = incoming.placedChildren
        guard !outs.isEmpty, !intos.isEmpty else { return [] }
        func once(_ list: [Layer]) -> [String: Layer] {
            var seen: [String: Int] = [:]
            for layer in list { seen[layer.name, default: 0] += 1 }
            return Dictionary(uniqueKeysWithValues: list.filter { seen[$0.name] == 1 && $0.isVisible }
                .map { ($0.name, $0) })
        }
        let outByName = once(outs), intoByName = once(intos)
        if let names = match?.names {
            guard let out = outByName[names.from], let into = intoByName[names.to] else { return [] }
            return [(out, into)]
        }
        return intos.compactMap { into in
            guard let out = outByName[into.name], intoByName[into.name] != nil else { return nil }
            return (out, into)
        }
    }

    // MARK: - Drawing it

    /// **A match cut, drawn** at `p` (already along its curve, which the
    /// element travels on) and `moment.time` (plain time, which everything
    /// else runs on): the outgoing shot whole at nought and the incoming one
    /// whole at one.
    static func matchCutDrawn(_ outgoing: Layer, into incoming: Layer, progress p: Double,
                              moment: MatchCutMoment?) -> [Layer] {
        let time = moment?.time ?? p
        guard time > 0 || p > 0 else { return [outgoing] }
        guard time < 1 || p < 1 else { return [incoming] }
        let match = moment?.match
        if match?.isRegion != true, !matchedPairs(outgoing, incoming, match: match).isEmpty {
            return magicMoved(outgoing, into: incoming, match: match, progress: p, time: time)
        }
        // Round the element the frame dissolves, softening a little on the
        // way through so the one thing that stays sharp is what is carried.
        let fade = crossing(time, 0.1, 0.9)
        let soften = sin(Double.pi * time)
        var out = outgoing, into = incoming
        out.style.blurRadius = max(out.style.blurRadius, blurThroughRadius(out.frame) * 0.25 * soften)
        into.style.blurRadius = max(into.style.blurRadius, blurThroughRadius(into.frame) * 0.25 * soften)
        let frame = crossFaded(out, into: into, progress: fade)
        guard let regions = match?.regions else { return frame }
        let element = MatchCutElement(from: placed(regions.from, in: outgoing.frame),
                                      to: placed(regions.to, in: incoming.frame))
        let box = element.box(at: p)
        guard box.width >= 0.5, box.height >= 0.5 else { return frame }
        let hand = handOver(p)
        let outPiece = outgoing.carried(from: element.from, to: box, covering: true)
            .windowed(box, id: transitionMatchID(of: outgoing.id, 2))
        let intoPiece = incoming.carried(from: element.to, to: box, covering: true)
            .windowed(box, id: transitionMatchID(of: incoming.id, 3))
        var card = elementCard(outPiece, intoPiece, handOver: hand,
                               id: transitionMatchID(of: outgoing.id, 1), name: "\(outgoing.name) element")
        // Lifted while it flies: a soft shadow that rises and settles with it,
        // so it reads as one thing above the frame rather than a hole in it.
        let lift = sin(Double.pi * time)
        if lift > 0.01 {
            let soft = min(box.width, box.height) * 0.12 + min(outgoing.frame.width, outgoing.frame.height) * 0.01
            card?.style.shadows = [ShadowStyle(radius: soft, offset: CGSize(width: 0, height: soft * 0.4),
                                               opacity: 0.45 * lift)]
        }
        return frame + [card].compactMap { $0 }
    }

    /// How far the element's incoming side is up, along its path: over the
    /// stretch where the box is still near the size it left, so neither side
    /// is ever seen blown up far past the size it was drawn at (a button
    /// grown tenfold is a smear, not a button).
    static func handOver(_ p: Double) -> Double { crossing(p, 0.1, 0.55) }

    /// Two shots made of layers, Magic Move: every matched pair carried from
    /// where it was to where it is, the layers with no partner fading where
    /// they stand, in the incoming shot's order (a matched background stays
    /// behind the words that come and go over it). The outgoing layers with no
    /// partner sit just above the matched layer they sat above.
    static func magicMoved(_ outgoing: Layer, into incoming: Layer, match: TransitionMatch?,
                           progress p: Double, time: Double) -> [Layer] {
        let pairs = matchedPairs(outgoing, incoming, match: match)
        let fade = crossing(time, 0.1, 0.9)
        let hand = handOver(p)
        let matchedOut = Set(pairs.map(\.out.id)), matchedIn = Set(pairs.map(\.into.id))
        var cards: [UUID: Layer] = [:]
        for (n, pair) in pairs.enumerated() {
            let element = MatchCutElement(from: pair.out.drawnBox, to: pair.into.drawnBox)
            let box = element.box(at: p)
            let out = pair.out.carried(from: element.from, to: box, covering: false)
            let into = pair.into.carried(from: element.to, to: box, covering: false)
            cards[pair.into.id] = elementCard(out, into, handOver: hand,
                                              id: transitionMatchID(of: pair.out.id, UInt8(truncatingIfNeeded: 4 + n)),
                                              name: pair.into.name)
        }
        // The outgoing shot's unmatched layers, each under the matched layer
        // it sat just above (or at the very back), fading out.
        var leaving: [UUID?: [Layer]] = [:]
        var below: UUID?
        for layer in outgoing.placedChildren {
            if matchedOut.contains(layer.id) {
                below = pairs.first { $0.out.id == layer.id }?.into.id
                continue
            }
            leaving[below, default: []].append(layer.faded(by: 1 - fade))
        }
        var drawn = leaving[nil] ?? []
        for layer in incoming.placedChildren {
            if matchedIn.contains(layer.id) {
                if let card = cards[layer.id] { drawn.append(card) }
                drawn += leaving[layer.id] ?? []
            } else {
                drawn.append(layer.faded(by: fade))
            }
        }
        // Held to the incoming shot's look as a whole: its opacity over
        // every piece, so a page at half strength morphs at half strength.
        let whole = incoming.style.opacity
        return drawn.filter { $0.style.opacity > 0.001 }.map { $0.faded(by: whole) }
    }

    /// This layer grown and moved so the part of it at `from` stands at `to`:
    /// grown to cover `to` (a region, cut by the window it is drawn through)
    /// or to fit inside it (a layer, which is its own shape), the same amount
    /// both ways so it never stretches out of shape.
    func carried(from: CGRect, to box: CGRect, covering: Bool) -> Layer {
        let wide = box.width / max(from.width, 0.5), tall = box.height / max(from.height, 0.5)
        let scale = covering ? max(wide, tall) : min(wide, tall)
        let pivot = CGPoint(x: from.midX, y: from.midY)
        var carried = drawnLarger(by: scale, about: pivot, passing: true)
        carried.frame = carried.frame.offsetBy(dx: box.midX - pivot.x, dy: box.midY - pivot.y)
        return carried
    }

    /// The element's two sides in one card, the incoming side added over the
    /// outgoing one so their shares sum to the whole where both cover it:
    /// solid all the way through. `handOver` is how far the incoming side is
    /// up. Each side is re-named under the card's own ids, so neither is ever
    /// the id of the shot the frame round it is drawing.
    static func elementCard(_ outgoing: Layer?, _ incoming: Layer?, handOver: Double, id: UUID,
                            name: String) -> Layer? {
        var pieces: [Layer] = []
        if var out = outgoing, handOver < 0.999 {
            out.style.opacity *= 1 - handOver
            out.style.blendMode = .normal
            out = out.renamed(under: transitionMatchID(of: id, 0x21))
            pieces.append(out)
        }
        if var into = incoming, handOver > 0.001 {
            into.style.opacity *= handOver
            into.style.blendMode = pieces.isEmpty ? .normal : .add
            into = into.renamed(under: transitionMatchID(of: id, 0x22))
            pieces.append(into)
        }
        guard !pieces.isEmpty else { return nil }
        let box = pieces.map(\.turnedReach).reduce(pieces[0].turnedReach) { $0.union($1) }
        let inside = pieces.map { piece -> Layer in
            var placed = piece
            placed.frame = piece.frame.offsetBy(dx: -box.minX, dy: -box.minY)
            return placed
        }
        return Layer(id: id, name: name,
                     content: .group(GroupContent(children: inside, isFrame: true, clipsContents: false)),
                     frame: box, isVisible: true, isLocked: true)
    }

    /// This layer as it looks at this moment, under `id`: the same picture,
    /// place, crop, look and tilt (the way `transitionPartner` copies a shot),
    /// so a copy drawn beside the original never shares an id with it.
    func renamed(under id: UUID) -> Layer {
        var copy = Layer(id: id, name: name, content: content, frame: frame, crop: crop, transform: transform,
                         style: style, isVisible: isVisible, isLocked: true, placement: placement)
        copy.movie = movie
        copy.turn3D = turn3D
        return copy
    }

    /// The ids a match cut draws its element under: one per piece, never the
    /// id of anything somebody has.
    static func transitionMatchID(of id: UUID, _ n: UInt8) -> UUID {
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        bytes[5] ^= 0x90 &+ n
        bytes[10] ^= 0x90 &+ n
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

extension PhotonzDocument {

    /// The names a match cut at `place` could carry: every layer name both
    /// shots hold exactly once, in the incoming shot's order. Empty at a cut
    /// inside one recording, where neither side is made of layers.
    public func matchCutNames(at place: TimelineCutPlace) -> [String] {
        guard case let .edit(outgoing, incoming) = place,
              let out = layer(id: outgoing), let into = layer(id: incoming) else { return [] }
        return Layer.matchedPairs(out, into, match: nil).map(\.into.name)
    }
}

extension TransitionMatch {

    /// What the panel's Carries row says for a match cut carrying `match`.
    public static func carriesTitle(_ match: TransitionMatch?) -> String {
        guard let match else { return sameNamesTitle }
        if match.isRegion { return "A region" }
        guard let names = match.names else { return sameNamesTitle }
        return names.from == names.to ? names.from : "\(names.from) to \(names.to)"
    }

    /// Magic Move over every name the two shots share.
    public static let sameNamesTitle = "Same names"
}

// MARK: - Two pages held still for the move

extension PhotonzDocument {

    /// How far from its edge a page's parts are taken to have settled: a
    /// title's ins and outs run well inside a second and a half, and half the
    /// page is the most it ever spends on them.
    static let matchCutSettleMS = 1500

    /// `shown` (this document drawn at `ms`) with the parts a match cut
    /// carries between two pages held in their settled look. A title page's
    /// parts animate in at its start and out at its end; carried by a match
    /// cut, the move IS how they leave and arrive, so the outgoing page's
    /// carried parts stop where they stood before their outs began and the
    /// incoming page's stand where they land until their ins would have
    /// finished. Without this the carried title was half faded out before the
    /// move started, and a carried background stood at nothing in the middle
    /// of it (2026-12-08, two Keynote pages).
    ///
    /// Only the carried parts: the rest of each page comes and goes the way
    /// its own design says.
    func withMatchCutPagesHeld(_ shown: [Layer], atMS ms: Int, cycleMS: Int) -> [Layer] {
        guard hasEditPointTransitions else { return shown }
        let joins = editPointTransitions().filter { $0.drawn?.kind.carriesAnElement == true }
        guard !joins.isEmpty else { return shown }
        var shown = shown
        let places = topLevelIndex
        for join in joins {
            guard let out = places[join.outgoing], let into = places[join.incoming],
                  let outTime = layers[out].time, let inTime = layers[into].time,
                  layers[out].isGroup, layers[into].isGroup, join.drawn?.match?.isRegion != true else { continue }
            let pairs = Layer.matchedPairs(layers[out], layers[into], match: join.drawn?.match)
            guard !pairs.isEmpty else { continue }
            let outHold = max(outTime.inMS + outTime.lengthMS / 2, outTime.outMS - Self.matchCutSettleMS)
            let inHold = min(inTime.inMS + inTime.lengthMS / 2, inTime.inMS + Self.matchCutSettleMS)
            if ms > outHold {
                shown[out] = held(shown[out], ids: Set(pairs.map(\.out.id)), from: layers[out], atMS: outHold,
                                  cycleMS: cycleMS)
            }
            if ms < inHold {
                shown[into] = held(shown[into], ids: Set(pairs.map(\.into.id)), from: layers[into], atMS: inHold,
                                   cycleMS: cycleMS)
            }
        }
        return shown
    }

    /// `page` with the parts `ids` names replaced by how they look at `hold`.
    private func held(_ page: Layer, ids: Set<UUID>, from authored: Layer, atMS hold: Int, cycleMS: Int) -> Layer {
        let settled = authored.shownTree(atTimeMS: hold).movedTree(atDocumentTimeMS: hold, documentCycleMS: cycleMS)
        var page = page
        let still = Dictionary(uniqueKeysWithValues: settled.children.filter { ids.contains($0.id) }.map { ($0.id, $0) })
        page.children = page.children.map { child in
            guard var part = still[child.id] else { return child }
            part.isVisible = child.isVisible || part.isVisible
            return part
        }
        return page
    }
}
