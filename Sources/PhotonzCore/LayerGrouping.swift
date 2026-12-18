import CoreGraphics
import Foundation

/// Grouping as the interface sees it: what ⌘G and ⇧⌘G are allowed to do, where
/// a click on the canvas lands once layers can nest, and how a tree of layers
/// reads in canvas coordinates.
///
/// The one rule everything here follows: **a click picks the outermost thing
/// you are not already inside**. A group is one object until you deliberately
/// step into it, which is what makes a grouped card behave like a card rather
/// than like the pieces it is made of. Stepping in is a double click, and the
/// group you stepped into is the *context* every function below takes.
///
/// A screen is the one exception, and it is one on purpose: what sits directly
/// on a screen is picked by a plain click, because a screen is the surface you
/// are building on rather than a package you opened. One level only, so a
/// group on a screen is still a group.
/// See `docs/design/ui-building.md`, "The two canvas gestures".
extension PhotonzDocument {

    // MARK: - What the menu rows are allowed to do

    /// Whether ⌘G would make a group out of `ids`.
    ///
    /// Grouping happens inside ONE list: the selected layer nearest the canvas
    /// decides which one, and ids that live elsewhere in the tree stay where
    /// they are rather than being yanked out of their group. So the row is live
    /// only when at least two unlocked layers of that one list are selected.
    /// The locked Background never joins, which is why Select All then ⌘G on a
    /// screenshot with one annotation on it does nothing.
    public func canGroup(ids: Set<UUID>) -> Bool {
        groupableMembers(ids: ids).count >= 2
    }

    /// The selected ids that a ⌘G would actually wrap up, in the order they
    /// sit in their shared list. Empty when nothing can be grouped.
    func groupableMembers(ids: Set<UUID>) -> [UUID] {
        let paths = ids.compactMap { path(of: $0) }
        // The anchor: nearest the canvas, topmost on a tie. `groupLayers` picks
        // the same one, so the row's enablement and the command agree.
        guard let anchor = paths.min(by: {
            $0.count != $1.count ? $0.count < $1.count : ($0.last ?? 0) > ($1.last ?? 0)
        }) else { return [] }
        let parent = Array(anchor.dropLast())
        let siblings = parent.isEmpty ? layers : (layer(atPath: parent)?.children ?? [])
        return siblings.filter { ids.contains($0.id) && !$0.isLocked }.map(\.id)
    }

    /// Whether ⇧⌘G would take something apart: at least one unlocked group is
    /// selected. A mixed selection still offers it, and only the groups in it
    /// come apart.
    public func canUngroup(ids: Set<UUID>) -> Bool {
        !ungroupableMembers(ids: ids).isEmpty
    }

    private func ungroupableMembers(ids: Set<UUID>) -> [UUID] {
        ids.filter { id in
            guard let layer = layer(id: id) else { return false }
            // Clips merged into one come apart with Break Apart, which is what
            // ⇧⌘G means on one, the way it is Final Cut's Break Apart key.
            if layer.merged != nil { return canBreakApart(id) }
            return layer.isGroup && !layer.isLocked
        }
    }

    /// A name no group in the document is using yet: "Group", then "Group 2",
    /// "Group 3"… so two groups made a second apart are tellable apart in the
    /// layers list.
    public func freshGroupName(base: String = "Group") -> String {
        LayerNaming.firstFree(base: base, taken: Set(allLayers.map(\.name)))
    }

