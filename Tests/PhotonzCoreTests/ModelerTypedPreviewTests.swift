import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A size typed while a modelling tool is under way is drawn as it is typed
/// (`ModelerSession+Typed.swift`): the shape follows the number, the number
/// taken back gives the shape back to the pointer, and what is drawn when
/// Return is pressed is what lands. Until 2026-12-25 only the label changed.
@Suite("Modeler: a typed size shows as it is typed")
struct ModelerTypedPreviewTests {

    static let at = CGPoint(x: 100, y: 100)

    static func ray(_ x: Double, _ z: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, 20, z), direction: Vec3(0, -1, 0))
    }

    /// From the side, level, at height `y`: lifts a push or a rise.
    static func side(_ y: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(0.3, y, 20), direction: Vec3(0, 0, -1))
    }

    /// A 2 by 2 block, 1 high, about the origin.
    static func session(_ tool: ModelerTool, pickingTop: Bool = false, body: ModelerBody? = nil) throws -> ModelerSession {
        var s = ModelerSession(body: try body ?? ModelerTransformTests.block())
        s.grid = 0.25
        if pickingTop {
            s.setTool(.select)
            s.pickFace(try #require(ModelerTransformTests.top(s.body)))
        }
        s.setTool(tool)
        return s
    }

    static func click(_ s: inout ModelerSession, _ r: ModelerRay) {
        s.move(r, at: at)
        _ = s.press(r, at: at)
        _ = s.release(r, at: at)
    }

    static func type(_ s: inout ModelerSession, _ text: String) { for ch in text { _ = s.type(ch) } }

    /// The tools that take a typed size, each under way with the pointer
    /// somewhere, and a size for it.
    enum Tool: String, CaseIterable, Sendable {
        case rectangle, circle, line, pushPull, offset, roundOffset, bevel, tape, protractor, helixRadius, helixRise
        case move, moveHeld, copy, rotate, scale, wall, divide, path

        var typed: String {
            switch self {
            case .rectangle: "0.6, 0.4"
            case .circle: "350mm"
            case .line, .path: "0.7"
            case .pushPull: "-0.35"
            case .offset, .roundOffset: "200mm"
            case .bevel: "15cm"
            case .tape: "0.3"
            case .protractor, .rotate: "40"
            case .helixRadius: "0.45"
            case .helixRise: "0.8, -3"
            case .move, .moveHeld: "0.35"
            case .copy: "3.1"
            case .scale: "1.5, 1, 0.5"
            case .wall: "60mm"
            case .divide: "7"
            }
        }

        func start() throws -> ModelerSession {
            var s: ModelerSession
            let ray = ModelerTypedPreviewTests.ray, side = ModelerTypedPreviewTests.side
            func click(_ r: ModelerRay) { ModelerTypedPreviewTests.click(&s, r) }
            func move(_ r: ModelerRay) { s.move(r, at: ModelerTypedPreviewTests.at) }
            func session(_ t: ModelerTool, _ top: Bool, _ b: ModelerBody?) throws -> ModelerSession {
                try ModelerTypedPreviewTests.session(t, pickingTop: top, body: b)
            }
            switch self {
            case .rectangle:
                s = try session(.rectangle, false, nil)
                click(ray(0.25, 0.25)); move(ray(-0.5, -0.25))
            case .circle:
                s = try session(.circle, false, nil)
                click(ray(0, 0)); move(ray(0.5, 0))
            case .line:
                s = try session(.line, false, nil)
                click(ray(-0.5, 0.25)); move(ray(0.5, 0.25))
            case .pushPull:
                s = try session(.pushPull, false, nil)
                click(ray(0.3, 0.3)); move(side(1.5))
            case .offset, .roundOffset:
                s = try session(.offset, false, nil)
                if self == .roundOffset { s.setRoundCorners(true) }
                click(ray(0, 0)); move(ray(0.65, 0))
            case .bevel:
                s = try session(.bevel, false, nil)
                click(ray(0, 0.999)); move(ray(0, 0.95))
            case .tape:
                s = try session(.tape, false, nil)
                click(ray(0, 0.999)); move(ray(0, 0.5))
            case .protractor:
                s = try session(.protractor, false, nil)
                click(ray(0, 0)); click(ray(0.5, 0)); move(ray(0.3, 0.52))
            case .helixRadius, .helixRise:
                s = try session(.helix, false, nil)
                click(ray(0, 0)); move(ray(0.25, 0))
                if self == .helixRise { click(ray(0.25, 0)); move(side(2)) }
            case .move, .moveHeld, .copy:
                s = try session(.move, true, nil)
                if self == .copy {
                    s = try session(.select, false, nil)
                    s.pickConnected(ray(0.3, 0.3))
                    s.setTool(.move)
                    s.copyFace = true
                }
                click(ray(0.25, 0.25))
                if self == .moveHeld { s.lockAxis(.blue); move(side(1.5)) } else { move(ray(0.75, 0.25)) }
            case .rotate:
                s = try session(.select, false, nil)
                s.pickConnected(ray(0.3, 0.3))
                s.setTool(.rotate)
                click(ray(0, 0)); click(ray(0.5, 0)); move(ray(0.3, 0.52))
            case .scale:
                s = try session(.scale, true, nil)
                click(ray(1, 1)); move(ray(0.75, 0.75))
            case .wall:
                s = try session(.select, true, nil)
                s.startShell()
                move(ray(0.9, 0))
            case .divide:
                s = try session(.select, false, nil)
                let edge = try #require(ModelerTransformTests.edge(s.body, from: Vec3(-1, 1, 1), to: Vec3(1, 1, 1)))
                s.startDivide(edge: edge)
                move(ray(0.7, 0.999))
            case .path:
                s = try session(.path, false, nil)
                click(ray(0.5, 0.5)); move(side(1.75))
            }
            return s
        }
    }

    /// What is drawn: the outline, the changed body and where the size sits.
    static func drawn(_ s: ModelerSession) -> [Vec3] {
        (s.draft?.outline ?? []) + (s.readoutAnchor.map { [$0] } ?? []) + s.divisionPreview
            + (s.draft?.protractorAngle.map { [Vec3($0, 0, 0)] } ?? [])
    }

    static func same(_ a: [Vec3], _ b: [Vec3]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { ($0 - $1).length < 1e-9 }
    }

    @Test("The shape follows the number before Return, and Return lands exactly what was drawn", arguments: Tool.allCases)
    func followsAndLands(_ tool: Tool) throws {
        var s = try tool.start()
        let pointer = (drawn: Self.drawn(s), preview: s.preview)
        try #require(s.draft != nil)
        Self.type(&s, tool.typed)
        #expect(s.typed == tool.typed && s.readout == tool.typed)
        #expect(!Self.same(Self.drawn(s), pointer.drawn) || s.preview != pointer.preview, "still where the pointer left it")
        #expect(!s.typedIsRefused)

        // The pointer moving on leaves a typed size alone.
        let typed = (draft: s.draft, preview: s.preview)
        s.move(Self.ray(-0.4, 0.1), at: Self.at)
        #expect(s.draft == typed.draft && s.preview == typed.preview)

        let before = s.body, shown = s, guides = s.guides.count
        let steps = s.enter()
        #expect(s.typed.isEmpty)
        if let steps {
            var landed = before
            try landed.run(steps)
            #expect(landed.check().isEmpty)
            if let preview = shown.preview { #expect(preview == landed, "what was drawn is not what landed") }
            else { try Self.expectDrawn(shown, in: landed, before: before) }
        } else if s.guides.count > guides {
            #expect(s.guides.last == shown.layingGuide?.normalized)
        } else {
            // A corner or a radius set: it goes on from the very point drawn.
            switch (s.draft, shown.draft) {
            case (.helix(_, _, let rim?, _, _)?, .helix(_, _, nil, let to, _)?): #expect(rim == to)
            case (.path(_, _, let points, _)?, .path(_, _, _, let to)?): #expect(points.last == to)
            default: Issue.record("nothing landed")
            }
        }
    }

    /// Every point of the outline drawn lies on an edge or a path `landed`
    /// has and `before` did not.
    static func expectDrawn(_ s: ModelerSession, in landed: ModelerBody, before: ModelerBody) throws {
        let new = landed.edges.keys.filter { before.edges[$0] == nil }.map { landed.points(ofEdge: $0, detail: .exact) }
            + (landed.paths ?? [:]).keys.filter { before.paths?[$0] == nil }.map { landed.pathPoints($0, detail: .exact) }
        let points = s.divisionPreview.isEmpty
            ? s.outlinePartedByItsFace?.on.flatMap(\.self) ?? s.draft?.outline ?? [] : s.divisionPreview
        #expect(points.count > 1)
        if !s.divisionPreview.isEmpty { #expect(landed.liveDivisions.count == points.count); return }
        #expect(!new.isEmpty)
        for p in points {
            let gap = new.flatMap { zip($0, $0.dropFirst()) }.map { (a: Vec3, b: Vec3) -> Double in
                let ab: Vec3 = b - a
                let u: Double = max(0, min(1, (p - a).dot(ab) / max(ab.dot(ab), 1e-18)))
                return (p - (a + ab * u)).length
            }.min() ?? .infinity
            #expect(gap < 2e-3, "\(p) is \(gap) off what landed")
        }
    }

    @Test("Delete takes it back a step, and the number gone gives the shape back to the pointer, wherever it is now",
          arguments: Tool.allCases)
    func deleting(_ tool: Tool) throws {
        var s = try tool.start()
        let pointer = (draft: s.draft, preview: s.preview, inference: s.inference)
        var stages: [(ModelerDraft?, ModelerBody?)] = [(s.draft, s.preview)]
        for ch in tool.typed {
            _ = s.type(ch)
            stages.append((s.draft, s.preview))
        }
        for stage in stages.dropLast().reversed() {
            s.deleteTyped()
            #expect(s.draft == stage.0 && s.preview == stage.1, "at \(s.typed)")
        }
        #expect(s.typed.isEmpty && s.draft == pointer.draft && s.preview == pointer.preview && s.inference == pointer.inference)
    }

    @Test("The number gone, the shape is where the pointer went meanwhile")
    func backToWhereThePointerIs() throws {
        var s = try Tool.offset.start(), there = s
        Self.type(&s, "200mm")
        s.move(Self.ray(0.8, 0), at: Self.at)
        for _ in 0..<5 { s.deleteTyped() }
        there.move(Self.ray(0.8, 0), at: Self.at)
        #expect(s.draft == there.draft)
    }

    @Test("A number that does not read yet keeps the last that did, and Return on it lands nothing")
    func halfANumber() throws {
        var s = try Tool.rectangle.start()
        let pointer = s.draft
        _ = s.type("-")
        #expect(s.draft == pointer)
        Self.type(&s, "0.6")
        let one = s.draft
        #expect(one != pointer)
        _ = s.type(",")
        #expect(s.draft == one)
        let steps = s.enter()
        #expect(steps == nil && s.typed.isEmpty)
        #expect(s.draft == pointer)
    }

    @Test("The way it was dragged holds for a plain number through every character, and a minus sign goes in")
    func signs() throws {
        func distance(_ s: ModelerSession) -> Double? {
            if case .offset(_, _, let d, _, _, _)? = s.draft { return d }
            return nil
        }
        // Dragged in: in, and in again after a number that went.
        var s = try Tool.offset.start()
        Self.type(&s, "0.2")
        #expect(distance(s) == -0.2)
        for _ in 0..<3 { s.deleteTyped() }
        Self.type(&s, "0.3")
        #expect(distance(s) == -0.3)
        // Dragged out: out, until a minus sign, and out again once that goes.
        s = try Tool.offset.start()
        s.move(Self.ray(1.25, 0), at: Self.at)
        Self.type(&s, "0.2")
        #expect(distance(s) == 0.2)
        for _ in 0..<3 { s.deleteTyped() }
        Self.type(&s, "-0.2")
        #expect(distance(s) == -0.2)
        for _ in 0..<4 { s.deleteTyped() }
        Self.type(&s, "0.2")
        #expect(distance(s) == 0.2)
    }

    @Test("A click lands the size typed, as drawn, not the pointer's")
    func clickLandsTyped() throws {
        var s = try Tool.offset.start()
        Self.type(&s, "200mm")
        let steps = s.press(Self.ray(0.5, 0), at: Self.at)
        guard case .offset(_, let d, _, _)? = steps?.first else { Issue.record("no offset"); return }
        #expect(abs(d + 0.2) < 1e-12)
        #expect(s.draft == nil)
    }

    // MARK: Refused

    @Test("A size the tool will refuse is not drawn as if it would work, and Return says why", arguments: [
        (Tool.offset, "2", "No room to offset that far"), (.wall, "5", ""), (.scale, "0.0000000001", ""),
    ])
    func refused(_ tool: Tool, _ typed: String, _ words: String) throws {
        var s = try tool.start()
        Self.type(&s, typed)
        #expect(s.typedIsRefused)
        #expect(s.preview == nil)
        if tool == .offset { #expect(s.draft?.outline.isEmpty == true) }
        let marks = s.previewMarks(camera: s.camera)
        #expect(!marks.contains { if case .line(_, .white, _, _, _) = $0 { true } else { false } })
        var body = s.body
        let raw = s.enter()
        let steps = try #require(raw)
        do {
            try body.run(steps)
            Issue.record("it was not refused")
        } catch let failure as ModelerStepFailure {
            let said = failure.reason.map { ModelerSession.label(for: $0, of: steps.last) } ?? ""
            #expect(!said.isEmpty)
            if !words.isEmpty { #expect(said == words) }
        }
        #expect(s.draft == nil && !s.typedIsRefused)
    }

    @Test("A round too big for its edge is drawn at the most that fits, which the label says and which lands")
    func roundHeld() throws {
        var s = try Tool.bevel.start()
        Self.type(&s, "5")
        let most = try #require(s.preview?.softenings?.values.first?.size)
        #expect(most < 5)
        #expect(s.readout == "5 · \(s.units.words(most)) max")
        let raw = s.enter()
        guard case .soften(_, let made?)? = raw?.first else { Issue.record("no round"); return }
        #expect(abs(made.size - most) < 1e-9)
    }

    @Test("A push stopped on the way is drawn, labelled and landed where it stops; one with nowhere to go is refused in words")
    func pushHeld() throws {
        // The step beside a taller block, pushed sideways into it.
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 4, height: 2), on: nil), .pushPull(.last, by: 1, newFace: false)])
        let top = try #require(ModelerTransformTests.top(body))
        try body.run([.draw(.rectangle(center: Vec3(-1.5, 1, 0), width: 1, height: 2), on: .id(top)), .pushPull(.last, by: 1, newFace: false)])
        try body.run([.draw(.rectangle(center: Vec3(1.5, 1, 0), width: 1, height: 2), on: .id(try #require(ModelerTransformTests.top(body)))),
                      .pushPull(.last, by: 1, newFace: false)])
        let side = try #require(ModelerTransformTests.face(body, facing: Vec3(1, 0, 0), through: Vec3(-1, 1.5, 0)))
        var s = try Self.session(.pushPull, body: body)
        let r = ModelerRay(origin: Vec3(0, 6, 0), direction: Vec3(-1, -4.5, 0).normalized)
        Self.click(&s, r)
        guard case .pull(side, _, _, _)? = s.draft else { Issue.record("not on the side: \(String(describing: s.draft))"); return }
        Self.type(&s, "5")
        let shown = try #require(s.preview)
        guard case .pull(_, _, _, let went)? = s.draft else { return }
        #expect(went > 1.5 && went <= 2)
        #expect(s.readout == "5 · \(s.units.words(went)) max")
        let steps = s.enter()
        var landed = body
        try landed.run(try #require(steps))
        #expect(landed == shown)
    }

    // MARK: Changed while a number is there

    @Test("An arrow key pressed with a number there turns the shape at that size")
    func axisWhileTyped() throws {
        var s = try Tool.move.start()
        Self.type(&s, "0.35")
        s.lockAxis(.blue)
        guard case .move(let grab, _, let to)? = s.draft else { Issue.record("no move"); return }
        #expect(s.typed == "0.35")
        #expect(abs((to - grab).dot(Vec3(0, 1, 0)).magnitude - 0.35) < 1e-12 && s.preview != nil)
    }

    @Test("Option's other shape, and Offset's corners, keep the size typed")
    func optionsWhileTyped() throws {
        var bevel = try Tool.bevel.start()
        Self.type(&bevel, "0.1")
        bevel.toggleRoundCorners()
        #expect(bevel.typed == "0.1")
        let soft = try #require(bevel.preview?.softenings?.values.first)
        #expect(soft.shape == .bevel && abs(soft.size - 0.1) < 1e-12)

        var offset = try Tool.offset.start()
        Self.type(&offset, "0.2")
        let sharp = offset.draft?.outline.count ?? 0
        offset.setRoundCorners(true)
        #expect((offset.draft?.outline.count ?? 0) > sharp && offset.typed == "0.2")
        for _ in 0..<3 { offset.deleteTyped() }
        guard case .offset(_, _, let d, let round, _, _)? = offset.draft else { Issue.record("no offset"); return }
        #expect(round && abs(d + 0.35) < 1e-9)
    }

    @Test("Option held with a push typed keeps the outline, as drawn")
    func optionWithAPush() throws {
        var s = try Tool.pushPull.start()
        Self.type(&s, "0.4")
        let plain = s.preview
        s.holdOption(true)
        #expect(s.preview != nil && s.preview != plain)
        let shown = s.preview
        var body = s.body
        let entered = s.enter()
        try body.run(try #require(entered))
        #expect(body == shown)
    }

    // MARK: Typed with nothing being drawn

    @Test("A key with Option as it was changes nothing, so the view need not draw again for it")
    func optionAsItWas() throws {
        for tool in [Tool.pushPull, .offset, .move, .rotate] {
            var s = try tool.start()
            #expect(s.hasOption(false))
            #expect(!s.hasOption(true))
            s.holdOption(true)
            #expect(s.copyFace && s.hasOption(true))
            s.holdOption(false)
            #expect(s.hasOption(false))
        }
    }

    @Test("x3 after a copy shows the three, and a length typed to a measurement shows the model at it")
    func arraysAndResize() throws {
        var s = try Tool.copy.start()
        let landed = s.press(Self.ray(3.25, 0.25), at: Self.at)
        var body = s.body
        try body.run(try #require(landed))
        s.replaceBody(body)
        #expect(s.preview == nil)
        Self.type(&s, "x3")
        let row = try #require(s.preview)
        #expect(row.faces.count == 24)
        let entered = s.enter()
        try body.run(try #require(entered))
        #expect(body == row)

        var t = try Self.session(.tape)
        t.grid = 0
        Self.click(&t, Self.ray(-0.99, 0.99))
        Self.click(&t, Self.ray(0.99, 0.99))
        try #require(t.measured != nil)
        Self.type(&t, "3m")
        let big = try #require(t.preview)
        #expect(abs((t.readoutAnchor?.x ?? 0) - 1.5) < 1e-9)
        var resized = t.body
        let sized = t.enter()
        try resized.run(try #require(sized))
        #expect(resized == big)
        t.replaceBody(resized)
        #expect(t.preview == nil)
    }

    @Test("Extrude on a smooth object follows the number too, and one it cannot make says so instead of landing the pointer's")
    func cagePull() throws {
        var (s, id) = try ModelerCageSessionTests.session()
        s.setCagePick(ModelerCagePick(cage: id, faces: [0]))
        s.startCagePull(.inset)
        let was = s.preview
        Self.type(&s, "0.05")
        #expect(s.cagePull?.amount == 0.05 && s.preview != was)
        let shown = s.preview
        for _ in 0..<4 { s.deleteTyped() }
        #expect(s.preview == was)
        Self.type(&s, "0.05")
        var body = s.body
        let entered = s.enter()
        try body.run(try #require(entered))
        #expect(body == shown)
    }

    @Test("Set down with Escape or another tool, a typed size leaves nothing behind")
    func setDown() throws {
        for tool in Tool.allCases {
            var s = try tool.start()
            Self.type(&s, tool.typed)
            s.cancel()
            #expect(s.draft == nil && s.preview == nil && s.typed.isEmpty && !s.typedIsRefused)
        }
    }

    // MARK: Big models

    @Test("Worked out off the keys, a size shows the same and lands the same, however fast Return follows it",
          arguments: Tool.allCases)
    func workedAhead(_ tool: Tool) throws {
        var now = try tool.start(), later = now
        later.worksTypedAhead = true
        later.facesWorkedAtOnce = 0
        Self.type(&now, tool.typed)
        Self.type(&later, String(tool.typed.dropLast()))
        let old = later
        Self.type(&later, String(tool.typed.suffix(1)))
        let stamp = try #require(later.typedToWork)
        // Before it is worked out the label has the whole number, and Return
        // lands it all the same.
        #expect(later.readout == tool.typed)
        var hasty = later, steady = now
        let hastened = hasty.enter(), entered = steady.enter()
        #expect(hastened == entered)

        // What an earlier character worked out comes too late to show.
        let held = later.draft
        let early = later.takeWorked(old.workedTyped(), old.typedToWork ?? -1)
        #expect(!early)
        #expect(later.draft == held)

        let done = later.workedTyped()
        let taken = later.takeWorked(done, stamp)
        #expect(taken && later.typedToWork == nil)
        #expect(later.draft == now.draft && later.preview == now.preview && later.readout == now.readout)
        let again = later.takeWorked(done, stamp)
        #expect(!again)
    }

    @Test("A size still being worked out when the tool is set down never comes back")
    func workedTooLate() throws {
        var s = try Tool.pushPull.start()
        s.worksTypedAhead = true
        s.facesWorkedAtOnce = 0
        Self.type(&s, "0.4")
        let stamp = try #require(s.typedToWork), done = s.workedTyped()
        #expect(done.preview != nil)
        s.cancel()
        let taken = s.takeWorked(done, stamp)
        #expect(!taken)
        #expect(s.draft == nil && s.preview == nil)
    }

    @Test("A row of millions of faces is not drawn before Return")
    func hugeRow() throws {
        var s = try Tool.copy.start()
        let steps = s.press(Self.ray(0.75, 0.25), at: Self.at) ?? s.release(Self.ray(0.75, 0.25), at: Self.at)
        var body = s.body
        try body.run(try #require(steps))
        for _ in 0..<7 {
            var other = body
            try other.transformUnchecked(Set(other.vertices.keys), .move(Vec3(0, 0, 40)))
            body = body.placing(other)
        }
        s.replaceBody(body)
        try #require(s.takesArrayCount)
        Self.type(&s, "x500")
        #expect(s.preview == nil && !s.typedIsRefused && s.typedToWork == nil)
        #expect(s.readout == "x500")
    }

    @Test("The same push names its edges the same every time it runs")
    func sameEveryTime() throws {
        let body = try ModelerTransformTests.block(), top = try #require(ModelerTransformTests.top(body))
        var first = body
        try first.run([.pushPull(.id(top), by: 0.5, newFace: false)])
        for _ in 0..<40 {
            var again = body
            try again.run([.pushPull(.id(top), by: 0.5, newFace: false)])
            #expect(again == first)
        }
    }

    @Test("A rectangle typed wider than its face is grey where it runs off it, and what is left is what lands")
    func offItsFace() throws {
        var s = try Tool.rectangle.start()
        #expect(s.outlinePartedByItsFace == nil)
        Self.type(&s, "4, 0.5")
        let parts = try #require(s.outlinePartedByItsFace)
        #expect(parts.on.flatMap(\.self).allSatisfy { abs($0.x) <= 1 + 1e-9 && abs($0.z) <= 1 + 1e-9 })
        #expect(parts.off.flatMap(\.self).contains { abs($0.x) > 3 })
        let greys = s.previewMarks(camera: s.camera).filter { if case .line(_, .grey, _, _, _) = $0 { true } else { false } }
        #expect(!greys.isEmpty)
        let shown = s, before = s.body
        var landed = before
        let steps = s.enter()
        try landed.run(try #require(steps))
        try Self.expectDrawn(shown, in: landed, before: before)
    }

    @Test("A size whose point goes behind the eye is still shown, by the edge it left")
    func labelStaysInView() throws {
        var s = try Tool.pushPull.start()
        let size = CGSize(width: 900, height: 700)
        let ahead = s.camera.target, behind = s.camera.eye + (s.camera.eye - s.camera.target)
        #expect(ModelerTagPlace.point(behind, camera: s.camera, in: size) == nil)
        #expect(ModelerTagPlace.inFront(ahead, camera: s.camera, in: size) == ahead)
        let held = ModelerTagPlace.inFront(behind + s.camera.up, camera: s.camera, in: size)
        #expect(ModelerTagPlace.point(held, camera: s.camera, in: size) != nil)
        Self.type(&s, "900")
        let at = try #require(s.readoutAnchor)
        #expect(ModelerTagPlace.point(ModelerTagPlace.inFront(at, camera: s.camera, in: size), camera: s.camera, in: size) != nil)
    }

    @Test("An angle typed keeps its label as far from the centre as the pointer")
    func angleLabel() throws {
        for tool in [Tool.protractor, .rotate] {
            var s = try tool.start()
            guard case .some(let dial) = s.draft?.dial else { Issue.record("no dial"); return }
            let far = (try #require(s.readoutAnchor) - dial.centre).length
            Self.type(&s, "15")
            #expect(abs((try #require(s.readoutAnchor) - dial.centre).length - far) < 1e-9)
        }
    }

    // MARK: On what other tools made

    @Test("A blend's point dragged by a size typed is drawn as it lands")
    func onABlend() throws {
        // A blend has no flat face to push or draw on: its path is what moves.
        var s = ModelerSession(body: try ComboStart.blend.body())
        s.setTool(.select)
        let end = ModelerRay(origin: Vec3(1, 20, 0), direction: Vec3(0, -1, 0))
        s.move(end, at: Self.at)
        _ = s.press(end, at: Self.at)
        s.move(ModelerRay(origin: Vec3(1.3, 20, 0), direction: Vec3(0, -1, 0)), at: CGPoint(x: 160, y: 100))
        guard case .reshape? = s.draft else { Issue.record("no point taken hold of"); return }
        for typed in ["0.2", "0.45"] {
            var t = s
            Self.type(&t, typed)
            let shown = try #require(t.preview)
            #expect(shown != s.preview && t.readout == typed)
            var landed = t.body
            let steps = t.enter()
            try landed.run(try #require(steps))
            #expect(shown == landed)
        }
    }

    /// Bodies other tools have been at: turned, rounded, and with a corner
    /// bevelled, its top pushed up and a wall let into it.
    enum Start: String, CaseIterable, Sendable {
        case box, cylinder, roundedBox, bevelledAndPushed

        func body() throws -> ModelerBody {
            if self != .bevelledAndPushed { return try (ComboStart(rawValue: rawValue) ?? .box).body() }
            var b = try ComboStart.box.body()
            let edge = try #require(b.softenableEdges().first { id in
                b.points(ofEdge: id, detail: .exact).allSatisfy { abs($0.x) < 1e-9 && abs($0.z) < 1e-9 }
            })
            try b.soften([edge], ModelerSoftening(.bevel, size: 0.2))
            let top = try #require(ModelerTransformTests.face(b, facing: Vec3(0, 1, 0), through: Vec3(0, 2, 0)))
            try b.run([.pushPull(.id(top), by: 0.4, newFace: true)])
            return b
        }
    }

    @Test("On a rounded, a turned and a pushed body a typed size is drawn as it lands", arguments: Start.allCases,
          [ModelerTool.pushPull, .offset, .rectangle, .circle, .line, .bevel, .move, .rotate, .scale])
    func onOtherToolsResults(_ start: Start, _ tool: ModelerTool) throws {
        func ray(_ x: Double, _ v: Double) -> ModelerRay { ModelerRay(origin: Vec3(x, 20, v), direction: Vec3(0, -1, 0)) }
        var s = ModelerSession(body: try start.body())
        s.grid = 0.05
        if [.move, .rotate, .scale].contains(tool) {
            s.setTool(.select)
            s.pickConnected(ray(1, 1))
            try #require(!s.picks.isEmpty)
        }
        s.setTool(tool)
        // Onto the end's own rim for Bevel, which needs an edge.
        let rim: [Start: Double] = [.box: 1.999, .cylinder: 1.799, .roundedBox: 1.799, .bevelledAndPushed: 1.999]
        let from = ray(1, tool == .bevel ? rim[start] ?? 1 : 1)
        Self.click(&s, from)
        if tool == .rotate { Self.click(&s, ray(1.3, 1)) }
        s.move(ray(1.2, 1.25), at: Self.at)
        if tool == .bevel, s.draft == nil { return }
        try #require(s.draft != nil, "\(tool) never started")
        for typed in tool == .rotate ? ["25", "-40"] : tool == .scale ? ["1.3", "0.8"] : ["0.05", "0.12", "0.31", "4"] {
            var t = s
            Self.type(&t, typed)
            let shown = t, before = t.body
            guard let steps = t.enter() else {
                #expect(shown.draft != nil)
                continue
            }
            var landed = before
            if shown.typedIsRefused {
                #expect(shown.preview == nil)
                #expect(throws: (any Error).self) { try landed.run(steps) }
                continue
            }
            try landed.run(steps)
            #expect(landed.check().isEmpty, "\(typed)")
            if let preview = shown.preview { #expect(preview == landed, "\(typed): what was drawn is not what landed") }
            else { try Self.expectDrawn(shown, in: landed, before: before) }
        }
    }
}
