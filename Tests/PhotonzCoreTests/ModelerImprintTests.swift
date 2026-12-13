import Foundation
import Testing
@testable import PhotonzCore

/// Drawing across a face's edges: a shape or a line that touches or crosses a
/// face's outline is cut into the face where it lies on it, the edges it
/// meets are split there, the part that runs past the face is dropped, and the
/// face re-forms into the pieces it now encloses. Erasing a line between two
/// pieces of one flat face joins them again. Every step leaves a sound body
/// or changes nothing.
struct ModelerImprintTests {

    static func rect(_ x: Double, _ z: Double, _ w: Double, _ d: Double, y: Double = 0) -> [Vec3] {
        [Vec3(x, y, z), Vec3(x + w, y, z), Vec3(x + w, y, z + d), Vec3(x, y, z + d)]
    }

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol * max(1, abs(b)) }

    static func face(_ body: ModelerBody, facing n: Vec3) -> Int? {
        body.faces.first(where: { _, f in
            if case .plane(let p) = f.surface { return p.normal.dot(n) > 0.999 } else { return false }
        })?.key
    }

    /// A 4 by 3 block 2.5 high, standing on the ground.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        let f = try body.draw(.polygon(rect(0, 0, 4, 3)), on: .plane(.ground))
        try body.pushPull(f, by: 2.5)
        return body
    }

    // MARK: Shapes touching or crossing an edge

    @Test("A door drawn down to the bottom of a wall splits the wall, and pushes in as a notch")
    func aDoorDownToTheFloor() throws {
        var body = try Self.block()
        guard let wall = Self.face(body, facing: Vec3(0, 0, 1)) else { Issue.record("no front wall"); return }
        let door = try body.draw(.polygon([Vec3(1.5, 0, 3), Vec3(2.5, 0, 3), Vec3(2.5, 2, 3), Vec3(1.5, 2, 3)]), on: .face(wall))
        #expect(body.check().isEmpty)
        #expect(body.faces.count == 7)
        #expect(Self.near(body.area(of: door), 2, 1e-9))
        #expect(Self.near(body.area(of: wall), 10 - 2, 1e-9))
        #expect(Self.near(body.volume(), 30, 1e-9))
        try body.pushPull(door, by: -0.2)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 30 - 0.4, 1e-9))
    }

    @Test("A rectangle running off the side of a face keeps only the part on the face")
    func aRectangleOffTheSideIsClipped() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        let drawn = try body.draw(.polygon(Self.rect(3, 0.5, 2, 1)), on: .face(f))
        #expect(body.check().isEmpty)
        #expect(body.faces.count == 2)
        #expect(Self.near(body.area(of: drawn), 1, 1e-9))
        #expect(Self.near(body.area(of: f), 7, 1e-9))
    }

    @Test("A circle centred on a box's top edge cuts a half disc that pushes down into a round notch")
    func aCircleOnAnEdgeCutsAHalfDisc() throws {
        var body = ModelerBody()
        let base = try body.draw(.polygon(Self.rect(0, 0, 4, 4)), on: .plane(.ground))
        let top = try body.pushPull(base, by: 1)
        let half = try body.draw(.circle(centre: Vec3(2, 1, 0), radius: 1), on: .face(top))
        #expect(body.check().isEmpty)
        #expect(Self.near(body.area(of: half, detail: .exact), Double.pi / 2, 1e-4))
        // The curved side of the half disc is one true arc, not a polygon.
        let arcs = body.faces[half]?.loops.first?.filter {
            if case .arc = body.edges[$0.edge]?.curve { return true } else { return false }
        }
        #expect(arcs?.count == 1)
        try body.pushPull(half, by: -0.5)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(detail: .exact), 16 - Double.pi / 4, 1e-4))
    }

    @Test("A shape wholly off the face changes nothing and says so")
    func aShapeOffTheFaceIsRefused() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        let before = body
        #expect(throws: ModelerError.outsideFace) {
            try body.draw(.polygon(Self.rect(5, 0, 1, 1)), on: .face(f))
        }
        #expect(body == before)
    }

    // MARK: Lines

    @Test("A line running past both sides of a face splits it, the overshoot dropped")
    func aLinePastBothSidesSplits() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        let pieces = try body.drawLine([Vec3(-1, 0, 1), Vec3(5, 0, 1)], on: f)
        #expect(pieces.count == 2)
        #expect(body.faces.count == 2)
        for p in pieces { #expect(Self.near(body.area(of: p), 4, 1e-9)) }
        #expect(body.check().isEmpty)
        // Nothing of the line is left outside the face.
        for v in body.vertices.values { #expect(v.position.x >= -1e-9 && v.position.x <= 4 + 1e-9) }
    }

    @Test("A line from corner to corner splits a face into two triangles")
    func aDiagonalThroughCornersSplits() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        let pieces = try body.drawLine([Vec3(0, 0, 0), Vec3(4, 0, 2)], on: f)
        #expect(pieces.count == 2)
        #expect(body.edges.count == 5)
        for p in pieces { #expect(Self.near(body.area(of: p), 4, 1e-9)) }
        #expect(body.check().isEmpty)
    }

    @Test("A bent line from one side to another cuts the corner piece off")
    func aBentLineCutsACorner() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        let pieces = try body.drawLine([Vec3(1, 0, -1), Vec3(1, 0, 1), Vec3(5, 0, 1)], on: f)
        let areas = pieces.map { body.area(of: $0) }.sorted()
        #expect(areas.count == 2)
        #expect(Self.near(areas[0], 3, 1e-9))
        #expect(Self.near(areas[1], 5, 1e-9))
        #expect(body.check().isEmpty)
    }

    @Test("A line that stops inside a face divides nothing, so it changes nothing")
    func aLineEndingInsideChangesNothing() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        let before = body
        #expect(throws: ModelerError.self) { try body.drawLine([Vec3(-1, 0, 1), Vec3(2, 0, 1)], on: f) }
        #expect(body == before)
    }

    @Test("A split side half pulled out stays one sound solid")
    func aSplitSidePulledOut() throws {
        var body = try Self.block()
        guard let wall = Self.face(body, facing: Vec3(0, 0, 1)) else { Issue.record("no front wall"); return }
        let pieces = try body.drawLine([Vec3(-1, 1, 3), Vec3(5, 1, 3)], on: wall)
        #expect(pieces.count == 2)
        guard let lower = pieces.min(by: { body.area(of: $0) < body.area(of: $1) }) else { return }
        try body.pushPull(lower, by: 1)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 30 + 4, 1e-9))
    }

    // MARK: Erasing

    @Test("Erasing the line that split a face joins the two halves again")
    func erasingASplitLineJoins() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        _ = try body.drawLine([Vec3(2, 0, -1), Vec3(2, 0, 3)], on: f)
        guard let line = body.edges.first(where: { _, e in
            abs(body.position(e.start).x - 2) < 1e-9 && abs(body.position(e.end).x - 2) < 1e-9
        })?.key else { Issue.record("no split line"); return }
        try body.erase(edge: line)
        #expect(body.faces.count == 1)
        #expect(body.edges.count == 4)
        #expect(body.vertices.count == 4)
        #expect(Self.near(body.area(of: body.faces.keys.first ?? -1), 8, 1e-9))
        #expect(body.check().isEmpty)
    }

    @Test("Erasing a door's top edge makes the wall whole again, its sides going with it")
    func erasingADoorTopHealsTheWall() throws {
        var body = try Self.block()
        guard let wall = Self.face(body, facing: Vec3(0, 0, 1)) else { Issue.record("no front wall"); return }
        try body.draw(.polygon([Vec3(1.5, 0, 3), Vec3(2.5, 0, 3), Vec3(2.5, 2, 3), Vec3(1.5, 2, 3)]), on: .face(wall))
        guard let top = body.edges.first(where: { _, e in
            abs(body.position(e.start).y - 2) < 1e-9 && abs(body.position(e.end).y - 2) < 1e-9
        })?.key else { Issue.record("no door top"); return }
        try body.erase(edge: top)
        #expect(body.check().isEmpty)
        #expect(body.faces.count == 6)
        #expect(body.edges.count == 12)
        #expect(Self.near(body.volume(), 30, 1e-9))
    }

    @Test("Erasing the edge of a lone face takes the face away")
    func erasingALoneFacesEdgeRemovesIt() throws {
        var body = ModelerBody()
        try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        guard let e = body.edges.keys.first else { return }
        try body.erase(edge: e)
        #expect(body.faces.isEmpty)
        #expect(body.edges.isEmpty)
        #expect(body.vertices.isEmpty)
    }

    @Test("Erasing an edge where two faces of a solid meet at an angle is refused, so the solid never opens")
    func erasingASolidsCornerEdgeIsRefused() throws {
        var body = try Self.block()
        let before = body
        guard let e = body.edges.keys.first else { return }
        #expect(throws: ModelerError.self) { try body.erase(edge: e) }
        #expect(body == before)
    }

    @Test("The edge nearest a point is found for erasing")
    func theNearestEdgeIsFound() throws {
        var body = ModelerBody()
        try body.draw(.polygon(Self.rect(0, 0, 4, 2)), on: .plane(.ground))
        let e = body.edge(nearest: Vec3(2, 0, 2.01), within: 0.05)
        #expect(e != nil)
        if let e, let edge = body.edges[e] {
            #expect(abs(body.position(edge.start).z - 2) < 1e-9)
            #expect(abs(body.position(edge.end).z - 2) < 1e-9)
        }
        #expect(body.edge(nearest: Vec3(2, 0, 1), within: 0.05) == nil)
    }
}