    /// Dissolves every group in `ids` in ONE mutation, so ⇧⌘G over a
    /// multi-selection is a single undo step. Each group's children land back
    /// in its own slot with their positions rewritten, so nothing moves on
    /// screen; a group nested inside one being dissolved comes out whole.
    /// Returns the freed layers' ids, which is what the caller selects next.
    /// Non-groups and locked groups are ignored.
    @discardableResult
    public mutating func ungroupLayers(ids: Set<UUID>) -> [UUID] {
        // Deepest first, so dissolving an outer group can't invalidate the
        // path of an inner one still to come.
        var freed: [UUID] = []
        let members = ungroupableMembers(ids: ids)
        for id in members where layer(id: id)?.merged != nil {
            freed.append(contentsOf: breakApart(id))
        }
        let targets = members.filter { layer(id: $0) != nil && layer(id: $0)?.merged == nil }
            .compactMap { id -> (id: UUID, depth: Int)? in
                path(of: id).map { (id, $0.count) }
            }
            .sorted { $0.depth > $1.depth }
        for target in targets {
            freed.append(contentsOf: ungroupLayer(id: target.id))
        }
        return freed
    }

    // MARK: - Where a click lands

    /// What a plain click selects, and the group it resolved inside.
    ///
    /// `context` is where the pointer already is: nil for the canvas, or the
    /// group a double click stepped into. A click inside that group (or inside
    /// one of the groups above it) picks the child at that level; a click
    /// anywhere else leaves the group behind and picks a top-level layer, so
    /// there is always one obvious way back out. Nil when nothing was hit.
    ///
    /// The exception is a screen: a click on something sitting straight on one
    /// picks that thing without stepping in first, and the screen comes back
    /// as the context so the next click stays at that level. A click on the
    /// screen's own empty surface still picks the screen itself.
    ///
    /// A title is the other exception: see `titlePartTarget`. `holding` is
    /// the layer already picked, which only a title reads.
    public func selectionTarget(at point: CGPoint, zoom: CGFloat = 1,
                                inside context: UUID?,
                                holding: UUID? = nil,
                                captionPillSize: CaptionPillSizing? = nil)
    -> (id: UUID, context: UUID?)? {
        guard let hit = hitTestPath(point, zoom: zoom, captionPillSize: captionPillSize)
        else { return nil }
        if let title = titlePartTarget(along: hit, inside: context, holding: holding) { return title }
        // Walk out from where we are: the deepest context the click is
        // actually inside wins, so clicking a sibling keeps you at that level.
        var candidate = context
        while let id = candidate, let candidatePath = path(of: id) {
            if hit.count > candidatePath.count, Array(hit.prefix(candidatePath.count)) == candidatePath,
               let picked = layer(atPath: Array(hit.prefix(candidatePath.count + 1))) {
                return (picked.id, id)
            }
            candidate = parentID(of: id)
        }
        guard let outermost = layer(atPath: [hit[0]]) else { return nil }
        // A screen is see-through for what sits ON it. A screen is a surface
        // you build on, not a package you open: the button you just dropped is
        // the thing you meant to click, and needing a double click to reach it
        // makes every second gesture on a screen a wasted one. Exactly ONE
        // level deep, so a group on a screen is still one object and a screen
        // inside a screen is still picked whole.
        if outermost.isFrame, hit.count > 1,
           let onIt = layer(atPath: Array(hit.prefix(2))) {
            return (onIt.id, outermost.id)
        }
        return (outermost.id, nil)
    }

    /// A title is see-through to a click: whatever part of its design lies
    /// under the pointer (headline, subtitle, kicker, accent, backing shape,
    /// background) is picked straight away, with the title as the context, the
    /// way a click on a graphic in Premiere's Program monitor picks the layer
    /// of it you clicked. Escape then steps up to the whole title, and a title
    /// already held whole stays whole under the next click, so it can be
    /// dragged as one. A click inside the title that lands on nothing of its
    /// design picks the title whole. Nil when the click is not on a title, or
    /// when somebody has stepped into something deeper inside one on purpose,
    /// where the ordinary walk carries on.
    func titlePartTarget(along hit: [Int], inside context: UUID?, holding: UUID?)
    -> (id: UUID, context: UUID?)? {
        guard !hit.isEmpty else { return nil }
        for depth in 1...hit.count {
            guard let title = layer(atPath: Array(hit.prefix(depth))) else { return nil }
            guard let recipe = title.group?.titleRecipe else { continue }
            if let context, context != title.id, isDescendant(context, of: title.id) { return nil }
            let above = depth > 1 ? layer(atPath: Array(hit.prefix(depth - 1)))?.id : nil
            if holding == title.id { return (title.id, above) }
            let parts = Set(recipe.design.parts.compactMap { TitleDesign.find($0.path, in: title)?.id })
            for end in stride(from: hit.count, to: depth, by: -1) {
                if let piece = layer(atPath: Array(hit.prefix(end))), parts.contains(piece.id) {
                    return (piece.id, title.id)
                }
            }
            return (title.id, above)
        }
        return nil
    }

