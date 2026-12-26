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
        #expect(s.refusal == "No face there to draw on")
        #expect(s.previewMarks(camera: s.camera).isEmpty && s.readout == nil)
        // Back inside.
        s.move(Self.ray(Self.eye, to: Vec3(1.7, 2, 1)), at: Self.away)
        #expect(s.refusal == nil && s.readout?.hasSuffix(" in") == true && s.draft?.outline.isEmpty == false)
        for ch in "3" { _ = s.type(ch) }
        #expect(s.refusal == "No room to offset that far")
        s.deleteTyped()
        #expect(s.refusal == nil)
    }

    @Test("What a refused offset says when it lands is what was said while it was drawn")
    func offsetWords() {
        let step = ModelerStep.offset(.id(1), by: 0.9, round: false)
        #expect(ModelerSession.label(for: .cannotOffset(.noFaceThere), of: step) == "No face there to draw on")
        #expect(ModelerSession.label(for: .cannotOffset(.runsOff), of: step) == "It must stay inside the face")
        #expect(ModelerSession.label(for: .cannotOffset(.crosses), of: step) == "It would cross another shape")
        // Where a round begins, the face as it is seen ends.
        #expect(ModelerSession.label(for: .wouldBreak(ModelerBody.ontoARound), of: step) == "It must stay inside the face")
        #expect(ModelerSession.label(for: .tooFewCorners, of: step) == "No room to offset that far")
        #expect(ModelerSession.label(for: .outsideFace, of: .draw(.circle(center: .zero, radius: 1), on: nil)) == "Draw it on the face")
    }

    /// The top of `start`, and how high it is.
    static func top(_ start: ComboStart, _ body: ModelerBody) throws -> (face: Int, y: Double) {
        let y = start == .cylinder ? 1.5 : 2.0
        return (try #require(body.faces.first { _, f in
            if case .plane(let p) = f.surface { p.normal.y > 0.99 && abs(p.distance(to: Vec3(0, y, 0))) < 1e-9 } else { false }
        }?.key), y)
    }

    static func down(_ x: Double, _ z: Double) -> ModelerRay { ModelerRay(origin: Vec3(x, 20, z), direction: Vec3(0, -1, 0)) }

    /// Offset begun at `from`, looked at from above.
    static func offsetting(_ body: ModelerBody, _ from: (Double, Double), quick: Bool = false) -> ModelerSession {
        var s = ModelerSession(body: body)
        s.grid = 0
        // As a big model does it: only where the copy would lie.
        if quick { s.facesWorkedAtOnce = 0 }
        s.setTool(.offset)
        s.move(down(from.0, from.1), at: at)
        _ = s.press(down(from.0, from.1), at: at)
        _ = s.release(down(from.0, from.1), at: at)
        return s
    }

    /// What is shown lands there, and what is not shown is refused in the
    /// words on show. Returns the words, nil when it landed.
    @discardableResult
    static func shownIsMade(_ session: ModelerSession, _ note: String) throws -> String? {
        var s = session
        let shown = s.draft?.outline ?? [], said = s.refusal, readout = s.readout, marks = s.previewMarks(camera: s.camera)
        let raw = s.enter()
        let steps = try #require(raw, "\(note)")
        var body = s.body
        do {
            let made = try body.run(steps).last
            #expect(said == nil && !shown.isEmpty && readout != nil, "\(note): it lands, and was not shown")
            let seen = ComboSeen(body), ring = try #require(made.flatMap { seen.faces[$0]?.rims().first })
            #expect(ComboExpected.stray(shown, [ring]) < 2 * seen.tol, "\(note): shown elsewhere")
            #expect(body.check().isEmpty)
            return nil
        } catch let failure as ModelerStepFailure {
            #expect(shown.isEmpty && marks.isEmpty, "\(note): shown, and it will not land")
            #expect(session.typed.isEmpty ? readout == nil : readout == session.typed, "\(note): labelled \(readout ?? "")")
            let words = failure.reason.map { ModelerSession.label(for: $0, of: steps.last) }
            #expect(said == words, "\(note)")
            return words
        }
    }

    static let flatTopped = ComboStart.allCases.filter { $0 != .blend }

    @Test("Outward from a solid's own top nothing is drawn, dragged or typed, and the words say why", arguments: flatTopped, [false, true])
    func outwardOffASolid(_ start: ComboStart, _ quick: Bool) throws {
        var s = Self.offsetting(try start.body(), (1, 1), quick: quick)
        for x in [2.3, 2.4, 5] {
            s.move(Self.down(x, 1), at: Self.away)
            #expect(try Self.shownIsMade(s, "to \(x)") == "No face there to draw on")
        }
        for ch in "0.4" { _ = s.type(ch) }
        #expect(try Self.shownIsMade(s, "typed") == "No face there to draw on")
        // The other way, it lands.
        for _ in 0..<3 { s.deleteTyped() }
        for ch in "-0.2" { _ = s.type(ch) }
        #expect(try Self.shownIsMade(s, "typed in") == nil)
    }

    @Test("Outward from a shape drawn on a face, what is shown lands up to where the face seen ends, and never past it",
          arguments: flatTopped, [false, true])
    func outwardOnAFace(_ start: ComboStart, _ quick: Bool) throws {
        var body = try start.body()
        let (top, y) = try Self.top(start, body)
        // Off the middle, so it meets the front and the right first.
        try body.run([.draw(.rectangle(center: Vec3(1.1, y, 1.1), width: 0.3, height: 0.3), on: .id(top))])
        let s = Self.offsetting(body, (1.1, 1.1), quick: quick)
        var landed: [Double] = [], refused: [Double] = []
        for i in 1...24 {
            let d = Double(i) * 0.043
            var t = s
            t.move(Self.down(1.25 + d, 1.1), at: Self.away)
            // Held to the shape's own edge there is nothing to land yet.
            if case .offset(_, _, 0, _, _, _)? = t.draft { continue }
            if let words = try Self.shownIsMade(t, "\(d)") {
                #expect(words == "It must stay inside the face", "\(d)")
                refused.append(d)
            } else {
                landed.append(d)
            }
            var typed = t
            for ch in ModelerTyped.number(d) { _ = typed.type(ch) }
            try Self.shownIsMade(typed, "typed \(d)")
        }
        // All that land come before all that do not.
        #expect((landed.max() ?? 9) < (refused.min() ?? 0) && landed.count > 2 && refused.count > 4)
    }

    @Test("Outward round a hole, down to a face's edge and beside another shape: the words fit each", arguments: [false, true])
    func outwardWords(_ quick: Bool) throws {
        func top(_ shapes: [(Double, Double, Double, Double)]) throws -> ModelerBody {
            var b = try ComboStart.box.body()
            let (f, y) = try Self.top(.box, b)
            for (x, z, w, h) in shapes { try b.run([.draw(.rectangle(center: Vec3(x, y, z), width: w, height: h), on: .id(f))]) }
            return b
        }
        func to(_ b: ModelerBody, _ from: (Double, Double), _ p: (Double, Double), hole: Bool = false) throws -> String? {
            var s = Self.offsetting(b, from, quick: quick)
            s.move(Self.down(p.0, p.1), at: Self.away)
            return try Self.shownIsMade(s, "\(p)")
        }
        // Down to the front edge, as a door is on a wall.
        let door = try top([(1, 1.7, 0.6, 0.6)])
        #expect(try to(door, (1, 1.7), (1.5, 1.7)) == "It must stay inside the face")
        // Beside another shape: short of it, into it, right round it.
        let two = try top([(0.75, 1, 0.4, 0.4), (1.5, 1, 0.4, 0.4)])
        #expect(try to(two, (0.75, 1), (0.8, 1.5)) == nil)
        #expect(try to(two, (0.75, 1), (0.8, 1.65)) == "It would cross another shape")
        // Two that touch.
        let touching = try top([(0.6, 1, 0.4, 0.4), (1.0, 1, 0.4, 0.4)])
        #expect(try to(touching, (0.6, 1), (0.65, 1.5)) == "It would cross another shape")
        // Exactly out to the face's edge: a frame has to have face all round it.
        var exact = Self.offsetting(try top([(1, 1, 1, 1)]), (1, 1), quick: quick)
        exact.move(Self.down(1.8, 1), at: Self.away)
        for ch in "0.5" { _ = exact.type(ch) }
        #expect(try Self.shownIsMade(exact, "exactly") == "It must stay inside the face")
        // Half of a top a line cuts in two.
        var split = try ComboStart.box.body()
        _ = try split.split(try Self.top(.box, split).face, from: Vec3(1, 2, 0), to: Vec3(1, 2, 2))
        #expect(try to(split, (0.5, 1), (1.3, 1)) == "It must stay inside the face")
        // On its own on the ground, there is room all round.
        var alone = ModelerBody()
        try alone.run([.draw(.rectangle(center: Vec3(1, 0, 1), width: 1, height: 1), on: nil)])
        #expect(try to(alone, (1, 1), (1.8, 1)) == nil)
    }

    @Test("With a frame landed round it, the same shape is held to that frame the next time", arguments: [false, true])
    func framedAgain(_ quick: Bool) throws {
        var body = try ComboStart.box.body()
        try body.run([.draw(.rectangle(center: Vec3(1, 2, 1), width: 0.4, height: 0.4), on: .id(try Self.top(.box, body).face))])
        var s = Self.offsetting(body, (1, 1), quick: quick)
        s.move(Self.down(1.05, 1.7), at: Self.away)
        let raw = s.enter()
        try body.run(try #require(raw))
        s.replaceBody(body)
        for (z, words) in [(1.45, nil), (1.9, "It must stay inside the face")] as [(Double, String?)] {
            _ = s.press(Self.down(1, 1), at: Self.at)
            _ = s.release(Self.down(1, 1), at: Self.at)
            s.move(Self.down(1.05, z), at: Self.away)
            if case .offset(_, _, 0, _, _, _)? = s.draft { Issue.record("held to its own edge at \(z)") }
            #expect(try Self.shownIsMade(s, "\(z)") == words)
            s.cancel()
        }
    }

    @Test("A distance that was refused is not the one a double click repeats")
    func refusedIsNotRepeated() throws {
        var s = Self.offsetting(try ComboStart.box.body(), (1, 1))
        s.move(Self.down(2.4, 1), at: Self.away)
        _ = s.enter()
        #expect(s.lastOffset == nil)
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

    /// Up to where the bigger round has cut the wall away: until 2026-12-26 it
    /// was drawn on up to the smaller, out past the bigger round.
    @Test("Where rounds of two sizes meet, the edge below them is drawn all the way up", arguments: [
        (0.3, 0.676), (0.4, 0.2), (0.3, 0.3),
    ])
    func cornerLine(_ front: Double, _ right: Double) throws {
        var body = try ComboStart.box.body()
        try body.soften([try #require(body.edge(nearest: Vec3(1, 2, 2), within: 1e-6))], ModelerSoftening(.round, size: front))
        try body.soften([try #require(body.edge(nearest: Vec3(2, 2, 1), within: 1e-6))], ModelerSoftening(.round, size: right))
        let upright = try #require(body.edge(nearest: Vec3(2, 0.5, 2), within: 1e-6))
        let line = try #require(body.softened(detail: .standard).pieces.first { $0.part == .edge(upright) }).points
        #expect(abs((line.map(\.y).max() ?? 0) - (2 - max(front, right))) < 1e-9)
        #expect(line.allSatisfy { abs($0.x - 2) < 1e-9 && abs($0.z - 2) < 1e-9 })
    }
}
