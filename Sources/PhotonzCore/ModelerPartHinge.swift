import Foundation

// MARK: - A model's parts worked from the window
//
// Task `a-person-can-find-open-and-work-a-model-s-parts`. An agent can build a
// car of three hundred parts and hinge its doors by script (key_part); this
// is what lets a person do the same from the modelling view:
//
// * The parts list of a big model opens folded to its groups, finds a part by
//   name (the groups round each match opened, nothing else), and opens the
//   groups round a part picked in the viewport so its row can be scrolled to.
// * A part or group keeps a hinge (`ModelerPart.pivot`, the very pivot its
//   timeline keys turn about) and how far it stands swung open about it
//   (`ModelerPart.swing`). Swinging turns its bodies about the hinge, as one
//   undo step, by what is left between where it stands and the angle asked
//   for; 0 shuts it. Positive is anticlockwise seen from the hinge's to end,
//   the agent's key_part rule.

extension ModelerPartTree {

    /// A model with more rows than this opens with every group folded, so
    /// the list reads as its groups by name instead of a wall of rows.
    public static let foldsPast = 40

    /// The groups folded when the list first shows: every one on a big
    /// model, none on a small one.
    public var foldedAtFirst: Set<UUID> {
        let rows = all
        guard rows.count >= Self.foldsPast else { return [] }
        return Set(rows.filter(\.isGroup).map(\.id))
    }

    /// The rows the list draws, top first, each with its depth (0 is a top
    /// row): the groups in `folded` show without what they hold. With a
    /// `filter`, only the rows whose name holds it (ignoring case and the
    /// spaces round it) and the groups round them, opened to them whatever
    /// is folded; a matching group's own rows stay as folded says.
    public func visibleRows(folded: Set<UUID>, filter: String = "") -> [(part: ModelerPart, depth: Int)] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [(ModelerPart, Int)] = []
        guard !query.isEmpty else {
            func walk(_ list: [ModelerPart], _ d: Int) {
                for row in list {
                    out.append((row, d))
                    if let kids = row.children, !folded.contains(row.id) { walk(kids, d + 1) }
                }
            }
            walk(rows, 0)
            return out.map { (part: $0.0, depth: $0.1) }
        }
        func matches(_ row: ModelerPart) -> Bool { row.name.range(of: query, options: .caseInsensitive) != nil }
        // Whether `row` or anything inside it matches.
        func holdsMatch(_ row: ModelerPart) -> Bool { matches(row) || (row.children ?? []).contains(where: holdsMatch) }
        func walk(_ list: [ModelerPart], _ d: Int) {
            for row in list where holdsMatch(row) {
                out.append((row, d))
                guard let kids = row.children else { continue }
                if kids.contains(where: holdsMatch) {
                    walk(kids, d + 1)
                }
            }
        }
        walk(rows, 0)
        return out.map { (part: $0.0, depth: $0.1) }
    }

    /// `folded` with every group round `id` opened, so its row is drawn.
    public func opening(_ folded: Set<UUID>, toShow id: UUID) -> Set<UUID> {
        folded.subtracting(ancestors(of: id).map(\.id))
    }

    /// Gives the row `id` the hinge `hinge`, kept until another replaces it.
    /// It stands shut on it: how far it was swung about an old hinge means
    /// nothing about the new one. False when the row is not here.
    @discardableResult
    public mutating func settingHinge(_ id: UUID, _ hinge: ModelerPartPivot) -> Bool {
        update(id) {
            $0.pivot = hinge
            $0.swing = nil
        }
    }

    /// The turn that swings the row `id` about its hinge from where it
    /// stands to `degrees` open; nil when it has no hinge or is there
    /// already.
    public func swingMotion(_ id: UUID, to degrees: Double) -> ModelerMotion? {
        guard degrees.isFinite, let row = node(id), let hinge = row.pivot else { return nil }
        let by = degrees - (row.swing ?? 0)
        guard abs(by) > 1e-9 else { return nil }
        return .rotate(centre: hinge.point, axis: hinge.axis, degrees: by)
    }
}

extension ModelerPartPivot {
    /// Where the hinge stands once its part has been carried by `motion`,
    /// so a door moved or turned keeps its hinge on its edge.
    public func moved(by motion: ModelerMotion) -> ModelerPartPivot {
        ModelerPartPivot(point: motion.apply(point), axis: motion.along(axis))
    }
}

/// A point picked for a hinge: on the edge the pointer is over, taken to the
/// edge's end when the pointer is that near it, so two clicks near the ends of
/// a door's edge hinge it on exactly that edge. Off every edge (a smooth door
/// skin has none), the point where the pointer meets the surface.
public enum ModelerHingePoint {
    /// How near an end, as a share of the edge's length, takes the end.
    public static let toTheEnd = 0.2

    /// The point along `ray` on an edge of what `picker` holds, else on its
    /// surface or the surface of a smooth object in `cages`; nil when it
    /// meets none of them. Edges behind faces count: a hinge is often round
    /// the back of what is in view.
    public static func point(along ray: ModelerRay, in picker: ModelerPicker,
                             cages: ModelerCagePicker? = nil) -> Vec3? {
        if let (edge, point) = picker.edge(along: ray, angle: ModelerSession.snapAngle * 2, throughFaces: true) {
            guard let e = picker.body.edges[edge], let a = picker.body.vertices[e.start]?.position,
                  let b = picker.body.vertices[e.end]?.position else { return point }
            let length = (b - a).length
            guard length > ModelerBody.tolerance else { return point }
            let (near, gap) = (point - a).length <= (point - b).length ? (a, (point - a).length) : (b, (point - b).length)
            return gap <= length * toTheEnd ? near : point
        }
        let onFace = picker.face(along: ray).map { (t: $0.t, point: ray.point(at: $0.t)) }
        let onCage = cages?.surface(along: ray).map { (t: $0.t, point: $0.point) }
        switch (onFace, onCage) {
        case let (f?, c?): return f.t <= c.t ? f.point : c.point
        case let (f?, nil): return f.point
        case let (nil, c?): return c.point
        case (nil, nil): return nil
        }
    }
}
