import CoreGraphics
import Foundation

/// What the ONE Corner Radius row reads and writes, over everything picked.
///
/// Rounding means two different things underneath. A rectangle rounds by
/// curving the outline it draws, so the curve follows its border; a picture, a
/// frame or a group rounds by having its corners masked off. The panel used to
/// carry a slider for each of those, one in the shape's own section and one
/// under Effects, both labelled Corner Radius, with nothing to say which was
/// which or what happened when they disagreed (they fought: the mask chopped
/// the corners off the rectangle's outline).
///
/// So there is one row. It reads whichever number is actually rounding each
/// picked layer and writes back to whichever field rounds it properly, which
/// means one slider can round a screenshot and a box drawn on top of it in the
/// same pull.
public struct CornerRadiusSelection: Hashable, Sendable {

    public struct Member: Hashable, Sendable {
        public let id: UUID
        /// How round each of this layer's four corners is right now, whichever
        /// way it rounds.
        public let radii: CornerRadii
        /// The same as one number, for the slider: the one all four are, or the
        /// roundest of them while they disagree.
        public var radius: CGFloat { radii.uniform ?? radii.largest }
        /// Half its short edge: where its corners are already fully round.
        public let limit: CGFloat
        /// True when this layer rounds by having its corners masked off, which
        /// is a part of its look. A rectangle curves the outline it draws
        /// instead, which is part of the shape rather than part of the look.
        public let roundsViaStyle: Bool
        /// The lowest this layer's corners can be taken. Nought for everything
        /// that rounds itself; for a group, the curve its contents already
        /// have, because a group masks its corners off and a mask can never put
        /// a curve back (`ContainerRounding.swift`).
        public let floor: CornerRadii
        /// True when this layer is a card told to cut off whatever sticks out
        /// past its edge, so the number rounds the curve it CROPS with rather
        /// than a corner it paints (`ContainerRounding.swift`).
        public let cropsContents: Bool
        /// True when this layer is a path, whose corners are its own sharp
        /// points rather than the four of a box (`PathCornerRounding.swift`).
        /// It has no four corners to open apart.
        public let roundsPathPoints: Bool

        public init(id: UUID, radii: CornerRadii, limit: CGFloat, roundsViaStyle: Bool,
                    floor: CornerRadii = .none, cropsContents: Bool = false,
                    roundsPathPoints: Bool = false) {
            self.id = id
            self.radii = radii
            self.limit = limit
            self.roundsViaStyle = roundsViaStyle
            self.floor = floor
            self.cropsContents = cropsContents
            self.roundsPathPoints = roundsPathPoints
        }
    }

    public let members: [Member]
    /// How many layers are picked altogether, including the ones this row
    /// skips, so it can say what it does and does not reach.
    public let selectionCount: Int
    /// How many picked GROUPS this row reached past, to speak for the things
    /// inside them instead (`ContainerRounding.swift`). What lets the row say
    /// so on its track, since a group has no corners of its own and a number
    /// that silently means something else is the panel lying.
    public let reachedIntoContainers: Int

    public init(members: [Member], selectionCount: Int, reachedIntoContainers: Int = 0) {
        self.members = members
        self.selectionCount = selectionCount
        self.reachedIntoContainers = reachedIntoContainers
    }

    /// Whether this row is speaking for what is inside something picked rather
    /// than for the thing itself.
    public var reachesContents: Bool { reachedIntoContainers > 0 }

    /// Whether everything this row speaks for is a card that CROPS, so the
    /// number is the curve its edge cuts with. Everything, not some: a sentence
    /// that was true of one of three picked layers would be the panel guessing
    /// on the reader's behalf.
    public var cropsContents: Bool {
        !members.isEmpty && members.allSatisfy(\.cropsContents)
    }

    public var count: Int { members.count }
    public var isEmpty: Bool { members.isEmpty }

    /// Whether anything this row speaks for is a path rounding its own points.
    /// A path has as many corners as it has sharp points, not four, so the
    /// row does not offer to open four corners apart over one.
    public var roundsPathPoints: Bool { members.contains(where: \.roundsPathPoints) }

