import CoreGraphics
import Foundation

// MARK: - A group stood up in a lit room as one rigid thing
//
// Under a real light every piece of a document stands in a room
// (`LitStage`). A group used to stand there as one flat card cut to its
// picture: a solid inside it lost its real shape and light, and the group's
// own tip and swing turned nothing (`a-group-moves-as-one-in-3d-under-real-
// light-its`). Now a plain group stands apart into its members: each is the
// piece it would be on its own (a solid its mesh, words a card), stood where
// the group puts it when the group is not turned, and then the group's own
// move in space (its turn about its pivot, then its depth toward the eye)
// carries every member together, the way a keeps-in-space group carries its
// children unlit (`Space3D.swift`).
//
// The depth is taken as every lone piece's is: by growing the whole group
// about the eye, so standing nearer moves nothing on screen but the light
// and the camera's own move, and a member keeps its place on the group to
// the last point. The resting pass (`LitRest`) never moves a member: it
// would pull one out of the group's shape.

/// One group's move in space as the lit room takes it: where the group turns
/// (on the canvas, points, top-left origin, and how far in front of the
/// group's plane), how far it tips and swings (degrees, as `LayerTurn3D`
/// says), and how far it stands toward the eye (points).
public struct LitStageCarry: Hashable, Sendable {
    public var pivot: CGPoint
    public var pivotDepth: Double
    public var tip: Double
    public var swing: Double
    public var depth: Double
    /// How far the group is slid across the canvas after it turns (points):
    /// its members are stood with its pivot in the middle of the canvas and
    /// slid, all together, to where it is, so moving a group across the
    /// frame moves every member as one rather than standing each afresh.
    public var slide: CGPoint

    public init(pivot: CGPoint, pivotDepth: Double = 0, tip: Double = 0, swing: Double = 0, depth: Double = 0,
                slide: CGPoint = .zero) {
        self.pivot = pivot
        self.pivotDepth = pivotDepth
        self.tip = tip
        self.swing = swing
        self.depth = depth
        self.slide = slide
    }

    /// The move `group` makes, the group stored `offset` from the canvas's
    /// corner (its own group's corner for a group inside one).
    public init(group: Layer, offset: CGPoint) {
        let turn = group.turn3D ?? LayerTurn3D()
        let pivot = group.spacePivot
        func finite(_ v: Double) -> Double { v.isFinite ? v : 0 }
        self.init(pivot: CGPoint(x: pivot.x + offset.x, y: pivot.y + offset.y),
                  pivotDepth: finite(turn.pivotDepth), tip: finite(turn.rotationX),
                  swing: finite(turn.rotationY), depth: finite(turn.depth))
    }

    /// Whether this move leaves its members where they stood.
    public var isStill: Bool { tip == 0 && swing == 0 && depth == 0 && slide == .zero }
}

/// A member of the document as the lit room stands it: one piece.
public struct LitMember: Sendable {
    /// The member as it stands on the canvas: its frame in canvas points
    /// (moved out of every group round it), its own turn and depth kept.
    public var layer: Layer
    /// What draws it alone, exactly where it is drawn on the canvas and
    /// without a painted shadow (the light throws its own): the groups round
    /// it, each holding only it and none of them turned or
    /// stood off in depth (their moves are `carried`), so a clip inside a
    /// group still plays its own moment. Drawn whole, however faded it or a
    /// group round it is: the room fades it (`fade`).
    public var drawn: Layer
    /// The moves of the groups round it, innermost first. Empty for a piece
    /// that stands on its own.
    public var carried: [LitStageCarry]
    /// How far it has faded, its groups' fades and its own together.
    public var fade = LitFade.solid
    /// The groups it stands apart from, outermost first.
    public var drawnInside: [UUID] = []
}

extension Layer {
    /// How far this layer itself has faded.
    var litFade: LitFade { LitFade(opacity: style.opacity, leaves: fadesAway ?? false) }

    /// Whether this group stands apart into its members under a real light
    /// rather than standing as one flat card: a plain group (its shadows
    /// aside, which the light throws itself, and its fade, which each
    /// member takes) holding a solid, or turned or stood off in
    /// depth, or holding a member that is. A group that cuts what it holds
    /// to its box, turns flat on the canvas, is a screen or a component's
    /// frame, keys or masks the whole of itself, or masks one member by
    /// another has to be one picture first, and so stays one card; so do
    /// captions, which are words read over the film, not things in a room.
    public var standsApartInLight: Bool {
        guard let group, !group.isFrame, !clipsToBounds, group.captionLook == nil,
              transform.isIdentity else { return false }
        // Its trail and bursts are light in the room, not part of its picture.
        var style = self.style.withoutSparks
        style.shadows = []
        style.opacity = 1
        guard style.isPlain else { return false }
        guard !group.children.contains(where: { $0.style.matte != nil }) else { return false }
        return isTurnedInSpace || group.children.contains { $0.wantsItsOwnPlaceInLight }
    }

