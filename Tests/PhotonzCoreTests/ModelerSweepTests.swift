import Foundation
import Testing
@testable import PhotonzCore

/// Follow Path: a profile with real curves swept along a path with real
/// curves. The fixed test set from the task (a crown moulding round a room's
/// outside and inside, along an S, round a bend tighter than itself, a closed
/// loop, a spiral handrail level and banked, a path crossing over itself, a
/// path with a zero-length stretch and stretches in line, a pipe), each one
/// watertight with nothing inside out and no slivers, plus the measured bars:
/// no twist on a helix, the square cut of a run is the drawn profile, folds
/// trimmed.
struct ModelerSweepTests {

    // MARK: Profiles and paths

    /// A crown moulding 12 cm deep and 15 cm tall, hung from its top back
    /// corner (the origin): flat against the wall, a bevel, a cove, a chamfer,
    /// a flat. `side` 1 puts it to the right of the path, -1 to the left.
    static func moulding(side: Double = 1) -> ModelerProfile {
        func p(_ x: Double, _ y: Double) -> ModelerXY { ModelerXY(x * side, y) }
        return ModelerProfile(outline: ModelerProfileLoop(start: p(0, 0), segments: [
            .line(to: p(0, -0.15)),
            .line(to: p(0.02, -0.15)),
            .line(to: p(0.035, -0.13)),                                     // bevel
            .curve(p(0.035, -0.07), p(0.05, -0.035), to: p(0.09, -0.03)),   // cove
            .line(to: p(0.11, -0.01)),                                      // chamfer
            .line(to: p(0.12, -0.01)),
            .line(to: p(0.12, 0)),
        ]))
    }

    static func pipe(outer: Double = 0.05, inner: Double = 0.04) -> ModelerProfile {
        ModelerProfile(outline: .circle(centre: ModelerXY(0, 0), radius: outer),
                       holes: [.circle(centre: ModelerXY(0, 0), radius: inner)])
    }

    /// A handrail: a rounded top on a narrower neck.
    static func handrail() -> ModelerProfile {
        ModelerProfile(outline: ModelerProfileLoop(start: ModelerXY(-0.01, -0.04), segments: [
            .line(to: ModelerXY(0.01, -0.04)),
            .line(to: ModelerXY(0.01, -0.01)),
            .curve(ModelerXY(0.035, -0.01), ModelerXY(0.035, 0.03), to: ModelerXY(0, 0.03)),
            .curve(ModelerXY(-0.035, 0.03), ModelerXY(-0.035, -0.01), to: ModelerXY(-0.01, -0.01)),
        ]))
    }

    /// A 4 m square room's ceiling line, walked anticlockwise seen from above
    /// so its inside is to the right of the path.
    static let room = ModelerSweepPath(start: Vec3(0, 2.4, 0), segments: [
        .line(to: Vec3(4, 2.4, 0)), .line(to: Vec3(4, 2.4, 4)), .line(to: Vec3(0, 2.4, 4)),
    ], closed: true)

