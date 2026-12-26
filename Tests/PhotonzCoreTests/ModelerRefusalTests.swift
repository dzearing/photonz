import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// What a person is told when the tool in hand cannot do what they are
/// asking of it: while they ask, not after they press Return, and never
/// nothing at all (found by hand on 2026-12-25).
@Suite("Modeler tools say why, as it happens")
struct ModelerRefusalTests {
    static let at = CGPoint(x: 100, y: 100), away = CGPoint(x: 240, y: 100)

    static func ray(_ from: Vec3, to p: Vec3) -> ModelerRay {
        ModelerRay(origin: from, direction: (p - from).normalized)
    }

    static let eye = Vec3(6, 6, 9)

    static func session(_ start: ComboStart, _ tool: ModelerTool) throws -> ModelerSession {
        var s = ModelerSession(body: try start.body())
        s.grid = 0.25
        s.setTool(tool)
        return s
    }

    /// The side of the cylinder nearest the eye, half way up.
    static let side = Vec3(1 + 0.8 * 0.53, 0.75, 1 + 0.8 * 0.848)

    // MARK: A press that starts nothing

    @Test("A press a tool can do nothing with says what it wants", arguments: [
        (ModelerTool.pushPull, "Click a flat face"), (.offset, "Click a flat face"), (.rectangle, "Draw on a flat face"),
        (.circle, "Draw on a flat face"), (.path, "Draw on a flat face"), (.helix, "Draw on a flat face"),
        (.pen, "Draw on a flat face"), (.line, "Draw on a flat face"), (.protractor, "Click a flat face"),
        (.followPath, "Click a flat face"), (.bevel, "Curved edges can't be rounded"),
    ])
    func curvedSide(_ tool: ModelerTool, _ words: String) throws {
        var s = try Self.session(.cylinder, tool)
        let r = Self.ray(Self.eye, to: Self.side)
        s.move(r, at: Self.at)
        #expect(s.refusal == nil)
        let steps = s.press(r, at: Self.at)
        #expect(steps == nil)
        #expect(s.draft == nil)
        #expect(s.refusal == words)
        #expect(words.count <= 30)
        // Still there when the button comes up, gone when the pointer goes on
        // to a face the tool can use.
        _ = s.release(r, at: Self.at)
        #expect(s.refusal == words)
        s.move(Self.ray(Self.eye, to: Vec3(1, 1.5, 1)), at: Self.away)
        #expect(s.refusal == nil)
    }

    @Test("The next press, another tool or Escape takes the words away")
    func wordsGo() throws {
        let r = Self.ray(Self.eye, to: Self.side)
        var s = try Self.session(.cylinder, .pushPull)
        _ = s.press(r, at: Self.at)
        #expect(s.refusal != nil)
        s.cancel()
        #expect(s.refusal == nil)
        _ = s.press(r, at: Self.at)
        s.setTool(.move)
        #expect(s.refusal == nil)
        s.setTool(.pushPull)
        _ = s.press(r, at: Self.at)
        _ = s.press(Self.ray(Self.eye, to: Vec3(1, 1.5, 1)), at: Self.at)
        #expect(s.refusal == nil)
        #expect(s.draft != nil)
    }

    @Test("A size typed after a press that started nothing is not read as keys")
    func typedAfterRefused() throws {
        var s = try Self.session(.cylinder, .pushPull)
        // With nothing refused a letter is a tool's.
        let before = s.type("m")
        #expect(!before)
        _ = s.press(Self.ray(Self.eye, to: Self.side), at: Self.at)
        for ch in "100mm" {
            let took = s.type(ch)
            #expect(took, "\(ch)")
        }
        #expect(s.typed.isEmpty)
        // The size is whole: the next letter is a tool's.
        let next = s.type("m")
        #expect(!next)
        // A letter straight after the press is still a tool's.
        _ = s.press(Self.ray(Self.eye, to: Self.side), at: Self.at)
        let letter = s.type("m")
        #expect(!letter)
    }

    @Test("A cylinder's rim says why Bevel leaves it be")
    func rim() throws {
        var s = try Self.session(.cylinder, .bevel)
        let r = Self.ray(Self.eye, to: Vec3(1 + 0.8 * 0.53, 1.5, 1 + 0.8 * 0.848))
        _ = s.press(r, at: Self.at)
        #expect(s.draft == nil)
        #expect(s.refusal == "Curved edges can't be rounded")
    }

