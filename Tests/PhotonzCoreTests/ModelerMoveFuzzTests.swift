import Foundation
@testable import PhotonzCore
import Testing

/// Move, Rotate and Scale's robustness bar: ten thousand random moves, turns,
/// resizes and copies of random picks (a face, an edge, a corner, a face with
/// its edges, a whole solid) on boxes, cylinders and walls with windows cut
/// in, and after every one the body is sound: nothing inside out, no solid
/// left open, and a refused move leaves the body exactly as it was. A whole
/// solid moved or turned keeps its volume; scaled, its volume grows by the
/// factors multiplied.
struct ModelerMoveFuzzTests {

    typealias Seeded = ModelerFuzzTests.Seeded

    struct Tally: CustomStringConvertible {
        var steps = 0, moved = 0, copied = 0, refused = 0
        var insideOut = 0, open = 0, broken = 0, changedWhenRefused = 0, volumeMisses = 0
        var problems: [String] = []
        var description: String {
            "steps \(steps): moved \(moved), copied \(copied), refused \(refused); inside out \(insideOut), open \(open), broken \(broken), changed when refused \(changedWhenRefused), volume misses \(volumeMisses)"
        }
    }

    /// A few solids to work on, each in a spot of its own: boxes, a
    /// cylinder, a wall with a window cut in, a box with a recess.
    static func scene(_ rng: inout Seeded) -> ModelerBody {
        var body = ModelerBody()
        for slot in 0..<4 {
            let x = Double(slot) * 6
            var trial = body
            do {
                switch rng.int(4) {
                case 0:
                    try trial.run([.draw(.circle(center: Vec3(x, 0, 0), radius: rng.range(0.3, 1.2)), on: nil),
                                   .pushPull(.last, by: rng.range(0.3, 2), newFace: false)])
                case 1:
                    let w = rng.range(2, 4), h = rng.range(1.5, 3)
                    try trial.run([.draw(.rectangle(center: Vec3(x, 0, 0), width: w, height: 0.3), on: nil),
                                   .pushPull(.last, by: h, newFace: false)])
                    let front = trial.faces.keys.sorted().first { fid in
                        guard case .plane(let p)? = trial.faces[fid]?.surface else { return false }
                        return p.normal.z > 0.99
                    }
                    if let front {
                        try trial.draw(.polygon([Vec3(x - 0.4, 0.5, 0.15), Vec3(x + 0.2, 0.5, 0.15),
                                                 Vec3(x + 0.2, 1.2, 0.15), Vec3(x - 0.4, 1.2, 0.15)]), on: .face(front))
                    }
                case 2:
                    try trial.run([.draw(.rectangle(center: Vec3(x, 0, 0), width: rng.range(1, 3), height: rng.range(1, 3)), on: nil),
                                   .pushPull(.last, by: rng.range(1, 2), newFace: false)])
                    let top = trial.faces.keys.sorted().first { fid in
                        guard case .plane(let p)? = trial.faces[fid]?.surface else { return false }
                        return p.normal.y > 0.99 && p.origin.y > 0.5
                    }
                    if let top {
                        try trial.run([.offset(.id(top), by: -0.25, round: false), .pushPull(.last, by: -0.3, newFace: false)])
                    }
                default:
                    try trial.run([.draw(.rectangle(center: Vec3(x, 0, 0), width: rng.range(0.5, 3), height: rng.range(0.5, 3)), on: nil),
                                   .pushPull(.last, by: rng.range(0.3, 2), newFace: false)])
                }
                body = trial
            } catch {
                continue
            }
        }
        return body
    }

    static func randomPick(_ body: ModelerBody, _ rng: inout Seeded) -> (picks: [ModelerPick], whole: Bool)? {
        let faces = body.faces.keys.sorted(), edges = body.edges.keys.sorted(), corners = body.vertices.keys.sorted()
        guard !faces.isEmpty else { return nil }
        switch rng.int(5) {
        case 0:
            return ([.face(faces[rng.int(faces.count)])], false)
        case 1:
            return ([.edge(edges[rng.int(edges.count)])], false)
        case 2:
            return ([.vertex(corners[rng.int(corners.count)])], false)
        case 3:
            let f = faces[rng.int(faces.count)]
            return ([.face(f)] + ModelerPickFacts.edges(of: f, in: body).sorted().map { .edge($0) }, false)
        default:
            let all = ModelerPicking.connected(to: .face(faces[rng.int(faces.count)]), in: body)
            return (all.faces.map { .face($0) } + all.edges.map { .edge($0) }, true)
        }
    }