    static let sCurve = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
        .line(to: Vec3(0.5, 0, 0)),
        .curve(Vec3(2, 0, 0), Vec3(0.5, 0, 2), to: Vec3(2, 0, 2)),
        .line(to: Vec3(2.5, 0, 2)),
    ])

    static func sound(_ m: ModelerSweepMesh) -> ModelerMeshSoundness {
        let size = ModelerSweep.extent(m.positions)
        return ModelerMeshSoundness(triangles: m.corners, size: size)
    }

    /// Every case of the set: watertight, nothing inside out, no slivers.
    static func expectClean(_ m: ModelerSweepMesh, _ what: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let s = sound(m)
        #expect(s.openEdges == 0, "\(what): \(s.openEdges) open edges", sourceLocation: sourceLocation)
        #expect(s.tangledEdges == 0, "\(what): \(s.tangledEdges) tangled edges", sourceLocation: sourceLocation)
        #expect(s.slivers == 0, "\(what): \(s.slivers) slivers", sourceLocation: sourceLocation)
        #expect(s.volume > 0, "\(what): volume \(s.volume)", sourceLocation: sourceLocation)
        let crossings = ModelerMeshSoundness.crossings(m.corners, size: ModelerSweep.extent(m.positions))
        #expect(crossings == 0, "\(what): \(crossings) pairs of triangles pass through each other", sourceLocation: sourceLocation)
        // No track runs backwards along the path (a fold left in).
        let S = m.runs.count, V = m.joints.count
        var backwards = 0
        for s in 0..<S {
            let size = ModelerSweep.extent(m.joints)
            for j in m.tracks[s].indices where (m.tracks[(s + 1) % V][j] - m.tracks[s][j]).dot(m.runs[s].d) < -1e-8 * size {
                backwards += 1
            }
        }
        #expect(backwards == 0, "\(what): \(backwards) track steps run backwards", sourceLocation: sourceLocation)
        // Shading: where two corners of the mesh are one point and not on a
        // sharp edge, their normals agree within 2 degrees.
        #expect(maxSmoothJump(m) <= 2, "\(what): normals jump \(maxSmoothJump(m)) degrees across a smooth seam",
                sourceLocation: sourceLocation)
    }

    /// The largest angle, in degrees, between the shading normals of two mesh
    /// corners at one point, where the surface is smooth: not on a sharp
    /// joint of the path, a corner of the profile, an end, or a trimmed edge.
    static func maxSmoothJump(_ m: ModelerSweepMesh) -> Double {
        let V = m.joints.count
        var crease = Set<Vec3>()
        for i in 0..<V {
            for j in m.tracks[i].indices {
                let end = !m.closed && (i == 0 || i == V - 1)
                let trimmed = (i + 1 < V && m.tracks[i + 1][j] == m.tracks[i][j]) || (i > 0 && m.tracks[i - 1][j] == m.tracks[i][j])
                if m.corner[i] || m.profileCorner[j] || end || trimmed { crease.insert(m.tracks[i][j]) }
            }
        }
        var byPoint: [Vec3: [Int]] = [:]
        for i in m.positions.indices where !crease.contains(m.positions[i]) { byPoint[m.positions[i], default: []].append(i) }
        var worst = 0.0
        for (_, ids) in byPoint where ids.count > 1 {
            for a in ids { for b in ids where b > a {
                worst = max(worst, ModelerCurveSampler.angle(m.normals[a], m.normals[b]) * 180 / .pi)
            } }
        }
        return worst
    }

    /// Profile area and the centroid, by the shoelace formula on its points.
    static func areaAndCentroid(_ loops: [[ModelerXY]]) -> (Double, ModelerXY) {
        var a = 0.0, cx = 0.0, cy = 0.0
        for loop in loops {
            for i in loop.indices {
                let p = loop[i], q = loop[(i + 1) % loop.count]
                let c = p.x * q.y - q.x * p.y
                a += c
                cx += (p.x + q.x) * c
                cy += (p.y + q.y) * c
            }
        }
        a /= 2
        return (a, ModelerXY(cx / (6 * a), cy / (6 * a)))
    }

    // MARK: The test set

    @Test("(a) A crown moulding round the outside of a room: four outer mitres, volume is area times the centroid's run")
    func mouldingRoundTheOutside() throws {
        let m = try ModelerSweep(profile: Self.moulding(side: -1), path: Self.room).mesh()
        Self.expectClean(m, "outside")
        #expect(m.trimmedAt.isEmpty)
        // Pappus for a mitred square: the centroid runs a square 2|cx| larger.
        let (area, c) = Self.areaAndCentroid(m.profile2D)
        let expected = abs(area) * 4 * (4 + 2 * abs(c.x))
        #expect(abs(Self.sound(m).volume - expected) / expected < 1e-6)
    }

    @Test("(b) The same round the inside: four inner mitres, nothing trimmed, volume is area times the centroid's run")
    func mouldingRoundTheInside() throws {
        let m = try ModelerSweep(profile: Self.moulding(side: 1), path: Self.room).mesh()
        Self.expectClean(m, "inside")
        #expect(m.trimmedAt.isEmpty)
        let (area, c) = Self.areaAndCentroid(m.profile2D)
        let expected = abs(area) * 4 * (4 - 2 * abs(c.x))
        #expect(abs(Self.sound(m).volume - expected) / expected < 1e-6)
    }

    @Test("(c) Along an S-shaped Bezier, either side, at drawing detail and at 4K detail")
    func alongAnS() throws {
        for side in [1.0, -1.0] {
            for detail in [ModelerDetail.standard, .filling(pixels: 3840, radius: 1)] {
                let m = try ModelerSweep(profile: Self.moulding(side: side), path: Self.sCurve).mesh(detail: detail)
                Self.expectClean(m, "S side \(side)")
                #expect(m.trimmedAt.isEmpty)
            }
        }
    }

    @Test("(d) A Bezier bend tighter than the profile is trimmed into a clean solid and says where")
    func aBendTighterThanTheProfile() throws {
        let tight = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .line(to: Vec3(1, 0, 0)),
            .curve(Vec3(1.04, 0, 0), Vec3(1.06, 0, 0.02), to: Vec3(1.06, 0, 0.06)),
            .line(to: Vec3(1.06, 0, 1)),
        ])
        // Inside the bend (the profile reaches 12 cm, the bend is about 5 cm).
        let inside = try ModelerSweep(profile: Self.moulding(side: 1), path: tight).mesh()
        Self.expectClean(inside, "tight inside")
        #expect(!inside.trimmedAt.isEmpty)
        if let at = inside.trimmedAt.first { #expect((at - Vec3(1.04, 0, 0.02)).length < 0.06) }
        // Outside it nothing folds.
        let outside = try ModelerSweep(profile: Self.moulding(side: -1), path: tight).mesh()
        Self.expectClean(outside, "tight outside")
        #expect(outside.trimmedAt.isEmpty)
        // A rectangle reaching both sides, folded on one.
        let bar = ModelerProfile(outline: .polygon([ModelerXY(-0.1, -0.02), ModelerXY(0.1, -0.02), ModelerXY(0.1, 0.02), ModelerXY(-0.1, 0.02)]))
        let both = try ModelerSweep(profile: bar, path: tight).mesh()
        Self.expectClean(both, "tight bar")
        #expect(!both.trimmedAt.isEmpty)
    }

    @Test("Two inner corners closer together than the profile is deep are trimmed clean")
    func innerCornersCloseTogether() throws {
        let notch = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .line(to: Vec3(1, 0, 0)), .line(to: Vec3(1, 0, 0.05)), .line(to: Vec3(2, 0, 0.05)),
        ])
        // Right of the path is +z on the first run: both corners turn... one each way.
        for side in [1.0, -1.0] {
            let m = try ModelerSweep(profile: Self.moulding(side: side), path: notch).mesh()
            Self.expectClean(m, "notch side \(side)")
        }
        let uTurn = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .line(to: Vec3(1, 0, 0)), .line(to: Vec3(1, 0, 0.05)), .line(to: Vec3(0, 0, 0.05)),
        ])
        // A U-turn narrower than the moulding: the two runs overlap along
        // their whole length, which is not a fold at a bend but the path
        // coming back on itself. Refused with that reason, never left tangled.
        let sweep = ModelerSweep(profile: Self.moulding(side: 1), path: uTurn)
        #expect(throws: ModelerError.self) { try sweep.validated() }
        // The same U-turn with the moulding outside it is fine.
        Self.expectClean(try ModelerSweep(profile: Self.moulding(side: -1), path: uTurn).validated(), "U turn outside")
    }

    @Test("(e) A closed loop joins with no seam and no caps")
    func aClosedLoop() throws {
        let ring = ModelerSweepPath(start: Vec3(1, 0, 0), segments: [
            .arc(through: Vec3(0, 0, 1), to: Vec3(-1, 0, 0)),
            .arc(through: Vec3(0, 0, -1), to: Vec3(1, 0, 0)),
        ], closed: true)
        let m = try ModelerSweep(profile: Self.pipe(), path: ring).mesh()
        Self.expectClean(m, "ring")
        // Pappus: a torus of pipe.
        let expected = Double.pi * (0.05 * 0.05 - 0.04 * 0.04) * 2 * .pi * 1
        #expect(abs(Self.sound(m).volume - expected) / expected < 2e-3)
        // A closed Bezier blob with the moulding, in a level plane and tilted out of it.
        let blob = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .curve(Vec3(1, 0, -1), Vec3(2, 0, 0), to: Vec3(2, 0, 1)),
            .curve(Vec3(2, 0.5, 2), Vec3(0, 0.3, 2), to: Vec3(0, 0, 0)),
        ], closed: true)
        for hold in [ModelerSweepHold.follow, .level] {
            Self.expectClean(try ModelerSweep(profile: Self.moulding(side: -1), path: blob, hold: hold).mesh(), "blob \(hold)")
        }
    }

    static let staircase = ModelerSweepPath.helix(centre: Vec3(0, 3, 0), radius: 1, rise: -3, turns: 2)

    @Test("(f) A handrail down a two turn spiral, held level: its up stays within 1 degree of straight up at every step")
    func aLevelHandrail() throws {
        let m = try ModelerSweep(profile: Self.handrail(), path: Self.staircase, hold: .level).mesh()
        Self.expectClean(m, "level handrail")
        var worst = 0.0
        for r in m.runs {
            let ideal = (Vec3(0, 1, 0) - r.d * r.d.y).normalized
            worst = max(worst, ModelerCurveSampler.angle(r.up, ideal) * 180 / .pi)
        }
        #expect(worst < 1, "worst \(worst) degrees")
    }

    @Test("(g) The same as a banked tube: the frame never spins about the path, within 1 degree of the exact twist-free frame")
    func aBankedTube() throws {
        let m = try ModelerSweep(profile: Self.handrail(), path: Self.staircase, hold: .follow).mesh()
        Self.expectClean(m, "banked")
        // The exact rotation-minimising frame on a helix turns against the
        // Frenet frame at the torsion: theta(s) = theta0 - tau s.
        // This helix is (cos t, 3 - k t, sin t) with k = 3 / 4 pi: its torsion
        // is k / (1 + k^2), positive.
        let r = 1.0, c = 3.0 / (2 * .pi * 2)
        let tau = c / (r * r + c * c)
        var along = 0.0
        var worst = 0.0
        var theta0: Double?
        for (s, run) in m.runs.enumerated() {
            let mid = (m.joints[s] + m.joints[(s + 1) % m.joints.count]) * 0.5
            let step = (m.joints[(s + 1) % m.joints.count] - m.joints[s]).length
            let sMid = along + step / 2
            along += step
            // Frenet frame at the run's middle: the normal points at the axis.
            let n = Vec3(-mid.x, 0, -mid.z).normalized
            let b = run.d.cross(n).normalized
            let n2 = b.cross(run.d)
            let theta = atan2(run.up.dot(b), run.up.dot(n2))
            if theta0 == nil { theta0 = theta + tau * sMid }
            var diff = theta - ((theta0 ?? 0) - tau * sMid)
            while diff > .pi { diff -= 2 * .pi }
            while diff < -.pi { diff += 2 * .pi }
            worst = max(worst, abs(diff) * 180 / .pi)
        }
        #expect(worst < 1, "worst \(worst) degrees off the twist-free frame")
    }

    @Test("(h) A path crossing back over itself in 3D")
    func crossingOverItself() throws {
        let loop = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .curve(Vec3(2, 0, 0), Vec3(2, 0.3, 2), to: Vec3(1, 0.3, 2)),
            .curve(Vec3(0, 0.3, 2), Vec3(0, 0.6, 1), to: Vec3(2, 0.6, 0)),
        ])
        for hold in [ModelerSweepHold.follow, .level] {
            Self.expectClean(try ModelerSweep(profile: Self.pipe(outer: 0.08, inner: 0.06), path: loop, hold: hold).mesh(), "crossing \(hold)")
        }
    }

    @Test("(i) A zero-length stretch and two stretches in a straight line give no seam, sliver or crease")
    func zeroLengthAndInLine() throws {
        let path = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .line(to: Vec3(1, 0, 0)), .line(to: Vec3(1, 0, 0)), .line(to: Vec3(2, 0, 0)), .line(to: Vec3(2, 0, 1)),
        ])
        let m = try ModelerSweep(profile: Self.moulding(), path: path).mesh()
        Self.expectClean(m, "zero and in line")
        #expect(m.joints.count == 4)
        #expect(m.corner == [false, false, true, false])
    }

    @Test("(j) A profile with a hole (a pipe): the hole stays a hole through the caps")
    func aPipe() throws {
        let m = try ModelerSweep(profile: Self.pipe(), path: Self.sCurve).mesh()
        Self.expectClean(m, "pipe")
        let open = try ModelerSweep(profile: Self.pipe(), path: Self.sCurve, capped: false).mesh()
        let s = Self.sound(open)
        #expect(s.openEdges > 0, "open ends are open")
        #expect(s.tangledEdges == 0)
    }

    // MARK: Measured bars

    @Test("The square cut through a run is the drawn profile, within 0.1 percent of its size, right next to a mitre too")
    func squareCutIsTheProfile() throws {
        for side in [1.0, -1.0] {
            let m = try ModelerSweep(profile: Self.moulding(side: side), path: Self.room).mesh()
            let flat = m.profile2D.flatMap { $0 }
            let size = 0.15
            var worst = 0.0
            for (s, run) in m.runs.enumerated() {
                let a = m.joints[s], b = m.joints[(s + 1) % m.joints.count]
                for t in [0.01, 0.5, 0.99] {
                    let at = a.mixed(with: b, by: t)
                    for (j, p) in flat.enumerated() {
                        let q0 = m.tracks[s][j], q1 = m.tracks[(s + 1) % m.joints.count][j]
                        let k = (at - q0).dot(run.d) / (q1 - q0).dot(run.d)
                        let cut = q0 + (q1 - q0) * k - at
                        let err = hypot(cut.dot(run.across) - p.x, cut.dot(run.up) - p.y)
                        worst = max(worst, err)
                    }
                }
            }
            #expect(worst / size < 1e-3, "worst \(worst)")
        }
    }

    @Test("Each mitre lies on the plane halving the turn, at 90 degrees and at 30 and 135")
    func mitresOnTheBisector() throws {
        for degrees in [90.0, 30, 135] {
            let a = degrees * .pi / 180
            let path = ModelerSweepPath(start: Vec3(-1, 0, 0), segments: [
                .line(to: Vec3(0, 0, 0)), .line(to: Vec3(cos(a), 0, sin(a))),
            ])
            for side in [1.0, -1.0] {
                let m = try ModelerSweep(profile: Self.moulding(side: side), path: path).mesh()
                Self.expectClean(m, "\(degrees) side \(side)")
                let b = (m.runs[0].d + m.runs[1].d).normalized
                for q in m.tracks[1] { #expect(abs(q.dot(b)) < 1e-9) }
            }
        }
    }

    @Test("A turn sharper than 170 degrees is refused, not broken")
    func tooSharp() {
        let path = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(1, 0, 0)), .line(to: Vec3(0, 0, 0.01))])
        #expect(throws: ModelerError.self) { try ModelerSweep(profile: Self.moulding(), path: path).mesh() }
    }

    @Test("A smooth join between a Bezier and a straight run is not a corner; a kinked one is")
    func smoothJoinsAreNotCorners() {
        let smooth = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .line(to: Vec3(1, 0, 0)), .curve(Vec3(2, 0, 0), Vec3(2, 0, 1), to: Vec3(2, 0, 2)),
        ])
        #expect(smooth.joints(detail: .standard).corner.allSatisfy { !$0 })
        let kinked = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .line(to: Vec3(1, 0, 0)), .curve(Vec3(1, 0, 1), Vec3(2, 0, 1), to: Vec3(2, 0, 2)),
        ])
        #expect(kinked.joints(detail: .standard).corner[1])
    }

    @Test("The sweep keeps its curves: finer detail gives more joints, and the stored sweep round-trips")
    func trueCurvesKept() throws {
        let sweep = ModelerSweep(profile: Self.moulding(), path: Self.sCurve)
        let coarse = try sweep.mesh(detail: .coarse)
        let fine = try sweep.mesh(detail: .filling(pixels: 3840, radius: 0.5))
        #expect(fine.joints.count > coarse.joints.count)
        #expect(fine.profile2D[0].count > coarse.profile2D[0].count)
        let data = try JSONEncoder().encode(sweep)
        #expect(try JSONDecoder().decode(ModelerSweep.self, from: data) == sweep)
    }

    @Test("A helix ends where it should, right or left handed")
    func helixEnds() {
        let right = ModelerSweepPath.helix(centre: .zero, radius: 1, rise: 3, turns: 0.25)
        let j = right.joints(detail: .standard).points
        let end = j.last ?? .zero
        #expect((end - Vec3(0, 3, -1)).length < 1e-9)
        let left = ModelerSweepPath.helix(centre: .zero, radius: 1, rise: 3, turns: 0.25, leftHanded: true)
        #expect(((left.joints(detail: .standard).points.last ?? .zero) - Vec3(0, 3, 1)).length < 1e-9)
    }
}
