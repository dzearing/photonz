import Foundation
@testable import PhotonzCore
import Testing

/// Boards lie on every face the way cladding does: level along a standing
/// face whatever the whole part's turn, and rolled round a round one
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Boards round a round face, and level on every standing one")
struct MaterialRoundTests {

    /// Points and facings round `degrees` of a cylinder.
    static func side(axis: Vec3 = Vec3(0, 1, 0), at centre: Vec3 = Vec3(1, 0, 2), radius: Double = 0.25,
                     degrees: Double = 360, inward: Bool = false) -> (points: [Vec3], normals: [Vec3]) {
        let u = axis.anyPerpendicular.normalized, v = axis.normalized.cross(u)
        var points: [Vec3] = [], normals: [Vec3] = []
        for i in 0..<48 {
            let a = Double(i) / 47 * degrees * .pi / 180
            let n = u * cos(a) + v * sin(a)
            for h in [0.0, 1.5] {
                points.append(centre + n * radius + axis.normalized * h)
                normals.append(inward ? -n : n)
            }
        }
        return (points, normals)
    }

    @Test func aPostIsFoundWithItsAxisAndRadius() throws {
        let s = Self.side()
        let round = try #require(MaterialPlacement.Round(points: s.points, normals: s.normals))
        #expect((round.axis - Vec3(0, 1, 0)).length < 1e-6)
        #expect((round.centre - Vec3(1, 0, 2)).length < 1e-6)
        #expect(abs(round.radius - 0.25) < 1e-6)
        #expect(round.isUpright)
    }

    @Test func aHoleAndALogAreRoundToo() throws {
        let hole = Self.side(inward: true)
        let a = try #require(MaterialPlacement.Round(points: hole.points, normals: hole.normals))
        #expect(abs(a.radius - 0.25) < 1e-6)
        let log = Self.side(axis: Vec3(0, 0, -1), at: Vec3(0.3, 0.4, 0))
        let b = try #require(MaterialPlacement.Round(points: log.points, normals: log.normals))
        #expect(!b.isUpright)
        #expect((b.axis - Vec3(0, 0, 1)).length < 1e-6)
        #expect((b.centre - Vec3(0.3, 0.4, 0)).length < 1e-6)
    }

    @Test func aRoundedCornerAFlatFaceAndABallAreNot() {
        let corner = Self.side(degrees: 90)
        #expect(MaterialPlacement.Round(points: corner.points, normals: corner.normals) == nil)
        let flat = (0..<12).map { Vec3(Double($0) * 0.1, 1, 0) }
        #expect(MaterialPlacement.Round(points: flat, normals: flat.map { _ in Vec3(0, 1, 0) }) == nil)
        let ball = (0..<40).map { i -> Vec3 in
            let a = Double(i) * 2.4, y = 1 - 2 * (Double(i) + 0.5) / 40
            return Vec3(cos(a) * (1 - y * y).squareRoot(), y, sin(a) * (1 - y * y).squareRoot())
        }
        #expect(MaterialPlacement.Round(points: ball, normals: ball) == nil)
        // A square post worn as one surface is flat faces, not a round one.
        let n = [Vec3(1, 0, 0), Vec3(0, 0, 1), Vec3(-1, 0, 0), Vec3(0, 0, -1)]
        let post = n.flatMap { f in [-0.5, 0.5].map { (f * 0.5 + Vec3(0, 1, 0).cross(f) * $0, f) } }
        #expect(MaterialPlacement.Round(points: post.map(\.0), normals: post.map(\.1)) == nil)
    }

    @Test func aWholePartsTurnLeavesAPostsBoardsLevelAndItsOwnStandsThemUp() {
        let post = MaterialPlacement.Round(axis: Vec3(0, 1, 0), centre: .zero, radius: 0.2)
        #expect(MaterialPlacement(turn: 90).rolled(post).shaderTurn == 0)
        #expect(MaterialPlacement(turn: 90, facing: post.facing).rolled(post).shaderTurn == 90)
        // A log lying down has them along it.
        let log = MaterialPlacement.Round(axis: Vec3(1, 0, 0), centre: .zero, radius: 0.2)
        #expect(MaterialPlacement().rolled(log).shaderTurn == 90)
        // Off a round face the turn is the turn.
        #expect(MaterialPlacement(turn: 30).shaderTurn == 30)
    }