    /// The layers a drag in this row rounds, in the order they were given.
    public var layerIDs: [UUID] { members.map(\.id) }

    /// What the four opened rows show: the corners they all wear, or that they
    /// differ.
    public var radii: StyleReading<CornerRadii> {
        guard let first = members.first?.radii else {
            return StyleReading(value: nil, isMixed: false)
        }
        let mixed = members.dropFirst().contains { $0.radii != first }
        return StyleReading(value: mixed ? nil : first, isMixed: mixed)
    }

    /// What ONE opened corner row shows across everything picked.
    public func corner(_ corner: CornerRadii.Corner) -> StyleReading<Double> {
        guard let first = members.first.map({ Double($0.radii[corner]) }) else {
            return StyleReading(value: nil, isMixed: false)
        }
        let mixed = members.dropFirst().contains { Double($0.radii[corner]) != first }
        return StyleReading(value: mixed ? nil : first, isMixed: mixed)
    }

    /// Whether anything picked has a corner rounded differently from the rest
    /// of its own. What the closed row shows the four numbers for rather than
    /// a single one that would not be true.
    public var hasUnevenCorners: Bool { members.contains { !$0.radii.isUniform } }

    /// The four numbers the closed readout shows when there is one set of them
    /// to show, so a corner typed while the rows were open is still readable
    /// once they are shut.
    public var shorthand: String? { radii.value.map(\.shorthand) }

    /// What the row shows: the number they all wear, or that they differ.
    public var reading: StyleReading<Double> {
        guard let first = members.first.map({ Double($0.radius) }) else {
            return StyleReading(value: nil, isMixed: false)
        }
        let mixed = members.dropFirst().contains { Double($0.radius) != first }
        return StyleReading(value: first, isMixed: mixed)
    }

    /// Where the knob stops: the largest picked layer's fully round. A small
    /// box in the selection must not stop a big one going round, and rounding
    /// past a layer's own half-edge simply does nothing to it.
    public var limit: Double {
        max(1, members.map { Double($0.limit) }.max() ?? 1)
    }

    /// Where the knob STARTS: the lowest anything picked can be taken.
    ///
    /// Over a group whose contents are already round this is their curve, so
    /// the knob sits where the eye says it should instead of at the far left
    /// with a dead stretch of track in front of it. It is the LOWEST floor in
    /// the selection for the same reason `limit` is the highest: a group that
    /// cannot go below 18 must not stop the plain box picked with it going all
    /// the way down.
    public var floor: Double {
        members.map { Double($0.floor.uniform ?? $0.floor.largest) }.min() ?? 0
    }

    /// Where the WALL stands on this row's own track, from 0 at the square end
    /// to 1 at fully round.
    ///
    /// The track runs from nought to `limit` whatever is picked, and the
    /// stretch below `floor` is refused: something under this layer is already
    /// that round and a mask can take a corner away but never put one back. So
    /// the row draws that stretch SPENT rather than shortening its track, which
    /// is what left a knob resting on 18 looking exactly like a knob at nought
    /// (UX-PATTERNS §4, "A control that can only act over part of its range").
    public var wall: Double {
        guard limit > 0 else { return 0 }
        return min(max(floor / limit, 0), 1)
    }

    /// Whether any of this row's track belongs to something else, so there is
    /// a wall to draw at all. Nought for everything that rounds itself.
    public var hasWall: Bool { !members.isEmpty && floor > 0 }

    /// Whether the track is spent end to end: what is inside this is already
    /// as round as a box that size goes, so there is nothing left to pull.
    ///
    /// The row STAYS, undimmed, with its thumb against the wall. Switching it
    /// off was the old answer and it looked exactly like a slider nobody had
    /// touched yet.
    public var isSpent: Bool { hasWall && floor >= limit }