    /// Whether this layer, inside a group, would be lost flattened into the
    /// group's card under a real light: a solid, a layer stood off in depth
    /// or turned, or a group of such.
    var wantsItsOwnPlaceInLight: Bool {
        if isSolid || isTurnedInSpace { return true }
        guard let group else { return false }
        return group.children.contains { $0.wantsItsOwnPlaceInLight }
    }
}

extension PhotonzDocument {
    /// The pieces `layer` stands as in a lit room: itself, or, for a group
    /// that stands apart (`Layer.standsApartInLight`), each of its members,
    /// carried by its move. `offset` is where the layer's own space starts on
    /// the canvas. Every member is listed, shown or not; the caller picks.
    ///
    /// With a `canvas`, a group's members are listed as they stand with the
    /// group's pivot in the canvas's middle, and its move slides them to
    /// where it is (`LitStageCarry.slide`): the same members, wherever the
    /// group is put, so keying its position moves them as one.
    ///
    /// `apart` says which groups stand apart, for a group told of as it was
    /// at another moment (`SparkStage`): turned it stands apart, flat it is
    /// one card, and the two have to be told of alike to be compared.
    public static func litMembers(of layer: Layer, offset: CGPoint = .zero, canvas: CGSize? = nil,
                                  apart: (Layer) -> Bool = \.standsApartInLight) -> [LitMember] {
        guard let canvas, case .group = layer.content, apart(layer) else {
            return litMembers(of: layer, offset: offset, carried: [], fade: .solid, apart: apart, wrap: { $0 })
        }
        let pivot = LitStageCarry(group: layer, offset: offset).pivot
        let shift = CGPoint(x: canvas.width / 2 - pivot.x, y: canvas.height / 2 - pivot.y)
        var centred = layer
        centred.frame = layer.frame.offsetBy(dx: shift.x, dy: shift.y)
        var members = litMembers(of: centred, offset: offset, carried: [], fade: .solid, apart: apart, wrap: { $0 })
        for i in members.indices {
            guard var outer = members[i].carried.popLast() else { continue }
            outer.slide = CGPoint(x: -shift.x, y: -shift.y)
            members[i].carried.append(outer)
        }
        return members
    }

    private static func litMembers(of layer: Layer, offset: CGPoint, carried: [LitStageCarry], fade: LitFade,
                                   apart: (Layer) -> Bool, wrap: (Layer) -> Layer) -> [LitMember] {
        guard case .group(let group) = layer.content, apart(layer) else {
            var placed = layer
            placed.frame = layer.frame.offsetBy(dx: offset.x, dy: offset.y)
            // Without a painted shadow: the light throws its own.
            var bare = layer
            bare.style.shadows = []
            bare.style.opacity = 1
            return [LitMember(layer: placed, drawn: wrap(bare), carried: carried, fade: layer.litFade.inside(fade))]
        }
        let step = LitStageCarry(group: layer, offset: offset)
        let inner = CGPoint(x: offset.x + layer.frame.origin.x, y: offset.y + layer.frame.origin.y)
        var out: [LitMember] = []
        for child in group.children {
            var members = litMembers(of: child, offset: inner, carried: [step] + carried,
                                     fade: layer.litFade.inside(fade), apart: apart) { member in
                var holder = layer
                var only = group
                only.children = [member]
                holder.content = .group(only)
                holder.turn3D = nil
                holder.style.shadows = []
                holder.style.opacity = 1
                return wrap(holder)
            }
            for i in members.indices { members[i].drawnInside.insert(layer.id, at: 0) }
            out += members
        }
        return out
    }
}