    @Test("Scale grabbed at the middle of an edge says to grab it elsewhere")
    func scaleMiddle() throws {
        var s = try Self.session(.box, .select)
        let r = Self.ray(Self.eye, to: Vec3(1, 2, 2))
        s.pick(r)
        #expect(s.picks.count == 1)
        s.setTool(.scale)
        _ = s.press(r, at: Self.at)
        #expect(s.draft == nil)
        #expect(s.refusal == "Grab it away from its middle")
        // On the skyline there is no face under the pointer, only the edge.
        s = try Self.session(.box, .scale)
        let skyline = ModelerRay(origin: Vec3(1, 2.004, 9), direction: Vec3(0, 0, -1))
        #expect(s.under(skyline) != nil)
        _ = s.press(skyline, at: Self.at)
        #expect(s.refusal == "Grab it away from its middle")
        // Clicked on empty ground, there is nothing to say.
        _ = s.press(Self.ray(Self.eye, to: Vec3(7, 0, -3)), at: Self.at)
        #expect(s.refusal == nil)
    }

    @Test("Push Pull and Offset light only faces they work on")
    func lights() throws {
        for tool in [ModelerTool.pushPull, .offset] {
            var s = try Self.session(.cylinder, tool)
            s.move(Self.ray(Self.eye, to: Self.side), at: Self.at)
            #expect(s.litFace == nil)
            s.move(Self.ray(Self.eye, to: Vec3(1, 1.5, 1)), at: Self.at)
            #expect(s.litFace != nil)
        }
    }

    @Test("What a press would take is lit first: Bevel's edges, Move's edge or face")
    func litBeforeThePress() throws {
        let edge = Self.ray(Self.eye, to: Vec3(1, 2, 2)), top = Self.ray(Self.eye, to: Vec3(1, 2, 1))
        var s = try Self.session(.box, .bevel)
        s.move(edge, at: Self.at)
        #expect(s.hoverMarks()?.edges.count == 1)
        s.move(top, at: Self.at)
        #expect(s.hoverMarks()?.edges.count == 4)
        _ = s.press(top, at: Self.at)
        #expect(s.hoverMarks() == nil)
        s.cancel()
        s.setTool(.move)
        #expect(s.hoverMarks() == nil)
        s.move(top, at: Self.at)
        #expect(s.hoverMarks()?.outlines.count == 1)
        // Off the model, and with a pick already made, there is nothing to say.
        s.move(Self.ray(Self.eye, to: Vec3(9, 0, 1)), at: Self.at)
        #expect(s.hoverMarks() == nil)
        s.setTool(.select)
        s.pick(top)
        s.setTool(.bevel)
        s.move(edge, at: Self.at)
        #expect(s.hoverMarks() == nil)
    }

    // MARK: Under way

    @Test("A turn that would bend a face says so while it turns, and stops saying it when it would not")
    func rotateWhileTurning() throws {
        var s = try Self.session(.cylinder, .select)
        let top = Vec3(1, 1.5, 1)
        s.pick(Self.ray(Self.eye, to: top))
        s.setTool(.move)
        // Slid along its own plane: the cylinder's side would lean.
        _ = s.press(Self.ray(Self.eye, to: top), at: Self.at)
        s.drag(Self.ray(Self.eye, to: Vec3(1.5, 1.5, 1)), at: Self.away)
        #expect(s.preview == nil)
        #expect(s.refusal == "A face beside it would bend")
        // Back where it began there is nothing to refuse.
        s.drag(Self.ray(Self.eye, to: top), at: Self.away)
        #expect(s.refusal == nil)
        // Lifted, it lands.
        let held = s.lockAxis(.blue)
        #expect(held)
        s.drag(Self.ray(Self.eye, to: Vec3(1, 2, 1)), at: Self.away)
        #expect(s.preview != nil)
        #expect(s.refusal == nil)
    }

    @Test("An offset with nowhere to go says so as it is drawn and as it is typed, and is not drawn as if it would land")
    func offsetOff() throws {
        var s = try Self.session(.box, .offset)
        let top = Self.ray(Self.eye, to: Vec3(1, 2, 1))
        _ = s.press(top, at: Self.at)
        _ = s.release(top, at: Self.at)
        s.move(Self.ray(Self.eye, to: Vec3(2.4, 2, 1)), at: Self.away)
        #expect(s.refusal == "No room to offset that far")
        let marks = s.previewMarks(camera: s.camera)
        #expect(!marks.contains { if case .line(_, .white, _, _, _) = $0 { true } else { false } })
        // Back inside.
        s.move(Self.ray(Self.eye, to: Vec3(1.7, 2, 1)), at: Self.away)
        #expect(s.refusal == nil)
        for ch in "3" { _ = s.type(ch) }
        #expect(s.refusal == "No room to offset that far")
        s.deleteTyped()
        #expect(s.refusal == nil)
    }