    /// Whether `id` is a screen sitting straight on the canvas — the one kind
    /// of container a plain click sees through.
    func isTopLevelFrame(_ id: UUID) -> Bool {
        layers.first { $0.id == id }?.isFrame ?? false
    }

    /// What a ⇧-click adds to the selection, or drops from it.
    ///
    /// A ⇧-click extends the selection at the level you are already on, and
    /// only there: at the top level it picks whole groups, the way a plain
    /// click does, and inside a group it picks that group's own pieces. A
    /// ⇧-click that lands anywhere else — out on the canvas while you are
    /// inside a group — returns nil and does nothing, because the alternative
    /// is a selection made of layers from two different lists and a silent
    /// step back out of the group you were working in. Nil too when nothing
    /// was hit.
    public func extendTarget(at point: CGPoint, zoom: CGFloat = 1,
                             inside context: UUID?,
                             captionPillSize: CaptionPillSizing? = nil) -> UUID? {
        // A context whose group has since gone means the top level.
        let level = context.flatMap { layer(id: $0) != nil ? $0 : nil }
        guard let pick = selectionTarget(at: point, zoom: zoom, inside: level,
                                         captionPillSize: captionPillSize)
        else { return nil }
        if pick.context == level { return pick.id }
        // What sits on a screen is one click away from the canvas, so a
        // ⇧-click reaches it too. Without this the gesture would quietly stop
        // working on every screen: a plain click picks the button, and the
        // ⇧-click aimed at the same button would find nothing to add.
        if level == nil, let screen = pick.context, isTopLevelFrame(screen) { return pick.id }
        // A plain click on a title picks the part under it, but a ⇧-click from
        // the top level adds the title whole, so two titles can be picked
        // together the way two groups can.
        if level == nil, let title = pick.context, layers.contains(where: { $0.id == title }),
           layer(id: title)?.group?.titleRecipe != nil { return title }
        return nil
    }

    /// What a double click selects: one level deeper than a plain click would
    /// go. Returns the layer that becomes selected and the group that becomes
    /// the new context, or nil when there is nothing deeper under the pointer —
    /// which is when a double click means whatever it already meant (opening a
    /// text layer for typing, a caption for editing).
    /// A title held whole goes one level in like any group, to the part
    /// under the pointer.
    public func descendTarget(at point: CGPoint, zoom: CGFloat = 1,
                              inside context: UUID?,
                              holding: UUID? = nil,
                              captionPillSize: CaptionPillSizing? = nil)
    -> (id: UUID, context: UUID)? {
        guard let hit = hitTestPath(point, zoom: zoom, captionPillSize: captionPillSize),
              let current = selectionTarget(at: point, zoom: zoom, inside: context, holding: holding,
                                            captionPillSize: captionPillSize),
              let currentPath = path(of: current.id),
              layer(id: current.id)?.isGroup == true,
              hit.count > currentPath.count,
              let picked = layer(atPath: Array(hit.prefix(currentPath.count + 1)))
        else { return nil }
        return (picked.id, current.id)
    }

    // MARK: - Canvas coordinates, for everything that draws

