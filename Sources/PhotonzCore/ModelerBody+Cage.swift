import Foundation

// MARK: - Smooth objects in a body
//
// A body keeps its cages beside its faces and sweeps (`ModelerBody.cages`,
// nil when none, so an older body stores the same bytes). A solid of flat
// faces with straight edges is turned into one by Smooth: its corners become
// the cage's points, its faces the cage's faces, and from then on it is drawn
// as the smooth surface the cage describes, one surface `Cage<id>`, with the
// cage as a light wireframe over it in the modelling view.

/// Which level of subdivision to draw a cage at.
public enum ModelerCageLevel: Hashable, Sendable {
    /// The modelling view's (`ModelerCage.viewLevel`).
    case view
    /// The canvas's, the real-light render's and export's (`renderLevel`).
    case render
    case level(Int)
}

extension ModelerBody {

    /// Every cage's surface at `level`, by id; a cage that cannot be
    /// subdivided (never, for one the edits left sound) is left out.
    public func cageMeshes(_ level: ModelerCageLevel) -> [(Int, ModelerCageMesh)] {
        (cages ?? [:]).keys.sorted().compactMap { id in
            guard let c = cages?[id] else { return nil }
            let l: Int
            switch level {
            case .view: l = c.viewLevel
            case .render: l = c.renderLevel
            case .level(let n): l = n
            }
            guard let m = try? c.mesh(level: l) else { return nil }
            return (id, m)
        }
    }

    /// The body with its smooth objects left out: what the modelling view cuts
    /// into triangles, the smooth objects being drawn on their own. One cut
    /// into panels stays: it is drawn as its pieces.
    public var withoutCages: ModelerBody {
        guard cages != nil else { return self }
        var out = self
        out.cages = cages?.filter { finishes?[$0.key] != nil }
        if out.cages?.isEmpty == true { out.cages = nil }
        return out
    }

    /// The volume inside every closed cage's surface, at its render level.
    func cageVolume(leavingOut finished: Set<Int> = []) -> Double {
        cageMeshes(.render).reduce(0) { sum, entry in
            guard !finished.contains(entry.0), cages?[entry.0]?.isClosed == true else { return sum }
            let m = entry.1
            return sum + m.triangles.reduce(0) { $0 + m.positions[$1.0].dot(m.positions[$1.1].cross(m.positions[$1.2])) / 6 }
        }
    }

    /// Every cage's edges, as two-point runs: the light wireframe drawn over
    /// the smooth surface.
    public func cageLines() -> [[Vec3]] {
        var out: [[Vec3]] = []
        for id in (cages ?? [:]).keys.sorted() {
            guard let c = cages?[id] else { continue }
            for e in c.edges { out.append([c.points[e.a], c.points[e.b]]) }
        }
        return out
    }

    /// Adds a cage, refused unless it is sound; returns its id.
    public mutating func addCage(_ cage: ModelerCage) throws -> Int {
        _ = try cage.validated()
        let id = newID()
        cages = (cages ?? [:]).merging([id: cage]) { $1 }
        return id
    }

    /// Changes a cage; the change is kept only if the cage is sound after.
    @discardableResult
    public mutating func editCage<T>(_ id: Int, _ change: (inout ModelerCage) throws -> T) throws -> T {
        guard var c = cages?[id] else { throw ModelerCageError.refused("there is no smooth object \(id)") }
        let out = try change(&c)
        c.tidyCreases()
        _ = try c.validated()
        cages?[id] = c
        return out
    }

    /// Takes a cage away.
    public mutating func removeCage(_ id: Int) throws {
        guard cages?[id] != nil else { throw ModelerCageError.refused("there is no smooth object \(id)") }
        cages?[id] = nil
        if cages?.isEmpty == true { cages = nil }
        dropFinish(id)
    }

    /// The solid (or open surface) joined to `faceID` turned into a smooth
    /// object: its corners the cage's points, its faces the cage's faces.
    /// Only flat faces with straight edges and no holes can become a cage.
    /// Returns the cage's id.
    public mutating func smooth(solidWith faceID: Int) throws -> Int {
        guard faces[faceID] != nil else { throw ModelerError.noSuchFace }
        guard let piece = components().first(where: { $0.faces.contains(faceID) }) else { throw ModelerError.noSuchFace }
        var index: [Int: Int] = [:]
        var points: [Vec3] = []
        var cageFaces: [[Int]] = []
        for fid in piece.faces.sorted() {
            guard let f = faces[fid] else { continue }
            guard case .plane = f.surface else {
                throw ModelerCageError.refused("only a solid of flat faces can be smoothed yet; face \(fid) is round")
            }
            guard f.loops.count == 1, let loop = f.loops.first else {
                throw ModelerCageError.refused("face \(fid) has a hole; fill it or cut it into faces first")
            }
            var row: [Int] = []
            for c in loop {
                guard case .line? = edges[c.edge]?.curve else {
                    throw ModelerCageError.refused("only straight edges can be smoothed yet; face \(fid) has a curved one")
                }
                let v = start(of: c)
                if index[v] == nil {
                    index[v] = points.count
                    points.append(position(v))
                }
                if let i = index[v] { row.append(i) }
            }
            cageFaces.append(row)
        }
        let cage = try ModelerCage(points: points, faces: cageFaces).validated()
        for fid in piece.faces { faces[fid] = nil }
        removeUnused()
        return try addCage(cage)
    }
}