    /// The one sentence the wall is explained with, or nil when there is no
    /// wall. It names the owner with the noun on screen and gives one thing to
    /// do, and it is ONE constant so the hover tip and the line a click puts
    /// under the section can never drift apart (UX-PATTERNS §4, "The wording").
    public var wallSentence: String? {
        guard hasWall else { return nil }
        let takeItLower = "Round the contents less to take it lower."
        if isSpent {
            return "What is inside this is already as round as a box goes. " + takeItLower
        }
        return "What is inside this is already rounded \(Int(floor.rounded())) px. " + takeItLower
    }

    /// A number TYPED into the row's box, held where the knob would have been
    /// held.
    ///
    /// The box holds a number inside its own ends on its own, and for nearly
    /// every row that is the whole story. This row has a third end: the wall,
    /// which is not the bottom of the track but a stretch of it that belongs
    /// to what is inside the layer. A number typed under the wall has to land
    /// ON it and SAY SO, the way the four opened corners already do, because a
    /// number that quietly becomes a different number is the one thing a box
    /// you can type into must never do.
    public func typed(_ number: CGFloat) -> Typed {
        let top = CGFloat(limit)
        let bottom = CGFloat(min(max(floor, 0), limit))
        let held = min(max(number, bottom), top)
        return Typed(radius: held, refused: hasWall && number < bottom)
    }

    /// What the row did with a typed number.
    public struct Typed: Equatable, Sendable {
        /// The rounding the layers really take.
        public let radius: CGFloat
        /// Whether the wall took the number back up, so the row owes its
        /// answer (`wallSentence`).
        public let refused: Bool

        public init(radius: CGFloat, refused: Bool) {
            self.radius = radius
            self.refused = refused
        }
    }

    /// The one picked layer whose rounding is a part of its look that a copy
    /// of a component can own, when exactly one is picked and it rounds that
    /// way. It is what puts the "follow the original again" arrow on this row,
    /// and a rectangle never gets one because its curve is not part of its
    /// look.
    public var soleStyleRoundedID: UUID? {
        guard members.count == 1, let only = members.first, only.roundsViaStyle else { return nil }
        return only.id
    }

    /// What the row says out loud when it is leaving a picked layer out.
    public var note: String? {
        guard count > 0, count < selectionCount else { return nil }
        return "Applies to \(count) of the \(selectionCount) selected layers."
    }
}

extension Layer {

    /// True when this layer is a path with at least one sharp point to round.
    public var hasRoundablePathCorners: Bool {
        guard let path else { return false }
        return !path.roundableCorners.isEmpty
    }

    /// Rounds every sharp point of a path the same. Nothing for any other
    /// layer.
    mutating func setPathCornerRadius(_ radius: CGFloat) {
        guard var path else { return }
        path.setCornerRadius(max(0, radius))
        content = .path(path)
    }

    /// True when rounding this layer curves the outline it draws rather than
    /// masking the picture of it. Only a rectangle has an outline with corners
    /// on it to curve.
    var roundsItsOwnOutline: Bool { annotation?.shape == .rectangle }

    /// True when this layer has corners to round in the first place.
    ///
    /// Appearance shows a Corner Radius only where there are corners (the
    /// user's rule, 2026-09-07). An ellipse, a line and an arrow have none, and
    /// a slider that does nothing on the thing you have picked is a slider that
    /// teaches you the panel is lying. Everything that is not a shape at all —
    /// a picture, a label, a frame, a group — is a box, so it has four.
    public var hasCorners: Bool {
        // A PATH has points, not corners. Rounding it through the style would
        // lay a rounded rectangle over it and chop its outline off at the box,
        // which is the very thing this one row exists to stop a rectangle
        // suffering (`CornerRadiusRow`). The way to round a path is to pull its
        // points, which is what it turned into a path for (`ShapeToPath.swift`).
        if path != nil { return false }
        // A 3D MODEL has no flat box to round: a radius only cut a piece out
        // of the picture of it, wherever it was turned (2026-12-18).
        if isModel { return false }
        // A MEASUREMENT is not a box either. It is two feet, a line between
        // them and a readout chip floating off to one side; its layer box is
        // only how far that drawing reaches, and there is no outline round it
        // for a radius to curve. The row was offered anyway, reading 0 px
        // under Chip Text, and pulling it changed nothing anybody could see
        // (seen on the probe, 2026-09-09). The chip's own rounding is the
        // chip's, not the layer's, and it is not this slider.
        if measure != nil { return false }
        guard let shape = annotation?.shape else { return true }
        switch shape {
        case .rectangle, .highlight: return true
        case .ellipse, .line, .arrow: return false
        }
    }
}

