import CoreGraphics
import Foundation

// MARK: - Move, Rotate and Scale in the modelling view
//
// SketchUp's three, on what Select picked (or, with nothing picked, on the
// face or edge under the pointer). Each starts with a press and lands with a
// release after a drag, or a second click; the body shows the result as the
// pointer goes (`preview`), and the kernel's move (`ModelerTransform.swift`)
// stretches what the pick is joined to.
//
// Move: press on a point of the pick (it lands on corners and middles like
// any point) and it follows the pointer, sliding on the plane it was grabbed
// on with the axes and edges as hints, landing exactly on a corner it passes
// over; an arrow key holds an axis (Up lifts it), Shift holds the way it is
// going. A distance typed goes that far that way.
//
// Rotate: the protractor (`ModelerProtractor.swift`): a centre, a base, then
// the pick turns with the pointer in 15 degree steps, exactly onto a corner
// it passes; an angle or a slope typed (45, 1:2) turns it exactly that far.
//
// Scale: press on a point of the pick and pull: it grows or shrinks alike
// along every axis about the far side of the pick (about its middle with
// Option), in steps of 0.05. A factor typed (2, 0.5) or three ("2, 1, 1":
// red, green, blue) sizes it exactly.
//
// Option held when Move or Rotate lands makes a copy and leaves the pick
// where it was; then x5 typed (or 5x) makes five copies in all, spaced alike,
// and /5 spaces five between the pick and the copy, the first copy being the
// last of them. Each is one step, one undo.

/// The copy Move or Rotate made with Option: what was copied, the motion,
/// and where the copy went (for the readout of an array being typed).
public struct ModelerCopyMade: Hashable, Sendable {
    public var picks: [ModelerPick]
    public var motion: ModelerMotion
    public var at: Vec3
}

extension ModelerDraft {
    /// A scale's factors as the readout shows them: "1.5×", or one per
    /// axis in red, green, blue order.
    static func factorWords(_ f: Vec3) -> String {
        if abs(f.x - f.y) < 1e-9, abs(f.y - f.z) < 1e-9 { return "\(ModelerTyped.number(f.x))×" }
        return [f.x, f.z, f.y].map(ModelerTyped.number).joined(separator: " × ")
    }
}

extension ModelerSession {

    /// Scale's drag keeps to steps this big.
    public static let scaleStep = 0.05

    /// Whether the session is Move, Rotate or Scale under way.
    var movesSomething: Bool {
        switch draft {
        case .move?, .rotate?, .scale?: true
        default: false
        }
    }

    /// The corners being moved, where they are now: never a place to land.
    private var movingPoints: [Vec3] {
        body.corners(of: moving).compactMap { body.vertices[$0]?.position }
    }

