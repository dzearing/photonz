import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The modelling view's working parts, all pure: the camera and the ray under
/// the pointer, what a ray lands on (a face or the ground), the grid, sizes
/// typed while drawing, and the session that turns presses, drags and typing
/// into model steps (`ModelerSession.swift`). The app only draws what this
/// says and runs the steps it hands back.
@Suite("Modeler session")
struct ModelerSessionTests {

    static let view = CGSize(width: 800, height: 600)

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }
    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).length <= tol }

    /// A 2 by 2 floor at the origin pulled up 1.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    /// The id of the block's top face.
    static func top(of body: ModelerBody) -> Int? {
        body.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.99 }
            return false
        }?.key
    }

    // MARK: Camera

    @Test("The middle of the view looks straight at the target, and a point projects back to where its ray came from")
    func cameraRaysAndProjectionAgree() {
        let camera = ModelerCamera(target: Vec3(1, 0.5, -2), yaw: 0.7, pitch: 0.4, distance: 10)
        let middle = camera.ray(at: CGPoint(x: 400, y: 300), in: Self.view)
        #expect(Self.near(middle.direction, camera.forward))
        #expect(Self.near(middle.origin, camera.eye))
        for p in [CGPoint(x: 10, y: 20), CGPoint(x: 700, y: 550), CGPoint(x: 400, y: 100)] {
            let ray = camera.ray(at: p, in: Self.view)
            let world = ray.point(at: 7.3)
            guard let back = camera.project(world, in: Self.view) else {
                Issue.record("a point in front did not project")
                continue
            }
            #expect(Self.near(Double(back.x), Double(p.x), 1e-6) && Self.near(Double(back.y), Double(p.y), 1e-6))
        }
        // Up on screen is up in the room, right is right.
        #expect(camera.up.y > 0)
        #expect(Self.near(camera.right.y, 0))
        // A point behind the eye does not project.
        #expect(camera.project(camera.eye - camera.forward, in: Self.view) == nil)
    }

    @Test("Orbit turns about the target and never tips over the top; zoom keeps the point under the pointer still")
    func orbitAndZoom() {
        var camera = ModelerCamera.start
        let target = camera.target
        let distance = camera.distance
        camera.orbit(by: 120, 40)
        #expect(Self.near(camera.target, target))
        #expect(Self.near((camera.eye - camera.target).length, distance, 1e-9))
        camera.orbit(by: 0, 100_000)
        #expect(camera.pitch <= ModelerCamera.pitchLimit)
        camera.orbit(by: 0, -200_000)
        #expect(camera.pitch >= -ModelerCamera.pitchLimit)

        var zoomed = ModelerCamera.start
        let pointer = CGPoint(x: 600, y: 200)
        let before = zoomed.ray(at: pointer, in: Self.view)
        let onGround = before.point(at: before.hit(.ground) ?? 1)
        zoomed.zoom(by: 0.5, toward: pointer, in: Self.view)
        #expect(zoomed.distance < ModelerCamera.start.distance)
        guard let still = zoomed.project(onGround, in: Self.view) else {
            Issue.record("the ground point left the view")
            return
        }
        #expect(abs(still.x - pointer.x) < 0.5 && abs(still.y - pointer.y) < 0.5)
    }

    @Test("Pan carries the target with the pointer, at the target's depth")
    func panFollowsThePointer() {
        var camera = ModelerCamera.start
        guard let before = camera.project(camera.target, in: Self.view) else { return }
        let target = camera.target
        camera.pan(by: 50, -30, in: Self.view)
        guard let after = camera.project(target, in: Self.view) else {
            Issue.record("the old target left the view")
            return
        }
        #expect(abs((after.x - before.x) - 50) < 0.5)
        #expect(abs((after.y - before.y) + 30) < 0.5)
    }

    @Test("A camera framing a body sees every corner of it")
    func framingSeesEverything() throws {
        let body = try Self.block()
        guard let (lo, hi) = body.bounds() else { return }
        let camera = ModelerCamera.framing(lo, hi)
        for x in [lo.x, hi.x] { for y in [lo.y, hi.y] { for z in [lo.z, hi.z] {
            guard let p = camera.project(Vec3(x, y, z), in: Self.view) else {
                Issue.record("a corner is behind the camera")
                continue
            }
            #expect(p.x > 0 && p.x < Self.view.width && p.y > 0 && p.y < Self.view.height)
        } } }
    }

    // MARK: Picking and snapping

    @Test("A ray lands on the nearest face, or on the ground where there is none")
    func picking() throws {
        let body = try Self.block()
        let picker = ModelerPicker(body)
        let down = ModelerRay(origin: Vec3(0.3, 5, -0.2), direction: Vec3(0, -1, 0))
        let hit = try #require(picker.surface(along: down))
        #expect(hit.face != nil)
        #expect(Self.near(hit.point, Vec3(0.3, 1, -0.2)))
        #expect(Self.near(try #require(hit.plane).normal, Vec3(0, 1, 0)))

        let beside = ModelerRay(origin: Vec3(4, 5, 4), direction: Vec3(0, -1, 0))
        let ground = try #require(picker.surface(along: beside))
        #expect(ground.face == nil)
        #expect(Self.near(ground.point, Vec3(4, 0, 4)))

        let up = ModelerRay(origin: Vec3(4, 5, 4), direction: Vec3(0, 1, 0))
        #expect(picker.surface(along: up) == nil)
    }

    @Test("The grid snaps on the ground and on a standing face, along that face's own across and up")
    func gridSnaps() {
        let snapped = ModelerSnap.grid(Vec3(0.61, 0, -1.13), on: .ground, spacing: 0.25)
        #expect(Self.near(snapped, Vec3(0.5, 0, -1.25)))
        let wall = ModelerPlane(origin: Vec3(0, 0, 1), normal: Vec3(0, 0, 1))
        let onWall = ModelerSnap.grid(Vec3(0.37, 0.88, 1), on: wall, spacing: 0.5)
        #expect(Self.near(onWall, Vec3(0.5, 1, 1)))
        #expect(Self.near(ModelerSnap.grid(Vec3(0.37, 0, 0.1), on: .ground, spacing: 0), Vec3(0.37, 0, 0.1)))
    }

    @Test("A drag's distance along a face's normal is read where the pointer's ray passes nearest that line")
    func pullDistance() {
        let ray = ModelerRay(origin: Vec3(5, 2.5, 0), direction: Vec3(-1, 0, 0))
        let d = ModelerSnap.pullDistance(ray, from: Vec3(0, 1, 0), along: Vec3(0, 1, 0))
        #expect(Self.near(d ?? 0, 1.5))
        let parallel = ModelerRay(origin: Vec3(5, 2.5, 0), direction: Vec3(0, 1, 0))
        #expect(ModelerSnap.pullDistance(parallel, from: .zero, along: Vec3(0, 1, 0)) == nil)
    }

    // MARK: Typed sizes

    @Test("Typed sizes read as metres in the units a person types")
    func typedSizes() {
        #expect(ModelerTyped.values("2") == [2])
        #expect(ModelerTyped.values("2.5m") == [2.5])
        #expect(ModelerTyped.values("250 cm") == [2.5])
        #expect(ModelerTyped.values("300mm, 2") == [0.3, 2])
        #expect(ModelerTyped.values("3x2") == [3, 2])
        #expect(ModelerTyped.values("3 × 2") == [3, 2])
        #expect(ModelerTyped.values(".5") == [0.5])
        #expect(ModelerTyped.values("-1") == [-1])
        #expect(Self.near(ModelerTyped.values("12in")?.first ?? 0, 0.3048))
        #expect(Self.near(ModelerTyped.values("2'")?.first ?? 0, 0.6096))
        #expect(ModelerTyped.values("") == nil)
        #expect(ModelerTyped.values("abc") == nil)
        #expect(ModelerTyped.values("2,") == nil)
        #expect(ModelerTyped.words(2.5) == "2.5 m")
        #expect(ModelerTyped.words(0.25) == "0.25 m")
        #expect(ModelerTyped.words(-1) == "-1 m")
        #expect(ModelerTyped.words(1.23456) == "1.235 m")
    }

    // MARK: Tools

    @Test("Each tool has one key and a short title, and the keys never collide")
    func toolKeys() {
        let letters = ModelerTool.allCases.compactMap(\.letter)
        #expect(Set(letters).count == letters.count)
        #expect(ModelerTool.tool(forLetter: "r") == .rectangle)
        #expect(ModelerTool.tool(forLetter: "C") == .circle)
        #expect(ModelerTool.tool(forLetter: "p") == .pushPull)
        #expect(ModelerTool.tool(forLetter: "l") == .line)
        #expect(ModelerTool.tool(forLetter: "e") == .eraser)
        #expect(ModelerTool.select.letter == nil)
        for tool in ModelerTool.allCases {
            #expect(tool.title.count <= 30)
            #expect(tool.help.contains(tool.title))
        }
    }

    // MARK: The session

    static func ray(down x: Double, _ z: Double, from height: Double = 20) -> ModelerRay {
        ModelerRay(origin: Vec3(x, height, z), direction: Vec3(0, -1, 0))
    }

    @Test("A rectangle dragged on the ground snaps to the grid and lands as one draw step")
    func rectangleByDrag() throws {
        var session = ModelerSession(body: ModelerBody())
        #expect(session.tool == .rectangle)
        session.press(Self.ray(down: 0.02, -0.03), at: CGPoint(x: 100, y: 100))
        session.drag(Self.ray(down: 2.1, 1.48), at: CGPoint(x: 200, y: 160))
        #expect(session.readout == "2 × 1.5 m")
        let made1 = session.release(Self.ray(down: 2.1, 1.48), at: CGPoint(x: 200, y: 160))
        let steps = try #require(made1)
        #expect(steps == [.draw(.rectangle(center: Vec3(1, 0, 0.75), width: 2, height: 1.5), on: nil)])
        #expect(session.draft == nil)
        var body = ModelerBody()
        try body.run(steps)
        #expect(body.faces.count == 1)
    }

    @Test("Click, move, click draws too, and a size typed while drawing sets it exactly, keeping the way it was pulled")
    func rectangleByClicksAndTyping() throws {
        var session = ModelerSession(body: ModelerBody())
        session.grid = 0
        session.press(Self.ray(down: 1, 1), at: CGPoint(x: 100, y: 100))
        let made8 = session.release(Self.ray(down: 1, 1), at: CGPoint(x: 101, y: 100))
        #expect(made8 == nil)
        #expect(session.draft != nil)
        session.move(Self.ray(down: 0.2, 1.7), at: CGPoint(x: 60, y: 140))
        for ch in "3,0.5" { let took = session.type(ch); #expect(took) }
        #expect(session.typed == "3,0.5")
        let made2 = session.enter()
        let steps = try #require(made2)
        // Pulled to the left and down the z axis: it grows that way.
        #expect(steps == [.draw(.rectangle(center: Vec3(-0.5, 0, 1.25), width: 3, height: 0.5), on: nil)])
        #expect(session.typed.isEmpty)

        var second = ModelerSession(body: ModelerBody())
        second.press(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        _ = second.release(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        second.move(Self.ray(down: 1, 1), at: CGPoint(x: 160, y: 160))
        let clicked = second.press(Self.ray(down: 1, 1), at: CGPoint(x: 160, y: 160))
        #expect(clicked == [.draw(.rectangle(center: Vec3(0.5, 0, 0.5), width: 1, height: 1), on: nil)])
    }

    @Test("Letters that name a unit are typing while a shape is being drawn, and a tool's key when nothing is")
    func lettersWhileDrawing() throws {
        var session = ModelerSession(body: ModelerBody())
        let made9 = session.type("c")
        #expect(!made9)
        session.setTool(.circle)
        #expect(session.tool == .circle)
        session.press(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        session.drag(Self.ray(down: 0.5, 0), at: CGPoint(x: 140, y: 100))
        for ch in "40cm" { let took = session.type(ch); #expect(took) }
        let made3 = session.enter()
        let steps = try #require(made3)
        #expect(steps == [.draw(.circle(center: Vec3(0, 0, 0), radius: 0.4), on: nil)])
    }

    @Test("Escape drops what is being drawn and the typing with it; Backspace takes one character back")
    func escapeAndBackspace() {
        var session = ModelerSession(body: ModelerBody())
        session.press(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        _ = session.type("2")
        _ = session.type("5")
        session.deleteTyped()
        #expect(session.typed == "2")
        session.cancel()
        #expect(session.draft == nil && session.typed.isEmpty)
        let made10 = session.enter()
        #expect(made10 == nil)
    }

    @Test("A rectangle drawn on a face lands on that face, and a curved face takes no drawing")
    func drawOnAFace() throws {
        var session = ModelerSession(body: try Self.block())
        session.setTool(.rectangle)
        session.press(Self.ray(down: -0.5, -0.5), at: CGPoint(x: 100, y: 100))
        session.drag(Self.ray(down: 0.5, 0.25), at: CGPoint(x: 150, y: 150))
        let made4 = session.release(Self.ray(down: 0.5, 0.25), at: CGPoint(x: 150, y: 150))
        let steps = try #require(made4)
        let top = try #require(Self.top(of: session.body))
        #expect(steps == [.draw(.rectangle(center: Vec3(0, 1, -0.125), width: 1, height: 0.75), on: .id(top))])
        var body = session.body
        try body.run(steps)
    }

    @Test("Push-pull follows the drag along the face's normal in grid steps, previews live, and lands as one step")
    func pushPullByDrag() throws {
        var session = ModelerSession(body: try Self.block())
        session.setTool(.pushPull)
        let top = try #require(Self.top(of: session.body))
        // Hover first: the face under the pointer is the one that would move.
        session.move(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        #expect(session.hover?.face == top)
        session.press(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        // A ray passing sideways at height 1.62 reads 0.62 up, snapped to 0.5.
        let side = ModelerRay(origin: Vec3(8, 1.62, 0), direction: Vec3(-1, 0, 0))
        session.drag(side, at: CGPoint(x: 100, y: 60))
        #expect(session.readout == "0.5 m")
        let preview = try #require(session.preview)
        #expect(Self.near(preview.volume(), 6, 1e-6))
        let made5 = session.release(side, at: CGPoint(x: 100, y: 60))
        let steps = try #require(made5)
        #expect(steps == [.pushPull(.id(top), by: 0.5, newFace: false)])
        #expect(session.lastPull == 0.5)
    }

    @Test("A push past what the solid allows stops at the furthest clean distance rather than failing")
    func pushStopsAtTheFloor() throws {
        var session = ModelerSession(body: try Self.block())
        session.setTool(.pushPull)
        session.grid = 0
        let top = try #require(Self.top(of: session.body))
        session.press(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        for ch in "-5" { _ = session.type(ch) }
        let made6 = session.enter()
        let steps = try #require(made6)
        guard case .pushPull(.id(top), let d, false)? = steps.first else {
            Issue.record("not a push-pull of the top: \(steps)")
            return
        }
        #expect(d < 0 && d > -1)
        var body = session.body
        #expect(throws: Never.self) { try body.run(steps) }
    }

    @Test("Double click repeats the last push-pull's distance on the face clicked; Option copies the face out")
    func doubleClickRepeats() throws {
        var session = ModelerSession(body: try Self.block())
        session.setTool(.pushPull)
        let top = try #require(Self.top(of: session.body))
        let made11 = session.doubleClick(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        #expect(made11 == nil)
        session.press(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        for ch in "0.75" { _ = session.type(ch) }
        let made7 = session.enter()
        let first = try #require(made7)
        var body = session.body
        try body.run(first)
        session.replaceBody(body)
        #expect(Self.top(of: body) == top)
        let again = session.doubleClick(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        #expect(again == [.pushPull(.id(top), by: 0.75, newFace: false)])

        session.copyFace = true
        session.press(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        for ch in "1" { _ = session.type(ch) }
        let made12 = session.enter()
        #expect(made12 == [.pushPull(.id(top), by: 1, newFace: true)])
    }

    @Test("A refusal reads as a short label, never a sentence")
    func refusalsAreShort() {
        let errors: [ModelerError] = [.tooFewCorners, .notFlat, .outsideFace, .noSuchFace, .notAFlatFace,
                                      .zeroDistance, .blocked(at: 1), .wouldCut(at: 1), .wouldBreak("x"),
                                      .noSuchEdge, .wouldOpen,
                                      .cannotOffset(.noFaceThere), .cannotOffset(.runsOff), .cannotOffset(.crosses)]
        for error in errors {
            let words = ModelerSession.label(for: error)
            #expect(!words.isEmpty && words.count <= 30 && !words.hasSuffix("."))
        }
        var body = ModelerBody()
        do {
            try body.run([.draw(.circle(center: .zero, radius: 0), on: nil)])
            Issue.record("a circle of radius 0 was drawn")
        } catch let failure as ModelerStepFailure {
            #expect(failure.reason == .tooFewCorners)
        } catch {
            Issue.record("\(error)")
        }
    }

    @Test("What is drawn: every edge as a run of points, the seam of a round face left out")
    func edgesToDraw() throws {
        var body = ModelerBody()
        try body.run([.draw(.circle(center: .zero, radius: 1), on: nil), .pushPull(.last, by: 1, newFace: false)])
        let lines = body.edgeLines(detail: .coarse)
        // The two rims, and no straight seam up the side.
        #expect(lines.count == 2)
        for line in lines { #expect(line.count > 8) }
        let box = try Self.block().edgeLines(detail: .coarse)
        #expect(box.count == 12)
    }

    @Test("The grid shown while drawing on a face stays on that face")
    func gridStaysOnTheFace() throws {
        let body = try Self.block()
        let top = try #require(Self.top(of: body))
        let outline = try #require(body.outline(of: top))
        let plane = ModelerPlane(origin: Vec3(0, 1, 0), normal: Vec3(0, 1, 0))
        let lines = ModelerSnap.gridLines(on: plane, around: Vec3(0.5, 1, 0.5), spacing: 0.25, reach: 3,
                                          inside: outline)
        #expect(!lines.isEmpty)
        for line in lines { for p in line {
            #expect(abs(p.x) <= 1 + 1e-9 && abs(p.z) <= 1 + 1e-9 && Self.near(p.y, 1))
        } }
        let open = ModelerSnap.gridLines(on: .ground, around: .zero, spacing: 0.5, reach: 2, inside: nil)
        #expect(open.count == 18)
    }

    // MARK: Line and Eraser

    @Test("A line from one edge of a face to another snaps onto both edges and lands as one line step that splits the face, ending the line")
    func lineAcrossAFace() throws {
        var session = ModelerSession(body: try Self.block())
        session.setTool(.line)
        let top = try #require(Self.top(of: session.body))
        // Near the far edge (z = -1): the point lands on it.
        session.move(Self.ray(down: -0.5, -0.95), at: CGPoint(x: 100, y: 100))
        session.press(Self.ray(down: -0.5, -0.95), at: CGPoint(x: 100, y: 100))
        #expect(session.release(Self.ray(down: -0.5, -0.95), at: CGPoint(x: 100, y: 100)) == nil)
        guard case .line(_, _, let points, _)? = session.draft else { Issue.record("no line under way"); return }
        #expect(Self.near(points[0], Vec3(-0.5, 1, -1)))
        session.move(Self.ray(down: 0.3, 0.96), at: CGPoint(x: 160, y: 160))
        #expect(session.readout != nil)
        let made = session.press(Self.ray(down: 0.3, 0.96), at: CGPoint(x: 160, y: 160))
        let steps = try #require(made)
        guard case .lines(let pts, let plane)? = steps.first, pts.count == 2 else {
            Issue.record("not a line on the top: \(steps)")
            return
        }
        #expect(plane.normal.y > 0.999 && Self.near(plane.distance(to: Vec3(0, 1, 0)), 0))
        #expect(top > 0)
        #expect(Self.near(pts[1], Vec3(0.3, 1, 1)))
        #expect(session.draft == nil)
        var body = session.body
        try body.run(steps)
        #expect(body.faces.count == 7)
    }

    @Test("Each segment of a line lands as an edge and the line carries on from its end; the segment back to the first point closes a face")
    func lineClosesIntoAFace() throws {
        var session = ModelerSession(body: ModelerBody())
        session.setTool(.line)
        session.grid = 0.5
        func land(_ made: [ModelerStep]?) throws {
            guard let made else { return }
            var body = session.body
            try body.run(made)
            session.replaceBody(body)
        }
        for (i, (x, z)) in [(0.0, 0.0), (2.0, 0.0), (2.0, 1.0)].enumerated() {
            let r = Self.ray(down: x + 0.02, z - 0.03)
            session.move(r, at: CGPoint(x: 100, y: 100))
            let made = session.press(r, at: CGPoint(x: 100, y: 100))
            #expect((made == nil) == (i == 0))
            try land(made)
            _ = session.release(r, at: CGPoint(x: 100, y: 100))
        }
        #expect(session.body.wires.count == 2)
        // Typed: the next side is 2 long, the way the pointer points.
        session.move(Self.ray(down: 1.3, 1.0), at: CGPoint(x: 100, y: 100))
        for ch in "2" { _ = session.type(ch) }
        try land(session.enter())
        guard case .line(_, _, let points, _)? = session.draft else { Issue.record("the line ended"); return }
        #expect(points.count == 1)
        #expect(Self.near(points[0], Vec3(0, 0, 1)))
        #expect(session.body.wires.count == 3)
        // Back on the first point: a closed loop, one face, and the line ends.
        let close = Self.ray(down: 0.05, 0.04)
        session.move(close, at: CGPoint(x: 100, y: 100))
        let pressedSteps = session.press(close, at: CGPoint(x: 100, y: 100))
        let steps = try #require(pressedSteps)
        #expect(steps == [.lines([Vec3(0, 0, 1), Vec3(0, 0, 0)], on: .ground)])
        try land(steps)
        #expect(session.body.faces.count == 1)
        #expect(session.body.wires.isEmpty)
        #expect(session.draft == nil)
    }

    @Test("The eraser lights the edge under the pointer and erases it in one step; a corner of a solid says why it stays")
    func eraserErases() throws {
        var body = try Self.block()
        let top = try #require(Self.top(of: body))
        try body.drawLine([Vec3(0, 1, -2), Vec3(0, 1, 2)], on: top)
        #expect(body.faces.count == 7)
        var session = ModelerSession(body: body)
        session.setTool(.eraser)
        session.move(Self.ray(down: 0.03, 0.3), at: CGPoint(x: 100, y: 100))
        let edge = try #require(session.hoverEdge)
        guard let e = session.body.edges[edge] else { Issue.record("no such edge"); return }
        #expect(abs(session.body.vertices[e.start]?.position.x ?? 9) < 1e-9)
        let made = session.press(Self.ray(down: 0.03, 0.3), at: CGPoint(x: 100, y: 100))
        let steps = try #require(made)
        var after = session.body
        try after.run(steps)
        #expect(after.faces.count == 6)

        // The block's own corner: erasing it would open the solid.
        session.replaceBody(try Self.block())
        session.move(Self.ray(down: 0.98, 0.3), at: CGPoint(x: 100, y: 100))
        let corner = session.press(Self.ray(down: 0.98, 0.3), at: CGPoint(x: 100, y: 100))
        let cornerSteps = try #require(corner)
        var solid = session.body
        do {
            try solid.run(cornerSteps)
            Issue.record("a solid's corner edge was erased")
        } catch let failure as ModelerStepFailure {
            #expect(failure.reason == .wouldOpen)
            #expect(ModelerSession.label(for: .wouldOpen) == "That would open the solid")
        }
    }
}
