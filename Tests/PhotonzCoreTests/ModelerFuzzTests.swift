import Foundation
import Testing
@testable import PhotonzCore

/// The modeler's robustness bar: ten thousand random draws, splits and
/// push-pulls, and after every one the body is sound. A face never fails to
/// form from a closed flat loop, nothing is ever inside out, no push-pull
/// leaves an open or tangled solid, and every push-pull changes the volume by
/// exactly the face's area times the distance.
struct ModelerFuzzTests {

    struct Seeded {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
        mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(1, n))) }
    }

    struct Tally: CustomStringConvertible {
        var steps = 0
        var groundShapes = 0, insideShapes = 0, splits = 0, pushPulls = 0
        var crossingShapes = 0, lines = 0, erased = 0, refusedOpen = 0, refusedNothing = 0
        var facesThatFailed = 0
        var insideOut = 0
        var brokenSolids = 0
        var volumeMisses = 0
        var refusedBlocked = 0, refusedOutside = 0, refusedWouldBreak = 0, refusedWouldCut = 0
        var problems: [String] = []
        var replays: [[String]] = []
        var clock: [String: Double] = [:]
        var description: String {
            "steps \(steps): ground shapes \(groundShapes), shapes inside faces \(insideShapes), splits \(splits), push-pulls \(pushPulls); "
                + "shapes across edges \(crossingShapes), lines past edges \(lines), erased \(erased); "
                + "faces that failed to form \(facesThatFailed), inside out \(insideOut), broken solids \(brokenSolids), volume misses \(volumeMisses); "
                + "refused: blocked \(refusedBlocked), erase would open \(refusedOpen), divided nothing \(refusedNothing), would cut a line beside it \(refusedWouldCut), line outside face \(refusedOutside), would break \(refusedWouldBreak)"
        }
    }

    /// A point well inside a flat face and how far it is from the face's edges.
    static func roomInside(_ body: ModelerBody, _ fid: Int, _ rng: inout Seeded) -> (Vec3, Double, ModelerPlane)? {
        guard let f = body.faces[fid], case .plane(let plane) = f.surface else { return nil }
        let tris = body.triangles(detail: .coarse).filter { $0.face == fid }
        guard !tris.isEmpty else { return nil }
        let areas = tris.map { ($0.b - $0.a).cross($0.c - $0.a).length / 2 }
        var pick = rng.unit() * areas.reduce(0, +)
        var t = tris[0]
        for (i, a) in areas.enumerated() {
            pick -= a
            if pick <= 0 {
                t = tris[i]
                break
            }
        }
        var r1 = rng.unit(), r2 = rng.unit()
        if r1 + r2 > 1 { (r1, r2) = (1 - r1, 1 - r2) }
        let p = t.a + (t.b - t.a) * r1 + (t.c - t.a) * r2
        let q = plane.local(p)
        var room = Double.infinity
        for loop in f.loops {
            let poly = body.polygon(of: loop, detail: .coarse).map(plane.local)
            for i in poly.indices {
                let a = poly[i], b = poly[(i + 1) % poly.count]
                room = min(room, Self.distance(q, a, b))
            }
        }
        return (p, room - 0.02, plane)
    }

    static func distance(_ q: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let dx = b.0 - a.0, dy = b.1 - a.1
        let len2 = dx * dx + dy * dy
        let t = len2 > 0 ? max(0, min(1, ((q.0 - a.0) * dx + (q.1 - a.1) * dy) / len2)) : 0
        let px = a.0 + dx * t - q.0, py = a.1 + dy * t - q.1
        return (px * px + py * py).squareRoot()
    }

    static func shape(around p: Vec3, room: Double, on plane: ModelerPlane, _ rng: inout Seeded) -> ModelerOutline {
        if rng.int(3) == 0 {
            return .circle(centre: p, radius: room * rng.range(0.3, 0.8))
        }
        let angle = rng.range(0, .pi)
        let w = room * rng.range(0.2, 0.55), h = room * rng.range(0.2, 0.55)
        let a = plane.u * cos(angle) + plane.v * sin(angle)
        let b = plane.normal.cross(a)
        return .polygon([p - a * w - b * h, p + a * w - b * h, p + a * w + b * h, p - a * w + b * h])
    }

    /// Whether two volumes agree. Measured coarsely first; when a round edge
    /// is involved the coarse polygons standing in for circles change as arcs
    /// are split, so a miss there is measured again finely before it counts.
    static func sameVolume(_ a: ModelerBody, _ b: ModelerBody, plus expected: (ModelerDetail) -> Double = { _ in 0 }) -> Bool {
        let coarseA = a.volume(detail: .coarse), coarseB = b.volume(detail: .coarse)
        if abs(coarseB - coarseA - expected(.coarse)) <= 1e-6 * max(1, abs(coarseA)) { return true }
        // A degree a segment. Polygons standing in for arcs that were split
        // still stray from the true solid by about 2e-5 of what moved (seen:
        // 1.06e-4 on a 6.46 pull of a cap split in three); a real miss (a
        // piece of face lost or doubled) is percent-sized.
        let fine = ModelerDetail(chord: 0, maxAngle: .pi / 180)
        let fineA = a.volume(detail: fine), fineB = b.volume(detail: fine)
        let want = expected(fine)
        return abs(fineB - fineA - want) <= 1e-4 * max(1, abs(want)) + 2e-5 * max(1, abs(fineA))
    }

    static func run(steps: Int, seed: UInt64) -> Tally {
        var rng = Seeded(state: seed)
        var tally = Tally()
        var body = ModelerBody()
        var slot = 0
        var ops: [String] = []
        for step in 0..<steps {
            if step % 40 == 0 {
                body = ModelerBody()
                slot = 0
                ops = []
            }
            let wouldBreakBefore = tally.refusedWouldBreak, missesBefore = tally.volumeMisses
            defer {
                if (tally.refusedWouldBreak > wouldBreakBefore || tally.volumeMisses > missesBefore), tally.replays.count < 4 {
                    tally.replays.append(ops)
                }
            }
            tally.steps += 1
            let flat = body.faces.filter { if case .plane = $0.value.surface { return true } else { return false } }.keys.sorted()
            let roll = flat.isEmpty ? 0 : rng.int(13)
            let t0 = Date()
            defer { tally.clock["op\(roll < 2 ? 0 : roll < 5 ? 2 : roll == 5 ? 5 : roll < 10 ? 9 : roll)", default: 0] += Date().timeIntervalSince(t0) }
            switch roll {
            case 0, 1:
                // A shape on the ground, in a spot of its own.
                guard slot < 100 else { continue }
                let x = Double(slot % 10) * 5, z = Double(slot / 10) * 5
                slot += 1
                let outline: ModelerOutline
                if rng.int(3) == 0 {
                    outline = .circle(centre: Vec3(x + 2, 0, z + 2), radius: rng.range(0.3, 1.5))
                } else {
                    let w = rng.range(0.3, 3), d = rng.range(0.3, 3)
                    outline = .polygon([Vec3(x, 0, z), Vec3(x + w, 0, z), Vec3(x + w, 0, z + d), Vec3(x, 0, z + d)])
                }
                do {
                    let id = try body.draw(outline, on: .plane(.ground))
                    ops.append("ground \(outline) -> \(id)")
                    tally.groundShapes += 1
                } catch {
                    tally.facesThatFailed += 1
                    tally.problems.append("ground shape failed: \(error)")
                }
            case 2, 3, 4:
                // A shape inside a face, with room to spare.
                let fid = flat[rng.int(flat.count)]
                guard let (p, room, plane) = roomInside(body, fid, &rng), room > 0.08 else { continue }
                let outline = shape(around: p, room: room, on: plane, &rng)
                do {
                    let id = try body.draw(outline, on: .face(fid))
                    ops.append("inside \(fid) \(outline) -> \(id)")
                    tally.insideShapes += 1
                } catch {
                    tally.facesThatFailed += 1
                    tally.problems.append("shape inside face \(fid) failed: \(error)")
                }
            case 5:
                // A line across a face between two of its straight sides.
                let fid = flat[rng.int(flat.count)]
                guard let loop = body.faces[fid]?.loops.first else { continue }
                let straight = loop.filter { if case .line = body.edges[$0.edge]?.curve { return true } else { return false } }
                guard straight.count >= 2 else { continue }
                let i = rng.int(straight.count)
                var j = rng.int(straight.count - 1)
                if j >= i { j += 1 }
                func pointOn(_ c: ModelerBody.Coedge, _ t: Double) -> Vec3 {
                    let a = body.position(body.start(of: c)), b = body.position(body.end(of: c))
                    return a + (b - a) * t
                }
                let pa = pointOn(straight[i], rng.range(0.2, 0.8)), pb = pointOn(straight[j], rng.range(0.2, 0.8))
                ops.append("split \(fid) \(pa) \(pb)")
                do {
                    try body.split(fid, from: pa, to: pb)
                    tally.splits += 1
                } catch ModelerError.outsideFace {
                    tally.refusedOutside += 1
                } catch ModelerError.wouldBreak(let why) {
                    tally.refusedWouldBreak += 1
                    tally.problems.append("split would break: \(why)")
                } catch {
                    tally.problems.append("split: \(error)")
                }
            case 10:
                // A shape across one of a face's edges: centred on a point of
                // its outline, so part of it runs off the face.
                let fid = flat[rng.int(flat.count)]
                guard let f = body.faces[fid], case .plane(let plane) = f.surface, let loop = f.loops.first, !loop.isEmpty else { continue }
                let c = loop[rng.int(loop.count)]
                let s = body.samples(of: c, detail: .coarse)
                guard s.count >= 2 else { continue }
                let p = s[0] + (s[1] - s[0]) * rng.range(0.2, 0.8)
                let size = ModelerBody.size(of: body.polygon(of: loop, detail: .coarse))
                let outline = shape(around: p, room: size * rng.range(0.1, 0.4), on: plane, &rng)
                let saved = body
                ops.append("across \(fid) \(outline)")
                do {
                    try body.draw(outline, on: .face(fid))
                    tally.crossingShapes += 1
                    if !Self.sameVolume(saved, body) {
                        tally.volumeMisses += 1
                        tally.problems.append("a shape across face \(fid) changed the volume")
                    }
                } catch ModelerError.outsideFace {
                    tally.refusedNothing += 1
                } catch {
                    tally.facesThatFailed += 1
                    tally.problems.append("shape across face \(fid) failed: \(error)")
                }
            case 11:
                // A line across a face from somewhere off it to somewhere off it.
                let fid = flat[rng.int(flat.count)]
                guard let (p, _, plane) = roomInside(body, fid, &rng), let loop = body.faces[fid]?.loops.first else { continue }
                let size = ModelerBody.size(of: body.polygon(of: loop, detail: .coarse))
                let angle = rng.range(0, .pi)
                let dir = plane.u * cos(angle) + plane.v * sin(angle)
                var pts = [p - dir * size * 1.5, p + dir * size * 1.5]
                if rng.int(3) == 0 {
                    // Bent once, inside the face.
                    let bend = plane.normal.cross(dir)
                    pts = [p - dir * size * 1.5, p, p + bend * size * 1.5]
                }
                let saved = body
                ops.append("line \(fid) \(pts)")
                do {
                    try body.drawLine(pts, on: fid)
                    tally.lines += 1
                    if !Self.sameVolume(saved, body) {
                        tally.volumeMisses += 1
                        tally.problems.append("a line across face \(fid) changed the volume")
                    }
                } catch ModelerError.outsideFace {
                    tally.refusedNothing += 1
                } catch ModelerError.wouldBreak(let why) {
                    tally.refusedWouldBreak += 1
                    tally.problems.append("line would break: \(why)")
                } catch {
                    tally.problems.append("line: \(error)")
                }
            case 12:
                // Erase an edge.
                let ids = body.edges.keys.sorted()
                guard !ids.isEmpty else { continue }
                let e = ids[rng.int(ids.count)]
                let saved = body
                ops.append("erase \(e)")
                do {
                    try body.erase(edge: e)
                    tally.erased += 1
                    if !Self.sameVolume(saved, body) {
                        tally.volumeMisses += 1
                        tally.problems.append("erasing edge \(e) changed the volume")
                    }
                } catch ModelerError.wouldOpen, ModelerError.notAFlatFace {
                    // An edge where faces meet at an angle, or the seam of a
                    // round face: refused, the solid kept closed.
                    tally.refusedOpen += 1
                } catch ModelerError.wouldBreak(let why) {
                    tally.refusedWouldBreak += 1
                    tally.problems.append("erase would break: \(why)")
                } catch {
                    tally.problems.append("erase: \(error)")
                }
            default:
                let fid = flat[rng.int(flat.count)]
                let d = rng.range(0.1, 2) * (rng.int(2) == 0 ? -1 : 1)
                let before = body.volume(detail: .coarse)
                let area = body.area(of: fid, detail: .coarse)
                let lamina = body.standsAlone(fid)
                let saved = body
                ops.append("push \(fid) \(d)")
                do {
                    try body.pushPull(fid, by: d)
                    tally.pushPulls += 1
                    let after = body.volume(detail: .coarse)
                    let expected = lamina ? area * abs(d) : area * d
                    let moved: (ModelerDetail) -> Double = { detail in
                        let a = saved.area(of: fid, detail: detail)
                        return lamina ? a * abs(d) : a * d
                    }
                    if !Self.sameVolume(saved, body, plus: moved) {
                        tally.volumeMisses += 1
                        let fine = ModelerDetail(chord: 0, maxAngle: .pi / 180)
                        tally.problems.append("push-pull of face \(fid) by \(d): volume moved \(after - before), expected \(expected); finely \(body.volume(detail: fine) - saved.volume(detail: fine)) against \(moved(fine))")
                        if tally.volumeMisses <= 3, ProcessInfo.processInfo.environment["MODELER_FUZZ_DEBUG"] != nil {
                            print("[modeler-debug] VOLUME push \(fid) by \(d) lamina \(lamina) area \(area):\n" + body.debugDescription(around: fid))
                        }
                    }
                } catch ModelerError.blocked {
                    tally.refusedBlocked += 1
                } catch ModelerError.wouldCut {
                    tally.refusedWouldCut += 1
                } catch ModelerError.wouldBreak(let why) {
                    tally.refusedWouldBreak += 1
                    tally.problems.append("push-pull would break: \(why)")
                    if tally.refusedWouldBreak <= 3, ProcessInfo.processInfo.environment["MODELER_FUZZ_DEBUG"] != nil {
                        var copy = body
                        print("[modeler-debug] BEFORE push \(fid) by \(d):\n" + copy.debugDescription(around: fid))
                        _ = try? copy.pushPullUnchecked(fid, by: d, newFace: false)
                        print("[modeler-debug] AFTER (\(why)):\n" + copy.debugDescription(around: fid))
                    }
                } catch {
                    tally.problems.append("push-pull: \(error)")
                }
            }
            let tc = Date()
            let finalProblems = body.check()
            tally.clock["check", default: 0] += Date().timeIntervalSince(tc)
            for problem in finalProblems {
                if problem.contains("inside out") { tally.insideOut += 1 } else { tally.brokenSolids += 1 }
                tally.problems.append("after step \(step): \(problem)")
            }
        }
        return tally
    }

    /// Ten thousand steps in eight slices of 1,250, each from its own seed,
    /// so the slices run side by side.
    @Test("Ten thousand random draws, shapes and lines across edges, erases and push-pulls leave every solid sound", arguments: 0..<8)
    func tenThousandStepsStaySound(slice: Int) {
        let tally = Self.run(steps: 1_250, seed: 20_261_213 &+ UInt64(slice) &* 7_919)
        print("[modeler-fuzz] slice \(slice): \(tally)")
        print("[modeler-fuzz] slice \(slice) clock \(tally.clock)")
        for p in tally.problems.prefix(20) { print("[modeler-fuzz] \(p)") }
        for r in tally.replays { print("[modeler-fuzz] replay:\n  " + r.joined(separator: "\n  ")) }
        #expect(tally.facesThatFailed == 0)
        #expect(tally.insideOut == 0)
        #expect(tally.brokenSolids == 0)
        #expect(tally.volumeMisses == 0)
        #expect(tally.refusedWouldBreak == 0)
        // How many draws land is not the same from run to run (the kernel's
        // sets and tables iterate in a different order each process, and a
        // fuzz step taken differently changes every one after it): slice 0
        // read 199 on GitHub's runner on 2026-12-15 and 216 to 236 here. The
        // floor says push-pull was exercised, not how often.
        #expect(tally.pushPulls > 150)
        #expect(tally.insideShapes > 80)
        #expect(tally.crossingShapes > 30)
        #expect(tally.lines > 30)
        #expect(tally.erased > 20)
    }
}