extension PhotonzDocument {

    /// What the Corner Radius row shows for a set of picked layers. Layers keep
    /// the order they are given, and locked ones are left out for the same
    /// reason every other style row leaves them out.
    ///
    /// `style` is how a caller reads one layer's look, so the panel can hand in
    /// the style a drag is previewing and have the row read what is on screen
    /// rather than what is on disk.
    ///
    /// `cornersOnly` leaves out the picked layers that have no corners, for the
    /// Appearance panel's rule that the row is there only where there are
    /// corners to round. The count of everything picked is kept either way, so
    /// the row can still say how many layers it is speaking for.
    ///
    /// `skippingKnobbedCopies` leaves out a copy whose original exposes a
    /// rounding, because that copy's roundness is the knob in the Component
    /// section and its own outer mask cuts nothing anybody can see
    /// (`InstanceRounding.swift`). Asked for by the panel that has a Component
    /// section to hand the number to; the release before it asks for the row
    /// exactly as it always did.
    ///
    /// `readingWhatShows` makes the row speak for the picture rather than for
    /// the model underneath it: over a group, it reads the curve on screen and
    /// stops where the group's contents already are, instead of reading a
    /// mask nobody can see and leaving a dead stretch at the start of the pull
    /// (`ContainerRounding.swift`). Asked for by the panel that reads what is
    /// drawn; the release before it asks for the row exactly as it always did.
    public func cornerRadiusSelection(layerIDs: [UUID],
                                      cornersOnly: Bool = false,
                                      skippingKnobbedCopies: Bool = false,
                                      readingWhatShows: Bool = false,
                                      style: (Layer) -> LayerStyle = { $0.style })
    -> CornerRadiusSelection {
        var members: [CornerRadiusSelection.Member] = []
        var reachedInto = 0
        for id in layerIDs {
            guard let layer = layer(id: id), !layer.isLocked else { continue }
            // A path's corners are its sharp points, and the panel that reads
            // what is drawn rounds them (`PathCornerRounding.swift`). The
            // release before it leaves a path exactly as it always did.
            let pathCorners = readingWhatShows && layer.hasRoundablePathCorners
            guard !cornersOnly || layer.hasCorners || pathCorners else { continue }
            if pathCorners, let path = layer.path {
                members.append(pathMember(of: layer, path: path))
                continue
            }
            guard !skippingKnobbedCopies || !roundingIsAKnob(layerID: id) else { continue }
            // A group has no corners of its own to round, so the row speaks for
            // the things inside it instead, exactly as if they had been picked
            // (`ContainerRounding.swift`). A container with nothing inside it
            // that could show a curve falls through to masking itself, the way
            // it always did.
            let reached = readingWhatShows ? layer.roundableContents : []
            guard !reached.isEmpty else {
                members.append(member(of: layer, readingWhatShows: readingWhatShows, style: style))
                continue
            }
            reachedInto += 1
            members += reached.map {
                member(of: $0, readingWhatShows: readingWhatShows, style: style)
            }
        }
        return CornerRadiusSelection(members: members, selectionCount: layerIDs.count,
                                     reachedIntoContainers: reachedInto)
    }

    /// One layer's place in the row: how round it is, how round it can go, and
    /// how it rounds.
    private func member(of layer: Layer, readingWhatShows: Bool,
                        style: (Layer) -> LayerStyle) -> CornerRadiusSelection.Member {
        let bounds = layer.localBounds
        let shown = readingWhatShows
            ? layer.shownCornerRadii(style: style(layer))
            : displayedCornerRadii(of: layer, style: style(layer))
        return CornerRadiusSelection.Member(
            id: layer.id,
            radii: shown,
            limit: max(1, min(bounds.width, bounds.height) / 2),
            roundsViaStyle: !layer.roundsItsOwnOutline,
            floor: readingWhatShows ? layer.cornerRadiusFloor : .none,
            cropsContents: readingWhatShows && layer.roundingCropsItsContents)
    }

