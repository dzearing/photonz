import CoreGraphics
import Foundation

/// What a renderer must redraw going from one document snapshot to the next.
public enum RenderDirty: Hashable, Sendable {
    /// Nothing changed.
    case none
    /// Re-render everything (canvas resized, or the change is unbounded).
    case full
    /// Re-render this canvas region; pixels outside it are unchanged.
    case rect(CGRect)
}

/// Pure dirty-region math for incremental re-rendering. Conservative by
/// design: regions may be larger than strictly necessary, never smaller.
public enum RenderDiff {

    /// The canvas region a layer can touch when rendered: its frame under the
    /// geometric transform, padded for blur/shadow/border, plus zoom-callout
    /// chrome (source outline and leader lines span source to box).
    public static func visualBounds(of layer: Layer) -> CGRect {
        if layer.isGroup {
            // A group's stored frame is only an anchor — its size is unused —
            // so the region it can touch comes from what it holds, already
            // grown by every style reach inside it. Callouts anywhere in the
            // tree also mirror the canvas they magnify.
            // Through the group's own turn, so redrawing a card that has just
            // been put on a slant repaints where it landed as well as where it
            // was (`Layer.turnedReach`).
            if layer.selfAndDescendants.contains(where: { $0.model != nil }) { return .infinite }
            var bounds = layer.turnedReach
            for inner in layer.selfAndDescendants {
                if case .zoomCallout(let callout) = inner.content {
                    bounds = bounds.union(callout.sourceRect.standardized)
                }
            }
            let padding = layer.style.borderWidth + 2
            return bounds.insetBy(dx: -padding, dy: -padding)
        }
        // A spotlight draws everywhere EXCEPT its box: its dim covers the
        // whole canvas, so whatever changes about it changes all of it.
        if let lens = layer.lens, lens.adjustment.actsOutside { return .infinite }
        // A 3D model reaches as far as the camera draws its near end, which a
        // layer alone cannot say.
        if layer.model != nil { return .infinite }
        var bounds = layer.frame
        if !layer.transform.isIdentity {
            bounds = layer.frame.applying(layer.transform.affineTransform(around: layer.turnPivot))
        }
        if case .zoomCallout(let callout) = layer.content {
            bounds = bounds.union(callout.sourceRect.standardized)
        }
        // +2 absorbs pixel alignment and antialiased edges.
        // `reachPadding` already carries a ring that sits on or past the
        // edge; the extra width is slack, not the ring itself.
        let padding = layer.reachPadding + layer.style.borderWidth + 2
        return bounds.insetBy(dx: -padding, dy: -padding)
    }

    /// Whether a group's own drawing is untouched between two snapshots, so
    /// the only thing that can have changed is what it holds. An ordinary
    /// group paints nothing and has no box of its own, so where it sits is the
    /// whole of it. A frame is different: it paints a surface at the size it
    /// was given, so growing a screen by its corner repaints the band it
    /// gained even when nothing inside it moved.
    private static func containerDrawsTheSame(_ old: Layer, _ new: Layer) -> Bool {
        guard old.style.isPlain, new.style.isPlain,
              old.isVisible, new.isVisible,
              old.frame.origin == new.frame.origin,
              old.isFrame == new.isFrame,
              old.clipsToBounds == new.clipsToBounds else { return false }
        // A container that cuts off what leaves it shows less of the same
        // picture when its box shrinks, so its box is part of how it draws
        // even when nothing inside it moved.
        if old.clipsToBounds, old.localBounds != new.localBounds { return false }
        guard old.isFrame else { return true }
        return old.frame.standardized.size == new.frame.standardized.size
            && old.group?.background == new.group?.background
            && old.group?.clipsContents == new.group?.clipsContents
    }

