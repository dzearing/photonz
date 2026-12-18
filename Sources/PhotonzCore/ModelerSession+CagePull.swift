import Foundation

// MARK: - Extrude, Inset, Slide and Crease followed by the pointer
//
// Four cage commands take an amount: how far a face is pulled out or set in,
// how far along a loop of edges slides, how sharp an edge is. Each starts at
// an amount that already shows (an extrude a quarter of the face's size out,
// a crease fully sharp), follows the pointer once it moves, takes a number
// typed, and lands on Return or a click as one step, as a loop cut does.
// Escape leaves the cage as it was. The smooth surface is drawn live
// throughout: the preview is the change itself, done to a copy.

/// A cage command following the pointer.
public struct ModelerCagePull: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case extrude(faces: Set<Int>)
        /// The open edges of a sheet, going the way its faces run out.
        case extrudeEdges([ModelerCage.EdgeKey])
        case inset(faces: Set<Int>)
        case slide([ModelerCage.EdgeKey])
        case crease(edges: [ModelerCage.EdgeKey], points: Set<Int>)
    }

    public var cage: Int
    public var kind: Kind
    /// Metres for Extrude and Inset, -1 to 1 for Slide, 0 to 1 for Crease.
    public var amount: Double
    /// The amount it began at, and the size one whole turn of the amount is
    /// measured by.
    var start: Double
    var reach: Double
    /// The middle of what is pulled, and the way it goes (an extrude).
    var origin: Vec3
    var direction: Vec3
    /// A slide's track under the pointer: the point and its two ends.
    var track: (at: Vec3, left: Vec3?, right: Vec3?)?
    /// Where the pointer was first seen, as a distance from the middle, and
    /// the plane that is measured on.
    var plane: ModelerPlane?
    var firstReach: Double?

    public static func == (a: ModelerCagePull, b: ModelerCagePull) -> Bool {
        a.cage == b.cage && a.kind == b.kind && a.amount == b.amount
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(cage)
        hasher.combine(kind)
        hasher.combine(amount)
    }

    /// The change it makes at `amount`.
    public var change: ModelerCageChange {
        switch kind {
        case .extrude(let fs): .extrude(faces: fs, distance: amount)
        case .extrudeEdges(let es): .extrudeEdges(es, by: direction * amount)
        case .inset(let fs): .inset(faces: fs, distance: amount)
        case .slide(let es): .slide(es, factor: amount)
        case .crease(let es, let pts): .crease(edges: es, points: pts, weight: amount)
        }
    }

    /// Nothing would change: an extrude of no length, an inset of none.
    var isNothing: Bool {
        if case .crease = kind { return false }
        return abs(amount) < 1e-6
    }

    /// The amount as the view says it beside the pointer.
    func words(_ units: ModelerUnits) -> String {
        switch kind {
        case .extrude, .extrudeEdges, .inset: units.words(amount)
        case .slide, .crease: "\(Int((amount * 100).rounded())) %"
        }
    }
}

extension ModelerSession {