extension LitStage {
    /// `solid`, stood where its group puts it when the group is still,
    /// carried by the groups' moves, innermost first: turned about each
    /// group's pivot, slid across to where the group is, then grown about
    /// the eye so the pivot stands at the group's depth.
    static func carry(_ solid: LitSolid, by moves: [LitStageCarry], canvas: CGSize, unit: Double,
                      standing: Double, eye: Double) -> LitSolid {
        var out = solid
        for move in moves {
            // The pivot, on the plane a member of no depth of its own stands
            // in, stood as a lone piece at its depth would be.
            let z0 = min(standing + move.pivotDepth * unit, eye * 0.8)
            let s0 = (eye - z0) / eye
            let pivot = Vec3((Double(move.pivot.x) - Double(canvas.width) / 2) * unit * s0,
                             (Double(canvas.height) / 2 - Double(move.pivot.y)) * unit * s0, z0)
            if move.tip != 0 || move.swing != 0 {
                // The document's tip takes the top away, which in the room
                // (y up) is a turn the other way about x, as a solid's is.
                let turn = LitSolid(shape: .box(size: .zero, bevel: 0), position: .zero,
                                    rotation: Vec3(-move.tip, move.swing, 0))
                out.position = turn.toWorld(out.position - pivot) + pivot
                let (r0, r1, r2) = out.rotationRows
                let front = turn.toWorld(Vec3(r0.z, r1.z, r2.z))
                let up = turn.toWorld(Vec3(r0.y, r1.y, r2.y))
                out.rotation = LitSolid.rotation(facing: front, up: up)
            }
            if move.slide != .zero {
                // Across the plane the pivot stands in, as far as a point
                // there moves on screen.
                out.position = out.position + Vec3(Double(move.slide.x) * unit * s0, -Double(move.slide.y) * unit * s0, 0)
            }
            if move.depth != 0 {
                let z1 = min(z0 + move.depth * unit, eye * 0.8)
                out = grown(out, by: (eye - z1) / max(eye - z0, 1e-6), eye: eye)
            }
        }
        return out
    }

    /// `solid` grown by `k` about the eye: every point of it moved along its
    /// line to the eye, so it covers on screen exactly what it covered.
    static func grown(_ solid: LitSolid, by k: Double, eye: Double) -> LitSolid {
        guard k.isFinite, k > 0, abs(k - 1) > 1e-12 else { return solid }
        var out = solid
        let e = Vec3(0, 0, eye)
        out.position = e + (solid.position - e) * k
        switch solid.shape {
        case let .cutout(w, h): out.shape = .cutout(width: w * k, height: h * k)
        case let .mesh(name, size): out.shape = .mesh(name, size: size * k)
        case let .box(size, bevel): out.shape = .box(size: size * k, bevel: bevel * k)
        case let .extrudedText(text, font, h, d, bevel):
            out.shape = .extrudedText(text, fontName: font, height: h * k, depth: d * k, bevel: bevel * k)
        }
        return out
    }

    /// The corners of a stood piece's box in the room.
    static func corners(of solid: LitSolid) -> [Vec3] {
        let half: Vec3
        switch solid.shape {
        case let .cutout(w, h): half = Vec3(w / 2, h / 2, 0)
        case let .mesh(_, size): half = size * 0.5
        case let .box(size, _): half = size * 0.5
        case let .extrudedText(_, _, h, d, _): half = Vec3(0, h / 2, d / 2)
        }
        var out: [Vec3] = []
        for sx in [-1.0, 1] { for sy in [-1.0, 1] { for sz in [-1.0, 1] {
            out.append(solid.toWorld(Vec3(half.x * sx, half.y * sy, half.z * sz)))
        } } }
        return out
    }

    /// Carries every piece a group holds (`indices` into `solids`, each with
    /// its groups' moves) and then keeps each outermost group off the wall:
    /// a group tipped back past the wall is grown about the eye, as one, until
    /// its furthest corner stands `nearestLift` off it, so it reads the same
    /// on screen and no member goes through the wall.
    static func carryGroups(_ carried: [(index: Int, moves: [LitStageCarry])], in solids: inout [LitSolid],
                            canvas: CGSize, unit: Double, standing: Double, eye: Double) {
        guard !carried.isEmpty else { return }
        var furthest: [LitStageCarry: Double] = [:]
        for entry in carried {
            let made = carry(solids[entry.index], by: entry.moves, canvas: canvas, unit: unit,
                             standing: standing, eye: eye)
            solids[entry.index] = made
            guard let outer = entry.moves.last else { continue }
            let back = corners(of: made).map(\.z).min() ?? .infinity
            furthest[outer] = min(furthest[outer] ?? .infinity, back)
        }
        for entry in carried {
            guard let outer = entry.moves.last, let back = furthest[outer], back.isFinite,
                  back < nearestLift, back < eye else { continue }
            solids[entry.index] = grown(solids[entry.index], by: (eye - nearestLift) / (eye - back), eye: eye)
        }
    }
}