    /// A layer with its frame moved into CANVAS coordinates — what the canvas
    /// draws handles, knobs and outlines against.
    ///
    /// A leaf reports its own frame; a group reports the box it actually
    /// occupies, since a group's stored size is unused and its origin is only
    /// an anchor. For a top-level layer this is the layer itself, which is why
    /// nothing about a document without groups changes.
    ///
    /// The children of a returned group are NOT rewritten: they stay in their
    /// own space, and asking for one of them by id is how you place it.
    public func canvasLayer(id: UUID) -> Layer? {
        guard var layer = layer(id: id), let origin = parentOrigin(of: id) else { return nil }
        layer.frame = layer.localBounds.offsetBy(dx: origin.x, dy: origin.y)
        return layer
    }

    /// The topmost editable layer under a canvas point, with its frame in
    /// canvas coordinates — the form everything that draws wants it in.
    public func canvasHitTest(_ point: CGPoint, zoom: CGFloat = 1) -> Layer? {
        hitTest(point, zoom: zoom).flatMap { canvasLayer(id: $0.id) }
    }

    /// A canvas-space frame written back into the space the layer is stored
    /// in. For a top-level layer this is the frame unchanged. Leaves only: a
    /// group's stored frame is an anchor, not a box, so a group moves through
    /// `moveLayer(id:toCanvasOrigin:)` instead.
    public func parentSpaceFrame(_ frame: CGRect, of id: UUID) -> CGRect? {
        guard let origin = parentOrigin(of: id) else { return nil }
        return frame.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    /// Lands an inline text edit on an existing layer: the new words, and the
    /// box the editor measured for them.
    ///
    /// `canvasFrame` is in CANVAS coordinates, because that is the only space
    /// the inline editor has: it floats over the picture and measures the words
    /// against what is on screen. A layer inside a group stores its frame
    /// relative to that group, so the box is written back into the layer's own
    /// space here. Skipping that step moves the layer by the group's origin,
    /// which for a label inside a button throws the label clean off the button
    /// and reads, to the person who just typed it, as the words being thrown
    /// away (reported 2026-09-04).
    public mutating func commitTextEdit(id: UUID, content: TextContent, canvasFrame: CGRect) {
        guard let existing = layer(id: id), existing.text != nil else { return }
        var local = parentSpaceFrame(canvasFrame, of: id) ?? canvasFrame
        // A label in a group that centres its contents stays centred when the
        // words get longer, and one pinned right keeps its right edge. The
        // editor grows the box from the left because that is where the caret
        // is, so without this a button's label creeps off to one side every
        // time it is re-worded. It is the same rule a copy's wording knob
        // already follows.
        local = Self.reanchored(local, from: existing.frame.standardized,
                                anchor: LayerPlacement.resolving(
                                    child: existing.placement,
                                    container: parentID(of: id)
                                        .flatMap { layer(id: $0)?.group?.contentPlacement }).horizontal)
        // Whether these words stay on one line is a fact about the BOX, not
        // about the style the editor typed them in: the new-text style has
        // never heard of the bar this title sits in. Without this, retitling a
        // Nav Bar turned its title back into something that wraps and the words
        // fell out of the bottom of the bar.
        var content = content
        content.staysOnOneLine = existing.text?.staysOnOneLine
        // Words on a curve stay on it, in the curve's box: re-wording them is
        // not a reason to set them back in a straight line.
        if let onPath = existing.text?.onPath {
            content.onPath = onPath
            local = existing.frame
        }
        // Words of a title that wear no shadow stand on the title's own
        // backing (a calm title page's black or white, task
        // `title-pages-that-look-like-apple-designed-them`): re-wording them
        // gives them none.
        let bare = existing.style.shadows.isEmpty && titleLayerID(containing: id) != nil
        updateLayer(id: id) {
            $0.content = .text(content)
            $0.frame = local
            // A re-edit may have changed the color; keep the auto-contrast
            // shadow opposing it.
            if !bare { $0.style.shadow = TextBuilder.autoContrastShadow(forColorHex: content.colorHex) }
        }
    }

    /// A re-measured box put back on the edge its group lines contents up on.
    /// Left (and "scale", which is what a layer nobody gave a rule to does)
    /// keeps the box exactly where the editor left it.
    static func reanchored(_ box: CGRect, from before: CGRect,
                           anchor: HorizontalPlacement) -> CGRect {
        switch anchor {
        case .center: return CGRect(x: (before.midX - box.width / 2).rounded(), y: box.origin.y,
                                    width: box.width, height: box.height)
        case .right: return CGRect(x: before.maxX - box.width, y: box.origin.y,
                                   width: box.width, height: box.height)
        case .scale, .left, .stretch: return box
        }
    }

    /// Moves a layer so the top left of the box it occupies lands on
    /// `parentOrigin`, in the space the layer is stored in — what the
    /// inspector's X and Y fields type into.
    public mutating func moveLayer(id: UUID, toParentOrigin parentOrigin: CGPoint) {
        guard let current = layer(id: id)?.localBounds else { return }
        let delta = CGPoint(x: parentOrigin.x - current.origin.x,
                            y: parentOrigin.y - current.origin.y)
        guard delta != .zero else { return }
        updateLayer(id: id) { $0.frame = $0.frame.offsetBy(dx: delta.x, dy: delta.y) }
    }

    /// Moves a layer so the top left of the box it occupies lands on
    /// `canvasOrigin`. A group carries everything inside it, in one number
    /// changing rather than one per child — which is what makes dragging a
    /// whole grouped card across the canvas free.
    ///
    /// A 3D model goes by the box it is drawn in (`SolidPlacement.swift`),
    /// which is the box everything that lines layers up reads.
    public mutating func moveLayer(id: UUID, toCanvasOrigin canvasOrigin: CGPoint) {
        if let box = drawnSolidBox(of: id), let origin = parentOrigin(of: id) {
            guard abs(box.minX - canvasOrigin.x) > 0.05 || abs(box.minY - canvasOrigin.y) > 0.05,
                  let frame = placing(id, { $0.offsetBy(dx: canvasOrigin.x - $0.minX, dy: canvasOrigin.y - $0.minY) })
            else { return }
            updateLayer(id: id) { $0.frame = frame.offsetBy(dx: -origin.x, dy: -origin.y) }
            return
        }
        guard let current = canvasBounds(of: id) else { return }
        let delta = CGPoint(x: canvasOrigin.x - current.origin.x,
                            y: canvasOrigin.y - current.origin.y)
        guard delta != .zero else { return }
        updateLayer(id: id) { $0.frame = $0.frame.offsetBy(dx: delta.x, dy: delta.y) }
    }
}

// MARK: - A press on a screen's own surface

/// What a press with the Select tool means when it lands on a screen's own
/// empty surface — the room between the things sitting on it.
///
/// A screen is the surface you build on, so its empty room belongs to picking
/// what is on it: a drag there sweeps a band over the screen's contents, the
/// same way a drag on bare canvas sweeps the document. The screen itself is
/// still moved by a drag, once it is picked, and by its name at any time.
public enum ScreenSurfacePress: Equatable, Sendable {
    /// Sweep a band that picks from what is ON this screen, and nothing above
    /// it or beside it.
    case sweep(screen: UUID)
    /// Take hold of the screen and move it: it is already picked, so the drag
    /// is aimed at the screen rather than at what is on it.
    case move(screen: UUID)
}

extension PhotonzDocument {

