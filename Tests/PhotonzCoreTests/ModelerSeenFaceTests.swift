import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Everything that works on a face uses the face as it is drawn, with the
/// roundings of its edges taken off it (the user, 2026-12-24: offset "is
/// relative to it as if we didn't round the corner"). Distances are measured
/// here from the drawn outline (`softened(detail:).faceOutlines`), never with
/// the tool's own code.
@Suite("Modeler: a face is worked on as it is seen, its rounded edges taken off")
struct ModelerSeenFaceTests {

    /// A box `w` wide (x), `h` tall and `d` deep, its front at z = d.
    static func box(_ w: Double, _ h: Double, _ d: Double) throws -> ModelerBody {
        var b = ModelerBody()
        let f = try b.draw(.polygon([Vec3(0, 0, 0), Vec3(w, 0, 0), Vec3(w, 0, d), Vec3(0, 0, d)]), on: .plane(.ground))
        _ = try b.pushPull(f, by: h)
        return b
    }

    static func face(_ b: ModelerBody, _ n: Vec3) throws -> Int {
        try #require(b.faces.keys.sorted().first { id in
            if case .plane(let p)? = b.faces[id]?.surface { return p.normal.dot(n) > 0.999 }
            return false
        })
    }

    static func front(_ b: ModelerBody) throws -> Int { try face(b, Vec3(0, 0, 1)) }

    /// The edge whose middle is at `p`.
    static func edge(_ b: ModelerBody, _ p: Vec3) throws -> Int { try #require(b.edge(nearest: p, within: 1e-6)) }

    /// The front's four edges, top, right, bottom, left.
    static func frontEdges(_ b: ModelerBody, _ w: Double, _ h: Double, _ d: Double) throws -> [Int] {
        try [Vec3(w / 2, h, d), Vec3(w, h / 2, d), Vec3(w / 2, 0, d), Vec3(0, h / 2, d)].map { try edge(b, $0) }
    }

    /// How far each of `points` is from the nearest side of the face as drawn.
    static func gaps(_ points: [Vec3], to ring: [Vec3]) -> [Double] {
        points.map { p in
            ring.indices.map { ModelerBody.distance(from: p, toSegment: ring[$0], ring[($0 + 1) % ring.count]) }.min() ?? .infinity
        }
    }

    /// Points all the way round a closed run, not only its corners.
    static func along(_ ring: [Vec3]) -> [Vec3] {
        ring.indices.flatMap { i -> [Vec3] in
            let a = ring[i], b = ring[(i + 1) % ring.count]
            return [0, 0.25, 0.5, 0.75].map { a + (b - a) * $0 }
        }
    }

    static func drawn(_ b: ModelerBody, _ face: Int) throws -> [Vec3] {
        try #require(b.softened(detail: .standard).faceOutlines[face]?.first)
    }

    static func sound(_ b: ModelerBody, _ what: String) {
        #expect(b.check().isEmpty, "\(what): \(b.check())")
        guard b.softenings?.isEmpty == false else { return }
        for detail in [ModelerDetail.coarse, .standard] {
            let s = b.softened(detail: detail)
            #expect(s.dropped.isEmpty && b.isWhole(s), "\(what): its rounds are not whole")
        }
    }

    // MARK: Offset

    @Test("The user's report: the front of a box with its top edge rounded insets the same from all four edges it shows",
          arguments: [ModelerSoftening.Shape.round, .bevel], [1, 2, 4])
    func insetFromTheEdgesSeen(_ shape: ModelerSoftening.Shape, _ count: Int) throws {
        var b = try Self.box(3, 2, 1)
        let front = try Self.front(b)
        let edges = try Self.frontEdges(b, 3, 2, 1)
        try b.run([.soften(.ids(Array(edges.prefix(count))), ModelerSoftening(shape, size: 0.2))])
        let ring = try Self.drawn(b, front)
        let outline = try #require(b.offsetOutline(front, by: -0.25, round: false))
        for g in Self.gaps(Self.along(Array(outline.dropLast())), to: ring) { #expect(abs(g - 0.25) < 1e-4, "preview \(g)") }

        try b.run([.offset(.id(front), by: -0.25, round: false)])
        Self.sound(b, "offset")
        let inset = try #require(b.faces.keys.max())
        let landed = try Self.drawn(b, inset)
        #expect(landed.count == 4)
        for g in Self.gaps(Self.along(landed), to: ring) { #expect(abs(g - 0.25) < 1e-4, "landed \(g)") }
        // As far from every one of the four sides, not only the nearest.
        for i in ring.indices {
            let a = ring[i], z = ring[(i + 1) % ring.count]
            let near = landed.map { ModelerBody.distance(from: $0, toSegment: a, z) }.min() ?? 0
            #expect(abs(near - 0.25) < 1e-4, "side \(i): \(near)")
        }
    }

    @Test("The distance under the pointer is from the edge seen, so the label and the copy agree")
    func distanceFromTheEdgeSeen() throws {
        var b = try Self.box(3, 2, 1)
        let front = try Self.front(b)
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1.5, 2, 1))]), ModelerSoftening(.round, size: 0.2))])
        #expect(abs((b.offsetDistance(of: Vec3(1.5, 1.7, 1), from: front) ?? 0) + 0.1) < 1e-9)
        #expect(abs((b.offsetDistance(of: Vec3(1.5, 1.9, 1), from: front) ?? 0) - 0.1) < 1e-9)
    }

    @Test("A small offset beside a big round lands, and its inset pushes in with the round kept")
    func besideABigRound() throws {
        for d in [-0.4, 0.3] {
            var b = try Self.box(1, 1, 1)
            let front = try Self.front(b), top = try Self.edge(b, Vec3(0.5, 1, 1))
            try b.run([.soften(.ids([top]), ModelerSoftening(.round, size: 0.3))])
            try b.run([.offset(.id(front), by: -0.1, round: false), .pushPull(.last, by: d, newFace: false)])
            Self.sound(b, "pushed \(d)")
            #expect(b.softening(of: top)?.size == 0.3)
            // Still editable: smaller, then sharp.
            try b.run([.soften(.ids([top]), ModelerSoftening(.round, size: 0.1))])
            Self.sound(b, "smaller")
            try b.run([.soften(.ids([top]), nil)])
            #expect(b.softening(of: top) == nil && b.check().isEmpty)
        }
    }

    @Test("A bigger round after an offset stops short of the inset, and both stay whole")
    func biggerRoundAfterAnOffset() throws {
        var b = try Self.box(1, 1, 1)
        let front = try Self.front(b), top = try Self.edge(b, Vec3(0.5, 1, 1))
        try b.run([.soften(.ids([top]), ModelerSoftening(.round, size: 0.2)), .offset(.id(front), by: -0.1, round: false)])
        // The inset's top is 0.3 below the sharp edge.
        var same = b
        let kept = try same.soften([top], ModelerSoftening(.round, size: 0.2))
        #expect(kept.clamped.isEmpty)
        let r = try b.soften([top], ModelerSoftening(.round, size: 0.45))
        let size = try #require(b.softening(of: top)?.size)
        #expect(r.clamped[top] == size && size > 0.27 && size < 0.3, "\(size)")
        Self.sound(b, "bigger")
    }

    @Test("The side beside a rounded edge has a rounded corner, and its inset follows that corner")
    func insetFollowsARoundedCorner() throws {
        for (d, arcs) in [(-0.1, 1), (-0.3, 0)] {
            var b = try Self.box(1, 1, 1)
            let side = try Self.face(b, Vec3(1, 0, 0))
            try b.run([.soften(.ids([try Self.edge(b, Vec3(0.5, 1, 1))]), ModelerSoftening(.round, size: 0.2))])
            let ring = try Self.drawn(b, side)
            let id = try b.offset(side, by: d)
            let loop = try #require(b.faces[id]?.loops.first)
            #expect(loop.count == 4 + arcs, "\(d): \(loop.count) sides")
            let n = loop.count { if case .arc(_, _, let r)? = b.edges[$0.edge]?.curve { abs(r - (0.2 + d)) < 1e-9 } else { false } }
            #expect(n == arcs)
            for g in Self.gaps(Self.along(b.outline(of: id, detail: .standard) ?? []), to: ring) {
                #expect(g > -d - 1e-3 && g < -d + 1e-3, "\(g)")
            }
            try b.run([.pushPull(.id(id), by: -0.2, newFace: false)])
            Self.sound(b, "\(d)")
        }
    }

    @Test("The side beside a bevelled edge insets along the cut, and past where the cut's copy runs out")
    func insetFollowsABevelledCorner() throws {
        for (d, sides) in [(-0.1, 5), (-0.3, 4)] {
            var b = try Self.box(1, 1, 1)
            let side = try Self.face(b, Vec3(1, 0, 0))
            try b.run([.soften(.ids([try Self.edge(b, Vec3(0.5, 1, 1))]), ModelerSoftening(.bevel, size: 0.1))])
            let ring = try Self.drawn(b, side)
            let id = try b.offset(side, by: d)
            #expect(b.faces[id]?.loops.first?.count == sides)
            for g in Self.gaps(Self.along(b.outline(of: id) ?? []), to: ring) { #expect(abs(g + d) < 1e-6, "\(g)") }
            Self.sound(b, "\(d)")
        }
    }

    @Test("A window with rounded edges is framed from the edge seen")
    func frameRoundARoundedWindow() throws {
        var b = try Self.box(2, 2, 1)
        let front = try Self.front(b)
        try b.run([.draw(.rectangle(center: Vec3(1, 1, 1), width: 0.6, height: 0.6), on: .id(front)),
                   .pushPull(.last, by: -0.4, newFace: false)])
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1, 1.3, 1))]), ModelerSoftening(.round, size: 0.1))])
        let hole = try #require(b.softened(detail: .standard).faceOutlines[front]?.last)
        let outline = try #require(b.offsetOutline(front, hole: 1, by: 0.1, round: false))
        for g in Self.gaps(Self.along(Array(outline.dropLast())), to: hole) { #expect(g > 0.1 - 1e-6 && g < 0.1 * 2.0.squareRoot() + 1e-6) }
        #expect(abs((outline.map(\.y).max() ?? 0) - 1.5) < 1e-6)
        try b.offset(front, hole: 1, by: 0.1)
        Self.sound(b, "framed")
    }

    @Test("model_solid's offset gives the outline a person sees, and its answer reads the face as drawn")
    func agentSeesTheSame() throws {
        var b = try Self.box(3, 2, 1)
        let front = try Self.front(b)
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1.5, 2, 1))]), ModelerSoftening(.round, size: 0.2))])
        let read = try #require(ModelerRead(b).faces.first { $0.id == front })
        #expect(read.size == [3, 1.8])
        #expect(abs(read.area - 5.4) < 1e-6)
        #expect(read.center == [1.5, 0.9, 1])
    }

    // MARK: Sizes

    @Test("Properties reads the face as it shows, and a size typed there is the size shown")
    func propertiesReadTheFaceSeen() throws {
        var b = try Self.box(3, 2, 1)
        let front = try Self.front(b)
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1.5, 2, 1))]), ModelerSoftening(.round, size: 0.2))])
        func facts(_ b: ModelerBody) throws -> ModelerPickFacts.FaceFacts {
            guard case .face(let f) = ModelerPickFacts.facts(of: .face(front), in: b) else { throw ModelerError.noSuchFace }
            return f
        }
        let f = try facts(b)
        #expect(abs(f.width - 3) < 1e-6 && abs(f.height - 1.8) < 1e-6 && abs(f.area - 5.4) < 1e-6)
        for (dimension, value) in [(ModelerPickFacts.Dimension.height, 2.5), (.width, 4)] {
            var c = b
            let steps = try #require(ModelerPickFacts.steps(setting: dimension, to: value, of: .face(front), in: b))
            try c.run(steps)
            let now = try facts(c)
            #expect(abs((dimension == .height ? now.height : now.width) - value) < 1e-6)
            // (A stretched edge can come back under a new number.)
            #expect(c.softenings?.values.map(\.size) == [0.2])
            Self.sound(c, "typed \(dimension)")
        }
    }

    @Test("An edge that ends at a round reads as long as it is drawn, and a length typed is the length shown")
    func edgeCutBackReadsAsDrawn() throws {
        var b = try Self.box(3, 2, 1)
        let right = try Self.edge(b, Vec3(3, 1, 1))
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1.5, 2, 1))]), ModelerSoftening(.round, size: 0.2))])
        func length(_ b: ModelerBody) -> Double {
            guard case .edge(let e) = ModelerPickFacts.facts(of: .edge(right), in: b) else { return 0 }
            return e.length
        }
        #expect(abs(length(b) - 1.8) < 1e-6)
        let steps = try #require(ModelerPickFacts.steps(setting: .length, to: 2.8, of: .edge(right), in: b))
        var c = b
        try c.run(steps)
        let now = ModelerPickFacts.following(.edge(right), from: b, to: c)
        #expect(abs((ModelerPickFacts.reading(.length, of: now, in: c) ?? 0) - 2.8) < 1e-6)
    }

    // MARK: Drawing up to the edge seen

    static func rounded(_ shape: ModelerSoftening.Shape = .round) throws -> (ModelerBody, front: Int, top: Int) {
        var b = try box(3, 2, 1)
        let f = try front(b), t = try edge(b, Vec3(1.5, 2, 1))
        try b.run([.soften(.ids([t]), ModelerSoftening(shape, size: 0.2))])
        return (b, f, t)
    }

    /// The face made is drawn exactly `want`, and pushes in and out whole.
    static func expectDrawn(_ b: ModelerBody, _ id: Int, _ want: [Vec3], _ what: String) throws {
        sound(b, what)
        let ring = try drawn(b, id)
        for p in want { #expect(ring.contains { ($0 - p).length < 1e-6 }, "\(what): no corner at \(p), \(ring)") }
        for g in gaps(ring, to: want) { #expect(g < 1e-6, "\(what)") }
        for d in [-0.3, 0.25] {
            var c = b
            try c.run([.pushPull(.id(id), by: d, newFace: false)])
            sound(c, "\(what), pushed \(d)")
            #expect(c.softenings?.isEmpty == false, "\(what), pushed \(d): the round went")
        }
    }

    @Test("A rectangle drawn up to the edge seen reaches it", arguments: [ModelerSoftening.Shape.round, .bevel])
    func rectangleUpToTheEdge(_ shape: ModelerSoftening.Shape) throws {
        var (b, front, _) = try Self.rounded(shape)
        let made = try #require(try b.run([.draw(.rectangle(center: Vec3(1.5, 1.4, 1), width: 1, height: 0.8), on: .id(front))]).last)
        try Self.expectDrawn(b, made, [Vec3(1, 1, 1), Vec3(2, 1, 1), Vec3(2, 1.8, 1), Vec3(1, 1.8, 1)], "rectangle")
    }

    @Test("A rectangle from the corner seen reaches it")
    func rectangleFromTheCorner() throws {
        var (b, front, _) = try Self.rounded()
        let made = try #require(try b.run([.draw(.rectangle(center: Vec3(0.5, 1.4, 1), width: 1, height: 0.8), on: .id(front))]).last)
        try Self.expectDrawn(b, made, [Vec3(0, 1, 1), Vec3(1, 1, 1), Vec3(1, 1.8, 1), Vec3(0, 1.8, 1)], "rectangle")
    }

    @Test("A line from the edge seen to the one opposite splits the face, straight or at a slant", arguments: [1.0, 2.2])
    func lineFromTheEdge(_ x: Double) throws {
        for split in [false, true] {
            var (b, front, _) = try Self.rounded()
            let a = Vec3(1, 1.8, 1), z = Vec3(x, 0, 1)
            let count = b.faces.count
            try b.run([split ? .split(.id(front), from: a, to: z) : .line(.id(front), points: [a, z])])
            #expect(b.faces.count == count + 1 && b.wires.isEmpty)
            Self.sound(b, "line")
            let left = try #require(b.faces.keys.sorted().first { id in
                guard case .plane(let p)? = b.faces[id]?.surface, p.normal.z > 0.99 else { return false }
                return ((try? Self.drawn(b, id)) ?? []).contains { ($0 - Vec3(0, 0, 1)).length < 1e-6 }
            })
            try Self.expectDrawn(b, left, [Vec3(0, 0, 1), z, a, Vec3(0, 1.8, 1)], "line to \(x)")
        }
    }

    @Test("A shape that stops on the round itself is still refused with the reason")
    func ontoTheRoundIsRefused() throws {
        var (b, front, _) = try Self.rounded()
        let before = b
        #expect(throws: ModelerStepFailure.self) {
            try b.run([.draw(.circle(center: Vec3(1.5, 1.5, 1), radius: 0.4), on: .id(front))])
        }
        #expect(b == before)
    }

    // MARK: The tape measure

    @Test("The tape measure starts from the edge of the face seen, not the corner the round replaced")
    func tapeFromTheEdgeSeen() throws {
        let (b, _, _) = try Self.rounded()
        var s = ModelerSession(body: b)
        s.grid = 0
        s.setTool(.tape)
        func ray(_ p: Vec3) -> ModelerRay { ModelerRay(origin: p + Vec3(0, 0, 10), direction: Vec3(0, 0, -1)) }
        _ = s.press(ray(Vec3(0.9, 1.8, 1)), at: .zero)
        guard case .tape(.edge(let through, let along), _)? = s.draft else {
            Issue.record("not started from the edge: \(String(describing: s.draft))")
            return
        }
        #expect(abs(through.y - 1.8) < 1e-9 && abs(through.z - 1) < 1e-9 && abs(abs(along.x) - 1) < 1e-9)
    }

    // MARK: Curved sides

    /// The smaller half of a cylinder's top, cut by a line 0.3 off its middle.
    static func halfTop() throws -> (ModelerBody, Int) {
        var b = ModelerBody()
        try b.run([.draw(.circle(center: .zero, radius: 0.8), on: nil), .pushPull(.last, by: 1.5, newFace: false)])
        let top = try face(b, Vec3(0, 1, 0)), x = (0.8 * 0.8 - 0.3 * 0.3).squareRoot()
        let pieces = try b.drawLine([Vec3(-x, 1.5, -0.3), Vec3(x, 1.5, -0.3)], on: top)
        return (b, try #require(pieces.min { b.area(of: $0) < b.area(of: $1) }))
    }

    @Test("A flat face with an arc and a straight side insets along both, sharp or round, and pushes in")
    func halfACylindersTop() throws {
        for round in [false, true] {
            var (b, half) = try Self.halfTop()
            let ring = try #require(b.outline(of: half, detail: .standard))
            try b.run([.offset(.id(half), by: -0.1, round: round)])
            let inset = try #require(b.faces.keys.max())
            let radii = b.faces[inset]?.loops[0].compactMap { c -> Double? in
                if case .arc(_, _, let r)? = b.edges[c.edge]?.curve { return r } else { return nil }
            } ?? []
            #expect(radii.contains { abs($0 - 0.7) < 1e-9 })
            #expect(b.faces[inset]?.loops[0].count == (round ? 4 : 2))
            for g in Self.gaps(b.outline(of: inset, detail: .standard) ?? [], to: ring) { #expect(g > 0.0985) }
            #expect(b.check().isEmpty)
            let whole = b.volume()
            try b.run([.pushPull(.id(inset), by: -0.2, newFace: false)])
            #expect(b.check().isEmpty && b.volume() < whole - 0.01)
        }
    }

    @Test("An inset with round corners insets again, its corners about the same middles")
    func insetOfARoundInset() throws {
        var b = try Self.box(2, 2, 1)
        let front = try Self.front(b)
        try b.run([.offset(.id(front), by: -0.4, round: true), .offset(.last, by: -0.1, round: false)])
        let inset = try #require(b.faces.keys.max())
        let radii = b.faces[inset]?.loops[0].compactMap { c -> Double? in
            if case .arc(_, _, let r)? = b.edges[c.edge]?.curve { return r } else { return nil }
        } ?? []
        #expect(radii.count == 4 && radii.allSatisfy { abs($0 - 0.3) < 1e-9 })
        #expect(b.check().isEmpty)
        // Outward again, onto the ring round it.
        try b.run([.offset(.id(inset), by: 0.05, round: false)])
        #expect(b.check().isEmpty)
    }

    @Test("Offset outward round a half circle runs its sides on to where they meet, or rounds the corners")
    func outwardRoundAHalfCircle() throws {
        for round in [false, true] {
            var b = ModelerBody()
            let disc = try b.draw(.circle(centre: .zero, radius: 1), on: .plane(.ground))
            let half = try #require(try b.drawLine([Vec3(-1, 0, 0), Vec3(1, 0, 0)], on: disc).first)
            let outline = try #require(b.offsetOutline(half, by: 0.2, round: round))
            let ring = try #require(b.outline(of: half, detail: .standard))
            for g in Self.gaps(outline, to: ring) { #expect(g > 0.199 && g < 0.2 * 1.6, "\(g)") }
        }
    }

    @Test("So far in that nothing is left says so, never that a flat face is round")
    func collapseSaysSo() throws {
        var (b, half) = try Self.halfTop()
        let before = b
        do {
            try b.run([.offset(.id(half), by: -0.4, round: false)])
            Issue.record("landed")
        } catch let f as ModelerStepFailure {
            #expect(f.reason == .tooFewCorners && !f.words.contains("is round"), "\(f.words)")
        }
        #expect(b == before)
    }

    @Test("A bent path from the edge seen, one line at a time, closes where it lands on the edge seen again")
    func linesOneAtATime() throws {
        var (b, front, _) = try Self.rounded()
        let run = [Vec3(1, 1.8, 1), Vec3(1, 1, 1), Vec3(2, 1, 1), Vec3(2, 1.8, 1)]
        for (a, z) in zip(run, run.dropFirst()) { try b.run([.line(.id(front), points: [a, z])]) }
        #expect(b.wires.isEmpty)
        let made = try #require(b.faces.keys.sorted().first { id in
            let ring = (try? Self.drawn(b, id)) ?? []
            return ring.count == 4 && run.allSatisfy { p in ring.contains { ($0 - p).length < 1e-6 } }
        })
        try Self.expectDrawn(b, made, run, "bent path")
    }

    @Test("A line from a corner seen where two rounds meet divides the face there")
    func lineFromACornerOfTwoRounds() throws {
        var b = try Self.box(3, 2, 1)
        let front = try Self.front(b)
        try b.run([.soften(.ids(Array(try Self.frontEdges(b, 3, 2, 1).prefix(2))), ModelerSoftening(.round, size: 0.2))])
        let count = b.faces.count
        try b.run([.line(.id(front), points: [Vec3(2.8, 1.8, 1), Vec3(1, 0, 1)])])
        #expect(b.faces.count == count + 1)
        Self.sound(b, "from the corner")
    }

    @Test("An inside corner's round is followed on a bigger arc about the same middle")
    func insideCornerRound() throws {
        var b = ModelerBody()
        let l = [Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 0, -1), Vec3(1, 0, -1), Vec3(1, 0, -2), Vec3(0, 0, -2)]
        try b.run([.draw(.polygon(l), on: nil), .pushPull(.last, by: 1, newFace: false)])
        let top = try Self.face(b, Vec3(0, 1, 0))
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1, 0.5, -1))]), ModelerSoftening(.round, size: 0.2))])
        let ring = try Self.drawn(b, top)
        let id = try b.offset(top, by: -0.1)
        let radii = b.faces[id]?.loops[0].compactMap { c -> Double? in
            if case .arc(_, _, let r)? = b.edges[c.edge]?.curve { return r } else { return nil }
        } ?? []
        #expect(radii.count == 1 && abs((radii.first ?? 0) - 0.3) < 1e-9, "\(radii)")
        for g in Self.gaps(Self.along(b.outline(of: id, detail: .standard) ?? []), to: ring) { #expect(abs(g - 0.1) < 1e-3, "\(g)") }
        try b.run([.pushPull(.id(id), by: -0.2, newFace: false)])
        Self.sound(b, "inside corner")
    }

    @Test("Beside a round whose radius changes, the copy keeps its distance all along the curve")
    func besideAChangingRound() throws {
        var b = try Self.box(3, 2, 1)
        let front = try Self.front(b)
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1.5, 2, 1))]), ModelerSoftening(.round, size: 0.3, radii: [.init(at: 0, radius: 0.1), .init(at: 1, radius: 0.3)]))])
        let ring = try Self.drawn(b, front)
        try b.run([.offset(.id(front), by: -0.2, round: false)])
        let inset = try #require(b.faces.keys.max())
        for g in Self.gaps(Self.along(b.outline(of: inset, detail: .standard) ?? []), to: ring) { #expect(abs(g - 0.2) < 1e-4, "\(g)") }
        Self.sound(b, "changing round")
    }

    @Test("A line that reaches the edge seen so near a corner that running on passes the corner still divides the face")
    func lineNearACorner() throws {
        var b = try Self.box(3, 2, 1)
        let front = try Self.front(b)
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1.5, 2, 1))]), ModelerSoftening(.round, size: 0.3))])
        let count = b.faces.count
        // Running on from here meets the right side before the top.
        try b.run([.line(.id(front), points: [Vec3(1, 0, 1), Vec3(2.95, 1.7, 1)])])
        #expect(b.faces.count == count + 1)
        #expect(b.wires.isEmpty)
        Self.sound(b, "near a corner")
    }

    @Test("A triangle drawn out into the air from the edge seen grows the face from its sharp edge")
    func triangleOutFromTheEdgeSeen() throws {
        var b = try Self.box(3, 2, 1)
        let front = try Self.front(b)
        try b.run([.soften(.ids([try Self.edge(b, Vec3(1.5, 2, 1))]), ModelerSoftening(.round, size: 0.3))])
        try b.run([.line(.id(front), points: [Vec3(1, 1.7, 1), Vec3(1.5, 2.6, 1), Vec3(2, 1.7, 1)])])
        #expect(b.wires.isEmpty)
        #expect(!b.edges.values.contains { [$0.start, $0.end].contains { (b.position($0) - Vec3(1, 1.7, 1)).length < 1e-6 } })
        Self.sound(b, "triangle out")
    }

    @Test("Between rounds whose radius changes, a copy with round corners lands too, never nearer than asked")
    func roundCornersBetweenChangingRounds() throws {
        for shape in [Array(0..<4), [0, 1]] {
            var b = try Self.box(3, 2, 1)
            let front = try Self.front(b)
            let edges = try Self.frontEdges(b, 3, 2, 1)
            try b.run([.soften(.ids(shape.map { edges[$0] }), ModelerSoftening(.round, size: 0.3, radii: [.init(at: 0, radius: 0.15), .init(at: 0.5, radius: 0.3), .init(at: 1, radius: 0.15)]))])
            let ring = try Self.drawn(b, front)
            try b.run([.offset(.id(front), by: -0.2, round: true)])
            let inset = try #require(b.faces.keys.max())
            let gaps = Self.gaps(Self.along(b.outline(of: inset, detail: .standard) ?? []), to: ring)
            #expect(abs((gaps.min() ?? 0) - 0.2) < 1e-4)
            // Furthest in the corners, a little sharper than square since the
            // curves lean in: a square one's is 0.283.
            #expect((gaps.max() ?? 1) < 0.2 * 1.45)
            try b.run([.pushPull(.id(inset), by: -0.1, newFace: false)])
            Self.sound(b, "round corners between changing rounds")
        }
    }
}
