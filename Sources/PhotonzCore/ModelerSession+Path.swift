import CoreGraphics
import Foundation

// MARK: - Path, Helix and Follow Path in the modelling view
//
// The hand's way to a sweep (`ModelerFollowFace.swift`):
//
// Path (A): click a point (a corner of the profile), then each corner of the
// path, in 3D. Its first run off a face snaps square to the face ("Perpendicular
// to face"); every run snaps along the red, green and blue axes through the
// last corner, an arrow key holds one, Shift holds the way it points, and a
// length typed goes exactly that far. With nothing to snap to it runs level
// at the last corner's height. Return or a double click finishes it; a click
// on its first corner closes it.
//
// Helix (X): click the centre on a face or the ground (the axis stands
// square to it), then the radius (or type it), then the rise as the pointer
// lifts (or type "rise, turns": "3, 2"; a minus on the turns winds it left
// handed). Two turns until others are typed.
//
// Follow Path (U): click the profile face (or have it picked with Select),
// a shape, or a line or a curve drawn on its own (a wedge's sharp edge, a
// panel's side), then click the path, or another face to go round its
// outline. One step.
// Option tapped switches level hold (a handrail stays upright) and turning
// with the path (a banked tube); the view says which.

extension ModelerDraft {
    /// The helix the Helix tool would make; nil while it has no radius or
    /// no rise.
    static func helixPath(plane: ModelerPlane, centre: Vec3, rim: Vec3, rise: Double, turns: Double) -> ModelerSweepPath? {
        let tiny = ModelerBody.tolerance * 100
        guard (rim - centre).length > tiny, abs(rise) > tiny, abs(turns) > 1e-9 else { return nil }
        return ModelerSweepPath(start: rim, segments: [.helix(centre: centre, axis: plane.normal, turns: abs(turns), rise: rise,
                                                              leftHanded: turns < 0)])
    }
}

extension ModelerPicker {
    /// The drawn path the ray passes nearest, within `angle` seen from its
    /// origin.
    public func path(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle, excluding: Int? = nil) -> Int? {
        var best: (Int, Double)?
        for id in (body.paths ?? [:]).keys.sorted() where id != excluding {
            let run = body.pathPoints(id)
            for i in 0..<max(0, run.count - 1) {
                let (t, _, gap) = Self.closest(ray, run[i], run[i + 1])
                guard t > 1e-6 else { continue }
                let score = gap / t
                if score <= angle, score < (best?.1 ?? .infinity) { best = (id, score) }
            }
        }
        return best?.0
    }
}

extension ModelerSession {

    /// How near (seen from the eye) the pointer must pass a direction from
    /// the last corner for a path's run to snap along it.
    static let pathAxisAngle = 0.03