    /// What `command` would pull on the pick, at `amount` or the one it
    /// starts from; nil when the pick does not suit it.
    func cagePullFor(_ command: ModelerCageCommand, amount said: Double? = nil) -> ModelerCagePull? {
        guard let pick = cagePick, let cage = body.cages?[pick.cage] else { return nil }
        func lengths(_ fs: Set<Int>) -> [Double] {
            fs.flatMap { f -> [Double] in
                let face = cage.faces[f]
                return face.indices.map { (cage.points[face[$0]] - cage.points[face[($0 + 1) % face.count]]).length }
            }
        }
        func length(_ e: ModelerCage.EdgeKey) -> Double { (cage.points[e.a] - cage.points[e.b]).length }
        func made(_ kind: ModelerCagePull.Kind, _ amount: Double, reach: Double, origin: Vec3, direction: Vec3 = .zero) -> ModelerCagePull {
            let a = said ?? amount
            return ModelerCagePull(cage: pick.cage, kind: kind, amount: a, start: a, reach: max(reach, 1e-6),
                                   origin: origin, direction: direction)
        }
        let points = pick.movedPoints(in: cage).sorted().map { cage.points[$0] }
        guard !points.isEmpty else { return nil }
        let middle = points.reduce(Vec3.zero, +) * (1 / Double(points.count))
        switch command {
        case .extrude where !pick.faces.isEmpty:
            let ls = lengths(pick.faces)
            let mean = ls.reduce(0, +) / Double(max(ls.count, 1))
            let out = pick.faces.sorted().reduce(Vec3.zero) { $0 + cage.normal(of: $1) }
            return made(.extrude(faces: pick.faces), 0.25 * mean, reach: mean, origin: middle,
                        direction: out.length > 1e-6 ? out.normalized : cage.normal(of: pick.faces.min() ?? 0))
        case .extrude where !pick.edges.isEmpty:
            // A sheet's open edges go on out from the faces they bound.
            let use = cage.edgeFaces()
            var out = Vec3.zero
            for e in pick.edges.sorted() {
                guard let on = use[e], on.count == 1, let f = on.first?.face else { return nil }
                let along = (cage.points[e.b] - cage.points[e.a]).normalized
                let away = (cage.points[e.a] + cage.points[e.b]) * 0.5 - cage.centre(of: f)
                out = out + (away - along * away.dot(along)).normalized
            }
            guard out.length > 1e-6 else { return nil }
            let mean = pick.edges.map(length).reduce(0, +) / Double(pick.edges.count)
            return made(.extrudeEdges(pick.edges.sorted()), 0.5 * mean, reach: mean, origin: middle, direction: out.normalized)
        case .inset where !pick.faces.isEmpty:
            guard let shortest = lengths(pick.faces).min(), shortest > 0 else { return nil }
            return made(.inset(faces: pick.faces), 0.2 * shortest, reach: shortest, origin: middle)
        case .slide where !pick.edges.isEmpty:
            guard let tracks = try? cage.slideTracks(of: pick.edges.sorted()),
                  tracks.values.contains(where: { $0.left != nil || $0.right != nil }) else { return nil }
            return made(.slide(pick.edges.sorted()), 0, reach: 1, origin: middle)
        case .crease where !pick.edges.isEmpty || !pick.points.isEmpty:
            let sharp = pick.edges.allSatisfy { cage.crease(of: $0) >= 1 }
                && pick.points.allSatisfy { cage.crease(ofPoint: $0) >= 1 }
            let size = pick.edges.isEmpty ? (cage.bounds.map { ($0.1 - $0.0).length * 0.25 } ?? 1)
                : pick.edges.map(length).reduce(0, +) / Double(pick.edges.count)
            return made(.crease(edges: pick.edges.sorted(), points: pick.points), sharp ? 0 : 1, reach: size, origin: middle)
        default:
            return nil
        }
    }

    /// Starts Extrude, Inset, Slide or Crease on the pick, following the
    /// pointer. False when the pick does not suit it.
    @discardableResult
    public mutating func startCagePull(_ command: ModelerCageCommand) -> Bool {
        guard var pull = cagePullFor(command) else { return false }
        cancel()
        hoverCage = nil
        if case .slide = pull.kind { pull.amount = 0 }
        cagePull = pull
        updateCagePull(to: pull.amount)
        return true
    }

    /// The pointer moved: the amount goes with it.
    mutating func followCagePull(_ ray: ModelerRay) {
        guard typed.isEmpty, var pull = cagePull else { return }
        let amount: Double
        switch pull.kind {
        case .extrude, .extrudeEdges:
            guard let d = ModelerSnap.pullDistance(ray, from: pull.origin, along: pull.direction) else { return }
            // From where the pointer was first seen, so it does not jump.
            guard let first = pull.firstReach else {
                pull.firstReach = d
                cagePull = pull
                return
            }
            amount = ModelerSnap.grid(pull.start + d - first, spacing: grid)
        case .inset, .crease:
            let plane = pull.plane ?? Self.facingPlane(through: pull.origin, ray)
            guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
            let away = (ray.point(at: t) - pull.origin).length
            guard let first = pull.firstReach else {
                pull.plane = plane
                pull.firstReach = away
                cagePull = pull
                return
            }
            if case .inset = pull.kind {
                // Toward the middle of the face is further in.
                amount = max(pull.start + first - away, 0)
            } else {
                // Away from the edge is sharper, toward it softer.
                amount = min(max(pull.start + (away - first) / pull.reach, 0), 1)
            }
        case .slide(let edges):
            guard let cage = body.cages?[pull.cage] else { return }
            if pull.track == nil, let tracks = try? cage.slideTracks(of: edges) {
                // The point of the loop nearest the pointer is the one it carries.
                let near = tracks.sorted { $0.key < $1.key }.min { a, b in
                    Self.missed(ray, cage.points[a.key]) < Self.missed(ray, cage.points[b.key])
                }
                pull.track = near.map { (cage.points[$0.key], $0.value.left.map { cage.points[$0] }, $0.value.right.map { cage.points[$0] }) }
            }
            guard let track = pull.track else { return }
            var best = (miss: Double.infinity, amount: 0.0)
            for (end, sign) in [(track.left, 1.0), (track.right, -1.0)] {
                guard let end, (end - track.at).length > 1e-9 else { continue }
                let (_, on, _) = Self.nearest(ray, track.at, end)
                let share = (on - track.at).length / (end - track.at).length
                let miss = Self.missed(ray, on)
                if miss < best.miss { best = (miss, sign * share) }
            }
            guard best.miss.isFinite else { return }
            amount = best.amount
        }
        cagePull = pull
        updateCagePull(to: amount)
    }