    static func randomMotion(around centre: Vec3, _ rng: inout Seeded) -> ModelerMotion {
        let axes = [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)]
        switch rng.int(3) {
        case 0:
            if rng.int(2) == 0 { return .move(axes[rng.int(3)] * rng.range(-1.5, 1.5)) }
            return .move(Vec3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)))
        case 1:
            let axis = rng.int(3) == 0 ? Vec3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)) : axes[rng.int(3)]
            return .rotate(centre: centre, axis: axis.length > 1e-3 ? axis : Vec3(0, 1, 0),
                           degrees: rng.int(2) == 0 ? Double(rng.int(24) - 12) * 15 : rng.range(-180, 180))
        default:
            if rng.int(2) == 0 {
                let k = rng.range(0.3, 2.5)
                return .scale(centre: centre, factors: Vec3(k, k, k))
            }
            return .scale(centre: centre, factors: Vec3(rng.range(0.3, 2.5), rng.range(0.3, 2.5), rng.range(0.3, 2.5)))
        }
    }

    static func run(steps: Int, seed: UInt64) -> Tally {
        var rng = Seeded(state: seed)
        var tally = Tally()
        var body = ModelerBody()
        for step in 0..<steps {
            if step % 25 == 0 { body = Self.scene(&rng) }
            guard let (picks, whole) = Self.randomPick(body, &rng) else { continue }
            tally.steps += 1
            let points = ModelerPicking.points(of: picks, in: body)
            let centre = points.reduce(Vec3.zero, +) / Double(max(1, points.count))
            let motion = Self.randomMotion(around: centre, &rng)
            let saved = body
            let copying = rng.int(4) == 0
            do {
                if copying {
                    let shares: [Double] = rng.int(2) == 0 ? [1, 2, 3] : [0.5, 1]
                    try body.copy(picks, motion, shares: shares)
                    tally.copied += 1
                } else {
                    try body.transform(picks, motion)
                    tally.moved += 1
                    if whole {
                        // A whole solid keeps its volume, scaled by the factors.
                        var k = 1.0
                        if case .scale(_, let f) = motion { k = f.x * f.y * f.z }
                        // Round faces are cut coarsely by size, so a miss
                        // there is measured again finely before it counts.
                        func miss(_ detail: ModelerDetail) -> (Double, Double, Bool) {
                            let before = saved.volume(detail: detail), after = body.volume(detail: detail)
                            let want = before + Self.componentVolume(of: picks, in: saved, detail: detail) * (k - 1)
                            return (after, want, abs(after - want) > 1e-4 * max(1, abs(want)))
                        }
                        var (after, want, missed) = miss(.coarse)
                        if missed { (after, want, missed) = miss(ModelerDetail(chord: 0, maxAngle: .pi / 360)) }
                        if missed {
                            tally.volumeMisses += 1
                            tally.problems.append("whole \(motion): volume \(after), expected \(want)")
                        }
                    }
                }
            } catch {
                tally.refused += 1
                if body != saved {
                    tally.changedWhenRefused += 1
                    tally.problems.append("refused \(motion) but changed the body")
                }
            }
            for problem in body.check() {
                if problem.contains("inside out") {
                    tally.insideOut += 1
                } else {
                    tally.broken += 1
                }
                tally.problems.append("after step \(step) (\(motion), copy \(copying)): \(problem)")
            }
            // Every solid that was closed is still closed.
            let closedBefore = saved.components().filter(\.closed).count
            let closedAfter = body.components().filter(\.closed).count
            if closedAfter < closedBefore {
                tally.open += 1
                tally.problems.append("after step \(step): \(closedBefore - closedAfter) solid(s) opened")
            }
        }
        return tally
    }

    /// The volume of the closed solid the picks are part of.
    static func componentVolume(of picks: [ModelerPick], in body: ModelerBody, detail: ModelerDetail) -> Double {
        let faces = Set(picks.compactMap { if case .face(let id) = $0 { id } else { nil } })
        var v = 0.0
        for comp in body.components() where comp.closed && !Set(comp.faces).isDisjoint(with: faces) {
            for fid in comp.faces {
                guard let f = body.faces[fid] else { continue }
                for t in body.faceTriangles(fid, f, detail: detail) { v += t.0.dot(t.1.cross(t.2)) / 6 }
            }
        }
        return v
    }

    /// Ten thousand moves in eight slices of 1,250, each from its own seed.
    @Test("Ten thousand random moves, turns, resizes and copies leave every solid sound", arguments: 0..<8)
    func tenThousandMovesStaySound(slice: Int) {
        let tally = Self.run(steps: 1_250, seed: 20_261_214 &+ UInt64(slice) &* 7_919)
        print("[modeler-move-fuzz] slice \(slice): \(tally)")
        for p in tally.problems.prefix(12) { print("[modeler-move-fuzz] \(p)") }
        #expect(tally.insideOut == 0)
        #expect(tally.broken == 0)
        #expect(tally.open == 0)
        #expect(tally.changedWhenRefused == 0)
        #expect(tally.volumeMisses == 0)
        #expect(tally.moved > 300)
        #expect(tally.copied > 80)
    }
}
