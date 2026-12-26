import Foundation

// MARK: - Delete: whatever is picked goes
//
// Delete takes what Select has picked, by SketchUp's rules, all of it in one
// step (`ModelerStep.delete`):
//
// * a loose line goes;
// * an edge between two pieces of one flat face goes, and the pieces are one
//   face again;
// * an edge where faces meet at an angle goes, and the faces that needed it
//   go with it, leaving their other edges: the solid is an open shell;
// * a face goes and leaves its edges, as loose lines where no other face
//   walks them;
// * a corner takes the loose lines that end there;
// * a rounded or bevelled edge goes sharp first: what is picked is the round.
//   When both its faces go, it goes with them.
//
// What is not picked stays. Deleting one side of a window drawn on a wall
// joins the window to the wall and leaves its other three sides as loose
// lines, ready to be closed again (the Eraser takes those with it).

/// What a delete did.
public struct ModelerDeleted: Hashable, Sendable {
    /// Rounds and bevels that were picked, and are sharp edges now.
    public var madeSharp: [Int] = []
    /// Rounds that could no longer be built with a face beside them gone.
    public var droppedRounds: [ModelerDroppedRound] = []
}

extension ModelerBody {

    /// Takes `picks` away, all or none (the rules are at the top of this
    /// file). Throws `nothingPicked` when the picks hold nothing that can go
    /// (a corner with no loose line), and `roundSeam` when all they hold is
    /// the line a round face closes along.
    @discardableResult
    public mutating func delete(_ picks: [ModelerPick]) throws -> ModelerDeleted {
        let saved = self
        do {
            var done = try deleteUnchecked(picks)
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            done.droppedRounds = settleRoundsByOpening(since: saved)
            return done
        } catch {
            self = saved
            throw error
        }
    }

    /// Whether Delete would take something of `picks`.
    public func canDelete(_ picks: [ModelerPick]) -> Bool {
        picks.contains { pick in
            switch pick {
            case .face(let id): return faces[id] != nil
            case .edge(let id): return edges[id] != nil
            case .vertex(let id): return wires.contains { edges[$0].map { $0.start == id || $0.end == id } ?? false }
            case .roundPoint: return false
            }
        }
    }

    private mutating func deleteUnchecked(_ picks: [ModelerPick]) throws -> ModelerDeleted {
        let before = self
        var pickedEdges = Set<Int>(), going = Set<Int>()
        for pick in picks {
            switch pick {
            case .face(let id):
                guard faces[id] != nil else { throw ModelerError.noSuchFace }
                going.insert(id)
            case .edge(let id):
                guard edges[id] != nil else { throw ModelerError.noSuchEdge }
                pickedEdges.insert(id)
            case .vertex(let id):
                for w in wires { if let e = edges[w], e.start == id || e.end == id { pickedEdges.insert(w) } }
            case .roundPoint: break
            }
        }
        guard !pickedEdges.isEmpty || !going.isEmpty else { throw ModelerError.nothingPicked }

        // Which faces go: those picked, and those a picked edge bounds. An
        // edge between two pieces of one face joins them instead, unless
        // either is going: then it bounds the other, which goes too.
        let uses = edgeUses()
        func sides(_ e: Int) -> [Int] { (uses[e] ?? []).map(\.face) }
        func isSeam(_ e: Int) -> Bool {
            let s = sides(e)
            guard s.count == 2, s[0] == s[1], case .plane? = faces[s[0]]?.surface else { return s.count == 2 && s[0] == s[1] }
            return false
        }
        var joins = Set<Int>(), seams = Set<Int>()
        let sharp = pickedEdges.filter { softenings?[$0] == nil }
        for e in sharp.sorted() {
            let s = sides(e)
            if isSeam(e) {
                seams.insert(e)
            } else if s.count == 2, s[0] == s[1] || Self.sameSurface(faces[s[0]], faces[s[1]]) {
                joins.insert(e)
            } else {
                going.formUnion(s)
            }
        }
        var spreading = true
        while spreading {
            spreading = false
            for e in joins.sorted() where sides(e).contains(where: going.contains) {
                joins.remove(e)
                going.formUnion(sides(e))
                spreading = true
            }
        }

        // A picked round goes sharp and its edge stays, unless every face
        // beside it goes.
        var done = ModelerDeleted(), sharpAt: [Vec3] = []
        for e in pickedEdges.subtracting(sharp).sorted() where !sides(e).allSatisfy(going.contains) {
            unsoften([e])
            pickedEdges.remove(e)
            done.madeSharp.append(e)
            sharpAt.append(middle(of: Coedge(edge: e, forward: true)).point)
        }
        // The line a round face closes along goes only with its face.
        seams = seams.filter { !sides($0).allSatisfy(going.contains) }
        pickedEdges.subtract(seams)
        guard !pickedEdges.isEmpty || !going.isEmpty || !done.madeSharp.isEmpty else { throw ModelerError.roundSeam }

        // The line a round face closed along is nothing without it.
        for (e, list) in uses where isSeam(e) && list.allSatisfy({ going.contains($0.face) }) { pickedEdges.insert(e) }
        for f in going { faces[f] = nil }
        for e in joins.sorted() {
            // Joining the first side of a window frees the others; two
            // pieces of one round face joined leave the other line as its seam.
            let now = edgeUses()[e] ?? []
            guard now.count == 2 else { continue }
            if case .plane? = faces[now[0].face]?.surface {
                _ = try joinFlat(across: e)
            } else if now[0].face != now[1].face {
                try joinRound(across: e)
            } else {
                pickedEdges.remove(e)
            }
        }
        for e in pickedEdges {
            edges[e] = nil
            looseEdges?.remove(e)
            softenings?[e] = nil
        }

        // What was not picked stays, loose where no face walks it now.
        var walked = Set<Int>()
        for f in faces.values { for l in f.loops { for c in l { walked.insert(c.edge) } } }
        var loose = looseEdges ?? []
        let staying = edges.keys.filter(walked.contains)
        for (e, edge) in before.edges where !pickedEdges.contains(e) && !walked.contains(e) {
            edges[e] = edge
            // A sheet closed against a solid has its own copy of the solid's
            // edge; with the sheet gone that line is the solid's alone.
            if !loose.contains(e), staying.contains(where: { runs(e, along: $0) }) {
                edges[e] = nil
            } else {
                loose.insert(e)
            }
        }
        looseEdges = loose.isEmpty ? nil : loose
        removeUnused()
        tidy()
        // Tidying joins an edge made sharp to one straight on from it and
        // rounds the whole of it again: no round stops part way along an
        // edge, so the one beside it goes too.
        for p in sharpAt {
            for (id, s) in softenings ?? [:] {
                guard let e = edges[id], Self.distance(from: p, toSegment: position(e.start), position(e.end)) < Self.tolerance * 10 else { continue }
                unsoften([id])
                if !done.madeSharp.contains(id) {
                    done.droppedRounds.append(ModelerDroppedRound(edge: id, softening: s, why: "it ran on from the one deleted", label: "deleted"))
                }
            }
        }
        return done
    }

