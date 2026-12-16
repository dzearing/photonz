import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The Bevel tool (B) in the modelling view (`ModelerSession+Bevel.swift`):
/// press on an edge and drag and the round follows the pointer, or type a
/// size; Option switches Round and Bevel; what is picked first is what it
/// softens; a double click repeats the last.
@Suite("Modeler Bevel tool")
struct ModelerBevelSessionTests {

    static func session() throws -> ModelerSession {
        var s = ModelerSession(body: try ModelerSoftenTests.box())
        s.grid = 0
        s.setTool(.bevel)
        return s
    }

    /// Straight down at (x, z).
    static func ray(_ x: Double, _ z: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, 5, z), direction: Vec3(0, -1, 0))
    }

    static let at = CGPoint(x: 100, y: 100)
    static let away = CGPoint(x: 140, y: 100)

    /// The top front edge, along x at y 1, z 0.
    static func frontTop(_ body: ModelerBody) throws -> Int {
        try #require(ModelerSoftenTests.edge(body, Vec3(0, 1, 0), Vec3(1, 1, 0)))
    }

    /// The round's size whose middle sits `depth` in from a square edge.
    static func roundSize(depth: Double) -> Double { depth / (2.0.squareRoot() - 1) }

    @Test("B picks Bevel; its tooltip says so")
    func letter() {
        #expect(ModelerTool.tool(forLetter: "b") == .bevel)
        #expect(ModelerTool.bevel.help == "Bevel (B)")
        #expect(ModelerTool.bevel.inToolBar)
    }

    @Test("Press on an edge and drag in: the round follows the pointer live, and letting go is one soften step")
    func dragSizes() throws {
        var s = try Self.session()
        let edge = try Self.frontTop(s.body)
        s.move(Self.ray(0.5, 0.001), at: Self.at)
        _ = s.press(Self.ray(0.5, 0.001), at: Self.at)
        s.drag(Self.ray(0.5, 0.05), at: Self.away)
        // Straight down at z 0.05 is 0.05 * sqrt 2 in along the corner's middle.
        let size = Self.roundSize(depth: 0.05 * 2.0.squareRoot())
        let soft = try #require(s.preview?.softening(of: edge))
        #expect(abs(soft.size - size) < 1e-9)
        #expect(s.readout == s.units.words(size))
        let steps = s.release(Self.ray(0.5, 0.05), at: Self.away)
        guard case .soften(.ids([edge]), let made?)? = steps?.first, steps?.count == 1 else {
            Issue.record("not one soften step: \(String(describing: steps))")
            return
        }
        #expect(made.shape == .round)
        #expect(abs(made.size - size) < 1e-9)
        #expect(s.draft == nil)
        #expect(s.preview == nil)
    }

    @Test("Click, then type a size with a unit and Return: exactly that size")
    func typedSize() throws {
        var s = try Self.session()
        let edge = try Self.frontTop(s.body)
        s.move(Self.ray(0.5, 0.001), at: Self.at)
        _ = s.press(Self.ray(0.5, 0.001), at: Self.at)
        _ = s.release(Self.ray(0.5, 0.001), at: Self.at)
        #expect(s.isBevelling)
        for ch in "20mm" { let took = s.type(ch); #expect(took) }
        let steps = s.enter()
        #expect(steps == [.soften(.ids([edge]), ModelerSoftening(.round, size: 0.02))])
    }

    @Test("Option switches to Bevel while one is under way, the cut staying under the pointer; it stays Bevel next time")
    func optionSwitches() throws {
        var s = try Self.session()
        let edge = try Self.frontTop(s.body)
        _ = s.press(Self.ray(0.5, 0.001), at: Self.at)
        _ = s.release(Self.ray(0.5, 0.001), at: Self.at)
        s.move(Self.ray(0.5, 0.05), at: Self.at)
        s.toggleRoundCorners()
        #expect(s.bevelShape == .bevel)
        let soft = try #require(s.preview?.softening(of: edge))
        #expect(soft.shape == .bevel)
        // A square edge's flat cut through that middle runs back 0.1 along each face.
        #expect(abs(soft.size - 0.1) < 1e-9)
        for ch in "3s" { let took = s.type(ch); #expect(took) }
        let entered = s.enter()
        #expect(entered == nil)
        #expect(s.bevelSegments == 3)
        #expect(s.preview?.softening(of: edge)?.segments == 3)
        let steps = s.press(Self.ray(0.5, 0.05), at: Self.at)
        guard case .soften(_, let made?)? = steps?.first else {
            Issue.record("no soften step")
            return
        }
        #expect(made.shape == .bevel)
        #expect(made.segments == 3)
    }

    @Test("A face picked first: Bevel softens all its edges, wherever the press lands")
    func pickedFace() throws {
        var s = try Self.session()
        let top = try #require(s.body.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.99 && p.origin.y > 0.5 } else { return false }
        }?.key)
        s.pickExactly([.face(top)])
        _ = s.press(Self.ray(0.5, 0.001), at: Self.at)
        _ = s.release(Self.ray(0.5, 0.001), at: Self.at)
        for ch in "0.1" { _ = s.type(ch) }
        let entered = s.enter()
        guard case .soften(.ids(let edges), _)? = entered?.first else {
            Issue.record("no soften step")
            return
        }
        #expect(Set(edges) == Set(s.body.softenableEdges(ofFace: top)))
        #expect(edges.count == 4)
    }

    @Test("Esc puts a bevel down: nothing changes")
    func escCancels() throws {
        var s = try Self.session()
        let before = s.body
        _ = s.press(Self.ray(0.5, 0.001), at: Self.at)
        s.drag(Self.ray(0.5, 0.05), at: Self.away)
        #expect(s.preview != nil)
        s.cancel()
        #expect(s.draft == nil)
        #expect(s.preview == nil)
        #expect(s.body == before)
    }

    @Test("Too far: the size stops at the largest that fits and the readout says max")
    func clampedReadout() throws {
        var s = try Self.session()
        let edge = try Self.frontTop(s.body)
        _ = s.press(Self.ray(0.5, 0.001), at: Self.at)
        _ = s.release(Self.ray(0.5, 0.001), at: Self.at)
        s.move(Self.ray(0.5, 0.9), at: Self.at)
        let most = try #require(s.body.largestSoftSize(edge, shape: .round))
        #expect(s.readout == s.units.words(most) + " max")
        let pressed = s.press(Self.ray(0.5, 0.9), at: Self.at)
        guard case .soften(_, let made?)? = pressed?.first else {
            Issue.record("no soften step")
            return
        }
        #expect(abs(made.size - most) < 1e-12)
    }

    @Test("Later: a press on a softened edge's round takes that edge, and a double click on another repeats the last size")
    func editLaterAndRepeat() throws {
        var s = try Self.session()
        let edge = try Self.frontTop(s.body)
        _ = s.press(Self.ray(0.5, 0.001), at: Self.at)
        _ = s.release(Self.ray(0.5, 0.001), at: Self.at)
        for ch in "0.2" { _ = s.type(ch) }
        var body = s.body
        let entered = s.enter()
        try body.run(try #require(entered))
        s.replaceBody(body)
        // Straight down onto the round's middle (z about 0.06).
        _ = s.press(Self.ray(0.5, 0.06), at: Self.at)
        guard case .bevel(let d)? = s.draft else {
            Issue.record("no bevel under way")
            return
        }
        #expect(d.edges == [edge])
        #expect(abs(d.softening.size - 0.2) < 1e-9)
        s.cancel()
        // The back top edge, by a double click.
        let back = try #require(ModelerSoftenTests.edge(s.body, Vec3(0, 1, 1), Vec3(1, 1, 1)))
        let again = s.doubleClick(Self.ray(0.5, 0.999), at: Self.at)
        #expect(again == [.soften(.ids([back]), ModelerSoftening(.round, size: 0.2))])
    }

    @Test("Select on a softened edge's round picks that edge")
    func selectPicksTheRound() throws {
        var body = try ModelerSoftenTests.box()
        let edge = try Self.frontTop(body)
        try body.soften([edge], ModelerSoftening(.round, size: 0.2))
        var s = ModelerSession(body: body)
        s.setTool(.select)
        // Straight down onto the round, well clear of the old sharp line.
        s.pick(Self.ray(0.5, 0.08))
        #expect(s.picks == [.edge(edge)])
    }
}