    /// The pointer moved with a path under way: where the next corner goes.
    mutating func followPathPoint(_ ray: ModelerRay) {
        guard case .path(let face, let normal, let points, _)? = draft, let last = points.last else { return }
        let tiny = ModelerBody.tolerance * 100
        func set(_ to: Vec3, _ found: ModelerInference?) {
            inference = found
            draft = .path(face: face, normal: normal, points: points, to: to)
        }
        func seen(_ p: Vec3) -> Double {
            let w = p - ray.origin
            let t = w.dot(ray.direction)
            return t > 1e-6 ? (w - ray.direction * t).length / t : .infinity
        }
        // Back to the first corner: it closes.
        if points.count >= 3, let first = points.first, seen(first) <= Self.snapAngle {
            set(first, ModelerInference(point: first, kind: .endpoint))
            return
        }
        // Held along a direction.
        if let lock {
            guard let d = ModelerSnap.pullDistance(ray, from: last, along: lock.direction) else { return }
            let to = last + lock.direction * ModelerSnap.grid(d, spacing: grid)
            set(to, ModelerInference(point: to, kind: .grid, guide: lock.guide, from: last, locked: true))
            return
        }
        // A corner of the model.
        if let corner = corner(along: ray), (corner - last).length > tiny {
            set(corner, ModelerInference(point: corner, kind: .endpoint))
            return
        }
        // Square off the face it began on, or along an axis.
        var candidates: [(ModelerInference.Guide, Vec3)] = []
        if points.count == 1, let face, let normal { candidates.append((.faceNormal(face: face), normal)) }
        for axis in ModelerAxis.allCases { candidates.append((.axis(axis), axis.direction)) }
        var best: (guide: ModelerInference.Guide, dir: Vec3, score: Double)?
        let reach = max(1_000, (last - ray.origin).length * 100)
        for (guide, dir) in candidates {
            let (t, q, gap) = ModelerPicker.closest(ray, last - dir * reach, last + dir * reach)
            guard t > 1e-6, (q - last).length > tiny else { continue }
            let score = gap / t
            // The face's own square wins a tie with the axis it lies along.
            if score <= Self.pathAxisAngle, score < (best?.score ?? .infinity) - 1e-12 { best = (guide, dir, score) }
        }
        if let best {
            let (_, q, _) = ModelerPicker.closest(ray, last - best.dir * reach, last + best.dir * reach)
            let to = last + best.dir * ModelerSnap.grid((q - last).dot(best.dir), spacing: grid)
            set(to, ModelerInference(point: to, kind: .grid, guide: best.guide, from: last))
            return
        }
        // Free: level at the last corner's height, or standing toward the
        // eye when the view looks along the level.
        var plane = ModelerPlane(origin: last, normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        var t = ray.hit(plane) ?? ray.hit(plane.flipped)
        if abs(ray.direction.y) < 0.08 || t == nil {
            let flat = Vec3(-ray.direction.x, 0, -ray.direction.z)
            plane = ModelerPlane(origin: last, normal: flat.length > 1e-9 ? flat.normalized : Vec3(0, 0, 1))
            t = ray.hit(plane) ?? ray.hit(plane.flipped)
        }
        guard let t else { return }
        let found = infer(ray, on: plane, near: plane.project(ray.point(at: t)), from: last, onFace: false)
        set(found.point, found.guide == nil && found.kind == .grid ? nil : found)
    }

    /// A click with a path under way: the corner lands; on the first corner
    /// the path closes and is done.
    mutating func clickPath() -> [ModelerStep]? {
        guard case .path(let face, let normal, var points, let to)? = draft else { return nil }
        let tiny = ModelerBody.tolerance * 100
        if let last = points.last, (last - to).length <= tiny { return nil }
        if points.count >= 3, let first = points.first, (first - to).length <= tiny { return finishPath(closed: true) }
        points.append(to)
        typed = ""
        lock = nil
        draft = .path(face: face, normal: normal, points: points, to: to)
        return nil
    }

    /// Return or a double click: the path drawn so far lands as one step.
    mutating func finishPath(closed: Bool) -> [ModelerStep]? {
        guard case .path(_, _, let points, _)? = draft, let first = points.first, points.count >= 2 else {
            cancel()
            return nil
        }
        let path = ModelerSweepPath(start: first, segments: points.dropFirst().map { .line(to: $0) }, closed: closed)
        cancel()
        return [.drawPath(path)]
    }

    /// The pointer moved with a helix under way: its radius, then its rise.
    mutating func followHelix(_ ray: ModelerRay) {
        guard case .helix(let plane, let centre, let rim, _, let turns)? = draft else { return }
        if let rim {
            guard var d = ModelerSnap.pullDistance(ray, from: centre, along: plane.normal) else { return }
            d = ModelerSnap.grid(d, spacing: grid)
            inference = nil
            draft = .helix(plane: plane, centre: centre, rim: rim, to: rim + plane.normal * d, turns: turns)
            return
        }
        guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
        let p = plane.project(ray.point(at: t))
        let found = infer(ray, on: plane, near: p, onFace: true)
        let landed = found.kind != .grid && found.kind != .onFace && (found.point - centre).length > 1e-9
        inference = landed ? found : nil
        let dir = (p - centre).length > 1e-9 ? (p - centre).normalized : plane.u
        let to = landed ? found.point : centre + dir * ModelerSnap.grid((p - centre).length, spacing: grid)
        draft = .helix(plane: plane, centre: centre, rim: nil, to: to, turns: turns)
    }

    /// A click with a helix under way: the radius is set, then the helix
    /// lands as a path.
    mutating func clickHelix() -> [ModelerStep]? {
        guard case .helix(let plane, let centre, let rim, let to, let turns)? = draft else { return nil }
        guard let rim else {
            guard (to - centre).length > ModelerBody.tolerance * 100 else { return nil }
            draft = .helix(plane: plane, centre: centre, rim: to, to: to, turns: turns)
            inference = nil
            return nil
        }
        guard let path = ModelerDraft.helixPath(plane: plane, centre: centre, rim: rim, rise: (to - centre).dot(plane.normal),
                                                turns: turns) else { return nil }
        helixTurns = turns
        cancel()
        return [.drawPath(path)]
    }

    /// What Follow Path will carry: a shape clicked (a drawn closed flat
    /// path) or a line or a curve clicked (an end a wedge or a panel starts
    /// from), else the one face picked, when it is flat.
    public var followProfile: Int? {
        if let profileShape, body.isShape(profileShape) || body.isLineEnd(profileShape) { return profileShape }
        guard picks.count == 1, case .face(let id) = picks[0], case .plane? = body.faces[id]?.surface else { return nil }
        return id
    }

    /// Follow Path's click: the profile face first, then the path (or a face
    /// to go round); the second click makes the sweep.
    mutating func followClick(_ ray: ModelerRay, hit: ModelerSurfaceHit) -> [ModelerStep]? {
        guard let profile = followProfile else {
            if let shape = picker.shape(along: ray) ?? picker.path(along: ray).flatMap({ body.isShape($0) ? $0 : nil }) {
                profileShape = shape
                picks = []
                return nil
            }
            if let face = hit.face, case .plane? = body.faces[face]?.surface {
                picks = [.face(face)]
                return nil
            }
            // A line or a curve drawn on its own (a wedge's edge), where no
            // face is under the pointer.
            if let line = picker.path(along: ray).flatMap({ body.isLineEnd($0) ? $0 : nil }) {
                profileShape = line
                picks = []
            }
            return nil
        }
        if let path = picker.path(along: ray, excluding: profile) {
            profileShape = nil
            return [.followFace(.id(profile), along: .path(path), hold: sweepHold, capped: true)]
        }
        if profile == profileShape, picker.shape(along: ray) == profile {
            profileShape = nil
            return nil
        }
        if let found = picker.edge(along: ray, throughFaces: seesThrough) {
            let around = (body.edgeUses()[found.edge] ?? []).map(\.face).filter { $0 != profile }.sorted()
            if let face = around.first {
                profileShape = nil
                return [.followFace(.id(profile), along: .loop(face), hold: sweepHold, capped: true)]
            }
        }
        if let face = hit.face {
            if face == profile {
                picks = []
                return nil
            }
            profileShape = nil
            return [.followFace(.id(profile), along: .loop(face), hold: sweepHold, capped: true)]
        }
        return nil
    }

    /// Follow Path's hold: level, or turning with the path.
    public mutating func toggleSweepHold() {
        sweepHold = sweepHold == .level ? .follow : .level
    }

    /// What the view says after a sweep lands: that the face was stood
    /// square, or how many tight bends were trimmed; nil when neither.
    public static func followNotice(stoodSquare: Bool, trims: Int, blended: Int = 0) -> String? {
        if trims > 0 { return trims == 1 ? "Trimmed 1 tight bend" : "Trimmed \(trims) tight bends" }
        if blended > 0 { return "Blended \(blended + 1) shapes" }
        return stoodSquare ? "Stood square to the path" : nil
    }

    /// The same for steps that landed, read off the body before and after
    /// them; nil when they made no sweep by hand or there is nothing to say.
    public static func followNotice(_ steps: [ModelerStep], before: ModelerBody, after: ModelerBody) -> String? {
        guard case .followFace(.id(let face), let along, let hold, _, _, _, _)? = steps.last,
              let path = try? before.resolvedPath(along, for: face) else { return nil }
        let stood = (try? before.profile(of: face, toFollow: path, hold: hold))?.1 ?? false
        let made = Set((after.sweeps ?? [:]).keys).subtracting((before.sweeps ?? [:]).keys)
        // Shapes and a path in one plane join into one flat shape.
        let shapes = Set((after.paths ?? [:]).keys).subtracting((before.paths ?? [:]).keys)
        if made.isEmpty, shapes.contains(where: { after.isShape($0) }) { return "Joined 2 shapes" }
        let trims = made.compactMap { try? after.sweeps?[$0]?.mesh() }.reduce(0) { $0 + $1.trimmedAt.count }
        // Lines at both ends make an open panel.
        if made.contains(where: { after.sweeps?[$0]?.blend != nil && after.sweeps?[$0]?.capped == false }) { return "Made a panel" }
        let blended = made.compactMap { after.sweeps?[$0]?.blend?.sections.count }.reduce(0, +)
        return followNotice(stoodSquare: stood, trims: trims, blended: blended)
    }

    /// The right-click menu's Follow Path on a face: that face becomes the
    /// profile, picked, with Follow Path in hand. False (nothing changes)
    /// when no flat face is under the pointer.
    @discardableResult
    public mutating func followFrom(_ ray: ModelerRay) -> Bool {
        guard let face = picker.surface(along: ray)?.face, case .plane? = body.faces[face]?.surface else { return false }
        setTool(.followPath)
        picks = [.face(face)]
        return true
    }
}