    @Test("What a refused offset says when it lands is what was said while it was drawn")
    func offsetWords() {
        let step = ModelerStep.offset(.id(1), by: 0.9, round: false)
        #expect(ModelerSession.label(for: .outsideFace, of: step) == "No room to offset that far")
        #expect(ModelerSession.label(for: .tooFewCorners, of: step) == "No room to offset that far")
        #expect(ModelerSession.label(for: .outsideFace, of: .draw(.circle(center: .zero, radius: 1), on: nil)) == "Draw it on the face")
    }

    @Test("A push dragged past where it stops reads where it stopped")
    func pushHeld() throws {
        var s = try Self.session(.box, .pushPull)
        let front = Vec3(1, 1, 2)
        _ = s.press(Self.ray(Self.eye, to: front), at: Self.at)
        s.drag(Self.ray(Self.eye, to: Vec3(1, 1, -1)), at: Self.away)
        guard case .pull(_, _, _, let d)? = s.draft else { Issue.record("no push"); return }
        #expect(d < -1.9 && d > -2)
        #expect(s.preview != nil)
        #expect(s.readout == s.units.words(d) + " max")
        s.drag(Self.ray(Self.eye, to: Vec3(1, 1, 1)), at: Self.away)
        #expect(s.readout == "-1 m")
    }

    @Test("With a face picked, Offset lights that face and not the one under the pointer")
    func offsetLightsItsFace() throws {
        var s = try Self.session(.box, .select)
        s.pick(Self.ray(Self.eye, to: Vec3(1, 2, 1)))
        let top = s.picks
        s.setTool(.offset)
        s.move(Self.ray(Self.eye, to: Vec3(1, 1, 2)), at: Self.at)
        #expect(s.litFace.map { [.face($0)] } == top)
    }

    @Test("A corner drawn off the face is not said to be on it")
    func onFace() throws {
        var s = try Self.session(.box, .rectangle)
        s.grid = 0
        _ = s.press(Self.ray(Self.eye, to: Vec3(0.61, 2, 0.57)), at: Self.at)
        s.drag(Self.ray(Self.eye, to: Vec3(1.37, 2, 1.23)), at: Self.away)
        #expect(s.inference?.kind == .onFace)
        s.drag(Self.ray(Self.eye, to: Vec3(2.67, 2, 1.23)), at: Self.away)
        #expect(s.inference?.kind != .onFace)
    }

    // MARK: Bevel's line

    @Test("A round typed past the largest that fits is drawn no farther than it goes")
    func bevelLine() throws {
        var s = try Self.session(.box, .bevel)
        let r = Self.ray(Self.eye, to: Vec3(1, 2, 2))
        _ = s.press(r, at: Self.at)
        _ = s.release(r, at: Self.at)
        func reach() -> Double { (s.draft?.outline).map { ($0.last! - $0.first!).length } ?? .infinity }
        for ch in "50" { _ = s.type(ch) }
        #expect(s.readout?.hasSuffix("max") == true)
        #expect(reach() < 2)
        for _ in 0..<2 { s.deleteTyped() }
        s.move(Self.ray(Self.eye, to: Vec3(1, -4, -2)), at: Self.away)
        #expect(s.bevelIsHeld)
        #expect(reach() < 2)
    }

    // MARK: Move off the face

    @Test("A face pulled along the axis standing off it goes that way, and says so")
    func liftsOffTheFace() throws {
        var s = try Self.session(.box, .select)
        let from = Vec3(1, 2, 1)
        s.pick(Self.ray(Self.eye, to: from))
        s.setTool(.move)
        _ = s.press(Self.ray(Self.eye, to: from), at: Self.at)
        s.drag(Self.ray(Self.eye, to: Vec3(1.01, 3, 1)), at: Self.away)
        #expect(s.inference?.guide == .axis(.blue))
        #expect(s.inference?.locked == false)
        let steps = s.release(Self.ray(Self.eye, to: Vec3(1.01, 3, 1)), at: Self.away)
        guard case .transform(_, .move(let by), _)? = steps?.first else { Issue.record("no move"); return }
        #expect((by - Vec3(0, 1, 0)).length < 1e-9)
        // Off that line it slides on its face as before.
        _ = s.press(Self.ray(Self.eye, to: from), at: Self.at)
        s.drag(Self.ray(Self.eye, to: Vec3(1.5, 2, 1.25)), at: Self.away)
        guard case .move(let grab, _, let to)? = s.draft else { Issue.record("no draft"); return }
        #expect(abs((to - grab).y) < 1e-9)
    }