    /// What a press at `point` means when it lands on a screen's empty
    /// surface, or nil for every press that does not — on something sitting on
    /// a screen, on a plain group, or out on the canvas — which is every press
    /// the canvas already had an answer for.
    ///
    /// `picked` is what is selected right now. A screen that is in there moves,
    /// because a press on something already picked has always meant "carry
    /// this", and because a screen with handles on it that would not budge
    /// from its middle reads as the canvas ignoring the pointer. A screen that
    /// is not picked sweeps, which is the whole point: rubber-banding three
    /// buttons on a screen used to pick the screen up and drag it instead.
    ///
    /// A copy of a component is one object, so its surface is neither: what is
    /// inside it belongs to its original and cannot be picked at all.
    public func screenSurfacePress(at point: CGPoint, zoom: CGFloat = 1,
                                   picked: Set<UUID>,
                                   captionPillSize: CaptionPillSizing? = nil)
    -> ScreenSurfacePress? {
        guard let hit = hitTestPath(point, zoom: zoom, captionPillSize: captionPillSize),
              let screen = layer(atPath: hit), screen.isFrame, !screen.isComponentInstance
        else { return nil }
        return picked.contains(screen.id) ? .move(screen: screen.id) : .sweep(screen: screen.id)
    }
}

// MARK: - What that press SAYS before the button goes down

/// What the pointer should say about a press on a screen's own empty surface.
///
/// The gesture is the same either way — press on the room between the things
/// on a screen and drag — and it means two different things depending on
/// something the pointer cannot see: whether that screen is picked. So the app
/// draws one mark, an open hand, and it means THIS DRAG CARRIES THE SCREEN. It
/// is on a screen's name at all times, on a picked screen's own surface, and
/// nowhere a drag would band instead, where the pointer keeps the plain arrow
/// it already wears on bare canvas, which bands the same way.
public enum ScreenSurfaceCue: Equatable, Sendable {
    /// A band, over what is on this screen. No mark: the plain arrow.
    case sweep(screen: UUID)
    /// The screen itself travels. The open hand.
    case move(screen: UUID)
    /// ⌥ held where the screen would move: the drag leaves the original
    /// behind, so the pointer wears its copy badge.
    case moveCopy(screen: UUID)
}

extension PhotonzDocument {