    /// Move, Rotate or Scale's first press: what moves, and from where.
    /// False for any other tool.
    mutating func pressToMove(_ ray: ModelerRay, hit: ModelerSurfaceHit) -> Bool {
        guard [.move, .rotate, .scale].contains(tool) else { return false }
        lastCopy = nil
        moving = picks.isEmpty ? under(ray).map { [$0] } ?? [] : picks
        guard !moving.isEmpty else { return true }
        let plane = hit.plane ?? ModelerPlane(origin: hit.point, normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        let found = infer(ray, on: plane, near: hit.point, onFace: hit.face != nil)
        inference = found.kind == .onFace || found.kind == .grid ? nil : found
        let grab = hit.plane == nil ? hit.point : found.point
        switch tool {
        case .move:
            draft = .move(grab: grab, plane: ModelerPlane(origin: grab, normal: plane.normal, u: plane.u), to: grab)
        case .rotate:
            draft = .rotate(plane: ModelerPlane(origin: grab, normal: plane.normal, u: plane.u), centre: grab, base: nil,
                            to: grab)
        case .scale:
            guard let anchor = scaleAnchor(grab: grab, aboutMiddle: copyFace), (grab - anchor).length > 1e-6 else {
                moving = []
                return true
            }
            draft = .scale(anchor: anchor, grab: grab, factors: Vec3(1, 1, 1))
        default:
            break
        }
        preview = nil
        return true
    }

    /// Where Scale grows from: on each axis, the side of the pick's box
    /// away from the grab (its middle where the grab is in the middle, or
    /// with `aboutMiddle`), kept on the face when one flat face is picked.
    func scaleAnchor(grab: Vec3, aboutMiddle: Bool) -> Vec3? {
        let points = movingCage.map(cagePoints) ?? movingSkin.map(skinPoints) ?? ModelerPicking.points(of: moving, in: body)
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        let mid = (lo + hi) * 0.5
        var anchor = mid
        if !aboutMiddle {
            let tol = 1e-6 * max(1, (hi - lo).length)
            func side(_ g: Double, _ l: Double, _ h: Double, _ m: Double) -> Double {
                g > m + tol ? l : g < m - tol ? h : m
            }
            anchor = Vec3(side(grab.x, lo.x, hi.x, mid.x), side(grab.y, lo.y, hi.y, mid.y), side(grab.z, lo.z, hi.z, mid.z))
        }
        if moving.count == 1, case .face(let id) = moving[0], case .plane(let p)? = body.faces[id]?.surface {
            anchor = p.project(anchor)
        }
        return anchor
    }

    /// Rotate's second click: the base, from the centre to the pointer.
    mutating func setRotateBase() {
        guard case .rotate(let plane, let centre, nil, let to)? = draft else { return }
        let run = plane.project(to) - centre
        guard run.length > ModelerBody.tolerance * 100 else { return }
        draft = .rotate(plane: plane, centre: centre, base: run.normalized, to: to)
        inference = nil
    }

    /// The pointer moved with Move, Rotate or Scale under way.
    mutating func followMove(_ ray: ModelerRay) {
        switch draft {
        case .move(let grab, let plane, _)?:
            var to: Vec3
            if let lock {
                guard let d = ModelerSnap.pullDistance(ray, from: grab, along: lock.direction) else { return }
                to = grab + lock.direction * ModelerSnap.grid(d, spacing: grid)
                inference = ModelerInference(point: to, kind: .grid, guide: lock.guide, from: grab, locked: true)
            } else if let corner = corner(along: ray),
                      !movingPoints.contains(where: { ($0 - corner).length < 1e-9 }) {
                // Exactly onto a corner of the model, wherever it is.
                to = corner
                inference = ModelerInference(point: corner, kind: .endpoint, from: grab)
            } else {
                guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
                let found = infer(ray, on: plane, near: plane.project(ray.point(at: t)), from: grab, onFace: true)
                to = found.point
                inference = found.kind == .onFace && found.guide == nil ? nil : found
            }
            draft = .move(grab: grab, plane: plane, to: to)
        case .rotate(let plane, let centre, let base, _)?:
            guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
            let p = plane.project(ray.point(at: t))
            guard let base else {
                let found = infer(ray, on: plane, near: p, from: centre, onFace: true, grid: 0)
                inference = found.kind == .onFace && found.guide == nil ? nil : found
                draft = .rotate(plane: plane, centre: centre, base: nil, to: found.point)
                return
            }
            // Exactly onto a point worth landing on; else in 15 degree steps.
            let found = infer(ray, on: plane, near: p, onFace: true, grid: 0)
            let exact = ![.grid, .onFace, .onEdge, .onGuide].contains(found.kind)
                && (found.point - centre).length > ModelerBody.tolerance * 100
                && !movingPoints.contains(where: { ($0 - found.point).length < 1e-9 })
            inference = exact ? found : nil
            if exact {
                draft = .rotate(plane: plane, centre: centre, base: base, to: found.point)
            } else {
                let reach = max((p - centre).length, 1e-6)
                let deg = ModelerAngle.snapped(ModelerProtractor.degrees(from: base, to: (p - centre).normalized, plane: plane))
                let dir = ModelerProtractor.direction(base: base, plane: plane, degrees: deg)
                draft = .rotate(plane: plane, centre: centre, base: base, to: centre + dir * reach)
            }
        case .scale(let anchor, let grab, _)?:
            let run = grab - anchor
            guard let t = ModelerSnap.pullDistance(ray, from: anchor, along: run) else { return }
            var f = (t / run.length / Self.scaleStep).rounded() * Self.scaleStep
            if f < Self.scaleStep { f = Self.scaleStep }
            inference = nil
            draft = .scale(anchor: anchor, grab: grab, factors: Vec3(f, f, f))
        default:
            return
        }
        updateMovePreview()
    }

    /// The motion the draft under way would make; nil while it moves nothing.
    var draftMotion: ModelerMotion? {
        let motion: ModelerMotion
        switch draft {
        case .move(let grab, _, let to)?:
            motion = .move(to - grab)
        case .rotate(let plane, let centre, _, _)?:
            guard let deg = draft?.protractorAngle else { return nil }
            motion = .rotate(centre: centre, axis: plane.normal, degrees: deg)
        case .scale(let anchor, _, let f)?:
            motion = .scale(centre: anchor, factors: f)
        default:
            return nil
        }
        return motion.isNothing ? nil : motion
    }

    /// Whether Move or Rotate lands a copy now (Option); Scale never does.
    private var copies: [Double] { copyFace && tool != .scale ? [1] : [] }

    /// The body as the move under way would leave it; nil while it moves
    /// nothing or the kernel would refuse it.
    mutating func updateMovePreview() {
        if let pick = movingCage {
            preview = draftMotion.flatMap { movedCage(pick, $0) }
            return
        }
        if let pick = movingSkin {
            preview = draftMotion.flatMap { movedSkin(pick, $0) }
            return
        }
        guard let motion = draftMotion, !moving.isEmpty else {
            preview = nil
            return
        }
        var trial = body
        if (try? trial.run([.transform(moving, motion, copies: copies)])) != nil {
            preview = trial
        } else {
            preview = nil
        }
    }

    /// Option as a key or a pointer event carries it. Push Pull copies
    /// while it is held; Move and Rotate turn copying on when it is seen
    /// and keep it until the move lands (a tap turns it off again:
    /// `toggleCopying`), so typing a distance does not drop the copy.
    public mutating func holdOption(_ down: Bool) {
        if [.move, .rotate].contains(tool) {
            if down { setCopying(true) }
            return
        }
        copyFace = down || leavesOutline
    }

    /// Option tapped with Move or Rotate in hand: copy, or move again.
    public mutating func toggleCopying() {
        setCopying(!copyFace)
    }

    /// Move or Rotate in hand leaves the original where it is.
    public var leavesACopy: Bool { copyFace && [.move, .rotate].contains(tool) }

    /// Model ▸ Shape ▸ Leave a Copy: switched for Move or Rotate; with any
    /// other tool in hand, Move is taken up to copy.
    public mutating func toggleLeaveCopy() {
        if ![.move, .rotate].contains(tool) { setTool(.move) }
        toggleCopying()
    }

    /// Model ▸ Shape ▸ Leave the Outline: switched for Push Pull, taken up
    /// if another tool is in hand.
    public mutating func toggleLeaveOutline() {
        if tool != .pushPull { setTool(.pushPull) }
        leavesOutline.toggle()
        copyFace = leavesOutline
    }

    /// Copy or move, and the preview shows which.
    public mutating func setCopying(_ on: Bool) {
        guard on != copyFace else { return }
        copyFace = on
        if movesSomething { updateMovePreview() }
    }

    /// The move under way lands: one step. A copy is remembered for x5.
    mutating func commitMove() -> [ModelerStep]? {
        if let pick = movingCage {
            let motion = draftMotion
            cancel()
            copyFace = false
            guard let motion, !motion.isNothing, let cage = body.cages?[pick.cage] else { return nil }
            return [.cage(pick.cage, .transform(points: pick.movedPoints(in: cage), faces: [], edges: [], motion))]
        }
        if let pick = movingSkin {
            let step = draftMotion.flatMap { skinMoveStep(pick, $0) }
            cancel()
            copyFace = false
            return step.map { [$0] }
        }
        guard let motion = draftMotion, !moving.isEmpty else {
            cancel()
            return nil
        }
        let shares = copies
        let picked = moving
        let at = readoutAnchor ?? .zero
        cancel()
        copyFace = false
        if !shares.isEmpty { lastCopy = ModelerCopyMade(picks: picked, motion: motion, at: at) }
        return [.transform(picked, motion, copies: shares)]
    }

    /// Return with Move, Rotate or Scale under way: the distance, angle or
    /// factor typed lands it exactly.
    mutating func enterMove() -> [ModelerStep]? {
        guard let current = draft else { return nil }
        let text = typed
        typed = ""
        guard !text.isEmpty else { return commitMove() }
        switch current {
        case .move(let grab, let plane, let to):
            guard let values = units.values(text), let first = values.first, abs(first) > ModelerBody.tolerance * 100 else {
                return nil
            }
            var going = current
            if let lock {
                // Along the held axis, the way the pointer went along it.
                let sign: Double = (to - grab).dot(lock.direction) < 0 ? -1 : 1
                going = .move(grab: grab, plane: plane, to: grab + lock.direction * sign)
            }
            draft = going.sized([first])
        case .rotate(let plane, let centre, let base, let to):
            guard let base, var deg = ModelerAngle.degrees(text) else { return nil }
            if (current.protractorAngle ?? 0) < 0 { deg = -deg }
            let reach = max((to - centre).length, 1)
            draft = .rotate(plane: plane, centre: centre, base: base,
                            to: centre + ModelerProtractor.direction(base: base, plane: plane, degrees: deg) * reach)
        case .scale(let anchor, let grab, _):
            let parts = text.replacingOccurrences(of: ";", with: ",").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let numbers = parts.compactMap(ModelerTyped.amount)
            guard numbers.count == parts.count, numbers.allSatisfy({ $0 > 0 }) else { return nil }
            switch numbers.count {
            case 1: draft = .scale(anchor: anchor, grab: grab, factors: Vec3(numbers[0], numbers[0], numbers[0]))
            // Red, green, blue: x, depth (z), up (y).
            case 3: draft = .scale(anchor: anchor, grab: grab, factors: Vec3(numbers[0], numbers[2], numbers[1]))
            default: return nil
            }
        default:
            return nil
        }
        return commitMove()
    }

    /// The count typed after a copy: "x5", "5x" or "*5" for five copies in
    /// all spaced alike, "/5" or "5/" for five dividing the run; nil when it
    /// reads as neither.
    public static func array(_ typed: String) -> (count: Int, divide: Bool)? {
        var text = typed.trimmingCharacters(in: .whitespaces).lowercased()
        var divide = false
        for mark in ["x", "×", "*", "/"] where text.hasPrefix(mark) || text.hasSuffix(mark) {
            divide = mark == "/"
            text = text.hasPrefix(mark) ? String(text.dropFirst(mark.count)) : String(text.dropLast(mark.count))
            text = text.trimmingCharacters(in: .whitespaces)
            guard let n = Int(text), n >= 1, n <= 500 else { return nil }
            return (n, divide)
        }
        return nil
    }

    /// Return after a copy: the array typed, as one step adding the copies
    /// the first one did not make.
    mutating func enterArray() -> [ModelerStep]? {
        guard let made = lastCopy, let (n, divide) = Self.array(typed) else {
            typed = ""
            return nil
        }
        typed = ""
        lastCopy = nil
        let shares: [Double] = divide ? (1..<n).map { Double($0) / Double(n) } : n >= 2 ? (2...n).map(Double.init) : []
        guard !shares.isEmpty else { return nil }
        return [.transform(made.picks, made.motion, copies: shares)]
    }

    /// Remembers `made` as the copy x5 or /5 repeats, whatever body it was
    /// made in: parts carried whole are copied in the parts tree, so their
    /// picks name a body the session no longer holds (`ModelerController`
    /// lands the array on the parts).
    public mutating func rememberCopy(_ made: ModelerCopyMade?) {
        lastCopy = made
    }

    /// Whether a character typed with nothing under way goes to an array
    /// count: right after a copy.
    var takesArrayCount: Bool { draft == nil && lastCopy != nil && [.move, .rotate].contains(tool) }
}