    // MARK: Picked whole

    @Test("A rounded solid picked whole is lit whole, and a face alone is not")
    func litWhole() throws {
        let body = try ComboStart.roundedBox.body()
        let all = body.surfaces(ofFaces: Set(body.faces.keys))
        let named = Set(body.triangles(detail: .coarse).map { t in
            t.corner.map { "Corner\($0)" } ?? t.edge.map { "Round\($0)" } ?? "Face\(t.face)"
        })
        #expect(all == named)
        #expect(all.count == 6 + 12 + 8)
        let one = try #require(body.faces.keys.min())
        #expect(body.surfaces(ofFaces: [one]) == ["Face\(one)"])
        // Two faces side by side: the round between them, neither end patch.
        let edge = try #require(body.softenings?.keys.min())
        let beside = Set((body.edgeUses()[edge] ?? []).map(\.face))
        #expect(body.surfaces(ofFaces: beside) == Set(beside.map { "Face\($0)" }).union(["Round\(edge)"]))
    }

    @Test("A cylinder picked whole has two rims and no line down its side")
    func noSeam() throws {
        var s = try Self.session(.cylinder, .select)
        s.pickConnected(Self.ray(Self.eye, to: Self.side))
        #expect(s.picks.filter { if case .edge = $0 { true } else { false } }.count == 2)
        #expect(s.picks.filter { if case .face = $0 { true } else { false } }.count == 3)
    }

    @Test("An edge on the skyline is grabbed on itself, not on the ground behind it")
    func skyline() throws {
        var s = try Self.session(.box, .move)
        // Over the top's back edge, at the ground far behind.
        let from = Vec3(1.3, 2, 0)
        let r = Self.ray(Self.eye, to: from + Vec3(0, 0.004, 0))
        s.move(r, at: Self.at)
        #expect(s.hover?.face == nil)
        _ = s.press(r, at: Self.at)
        guard case .move(let grab, _, _)? = s.draft else { Issue.record("no move"); return }
        #expect((grab - from).length < 0.1)
    }

    // MARK: Eraser

    @Test("The eraser lights only a line it can take away")
    func eraser() throws {
        var s = try Self.session(.box, .eraser)
        let corner = Self.ray(Self.eye, to: Vec3(1, 2, 2))
        s.move(corner, at: Self.at)
        #expect(s.hoverEdge == nil)
        // It still says why when clicked.
        let steps = s.press(corner, at: Self.at)
        #expect(steps?.count == 1)
        #expect(s.hoverEdge == nil)
        var body = s.body
        let top = try #require(ModelerTransformTests.face(body, facing: Vec3(0, 1, 0), through: Vec3(1, 2, 1)))
        try body.run([.line(.id(top), points: [Vec3(0, 2, 1), Vec3(2, 2, 1)])])
        s.replaceBody(body)
        s.move(Self.ray(Self.eye, to: Vec3(1, 2, 1)), at: Self.at)
        #expect(s.hoverEdge != nil)
    }

    // MARK: Lines

    @Test("Where rounds of two sizes meet, the edge below them is drawn all the way up", arguments: [
        (0.3, 0.676), (0.4, 0.2), (0.3, 0.3),
    ])
    func cornerLine(_ front: Double, _ right: Double) throws {
        var body = try ComboStart.box.body()
        try body.soften([try #require(body.edge(nearest: Vec3(1, 2, 2), within: 1e-6))], ModelerSoftening(.round, size: front))
        try body.soften([try #require(body.edge(nearest: Vec3(2, 2, 1), within: 1e-6))], ModelerSoftening(.round, size: right))
        let upright = try #require(body.edge(nearest: Vec3(2, 0.5, 2), within: 1e-6))
        let line = try #require(body.softened(detail: .standard).pieces.first { $0.part == .edge(upright) }).points
        #expect(abs((line.map(\.y).max() ?? 0) - (2 - min(front, right))) < 1e-9)
        #expect(line.allSatisfy { abs($0.x - 2) < 1e-9 && abs($0.z - 2) < 1e-9 })
    }
}