    /// What the pointer should say at `point`, or nil everywhere a screen's
    /// surface has nothing to say — on something sitting on a screen, on a
    /// plain group, out on the canvas.
    ///
    /// This is `screenSurfacePress` read a moment earlier, and it is written
    /// as the same call so the two can never drift: a pointer that offered a
    /// move where the press would band would be worse than no pointer at all.
    ///
    /// `optionHeld` matters only where the screen moves. ⌥ dragging a screen
    /// that is not picked USED to duplicate it and now sweeps, so a copy badge
    /// there would promise a duplicate that never arrives.
    public func screenSurfaceCue(at point: CGPoint, zoom: CGFloat = 1,
                                 picked: Set<UUID>, optionHeld: Bool,
                                 captionPillSize: CaptionPillSizing? = nil)
    -> ScreenSurfaceCue? {
        switch screenSurfacePress(at: point, zoom: zoom, picked: picked,
                                  captionPillSize: captionPillSize) {
        case .sweep(let screen)?: .sweep(screen: screen)
        case .move(let screen)?: optionHeld ? .moveCopy(screen: screen) : .move(screen: screen)
        case nil: nil
        }
    }
}

extension PhotonzDocument {

    /// How everything inside this layer's containers has been TURNED, as one
    /// map from the space the layer is drawn in to the canvas you see.
    ///
    /// Identity for a layer sitting loose on the canvas, and for every layer
    /// in a document where no group has been turned, which is every document
    /// that has never used the knob on a group. Where a group HAS been turned,
    /// this is what the canvas has to put its chrome through to draw on the
    /// piece rather than beside it.
    ///
    /// Composed innermost first, because each container's own turn is stated
    /// in its parent's upright space: a badge turned inside a card turned
    /// inside the canvas swings about its own middle first and then rides the
    /// card's swing.
    public func inheritedTurn(of id: UUID) -> CGAffineTransform {
        guard let path = path(of: id), path.count > 1 else { return .identity }
        var origin = CGPoint.zero
        var list = layers
        var turns: [CGAffineTransform] = []
        for index in path.dropLast() {
            guard list.indices.contains(index) else { break }
            let container = list[index]
            if !container.transform.isIdentity {
                let pivot = container.turnPivot
                turns.append(container.transform.affineTransform(
                    around: CGPoint(x: pivot.x + origin.x, y: pivot.y + origin.y)))
            }
            origin.x += container.frame.origin.x
            origin.y += container.frame.origin.y
            list = container.children
        }
        return turns.reversed().reduce(CGAffineTransform.identity) { $0.concatenating($1) }
    }