    /// A path's place in the row: the radius its corners wear, as one number
    /// when they agree, and how round its corners can go when they all round
    /// together.
    private func pathMember(of layer: Layer, path: PathContent) -> CornerRadiusSelection.Member {
        let corners = path.roundableCorners
        let radii = corners.map { path.anchors[$0].cornerRadius }
        let most = radii.max() ?? 0
        let least = radii.min() ?? 0
        // Four numbers is what the row reads in, so corners that disagree are
        // said as four that disagree: the row then says Mixed over a path
        // just as it does over a box rounded corner by corner.
        let shown = most == least
            ? CornerRadii(most)
            : CornerRadii(topLeft: most, topRight: most, bottomRight: most, bottomLeft: least)
        let limit = corners.map { path.cornerRadiusLimit(at: $0, allCorners: true) }.max() ?? 1
        return CornerRadiusSelection.Member(id: layer.id, radii: shown, limit: max(1, limit),
                                            roundsViaStyle: false, roundsPathPoints: true)
    }

    /// The number the row shows for one layer: the one that is rounding it.
    ///
    /// A rectangle's own curve normally speaks for it. The exception is a
    /// rectangle rounded by the old mask and nothing else, which is what the
    /// second slider left behind: reading zero there would be a row denying
    /// what is plainly on the canvas, so it reads the mask, and the first nudge
    /// moves that rounding onto the outline where it belongs.
    private func displayedCornerRadii(of layer: Layer, style: LayerStyle) -> CornerRadii {
        layer.roundedCornerRadii(style: style)
    }

    /// One pull, every picked layer, each rounded the way it rounds. Returns
    /// how many took it, so a caller can tell a no-op from an edit. Locked
    /// layers are left exactly as they are.
    ///
    /// `onlyWhatShows` writes a container nothing but the part of the number
    /// that does something. A group masks its corners off and a mask can never
    /// put a curve back, so a number at or under the curve its contents already
    /// have leaves the group carrying no mask at all rather than one that cuts
    /// nothing: square the button inside it later and it goes square with it,
    /// instead of staying clipped to a curve nobody chose
    /// (`ContainerRounding.swift`).
    @discardableResult
    public mutating func setCornerRadii(layerIDs: [UUID], to radii: CornerRadii,
                                        onlyWhatShows: Bool = false) -> Int {
        let radii = radii.used
        var changed = 0
        for id in layerIDs {
            guard let layer = layer(id: id), !layer.isLocked else { continue }
            if onlyWhatShows, layer.hasRoundablePathCorners {
                // A path rounds its own sharp points, every one the same.
                updateLayer(id: id) { $0.setPathCornerRadius(radii.uniform ?? radii.largest) }
                changed += 1
                continue
            }
            let floor = onlyWhatShows ? layer.cornerRadiusFloor : .none
            let wanted = floor.isRound ? radii.doingSomethingOver(floor) : radii
            // Each layer rounded the way it rounds, and the other number put to
            // nought: two radii fighting over one rectangle is the thing this
            // row exists to end (`ComponentNumberKnob.swift`, which is where a
            // number knob on a copy rounds from too, so the two can never
            // disagree).
            updateLayer(id: id) { $0.setRoundedCorners(wanted) }
            changed += 1
        }
        return changed
    }

    /// The one slider: every corner of every picked layer the same. Opening the
    /// four is the deliberate act, so the number that is always there goes on
    /// meaning what it always meant, and pulling it flattens a shape whose
    /// corners had been set apart — in ONE undo step, like any other pull.
    @discardableResult
    public mutating func setCornerRadius(layerIDs: [UUID], to radius: CGFloat) -> Int {
        setCornerRadii(layerIDs: layerIDs, to: CornerRadii(max(0, radius)))
    }