    /// Marks what changed between two versions of one stack of layers, which
    /// sits at `origin` on the canvas (`.zero` for the document's own stack,
    /// the group's canvas origin for a group's children). Layers are matched by
    /// id; changed, added, removed, and reordered layers contribute their
    /// visual bounds from both snapshots.
    private static func markChanges(from old: [Layer], to new: [Layer], origin: CGPoint,
                                    into dirty: inout CGRect) {
        let oldByID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let newByID = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        let oldIndex = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1.id, $0) })
        let newIndex = Dictionary(uniqueKeysWithValues: new.enumerated().map { ($1.id, $0) })

        func mark(_ layer: Layer) {
            // Layers invisible in a snapshot draw nothing there; their bounds
            // only matter on the side where they are (or become) visible.
            guard layer.isVisible else { return }
            dirty = dirty.union(visualBounds(of: layer).offsetBy(dx: origin.x, dy: origin.y))
        }

        for layer in old {
            guard let counterpart = newByID[layer.id] else { mark(layer); continue }
            guard layer != counterpart || oldIndex[layer.id] != newIndex[layer.id] else { continue }
            // A group that only changed INSIDE, and that draws its children
            // straight onto the canvas, repaints just the part that moved —
            // dragging one layer inside a group must not repaint the group.
            // A styled group is one object, so it repaints whole.
            if layer.isGroup, counterpart.isGroup,
               containerDrawsTheSame(layer, counterpart),
               oldIndex[layer.id] == newIndex[layer.id] {
                markChanges(from: layer.children, to: counterpart.children,
                            origin: CGPoint(x: origin.x + layer.frame.origin.x,
                                            y: origin.y + layer.frame.origin.y),
                            into: &dirty)
                continue
            }
            mark(layer)
            mark(counterpart)
        }
        for layer in new where oldByID[layer.id] == nil {
            mark(layer)
        }
    }

    /// The region to redraw going from `old` to `new`, clamped to the new
    /// canvas. Layers are matched by id; changed, added, removed, and
    /// reordered layers contribute their visual bounds from both snapshots.
    /// Zoom callouts re-render whenever the dirty region touches what they
    /// magnify, propagated to a fixed point (callouts can magnify callouts).
    public static func dirtyRegion(from old: PhotonzDocument, to new: PhotonzDocument) -> RenderDirty {
        RoomyStack.run(nesting: max(old.groupNesting, new.groupNesting)) {
            dirtyRegionWithRoom(from: old, to: new)
        }
    }

    /// `dirtyRegion`, once it has room for the document's groups (`RoomyStack`).
    private static func dirtyRegionWithRoom(from old: PhotonzDocument, to new: PhotonzDocument) -> RenderDirty {
        if old == new { return .none }
        guard old.canvasSize == new.canvasSize else { return .full }
        // A layer seen in space can land anywhere the camera puts it, nearer
        // and so bigger than its box, and a camera that moves moves every
        // pixel: the whole frame is drawn again (`Space3D.swift`).
        guard !old.isSeenInSpace, !new.isSeenInSpace, old.camera == new.camera else { return .full }
        // Light that every piece changes reaches past any piece's box: a
        // glow round what is brightest (bloom, halation) and shafts that the
        // pieces cut. Such a frame is drawn whole (`LensGlow`, `LightShafts`).
        // So is a scene a real light is traced through: a piece's shadow,
        // the gap it leaves in the beam and the light it bounces reach
        // anywhere (`LitStage`).
        guard !(new.camera?.glows ?? false), !(old.light?.hasShafts ?? false),
              !(new.light?.hasShafts ?? false), old.light?.isTraced != true, new.light?.isTraced != true
        else { return .full }

        var dirty = CGRect.null
        markChanges(from: old.layers, to: new.layers, origin: .zero, into: &dirty)

        guard !dirty.isNull else {
            // Documents differ but no layer accounts for it — stay safe.
            return .full
        }

        // Callouts mirror the canvas beneath their source: if the dirty
        // region touches a source, the callout's box (and chrome) re-renders,
        // which can in turn feed another callout.
        // Callouts inside a group mirror the canvas the same way, so read the
        // leaves: for a document without groups this is the layer stack itself.
        // A lens is the same shape of problem with a different region: it
        // reads the part of the canvas under its own box (grown by however far
        // its adjustment samples), so anything changing there redraws it, and
        // a lens can sit over a callout or another lens.
        let readers = new.flattenedLayers.filter { $0.isVisible && $0.backdropSource != nil }
        var changed = true
        var iterations = 0
        while changed, iterations <= readers.count {
            changed = false
            iterations += 1
            for layer in readers {
                guard let source = layer.backdropSource else { continue }
                let bounds = visualBounds(of: layer)
                if dirty.intersects(source), !dirty.contains(bounds) {
                    dirty = dirty.union(bounds)
                    changed = true
                }
            }
        }

        let canvas = CGRect(origin: .zero, size: new.canvasSize)
        let clamped = dirty.intersection(canvas)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else {
            // Every change is off-canvas; nothing visible moved.
            return .none
        }
        return .rect(Geometry.pixelAligned(clamped).intersection(canvas))
    }
}