    /// How wide of `p` the ray passes, as a slope from the eye.
    private static func missed(_ ray: ModelerRay, _ p: Vec3) -> Double {
        let t = max((p - ray.origin).dot(ray.direction), 1e-9)
        return (ray.point(at: t) - p).length / t
    }

    /// Where on the segment from `a` to `b` the ray passes nearest.
    private static func nearest(_ ray: ModelerRay, _ a: Vec3, _ b: Vec3) -> (Double, Vec3, Double) {
        ModelerPicker.closest(ray, a, b)
    }

    /// Takes `amount` when the cage can: the preview is the change done to a
    /// copy, and one the cage refuses leaves the last that went.
    private mutating func updateCagePull(to amount: Double) {
        guard var pull = cagePull else { return }
        pull.amount = amount
        if pull.isNothing {
            cagePull = pull
            preview = nil
            return
        }
        var trial = body
        guard (try? trial.editCage(pull.cage, { try $0.apply(pull.change) })) != nil else { return }
        cagePull = pull
        preview = trial
    }

    /// Return or a click: the pull lands at the amount typed or shown, what
    /// it made left picked.
    mutating func commitCagePull() -> [ModelerStep]? {
        guard cagePull != nil else { return nil }
        if !typed.isEmpty {
            guard let n = typedCagePull else {
                typed = ""
                return nil
            }
            typed = ""
            updateCagePull(to: n)
        }
        guard let pull = cagePull, let cage = body.cages?[pull.cage] else { return nil }
        let pick = cagePick
        cancel()
        guard !pull.isNothing else { return nil }
        // A sheet's new rim is what is pulled next; anything else keeps its
        // numbers.
        if case .extrudeEdges(let es) = pull.kind {
            var trial = cage
            if let made = try? trial.extrude(edges: es, by: pull.direction * pull.amount) {
                cagePickAfter = ModelerCagePick(cage: pull.cage, edges: Set(made))
            }
        } else {
            cagePickAfter = pick
        }
        return [.cage(pull.cage, pull.change)]
    }

    /// The number typed, in the pull's own terms: a length in the model's
    /// units, or a share (0.3, or 30 for 30 percent).
    private var typedCagePull: Double? {
        guard let pull = cagePull else { return nil }
        switch pull.kind {
        case .extrude, .extrudeEdges: return units.values(typed)?.first
        case .inset: return units.values(typed)?.first.map(abs)
        case .slide, .crease:
            guard let n = ModelerTyped.amount(typed.trimmingCharacters(in: .whitespaces)) else { return nil }
            let share = abs(n) > 1 ? n / 100 : n
            return min(max(share, pull.lowest), 1)
        }
    }
}

extension ModelerCagePull {
    /// A slide goes both ways; a crease only from smooth.
    var lowest: Double { if case .slide = kind { -1 } else { 0 } }

    /// Where the readout sits: the pulled face, the sliding point, the edge.
    var anchor: Vec3 {
        switch kind {
        case .extrude, .extrudeEdges: return origin + direction * amount
        case .slide:
            guard let track, let end = amount >= 0 ? track.left : track.right else { return origin }
            return track.at.mixed(with: end, by: abs(amount))
        case .inset, .crease: return origin
        }
    }
}