    /// Whether edge `a` lies on edge `b` its whole length.
    private func runs(_ a: Int, along b: Int) -> Bool {
        guard let ea = edges[a], let eb = edges[b] else { return false }
        let tol = Self.imprintTolerance
        let ends = [position(eb.start), position(eb.end)]
        return [position(ea.start), middle(of: Coedge(edge: a, forward: true)).point, position(ea.end)].allSatisfy { p in
            ends.contains { ($0 - p).length <= tol } || onEdge(b, p, tolerance: tol)
        }
    }

    private static func sameSurface(_ a: Face?, _ b: Face?) -> Bool {
        guard let a, let b else { return false }
        return a.surface.coincidence(with: b.surface, tolerance: tolerance * 100) == 1
    }

    /// Two pieces of one round face made one: the second walked into the
    /// first's outline in place of the line between them.
    private mutating func joinRound(across edgeID: Int) throws {
        let uses = edgeUses()[edgeID] ?? []
        guard uses.count == 2, uses[0].face != uses[1].face, var a = faces[uses[0].face], let b = faces[uses[1].face] else {
            throw ModelerError.noSuchFace
        }
        let from = b.loops[uses[1].loop]
        let rest = (1..<from.count).map { from[(uses[1].index + $0) % from.count] }
        a.loops[uses[0].loop].replaceSubrange(uses[0].index...uses[0].index, with: rest)
        a.loops += b.loops.enumerated().filter { $0.offset != uses[1].loop }.map(\.element)
        faces[uses[0].face] = a
        faces[uses[1].face] = nil
    }

    /// After a delete: every round that can still be built stays, and those
    /// that cannot beside the opening are taken off and named. Never a
    /// reason to refuse the delete.
    private mutating func settleRoundsByOpening(since old: ModelerBody) -> [ModelerDroppedRound] {
        // A round needs a face either side of its edge.
        let uses = edgeUses()
        var dropped: [ModelerDroppedRound] = []
        func drop(_ id: Int, _ s: ModelerSoftening) {
            unsoften([id])
            dropped.append(ModelerDroppedRound(edge: id, softening: s, why: "the face it closed against is gone", label: "open"))
        }
        for (id, s) in (softenings ?? [:]).sorted(by: { $0.key < $1.key }) where edges[id] != nil && (uses[id]?.count ?? 0) < 2 {
            drop(id, s)
        }
        if let more = try? settled(since: old) { return dropped + more }
        // First the rounds that run out at the opening, then all of them.
        var rim = Set<Int>()
        for (id, e) in edges where uses[id]?.count == 1 { rim.formUnion([e.start, e.end]) }
        for atRim in [true, false] {
            for (id, s) in (softenings ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard let e = edges[id], !atRim || rim.contains(e.start) || rim.contains(e.end) else { continue }
                drop(id, s)
            }
            if let more = try? settled(since: old) { return dropped + more }
        }
        return dropped
    }

    private mutating func settled(since old: ModelerBody) throws -> [ModelerDroppedRound] {
        var trial = self
        let dropped = try trial.settleSoftenings(since: old)
        self = trial
        return dropped
    }
}