    /// ONE corner of every picked layer, leaving its other three alone. What an
    /// opened corner row writes.
    @discardableResult
    public mutating func setCornerRadius(layerIDs: [UUID], corner: CornerRadii.Corner,
                                         to radius: CGFloat,
                                         onlyWhatShows: Bool = false) -> Int {
        var changed = 0
        for id in layerIDs {
            guard let layer = layer(id: id), !layer.isLocked else { continue }
            // The same rule the one slider follows: over a container, a number
            // at or under the curve its contents already have cuts nothing, so
            // it is not written at all.
            if onlyWhatShows, layer.hasRoundablePathCorners {
                // A path has no top left: one corner of four means them all.
                updateLayer(id: id) { $0.setPathCornerRadius(radius) }
                changed += 1
                continue
            }
            let floor = onlyWhatShows ? layer.cornerRadiusFloor[corner] : 0
            let wanted = radius > floor ? radius : 0
            updateLayer(id: id) { $0.setRoundedCorner(corner, to: wanted) }
            changed += 1
        }
        return changed
    }
}

// MARK: - The curve everything round a layer's box follows

extension AnnotationContent {

    /// How round the shape's SILHOUETTE is where it meets the shape's own
    /// frame: the line a ring round the box, or a mask cut out of it, has to
    /// follow. Zero for anything that is not a rectangle, and for a rectangle
    /// that is not rounded.
    ///
    /// `cornerRadius` is the radius of the path the stroke rides, and that
    /// path is not the frame: it is inset by half a width for an inside
    /// outline, sits on the frame for a centred one, and is pushed half a width
    /// out for an outside one (`AnnotationRasterizer`). The silhouette is that
    /// path grown by half a width, so the curve at the frame is half a width
    /// wider than the path's, less however far the whole thing was pushed past
    /// the frame.
    ///
    /// `size` is the shape's box in the same unit its numbers are stated in,
    /// which is document points.
    public func boxCornerRadii(in size: CGSize) -> CornerRadii {
        guard shape == .rectangle, cornerRadii.isRound else { return .none }
        let outset = strokeOutset
        let inset = strokeWidth / 2 - outset
        let path = CGSize(width: size.width - 2 * inset, height: size.height - 2 * inset)
        guard path.width > 0, path.height > 0 else { return .none }
        // Rounding past fully round is fully round, exactly as the rasterizer
        // clamps it, so a shape pulled thin does not grow a curve wider than it
        // is. A SQUARE corner stays square: growing it by half a line would
        // make a lozenge of a sharp box.
        return cornerRadii.fitted(in: path).grown(by: strokeWidth / 2 - outset)
    }

    /// The same, as one number, for everything that only ever wanted even
    /// corners.
    public func boxCornerRadius(in size: CGSize) -> CGFloat {
        let radii = boxCornerRadii(in: size)
        return radii.uniform ?? radii.largest
    }
}

extension Layer {

    /// How round this layer's own box is: the one curve every ring round it,
    /// and every mask cut out of it, follows.
    ///
    /// A rectangle curves the outline it draws, so its own curve answers here
    /// — the layer style's radius is deliberately nought on one, which is why
    /// a border added to a rounded box used to come out a hard square frame
    /// (reported by the user, 2026-09-07). Everything else is rounded by the
    /// mask its look carries, and so is a rectangle rounded by nothing but that
    /// old mask, so a document written before the one Corner Radius row paints
    /// what it always painted (`roundedCornerRadius`).
    ///
    /// `boxSize` is the layer's box in the unit the shape's own numbers are
    /// stated in, which is document points.
    public func boxCornerRadii(boxSize: CGSize) -> CornerRadii {
        let own = annotation?.boxCornerRadii(in: boxSize) ?? .none
        return own.isRound ? own : style.cornerRadii
    }

    /// The same, as one number, for everything that only ever wanted even
    /// corners.
    public func boxCornerRadius(boxSize: CGSize) -> CGFloat {
        let radii = boxCornerRadii(boxSize: boxSize)
        return radii.uniform ?? radii.largest
    }
}
