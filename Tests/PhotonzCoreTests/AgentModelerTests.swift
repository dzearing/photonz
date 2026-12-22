import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// model_solid for an agent: shapes drawn on the ground or on a face, split
/// and push-pulled, in steps that land together or not at all, and the body
/// read back face by face (`AgentModeler.swift`). Also where a modelled body
/// lives on a layer (`ModeledSolid`) and how its box follows it as it grows.
@Suite("Agent modeler")
struct AgentModelerTests {

    static func request(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: "model_solid", arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func call(_ json: String) throws -> AgentModelerCall {
        guard case .modelSolid(_, let call) = try request(json).get() else {
            throw AgentToolError("not model_solid")
        }
        return call
    }

    static func refusal(_ json: String) throws -> String? {
        guard case .failure(let error) = try request(json) else { return nil }
        return error.message
    }

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol * max(1, abs(b)) }

    /// A 4 by 3 floor pulled up 2.5, a round hole of radius 0.5 pushed 1 into its top.
    static let house = #"""
        {"steps": [
          {"draw": "rectangle", "on": "ground", "center": [2, 0, 1.5], "width": 4, "height": 3},
          {"pushPull": "last", "distance": 2.5},
          {"draw": "circle", "on": "last", "center": [2, 2.5, 1.5], "radius": 0.5},
          {"pushPull": "last", "distance": -1}
        ], "color": "#c8b8a0", "name": "Hut"}
        """#

    // MARK: Reading the call

    @Test("model_solid is a tool and reads its steps")
    func readsItsSteps() throws {
        #expect(AgentTools.all.contains { $0.name == "model_solid" })
        let call = try Self.call(Self.house)
        #expect(call.steps.count == 4)
        #expect(call.colorHex == "#C8B8A0")
        #expect(call.name == "Hut")
        #expect(call.layer == nil)
        #expect(call.steps[0] == .draw(.rectangle(center: Vec3(2, 0, 1.5), width: 4, height: 3), on: nil))
        #expect(call.steps[1] == .pushPull(.last, by: 2.5, newFace: false))
        #expect(call.steps[2] == .draw(.circle(center: Vec3(2, 2.5, 1.5), radius: 0.5), on: .last))
    }

    @Test("A split, a polygon and a face by number read too")
    func splitsAndPolygons() throws {
        let call = try Self.call(#"""
            {"layer": "ABC", "steps": [
              {"split": 7, "from": [0, 1, 0], "to": [4, 1, 0]},
              {"draw": "polygon", "on": 3, "points": [[0,0,0],[1,0,0],[0,0,1]]},
              {"pushPull": 3, "distance": 0.2, "newFace": true}
            ]}
            """#)
        #expect(call.layer == "ABC")
        #expect(call.steps[0] == .split(.id(7), from: Vec3(0, 1, 0), to: Vec3(4, 1, 0)))
        #expect(call.steps[1] == .draw(.polygon([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 0, 1)]), on: .id(3)))
        #expect(call.steps[2] == .pushPull(.id(3), by: 0.2, newFace: true))
    }

    @Test("A call that cannot be read says what is wrong")
    func saysWhatIsWrong() throws {
        #expect(try Self.refusal(#"{}"#)?.contains("steps") == true)
        #expect(try Self.refusal(#"{"steps": []}"#)?.contains("steps") == true)
        #expect(try Self.refusal(#"{"steps": [{"draw": "star", "center": [0,0,0]}]}"#)?.contains("rectangle") == true)
        #expect(try Self.refusal(#"{"steps": [{"draw": "circle", "center": [0,0], "radius": 1}]}"#)?.contains("[x, y, z]") == true)
        #expect(try Self.refusal(#"{"steps": [{"draw": "circle", "center": [0,0,0]}]}"#)?.contains("radius") == true)
        #expect(try Self.refusal(#"{"steps": [{"pushPull": "top", "distance": 1}]}"#)?.contains("last") == true)
        #expect(try Self.refusal(#"{"steps": [{"pushPull": 2, "distance": 0}]}"#)?.contains("distance") == true)
        #expect(try Self.refusal(#"{"steps": [{"spin": 2}]}"#)?.contains("step 1") == true)
        #expect(try Self.refusal(#"{"steps": [{"pushPull": 2, "distance": 1}], "color": "red"}"#)?.contains("#RRGGBB") == true)
    }

    // MARK: Running the steps

    @Test("The steps make the solid they describe, round hole and all")
    func theStepsMakeTheSolid() throws {
        var body = ModelerBody()
        let made = try body.run(Self.call(Self.house).steps)
        #expect(made.count == 4)
        #expect(body.check().isEmpty)
        let volume = 4 * 3 * 2.5 - Double.pi * 0.25 * 1
        #expect(Self.near(body.volume(detail: .exact), volume, 1e-5))
        // The circle's side is one round face, not a ring of flat ones.
        let read = ModelerRead(body)
        #expect(read.faces.filter { $0.shape == "round" }.count == 1)
    }

    @Test("A step that cannot be done leaves the body as it was and names the step")
    func aFailedStepChangesNothing() throws {
        var body = ModelerBody()
        _ = try body.run(Self.call(#"{"steps": [{"draw": "rectangle", "on": "ground", "center": [0,0,0], "width": 2, "height": 2}]}"#).steps)
        let before = body
        let floor = try #require(body.faces.keys.first)
        let steps = try Self.call("""
            {"steps": [
              {"pushPull": \(floor), "distance": 1},
              {"draw": "circle", "on": "last", "center": [0, 1, 0], "radius": 5}
            ]}
            """).steps
        #expect(throws: ModelerStepFailure.self) { try body.run(steps) }
        #expect(body == before)
        do {
            try body.run(steps)
        } catch let failure as ModelerStepFailure {
            #expect(failure.step == 2)
            #expect(failure.words.contains("outside"))
        }
        // A face that is not there, and a round face asked to push-pull.
        var solid = ModelerBody()
        _ = try solid.run(Self.call(#"{"steps": [{"draw": "circle", "on": "ground", "center": [0,0,0], "radius": 1}, {"pushPull": "last", "distance": 1}]}"#).steps)
        let round = try #require(ModelerRead(solid).faces.first { $0.shape == "round" })
        #expect(throws: ModelerStepFailure.self) { try solid.run([.pushPull(.id(round.id), by: 1, newFace: false)]) }
        #expect(throws: ModelerStepFailure.self) { try solid.run([.pushPull(.id(999), by: 1, newFace: false)]) }
        #expect(throws: ModelerStepFailure.self) { try solid.run([.pushPull(.last, by: 1, newFace: false)]) }
    }

    @Test("A line across a face splits it, a door can stand on a face's edge, and erase joins faces again")
    func linesDoorsAndErase() throws {
        let call = try Self.call(#"""
            {"steps": [
              {"draw": "rectangle", "on": "ground", "center": [2, 0, 1.5], "width": 4, "height": 3},
              {"pushPull": "last", "distance": 2.5},
              {"line": "last", "points": [[-1, 2.5, 1], [5, 2.5, 1]]},
              {"erase": [2, 2.5, 1]}
            ]}
            """#)
        guard case .line(.last, let points)? = call.steps.dropFirst(2).first, points.count == 2,
              case .erase(let at)? = call.steps.last else {
            Issue.record("line and erase not read: \(call.steps)")
            return
        }
        #expect(at == Vec3(2, 2.5, 1))
        var body = ModelerBody()
        try body.run(Array(call.steps.prefix(3)))
        #expect(body.faces.count == 7)
        try body.run([call.steps[3]])
        #expect(body.faces.count == 6)
        // A door on the front wall, standing on its bottom edge, pushed in.
        let front = try #require(body.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.z > 0.99 } else { return false }
        }?.key)
        try body.run([.draw(.rectangle(center: Vec3(2, 1, 3), width: 1, height: 2), on: .id(front)),
                      .pushPull(.last, by: -0.2, newFace: false)])
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 30 - 0.4, 1e-9))
        #expect(try Self.refusal(#"{"steps": [{"line": 3, "points": [[0, 0, 0]]}]}"#)?.contains("two") == true)
        #expect(try Self.refusal(#"{"steps": [{"erase": [0, 0]}]}"#)?.contains("[x, y, z]") == true)
    }

    @Test("A rectangle on a wall runs across and up the wall")
    func aRectangleOnAWallStandsUp() throws {
        var body = ModelerBody()
        _ = try body.run(Self.call(#"""
            {"steps": [
              {"draw": "rectangle", "on": "ground", "center": [0, 0, 0], "width": 4, "height": 2},
              {"pushPull": "last", "distance": 3}
            ]}
            """#).steps)
        let front = try #require(ModelerRead(body).faces.first { $0.facing.map { Self.near($0[2], 1) } ?? false })
        #expect(Self.near(front.center[1], 1.5))
        // A door: 1 wide, 2 high, its foot 0.25 above the floor.
        let made = try body.run([.draw(.rectangle(center: Vec3(0, 1.25, 1), width: 1, height: 2), on: .id(front.id))])
        let door = try #require(made.first)
        let doorRead = try #require(ModelerRead(body).faces.first { $0.id == door })
        #expect(Self.near(doorRead.area, 2, 1e-9))
        #expect(Self.near(doorRead.size[0], 1, 1e-9) && Self.near(doorRead.size[1], 2, 1e-9))
    }

    @Test("A polygon drawn in the air stands in its own plane, and pulled out it is a roof sitting on the walls")
    func aPolygonInTheAirMakesARoof() throws {
        // A 4 by 3 block 2.5 high, then a gable roof's end drawn standing
        // 0.3 beyond its left wall, a millimetre above the walls' top (a
        // solid pulled while touching another is stopped where it touches) (eaves 0.3 out, a 0.2 fascia, the ridge
        // at 3.7 over the middle), anticlockwise seen from +x, pulled 4.6
        // along x so it overhangs both ends by 0.3.
        let call = try Self.call(#"""
            {"steps": [
              {"draw": "rectangle", "on": "ground", "center": [2, 0, 1.5], "width": 4, "height": 3},
              {"pushPull": "last", "distance": 2.5},
              {"draw": "polygon", "on": "air", "points": [[-0.3, 2.501, -0.3], [-0.3, 2.7, -0.3], [-0.3, 3.7, 1.5], [-0.3, 2.7, 3.3], [-0.3, 2.501, 3.3]]},
              {"pushPull": "last", "distance": 4.6}
            ]}
            """#)
        #expect(call.steps[2] == .draw(.polygon([Vec3(-0.3, 2.501, -0.3), Vec3(-0.3, 2.7, -0.3), Vec3(-0.3, 3.7, 1.5),
                                                Vec3(-0.3, 2.7, 3.3), Vec3(-0.3, 2.501, 3.3)]), on: .air))
        var body = ModelerBody()
        let made = try body.run(call.steps)
        #expect(body.check().isEmpty)
        // The end drawn in the air stands where it was drawn, looking +x.
        let read = ModelerRead(body)
        let roofEnd = try #require(read.faces.first { $0.id == made[2] })
        #expect(roofEnd.facing.map { Self.near($0[0], 1) } ?? false)
        // Block plus the roof's profile (3.6 by 0.2 band plus the triangle
        // 3.6 wide and 1 high) times its length.
        let profile = 3.6 * 0.199 + 0.5 * 3.6 * 1.0
        #expect(Self.near(body.volume(detail: .exact), 4 * 3 * 2.5 + profile * 4.6, 1e-6))
        let (lo, hi) = try #require(body.bounds(detail: .exact))
        #expect(Self.near(lo.x, -0.3) && Self.near(hi.x, 4.3) && Self.near(hi.y, 3.7) && Self.near(lo.z, -0.3))
        // Two sloping faces, each looking up and out.
        let slopes = read.faces.filter { f in f.facing.map { $0[1] > 0.1 && $0[1] < 0.99 } ?? false }
        #expect(slopes.count == 2)
        // A pull that would take a shape drawn in the air into the block
        // stops at its wall.
        var beside = ModelerBody()
        let floor = try beside.run(Self.call(#"""
            {"steps": [
              {"draw": "rectangle", "on": "ground", "center": [2, 0, 1.5], "width": 4, "height": 3},
              {"pushPull": "last", "distance": 2.5},
              {"draw": "polygon", "on": "air", "points": [[-1, 1, 1], [-1, 2, 1], [-1, 2, 2], [-1, 1, 2]]}
            ]}
            """#).steps)
        let square = try #require(floor.last)
        do {
            try beside.run([.pushPull(.id(square), by: 3, newFace: false)])
            Issue.record("a square pulled through the wall should stop at it")
        } catch let failure as ModelerStepFailure {
            guard case .blocked(let at)? = failure.reason else {
                Issue.record("expected blocked, got \(String(describing: failure.reason))")
                return
            }
            #expect(Self.near(at, 1, 1e-6))
        }
        // A rectangle or circle in the air has no plane to stand in: refused.
        #expect(try Self.refusal(#"{"steps": [{"draw": "rectangle", "on": "air", "center": [0,1,0], "width": 1, "height": 1}]}"#) != nil)
    }

    @Test("The body reads back face by face with where each is and which way it looks")
    func theBodyReadsBack() throws {
        var body = ModelerBody()
        _ = try body.run(Self.call(#"{"steps": [{"draw": "rectangle", "on": "ground", "center": [2,0,1.5], "width": 4, "height": 3}, {"pushPull": "last", "distance": 2.5}]}"#).steps)
        let read = ModelerRead(body)
        #expect(read.faces.count == 6)
        let top = try #require(read.faces.first { $0.facing.map { Self.near($0[1], 1) } ?? false })
        #expect(Self.near(top.center[0], 2) && Self.near(top.center[1], 2.5) && Self.near(top.center[2], 1.5))
        #expect(Self.near(top.area, 12))
        #expect(Self.near(read.volume, 30, 1e-6))
        #expect(read.bounds.min == [0, 0, 0] && read.bounds.max == [4, 2.5, 3])
        let json = try JSONEncoder().encode(read)
        #expect(String(decoding: json, as: UTF8.self).contains("\"facing\""))
    }

    // MARK: Where a body lives

    @Test("A body is kept as bytes and comes back the same")
    func aBodyRoundTrips() throws {
        var body = ModelerBody()
        _ = try body.run(Self.call(Self.house).steps)
        let back = try #require(ModelerBody(stored: body.stored()))
        #expect(back == body)
        #expect(ModelerBody(stored: Data("nope".utf8)) == nil)
    }

    @Test("A model layer remembers its modelled body by ref, and older documents still open")
    func modelContentKeepsTheBody() throws {
        let ref = ModelRef(fileExtension: ModeledSolid.fileExtension)
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        content.modeled = ModeledSolid(body: ref, colorHex: "#C8B8A0")
        let back = try JSONDecoder().decode(ModelContent.self, from: JSONEncoder().encode(content))
        #expect(back.modeled?.body == ref)
        let old = try JSONDecoder().decode(ModelContent.self, from: JSONEncoder().encode(ModelContent(asset: ModelRef(fileExtension: "usdz"))))
        #expect(old.modeled == nil)
    }

    @Test("A model still being made stays on the picture as it grows, its near end too")
    func newModelStaysOnThePicture() {
        let canvas = CGSize(width: 1920, height: 1080)
        // A sheet as wide and tall as `box` at 100 points a metre, `depth` deep.
        func bounds(_ box: CGRect, depth: Double) -> (Vec3, Vec3) {
            (Vec3(0, 0, 0), Vec3(Double(box.width) / 100, Double(box.height) / 100, depth))
        }
        func fitted(_ box: CGRect, depth: Double = 0) -> CGRect { ModelerPlacement.fitted(box, bounds: bounds(box, depth: depth), in: canvas) }
        let inside = CGRect(x: 400, y: 100, width: 800, height: 900)
        #expect(fitted(inside) == inside)
        // Four times too tall: four fifths of the picture's height, in the
        // middle, the same shape.
        #expect(fitted(CGRect(x: -700, y: -1500, width: 3240, height: 4320)) == CGRect(x: 636, y: 108, width: 648, height: 864))
        // Small enough but off the edge: moved, not shrunk.
        #expect(fitted(CGRect(x: 1700, y: 100, width: 400, height: 300)) == CGRect(x: 760, y: 390, width: 400, height: 300))
        // Its box fits, but its near end is drawn past the top.
        let deep = fitted(inside, depth: 14)
        let k = Double(deep.height / inside.height), eye = Projection3D(camera: nil, canvas: canvas).eyeDistance
        let drawn = Double(deep.height) * eye / (eye - 700 * k)
        #expect(k < 1 && abs(drawn - 864) < 2, "the near end is drawn \(drawn) tall")
        #expect(abs(deep.midX - 960) <= 1 && abs(deep.midY - 540) <= 1)
        #expect(ModelerPlacement.fitted(inside, bounds: bounds(inside, depth: 1), in: .zero) == inside)
    }

    @Test("A body that grows keeps its size on the canvas and its place")
    func theBoxFollowsTheBody() {
        // 4 wide, 2.5 tall at 100 points a metre, sitting on y = 350.
        let old = CGRect(x: 100, y: 100, width: 400, height: 250)
        let oldBounds = (Vec3(0, 0, 0), Vec3(4, 2.5, 3))
        // Grows 1 up: the bottom stays put, it grows up by 100 points.
        let taller = ModelerPlacement.frame(old, from: oldBounds, to: (Vec3(0, 0, 0), Vec3(4, 3.5, 3)))
        #expect(taller == CGRect(x: 100, y: 0, width: 400, height: 350))
        // Grows 2 to the right: the left edge stays put.
        let wider = ModelerPlacement.frame(old, from: oldBounds, to: (Vec3(0, 0, 0), Vec3(6, 2.5, 3)))
        #expect(wider == CGRect(x: 100, y: 100, width: 600, height: 250))
        // A flat face alone still gets a box a point high, at the same scale.
        let flat = ModelerPlacement.frame(old, from: oldBounds, to: (Vec3(0, 0, 0), Vec3(4, 0, 3)))
        #expect(flat.width == 400 && flat.height >= 1)
        #expect(ModelerPlacement.pointsPerUnit(old, bounds: oldBounds) == 100)
    }

    @Test("Move, rotate and scale read as steps, with copies spaced or dividing, and run as the person's tools do")
    func movesRotatesAndScales() throws {
        let row = try Self.call(#"{"steps": [{"move": 9, "by": [1, 0, 0], "copies": 5}]}"#)
        #expect(row.steps == [.transform([.face(9)], .move(Vec3(1, 0, 0)), copies: [1, 2, 3, 4, 5])])
        let split = try Self.call(#"{"steps": [{"move": [9, 10], "edges": [3], "by": [0, 0, 4], "between": 4}]}"#)
        #expect(split.steps == [.transform([.face(9), .face(10), .edge(3)], .move(Vec3(0, 0, 4)), copies: [0.25, 0.5, 0.75, 1])])
        let turn = try Self.call(#"{"steps": [{"rotate": "last", "whole": true, "center": [0, 0, 0], "angle": 90, "copies": 3}]}"#)
        #expect(turn.steps == [.transformSolid(.last, .rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 90), copies: [1, 2, 3])])
        let grow = try Self.call(#"{"steps": [{"scale": 4, "center": [0, 0, 0], "factor": [2, 1, 1]}]}"#)
        #expect(grow.steps == [.transform([.face(4)], .scale(centre: .zero, factors: Vec3(2, 1, 1)), copies: [])])
        #expect(try Self.refusal(#"{"steps": [{"move": 9}]}"#)?.contains("by") == true)
        #expect(try Self.refusal(#"{"steps": [{"scale": 9, "center": [0,0,0], "factor": 2, "copies": 2}]}"#)?.contains("no copies") == true)
        #expect(try Self.refusal(#"{"steps": [{"rotate": 9, "center": [0,0,0]}]}"#)?.contains("angle") == true)

        // A box, its top lifted, then the whole box copied twice along x.
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 2, height: 2), on: nil), .pushPull(.last, by: 1, newFace: false)])
        let top = try #require(ModelerTransformTests.top(body))
        let more = try Self.call(#"{"steps": [{"move": \#(top), "by": [0, 1, 0]}, {"move": \#(top), "whole": true, "by": [3, 0, 0], "copies": 2}]}"#)
        try body.run(more.steps)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 24))
        // A face that is not there says so.
        var again = body
        #expect(throws: ModelerStepFailure.self) { try again.run([.transform([.face(9_999)], .move(Vec3(1, 0, 0)))]) }
    }
}