    /// A point on the canvas, put back into the upright space the layer's own
    /// numbers are stated in.
    ///
    /// The one door the canvas takes a pointer through before it does anything
    /// with a piece inside a card that has been TURNED. A piece's place, its
    /// size and its handles are all stated in the card's upright space; the
    /// pointer arrives in the space a person is looking at. Undo the card's
    /// swing on the pointer and every sum the canvas already does — where a
    /// handle is, how far a drag has travelled, which way a corner pulls —
    /// comes out right without knowing anything about turns at all.
    ///
    /// Unchanged for a layer sitting loose on the canvas, and for every layer
    /// in a document where no group has been turned.
    public func uprightPoint(_ p: CGPoint, in id: UUID) -> CGPoint {
        let turn = inheritedTurn(of: id)
        guard !turn.isIdentity else { return p }
        return p.applying(turn.inverted())
    }

    /// The OUTERMOST container above this layer that has been turned, or nil
    /// when nothing above it has. What says that this layer's numbers are
    /// stated on a slant: its own place and size are written in that card's
    /// upright space, so everything the canvas measures against it has to be
    /// written in the same space or the two are talking past each other.
    public func turnedContainer(of id: UUID) -> UUID? {
        guard let path = path(of: id), path.count > 1 else { return nil }
        var list = layers
        for index in path.dropLast() {
            guard list.indices.contains(index) else { return nil }
            if !list[index].transform.isIdentity { return list[index].id }
            list = list[index].children
        }
        return nil
    }

    /// Where a flat rectangle has to go, and how far it has to swing, to land
    /// ON a layer that has been turned rather than beside it.
    ///
    /// The inline typing field is the one this was written for. It is a plain
    /// rectangle of the platform's floating over the picture, so the only two
    /// things it can be told are a corner and an angle; `upright` is the corner
    /// it would take if nothing were turned, and what comes back is the corner
    /// it really wants and the swing that puts it over the words.
    ///
    /// Both turns are counted: the layer's own knob first, about its own middle,
    /// then every card above it, because that is the order the canvas draws them
    /// in.
    public func turnedOverlay(for id: UUID?, upright: CGPoint) -> TurnedOverlay {
        guard let id, let layer = canvasLayer(id: id) else {
            return TurnedOverlay(origin: upright, radians: 0, beyondATurn: false)
        }
        let own = layer.transform.isIdentity
            ? CGAffineTransform.identity
            : layer.transform.affineTransform(around: layer.turnPivot)
        let turn = own.concatenating(inheritedTurn(of: id))
        guard !turn.isIdentity else {
            return TurnedOverlay(origin: upright, radians: 0, beyondATurn: false)
        }
        return TurnedOverlay(origin: upright.applying(turn),
                             radians: atan2(turn.b, turn.a),
                             beyondATurn: layer.transform.skewX != 0
                                 || layer.transform.skewY != 0
                                 || layer.transform.flipHorizontal
                                 || layer.transform.flipVertical)
    }
}

/// Where an upright rectangle goes to sit on a layer that has been turned.
/// See `PhotonzDocument.turnedOverlay(for:upright:)`.
public struct TurnedOverlay: Equatable, Sendable {
    /// The canvas point the rectangle's top left corner goes to.
    public var origin: CGPoint
    /// How far to swing it about that corner, in radians, clockwise as a
    /// person sees it. Zero when nothing has turned the layer.
    public var radians: CGFloat
    /// The layer is also leaning or mirrored, which a plain rectangle cannot
    /// match: it can only be moved and swung. Whoever asked gets its corner and
    /// its swing and is told the rest is beyond them.
    public var beyondATurn: Bool

    public init(origin: CGPoint, radians: CGFloat, beyondATurn: Bool) {
        self.origin = origin
        self.radians = radians
        self.beyondATurn = beyondATurn
    }

    /// Nothing to do: the rectangle sits where it was asked to.
    public var isUpright: Bool { radians == 0 }
}
