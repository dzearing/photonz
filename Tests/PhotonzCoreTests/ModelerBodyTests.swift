import Foundation
import Testing
@testable import PhotonzCore

/// The modeler's solid model (`ModelerBody`): shapes drawn on the ground or on
/// a face become faces, faces are pushed and pulled into solids, and round
/// things stay round (a circle is one true circle edge, a pulled circle a true
/// cylinder). Every solid stays closed and outward facing.
struct ModelerBodyTests {

    static let ground = ModelerPlane.ground

    static func rect(_ x: Double, _ z: Double, _ w: Double, _ d: Double, y: Double = 0) -> [Vec3] {
        [Vec3(x, y, z), Vec3(x + w, y, z), Vec3(x + w, y, z + d), Vec3(x, y, z + d)]
    }

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol * max(1, abs(b)) }

    // MARK: Faces

    @Test("A rectangle drawn on the ground becomes one face facing up")
    func aRectangleOnTheGroundIsAFace() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 2, 3)), on: .plane(Self.ground))
        #expect(body.faces.count == 1)
        #expect(body.edges.count == 4)
        #expect(body.vertices.count == 4)
        guard case .plane(let plane) = body.faces[f]?.surface else { Issue.record("not planar"); return }
        #expect(Self.near(plane.normal.y, 1))
        #expect(Self.near(body.area(of: f), 6, 1e-9))
        #expect(body.check().isEmpty)
    }

    @Test("A loop a hair off flat still forms a face, its corners put onto the plane")
    func aNearlyFlatLoopStillFormsAFace() throws {
        var body = ModelerBody()
        var pts = Self.rect(0, 0, 2, 2)
        pts[2].y = 2e-5
        let f = try body.draw(.polygon(pts), on: nil)
        for v in body.vertices.values {
            #expect(abs(body.faces[f]!.surface.distance(to: v.position)) < 1e-12)
        }
        #expect(body.check().isEmpty)
    }

    @Test("A circle is one face bounded by one true circle, not a polygon")
    func aCircleIsATrueCircle() throws {
        var body = ModelerBody()
        let f = try body.draw(.circle(centre: Vec3(1, 0, 1), radius: 0.5), on: .plane(Self.ground))
        #expect(body.edges.count == 1)
        guard case .arc(_, _, let r)? = body.edges.values.first?.curve else { Issue.record("not an arc"); return }
        #expect(r == 0.5)
        #expect(Self.near(body.area(of: f, detail: .exact), Double.pi * 0.25, 1e-4))
        #expect(body.check().isEmpty)
    }

    @Test("A loop with fewer than three distinct corners does not make a face and says why")
    func aDegenerateLoopIsRefused() {
        var body = ModelerBody()
        #expect(throws: ModelerError.self) {
            try body.draw(.polygon([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 0, 0)]), on: .plane(Self.ground))
        }
        #expect(body.faces.isEmpty)
    }

    // MARK: Push-pull

    @Test("Pulling a rectangle up makes a closed box with every face outward")
    func pullingARectangleMakesABox() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 2, 3)), on: .plane(Self.ground))
        try body.pushPull(f, by: 1.5)
        #expect(body.faces.count == 6)
        #expect(body.edges.count == 12)
        #expect(body.vertices.count == 8)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 9, 1e-9))
    }

    @Test("Pulling a rectangle down makes a box below the ground, still outward")
    func pullingARectangleDownMakesABoxBelow() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 2, 3)), on: .plane(Self.ground))
        try body.pushPull(f, by: -1)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 6, 1e-9))
        let ys = body.vertices.values.map(\.position.y)
        #expect(Self.near(ys.min() ?? 0, -1) && Self.near(ys.max() ?? 0, 0))
    }

    @Test("Pulling a circle makes a true cylinder: a round side, not a prism")
    func pullingACircleMakesATrueCylinder() throws {
        var body = ModelerBody()
        let f = try body.draw(.circle(centre: .zero, radius: 1), on: .plane(Self.ground))
        try body.pushPull(f, by: 2)
        #expect(body.faces.count == 3)
        let sides = body.faces.values.filter { if case .cylinder = $0.surface { return true } else { return false } }
        #expect(sides.count == 1)
        if case .cylinder(let c)? = sides.first?.surface {
            #expect(c.radius == 1)
            #expect(c.outward)
        }
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(detail: .exact), 2 * Double.pi, 1e-4))
    }

    @Test("Pulling the top of a box further makes it taller, with no seam left round its middle")
    func pullingATopAgainMakesItTaller() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 1, 1)), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 1)
        try body.pushPull(top, by: 0.5)
        #expect(body.faces.count == 6)
        #expect(body.edges.count == 12)
        #expect(body.vertices.count == 8)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 1.5, 1e-9))
    }

    @Test("Pushing the top of a box down makes it shorter")
    func pushingATopDownMakesItShorter() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 1, 1)), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 2)
        try body.pushPull(top, by: -1.25)
        #expect(body.faces.count == 6)
        #expect(body.edges.count == 12)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 0.75, 1e-9))
    }

    @Test("Pulling the top of a cylinder further keeps it one round side")
    func pullingACylinderTopKeepsOneSide() throws {
        var body = ModelerBody()
        let f = try body.draw(.circle(centre: .zero, radius: 1), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 1)
        try body.pushPull(top, by: 1)
        #expect(body.faces.count == 3)
        #expect(body.edges.count == 3)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(detail: .exact), 2 * Double.pi, 1e-4))
    }

    @Test("A rectangle drawn on a box's top and pushed in cuts a pocket")
    func aPocketPushedIntoATop() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 4)), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 2)
        let inner = try body.draw(.polygon(Self.rect(1, 1, 2, 1, y: 2)), on: .face(top))
        #expect(body.faces.count == 7)
        try body.pushPull(inner, by: -1)
        #expect(body.faces.count == 11)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 32 - 2, 1e-9))
    }

    @Test("The same rectangle pulled out stands a block on the top")
    func aBlockPulledFromATop() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 4)), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 2)
        let inner = try body.draw(.polygon(Self.rect(1, 1, 2, 1, y: 2)), on: .face(top))
        try body.pushPull(inner, by: 1)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 32 + 2, 1e-9))
    }

    @Test("A circle pushed into a top bores a round hole whose wall faces in")
    func aRoundHoleFacesIn() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(-2, -2, 4, 4)), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 2)
        let disc = try body.draw(.circle(centre: Vec3(0, 2, 0), radius: 1), on: .face(top))
        try body.pushPull(disc, by: -1)
        #expect(body.check().isEmpty)
        let walls = body.faces.values.compactMap { f -> ModelerCylinder? in
            if case .cylinder(let c) = f.surface { return c } else { return nil }
        }
        #expect(walls.count == 1)
        #expect(walls.first?.outward == false)
        #expect(Self.near(body.volume(detail: .exact), 32 - Double.pi, 1e-4))
    }

    @Test("A pocket on a box's side, pushed in, cuts sideways")
    func aPocketInASide() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 4)), on: .plane(Self.ground))
        try body.pushPull(f, by: 4)
        // The side at z = 4, facing +z.
        guard let side = body.faces.first(where: { _, face in
            if case .plane(let p) = face.surface { return p.normal.z > 0.99 } else { return false }
        })?.key else { Issue.record("no +z side"); return }
        let window = try body.draw(.polygon([Vec3(1, 1, 4), Vec3(3, 1, 4), Vec3(3, 3, 4), Vec3(1, 3, 4)]), on: .face(side))
        try body.pushPull(window, by: -0.5)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 64 - 2, 1e-9))
    }

    @Test("A push that would go out through the far side is refused and leaves the solid as it was")
    func aPushThroughIsRefused() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 4)), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 2)
        let inner = try body.draw(.polygon(Self.rect(1, 1, 2, 1, y: 2)), on: .face(top))
        let before = body
        #expect(throws: ModelerError.self) { try body.pushPull(inner, by: -3) }
        #expect(body == before)
    }

    @Test("Pulling with the new-face modifier leaves the old outline as a seam")
    func pullingKeepingTheOldFaceLeavesASeam() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 1, 1)), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 1)
        try body.pushPull(top, by: 1, newFace: true)
        #expect(body.faces.count == 10)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 2, 1e-9))
    }

    // MARK: Splitting

    @Test("A line across a face from edge to edge splits it in two")
    func aLineAcrossAFaceSplitsIt() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(Self.ground))
        let (a, b) = try body.split(f, from: Vec3(1, 0, 0), to: Vec3(3, 0, 2))
        #expect(body.faces.count == 2)
        #expect(Self.near(body.area(of: a) + body.area(of: b), 8, 1e-9))
        #expect(body.check().isEmpty)
        // Each half pulls on its own into a solid.
        try body.pushPull(a, by: 1)
        #expect(body.check().isEmpty)
    }

    @Test("A line split on a box's top then pulled raises half the top")
    func aSplitTopPulledHalfway() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(Self.ground))
        let top = try body.pushPull(f, by: 1)
        let (a, _) = try body.split(top, from: Vec3(2, 1, 0), to: Vec3(2, 1, 2))
        try body.pushPull(a, by: 1)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 8 + 4, 1e-9))
    }

    @Test("A cylinder filling a 4K frame shows no facet: its outline strays under half a pixel and its shading uses the true normal")
    func aCylinderAt4KShowsNoFacets() throws {
        var body = ModelerBody()
        let r = 1.0
        let f = try body.draw(.circle(centre: .zero, radius: r), on: .plane(Self.ground))
        try body.pushPull(f, by: 2)
        let detail = ModelerDetail.filling(pixels: 3840, radius: r)
        let mesh = body.mesh(detail: detail)
        guard let side = body.faces.first(where: { if case .cylinder = $0.value.surface { return true } else { return false } }) else {
            Issue.record("no round side")
            return
        }
        let points = mesh.points(of: "face-\(side.key)").filter { abs($0.y) < 1e-4 }
        let angles = points.map { atan2(Double($0.z), Double($0.x)) }.sorted()
        var widest = 0.0
        for i in angles.indices {
            let next = i + 1 < angles.count ? angles[i + 1] : angles[0] + 2 * .pi
            widest = max(widest, next - angles[i])
        }
        let sag = r * (1 - cos(widest / 2))
        let pixel = 2 * r / 3840
        print("[modeler] 4K cylinder: \(angles.count) steps round, widest \(widest) rad, chord strays \(sag / pixel) px")
        #expect(sag / pixel < 0.5)
        // Every corner of the round side carries the true outward normal.
        if let s = mesh.surfaces.first(where: { $0.name == "face-\(side.key)" }) {
            for i in Set(s.indices) {
                let p = mesh.positions[Int(i)], n = mesh.normals[Int(i)]
                let radial = SIMD3<Float>(p.x, 0, p.z) / (p.x * p.x + p.z * p.z).squareRoot()
                #expect(abs(n.x - radial.x) < 1e-4 && abs(n.z - radial.z) < 1e-4 && abs(n.y) < 1e-4)
            }
        }
        // Smoothness is chosen when drawing, not stored: the same body at
        // standard detail is far lighter.
        #expect(body.mesh(detail: .standard).triangleCount < mesh.triangleCount)
    }

    @Test("A body survives being written and read back")
    func aBodyRoundTrips() throws {
        var body = ModelerBody()
        let f = try body.draw(.circle(centre: .zero, radius: 1), on: .plane(Self.ground))
        try body.pushPull(f, by: 1)
        let data = try JSONEncoder().encode(body)
        let back = try JSONDecoder().decode(ModelerBody.self, from: data)
        #expect(back == body)
    }
}