    @Test func aPatternSetOnARoundFaceStartsLevelAndAQuarterTurnStandsItUp() throws {
        var body = ModelerBody()
        try body.run([.draw(.circle(center: .zero, radius: 0.25), on: nil), .pushPull(.last, by: 0.6, newFace: false)])
        let side = try #require(body.faces.first { if case .cylinder = $0.value.surface { true } else { false } })
        let facing = try #require(body.patternFacing(of: "Face\(side.key)"))
        #expect(abs(facing.y) < 1e-9)
        #expect(abs(MaterialPlacement(facing: facing).axes(facing: nil).along.y) < 1e-9)
        #expect(abs(MaterialPlacement(turn: 90, facing: facing).axes(facing: nil).along.y) > 0.999)
    }

    @Test func aStandingFaceShowsItsBoardsLevelWhateverTheTurn() {
        for turn in [0.0, 45, 90, 200] {
            let place = MaterialPlacement(turn: turn)
            for wall in [Vec3(1, 0, 0), Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 0, -1)] {
                let a = place.axes(of: .stripes, on: wall)
                #expect(abs(a.along.y) < 1e-9, "turn \(turn): level")
                #expect(abs(a.along.dot(wall)) < 1e-9, "turn \(turn): the run lies in the wall")
            }
            // The top turns.
            #expect((place.axes(of: .stripes, on: Vec3(0, 1, 0)).along - place.axes(facing: nil).along).length < 1e-9)
            // Stone fills space and has the one frame everywhere.
            #expect((place.axes(of: .noise, on: Vec3(1, 0, 0)).along - place.axes(facing: nil).along).length < 1e-9)
        }
    }

    @Test func draggingAWallsLevelBoardsFollowsTheHandAlongTheWall() {
        // Turned a quarter, the whole part's run points into the front wall:
        // the wall's boards still run along it, and so does the drag.
        let wall = ModelerPlane(origin: Vec3(0, 0, 0.5), normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0))
        let drag = PatternDrag(start: MaterialPlacement(turn: 90), plane: wall, from: Vec3(0.2, 0.3, 0.5),
                               pivot: Vec3(0, 0.3, 0.5), kind: .stripes)
        #expect(abs(abs(drag.slid(to: Vec3(0.6, 0.3, 0.5)).shiftAlong) - 0.4) < 1e-9)
    }

    /// A part's faces carry their part's block in their names, and are turned
    /// about like any other: an agent stood a post's boards up and nothing
    /// moved, because only the loose body was asked.
    @Test func aPartsOwnFaceIsTurnedAboutToo() throws {
        var post = ModelerBody()
        try post.run([.draw(.circle(center: .zero, radius: 0.2), on: nil), .pushPull(.last, by: 1, newFace: false)])
        let ref = ModelRef(fileExtension: ModeledSolid.fileExtension)
        let tree = ModelerPartTree([ModelerPart(name: "Slab", body: ModelRef(fileExtension: ModeledSolid.fileExtension)),
                                    ModelerPart(name: "Post", body: ref)])
        func facing(_ surface: String) -> Vec3? {
            tree.patternFacing(of: surface, loose: nil) { $0.body == ref ? post : nil }
        }
        let side = try #require(post.faces.first { if case .cylinder = $0.value.surface { true } else { false } }).key
        let top = try #require(post.faces.first { if case .plane(let p) = $0.value.surface { p.normal.y > 0.9 } else { false } }).key
        #expect(facing(tree.surface("Face", side, in: tree.parts[1].id)).map { abs($0.y) < 1e-9 } == true)
        #expect(facing(tree.surface("Face", top, in: tree.parts[1].id)) == Vec3(0, 1, 0))
        #expect(facing("Face\(side)") == nil, "no loose body here")
        #expect(facing("Face\(9 * ModelerAssembly.block + side)") == nil, "no such part")
    }
}
