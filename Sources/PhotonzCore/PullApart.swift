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
}

/// Simplify, for a hero shot: launch films show a screen with less on it and
/// bigger type than the real one. The pieces somebody picks go out of sight
/// and every line of words left in the set grows by `typeScale`, from its own
/// left edge and on its own line, in one step.
public enum Simplify {
    /// A quarter bigger: enough to read on a phone in a film, little enough
    /// that a row of labels still fits the row it came from.
    public static let typeScale: Double = 1.25
}

public enum PullApart {
    /// How far the set tips (top edge away), in degrees, so depth reads.
    public static let tip: Double = 22
    /// And swings (right edge away), in degrees: enough to see the pieces'
    /// sides stack up, not so much the near edge runs at the camera.
    public static let swing: Double = 16
    /// How long the move takes in a video.
    public static let durationMS = 1000

    /// The step between one level and the next, in points: four per cent of
    /// the canvas's long side, so a 2x capture comes apart as far as a 1x one
    /// looks, and never under twelve points.
    public static func spacing(for canvas: CGSize) -> Double {
        max(12, (0.04 * Double(max(canvas.width, canvas.height))).rounded())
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

    /// Every layer inside `group` with the depth it takes when pulled apart,
    /// measured from the layer holding it, and every group inside that has to
    /// keep its pieces in space for the nesting to show.
    static func plan(_ group: Layer, spacing: Double) -> (depths: [(UUID, Double)], groups: [UUID]) {
        var depths: [(UUID, Double)] = []
        var groups: [UUID] = [group.id]
        func walk(_ holder: Layer) {
            guard let children = holder.group?.children else { return }
            for (index, child) in children.enumerated() {
                depths.append((child.id, isBody(child, at: index, among: children) ? 0 : spacing))
                if child.isGroup {
                    groups.append(child.id)
                    walk(child)
                }
            }
        }
        walk(group)
        return (depths, groups)
    }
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
        let plan = PullApart.plan(group, spacing: step)
        for id in plan.groups { keepInSpace(groupID: id) }
        var targets: [(UUID, MotionProperty, Double)] = [
            (groupID, .rotationX, PullApart.tip), (groupID, .rotationY, PullApart.swing),
            (groupID, .depth, PullApart.pushBack(for: canvasSize)),
        ]
        targets += plan.depths.map { ($0.0, .depth, $0.1) }
        move(targets, atDocumentTimeMS: ms)
    }

    /// Put Back Together: every piece flat on the canvas again and the set
    /// facing the viewer. Keyed from `ms` to a second later with time.
    public mutating func putBackTogether(groupID: UUID, atDocumentTimeMS ms: Int) {
        guard let group = layer(id: groupID), group.isGroup else { return }
        var targets: [(UUID, MotionProperty, Double)] = [
            (groupID, .rotationX, 0), (groupID, .rotationY, 0), (groupID, .depth, 0),
        ]
        targets += group.selfAndDescendants.dropFirst().map { ($0.id, .depth, 0) }
        move(targets, atDocumentTimeMS: ms)
    }

    /// Writes each value: its own value on a picture, a move from what it
    /// shows at `ms` to the value a second later where there is time.
    private mutating func move(_ targets: [(UUID, MotionProperty, Double)], atDocumentTimeMS ms: Int) {
        for (id, property, value) in targets {
            guard let now = spaceValue(property, layerID: id, atDocumentTimeMS: ms) else { continue }
            guard hasTime else {
                if abs(now - value) > 1e-9 { setSpaceValue(property, value, layerIDs: [id], atDocumentTimeMS: ms) }
                continue
            }
            let later = ms + PullApart.durationMS
            let after = spaceValue(property, layerID: id, atDocumentTimeMS: later) ?? now
            guard abs(now - value) > 1e-9 || abs(after - value) > 1e-9 else { continue }
            let keyed = KeyedProperty.motion(property)
            if !startKeying(layerID: id, keyed, atDocumentTimeMS: ms, ease: .easeInAndOut) {
                setKeyedValue(.number(now), layerID: id, keyed, atDocumentTimeMS: ms, ease: .easeInAndOut)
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

    /// Whether Simplify applies: a group with something in it.
    public func canSimplify(groupID: UUID) -> Bool { canPullApart(groupID: groupID) }

    /// Simplify: every piece in `hiding` that sits inside the set goes out of
    /// sight (never the set itself or the capture at its bottom), and every
    /// line of words still showing grows by `typeScale` from its left edge,
    /// keeping the line it sits on.
    public mutating func simplify(groupID: UUID, hiding: Set<UUID>,
                                  typeScale: Double = Simplify.typeScale) {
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
        let scale = CGFloat(typeScale)
        for piece in inside where piece.text != nil && !hidden.contains(piece.id) && piece.isVisible {
            updateLayer(id: piece.id) { layer in
                guard var text = layer.text else { return }
                text.fontSize *= scale
                layer.content = .text(text)
                let old = layer.frame
                layer.frame = CGRect(x: old.minX, y: old.midY - old.height * scale / 2,
                                     width: old.width * scale, height: old.height * scale)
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
