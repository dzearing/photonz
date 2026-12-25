import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// What the modelling tool in hand can be set to (`ModelerSession+Options.swift`):
/// shown at once, live on what is being drawn, and out of the way of it.
@Suite("Modeler tool options")
struct ModelerOptionsTests {
    static let at = ModelerOffsetTests.at

    static func offsetting(to x: Double? = 0.7) throws -> ModelerSession {
        var s = try ModelerOffsetTests.session()
        let r = ModelerOffsetTests.ray(0, 0)
        s.move(r, at: at)
        _ = s.press(r, at: at)
        _ = s.release(r, at: at)
        if let x { s.move(ModelerOffsetTests.ray(x, 0), at: at) }
        return s
    }

    static func distance(_ s: ModelerSession) -> Double? {
        if case .offset(_, _, let d, _, _, _)? = s.draft { return d }
        return nil
    }

    /// The radii of the arcs round a face's outline.
    static func arcs(_ body: ModelerBody, _ face: Int) -> [Double] {
        body.faces[face]?.loops[0].compactMap { c in
            if case .arc(_, _, let r)? = body.edges[c.edge]?.curve { return r }
            return nil
        } ?? []
    }

    // MARK: The radius of its own

    @Test("A radius of its own: a corner of 0.1 on a copy 0.25 in, and one 0.25 in when none is given")
    func ownRadius() throws {
        for (radius, want) in [(0.1, 0.1), (nil, 0.25)] as [(Double?, Double)] {
            var body = try ModelerOffsetTests.block()
            let top = try #require(ModelerOffsetTests.top(body))
            let inset = try body.offset(top, by: -0.25, round: true, radius: radius)
            let r = Self.arcs(body, inset)
            #expect(r.count == 4 && r.allSatisfy { abs($0 - want) < 1e-9 }, "\(r)")
            // 1.5 square less its four corners, by hand.
            #expect(abs(body.area(of: inset, detail: .standard) - (2.25 - (4 - .pi) * want * want)) < 2e-3)
            #expect(body.check().isEmpty)
        }
    }

    @Test("A radius too big for the shape is held to the largest that fits: half the short side")
    func heldToTheLargest() throws {
        var body = ModelerBody()
        let face = try body.draw(.polygon([Vec3(-2, 0, -1), Vec3(-2, 0, 1), Vec3(2, 0, 1), Vec3(2, 0, -1)]), on: .plane(.ground))
        let corner = try #require(body.offsetCopy(face, by: -0.25, round: true, radius: 9)?.corner)
        #expect(corner.isHeld)
        #expect(abs(corner.radius - 0.75) < 1e-6)
        let inset = try body.offset(face, by: -0.25, round: true, radius: 9)
        #expect(abs(body.area(of: inset, detail: .standard) - (2 * 1.5 + .pi * 0.75 * 0.75)) < 6e-3)
        #expect(body.check().isEmpty)
        // One that fits is not held.
        #expect(body.offsetCopy(inset, by: -0.1, round: true, radius: 0.2)?.corner?.isHeld != true)
    }

    @Test("Left alone, a distance with no room for corners as round still makes the copy")
    func distanceAsTheRadiusIsHeldToo() throws {
        // 0.8 in from a 2 by 2 leaves 0.4: corners of 0.8 cannot fit, 0.2 can.
        let body = try ModelerOffsetTests.block()
        let top = try #require(ModelerOffsetTests.top(body))
        let corner = try #require(body.offsetCopy(top, by: -0.8, round: true)?.corner)
        #expect(corner.isHeld)
        #expect(abs(corner.radius - 0.2) < 1e-6)
    }

    @Test("An L's corners are held before the notch's would cross the outline it copies, and the copy is sound", arguments: [-0.1, 0.1, -0.3])
    func heldOnAnL(_ d: Double) throws {
        let l = [Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 0, -1), Vec3(1, 0, -1), Vec3(1, 0, -2), Vec3(0, 0, -2)]
        var body = ModelerBody()
        let face = try body.draw(.polygon(l), on: .plane(.ground))
        let copy = try #require(body.offsetCopy(face, by: d, round: true, radius: 5))
        let corner = try #require(copy.corner)
        #expect(corner.isHeld && corner.radius > abs(d) * 0.6, "\(corner)")
        // All of it stays on its own side, by hand: the L is what is under 1
        // one way or the other.
        for p in copy.outline {
            let x = p.x, y = -p.z
            let inside = x > 0 && y > 0 && x < 2 && y < 2 && (x < 1 || y < 1)
            #expect(inside == (d < 0), "\(p)")
        }
        _ = try body.offset(face, by: d, round: true, radius: 5)
        #expect(body.check().isEmpty)
    }

    @Test("On a face whose edges are rounded, or rounded by a changing radius, a radius too big is held and the copy lands sound", arguments: [
        ModelerSoftening(.round, size: 0.2), ModelerSoftening(.bevel, size: 0.15),
        ModelerSoftening(.round, size: 0.3, radii: [.init(at: 0, radius: 0.1), .init(at: 0.5, radius: 0.3), .init(at: 1, radius: 0.1)]),
    ])
    func heldBesideRounds(_ soft: ModelerSoftening) throws {
        var body = try ModelerOffsetTests.block()
        let top = try #require(ModelerOffsetTests.top(body))
        try body.run([.soften(.face(.id(top)), soft)])
        let rounds = body.softened(detail: .standard)
        // Every radius makes a copy, the ones in between too: 0.2 lined up with
        // the changing round's steps and drew none.
        for radius in [0.05, 0.1, 0.2, 0.3, 0.5, 0.65, 1] {
            #expect(body.offsetCopy(top, by: -0.1, round: true, radius: radius, soft: rounds)?.corner != nil, "\(radius)")
        }
        let corner = body.offsetCopy(top, by: -0.1, round: true, radius: 9, soft: rounds)?.corner
        let held = try #require(corner)
        #expect(held.isHeld && held.radius > 0.1 && held.radius < 1, "\(held)")
        _ = try body.offset(top, by: -0.1, round: true, radius: 9)
        #expect(body.check().isEmpty)
    }

    @Test("model_solid takes the radius: it rounds by itself, and refuses 0 or sharp corners with one")
    func agentRadius() {
        func parse(_ extra: [String: AgentJSON]) -> ModelerStep? {
            var step: [String: AgentJSON] = ["offset": .string("last"), "distance": .number(-0.05)]
            step.merge(extra) { $1 }
            let args: [String: AgentJSON] = ["steps": .array([
                .object(["draw": .string("rectangle"), "on": .string("ground"), "center": .array([.number(0), .number(0), .number(0)]),
                         "width": .number(2), "height": .number(2)]), .object(step)])]
            guard case .success(.modelSolid(_, let call)) = AgentTools.modelerRequest(args, document: nil) else { return nil }
            return call.steps.last
        }
        #expect(parse(["radius": .number(0.02)]) == .offset(.last, by: -0.05, round: true, radius: 0.02))
        #expect(parse(["round": .bool(true)]) == .offset(.last, by: -0.05, round: true))
        #expect(parse(["radius": .number(0)]) == nil)
        #expect(parse(["round": .bool(false), "radius": .number(0.02)]) == nil)
    }

    @Test("An agent is told when its radius was held, and to what")
    func agentIsToldOfAHeldRadius() {
        let draw = ModelerStep.draw(.rectangle(center: .zero, width: 2, height: 2), on: nil)
        func said(_ radius: Double?) -> [String] {
            ModelerBody().heldCorners([draw, .pushPull(.last, by: 1, newFace: false), .offset(.last, by: -0.8, round: true, radius: radius)])
        }
        #expect(said(9) == ["step 3: radius 9 held to 0.2, the largest that fits"])
        #expect(said(0.1).isEmpty && said(nil).isEmpty)
    }

    // MARK: Which tools have any

    @Test("Offset, Bevel, Helix and Follow Path have options; every other tool has none")
    func whichTools() throws {
        var s = try ModelerOffsetTests.session()
        let has: [ModelerTool: [ModelerOption]] = [.offset: [.corners, .distance], .bevel: [.shape, .size],
                                                   .helix: [.turns, .winds], .followPath: [.hold]]
        for tool in ModelerTool.allCases {
            s.setTool(tool)
            #expect(s.options == has[tool] ?? [], "\(tool)")
        }
        s.setTool(.offset)
        s.setRoundCorners(true)
        #expect(s.options == [.corners, .radius, .distance])
        s.setTool(.bevel)
        s.setBevelShape(.bevel)
        #expect(s.options == [.shape, .size, .steps, .profile])
    }

    // MARK: Offset

    @Test("A first offset on a square face has sharp corners")
    func firstIsSharp() throws {
        var s = try Self.offsetting()
        #expect(!s.roundsCorners)
        let landed = s.press(ModelerOffsetTests.ray(0.7, 0), at: Self.at)
        let steps = try #require(landed)
        var body = s.body
        try body.run(steps)
        let inset = try #require(body.faces.keys.max())
        #expect(Self.arcs(body, inset).isEmpty)
        #expect(body.faces[inset]?.loops[0].count == 4)
    }

    @Test("Round, then a radius: the copy under way changes at once, and the step carries both")
    func cornersLive() throws {
        var s = try Self.offsetting()
        s.setRoundCorners(true)
        // It starts equal to the distance, and follows it.
        #expect(abs(s.cornerNow.radius - 0.3) < 1e-9 && !s.cornerNow.isHeld)
        s.move(ModelerOffsetTests.ray(0.8, 0), at: Self.at)
        #expect(abs(s.cornerNow.radius - 0.2) < 1e-9)
        let before = s.draft
        s.setCornerRadius(0.05)
        #expect(s.draft != before)
        #expect(abs(s.cornerNow.radius - 0.05) < 1e-9)
        // Its own number: the distance moves and it stays.
        s.move(ModelerOffsetTests.ray(0.7, 0), at: Self.at)
        #expect(abs(s.cornerNow.radius - 0.05) < 1e-9)
        s.setCornerRadius(50)
        #expect(s.cornerNow.isHeld && abs(s.cornerNow.radius - 0.7) < 1e-6)
        s.setCornerRadius(0.05)
        guard case .offset(_, let d, true, let radius)? = s.press(ModelerOffsetTests.ray(0.7, 0), at: Self.at)?.first else {
            Issue.record("no rounded offset")
            return
        }
        #expect(abs(d + 0.3) < 1e-9 && radius == 0.05)
        s.setCornerRadius(nil)
        #expect(s.cornerRadius == nil)
    }

    @Test("Sharp again drops the radius from the step")
    func sharpHasNoRadius() throws {
        var s = try Self.offsetting()
        s.setRoundCorners(true)
        s.setCornerRadius(0.05)
        s.setRoundCorners(false)
        guard case .offset(_, _, false, nil)? = s.press(ModelerOffsetTests.ray(0.7, 0), at: Self.at)?.first else {
            Issue.record("not a sharp offset")
            return
        }
    }

    @Test("A distance set in the options holds while the pointer goes back, the way it was going; a minus goes the other way")
    func distanceHolds() throws {
        var s = try Self.offsetting()
        s.setOffsetDistance(0.4)
        #expect(Self.distance(s) == -0.4)
        s.move(ModelerOffsetTests.ray(0.9, 0), at: Self.at)
        #expect(Self.distance(s) == -0.4)
        #expect(s.offsetAmount == 0.4)
        guard case .offset(_, let d, false, nil)? = s.press(ModelerOffsetTests.ray(0.9, 0), at: Self.at)?.first else {
            Issue.record("no offset")
            return
        }
        #expect(d == -0.4)
        #expect(!s.holdsSize)
        var out = try Self.offsetting()
        out.setOffsetDistance(-0.4)
        #expect(Self.distance(out) == 0.4)
    }

    @Test("A distance set before anything is clicked is the next copy's, once")
    func distanceFirst() throws {
        var s = try ModelerOffsetTests.session()
        s.setOffsetDistance(0.25)
        #expect(s.draft == nil && s.offsetAmount == 0.25)
        let r = ModelerOffsetTests.ray(0, 0)
        s.move(r, at: Self.at)
        _ = s.press(r, at: Self.at)
        #expect(Self.distance(s) == -0.25)
        s.cancel()
        _ = s.press(r, at: Self.at)
        #expect(Self.distance(s) != -0.25)
    }

    @Test("With a face picked first, the distance draws the copy with no click, and Return lands it")
    func distanceOnAPick() throws {
        var s = try ModelerOffsetTests.session()
        let top = try #require(ModelerOffsetTests.top(s.body))
        s.picks = [.face(top)]
        s.setOffsetDistance(0.25)
        #expect(Self.distance(s) == -0.25)
        let landed = s.enter()
        #expect(landed == [.offset(.id(top), by: -0.25, round: false)])
    }

    @Test("On the way to the options the copy waits as the pointer left it, and carries on after")
    func waits() throws {
        var s = try Self.offsetting()
        let rested = s.draft
        s.move(ModelerOffsetTests.ray(0.95, 0), at: Self.at)
        s.waitForOptions(as: rested)
        #expect(abs((Self.distance(s) ?? 0) + 0.3) < 1e-9)
        s.move(ModelerOffsetTests.ray(0.5, 0), at: Self.at)
        #expect(abs((Self.distance(s) ?? 0) + 0.3) < 1e-9)
        s.optionsLeft()
        s.move(ModelerOffsetTests.ray(0.5, 0), at: Self.at)
        #expect(abs((Self.distance(s) ?? 0) + 0.5) < 1e-9)
    }

    // MARK: Bevel, Helix, Follow Path

    @Test("Bevel's shape, size, steps and profile change the cut being drawn")
    func bevel() throws {
        var s = try ModelerBevelSessionTests.session()
        let edge = try ModelerBevelSessionTests.frontTop(s.body)
        s.move(ModelerBevelSessionTests.ray(0.5, 0.001), at: Self.at)
        _ = s.press(ModelerBevelSessionTests.ray(0.5, 0.001), at: Self.at)
        _ = s.release(ModelerBevelSessionTests.ray(0.5, 0.001), at: Self.at)
        s.setBevelSize(0.1)
        s.setBevelShape(.bevel)
        s.setBevelSteps(4)
        s.setBevelProfile(0.25)
        s.setBevelSize(0.1)
        s.move(ModelerBevelSessionTests.ray(0.5, 0.3), at: ModelerBevelSessionTests.away)
        let cut = try #require(s.preview?.softening(of: edge))
        #expect(cut.shape == .bevel && cut.segments == 4 && abs(cut.profile - 0.25) < 1e-9)
        #expect(abs(cut.size - 0.1) < 1e-9 && s.bevelAmount == 0.1 && !s.bevelIsHeld)
        let landed = s.enter()
        #expect(landed?.count == 1)
        s.setBevelSteps(0)
        #expect(s.bevelSegments == 1)
    }

    @Test("Helix turns are kept for the next one, and wind either way")
    func helix() throws {
        var s = try ModelerOffsetTests.session()
        s.setTool(.helix)
        #expect(s.turnsNow == 2)
        s.setTurns(5)
        s.setWindsLeft(true)
        #expect(s.turnsNow == -5)
        // The box shows how many; the way it winds stays.
        s.setTurns(3)
        #expect(s.turnsNow == -3)
        s.setWindsLeft(false)
        #expect(s.turnsNow == 3)
        s.setTurns(0)
        #expect(s.turnsNow == 3)
        s.setTool(.followPath)
        s.setSweepHold(.level)
        #expect(s.sweepHold == .level)
    }

    // MARK: A tap of Option

    @Test("Down and up again alone is a tap; with a click, a key, another modifier, a long hold or the window gone it is none")
    func optionTap() {
        func tap(_ between: (inout ModelerOptionTap) -> Void = { _ in }, others: Bool = false, up: Double = 0.2) -> Bool {
            var t = ModelerOptionTap()
            _ = t.changed(option: true, others: others, at: 0)
            between(&t)
            return t.changed(option: false, others: false, at: up)
        }
        #expect(tap())
        #expect(!tap({ $0.spoil() }))
        #expect(!tap({ $0.lost() }))
        #expect(!tap({ _ = $0.changed(option: true, others: true, at: 0.1) }))
        #expect(!tap(others: true))
        #expect(!tap(up: 1.5))
        // Command going up after Option leaves nothing behind.
        var t = ModelerOptionTap()
        _ = t.changed(option: true, others: true, at: 0)
        let first = t.changed(option: false, others: true, at: 0.1), second = t.changed(option: false, others: false, at: 0.2)
        #expect(!first && !second)
        _ = t.changed(option: true, others: false, at: 1)
        let clean = t.changed(option: false, others: false, at: 1.1)
        #expect(clean)
    }

    // MARK: Out of the way

    static let view = CGSize(width: 1200, height: 800)
    static let box = CGSize(width: 330, height: 38)
    static let room = 440.0

    static func place(_ shapes: [ModelerOptionsPlace.Shape], was: ModelerOptionsPlace? = nil) -> ModelerOptionsPlace {
        .clear(box, room: room, in: view, bar: 44, foot: 16, top: 30, of: shapes, was: was)
    }

    static func frame(_ place: ModelerOptionsPlace) -> CGRect {
        place.frame(box, room: room, in: view, bar: 44, foot: 16, top: 30)
    }

    static func quad(_ r: CGRect) -> ModelerOptionsPlace.Shape {
        .init(points: [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)],
              isArea: true)
    }

    @Test("Over the bar when that is clear, and never over the face in hand, however big it is in the view")
    func placeIsClear() {
        #expect(Self.place([]) == .overBar)
        #expect(Self.place([Self.quad(CGRect(x: 400, y: 200, width: 400, height: 300))]) == .overBar)
        #expect(Self.place([Self.quad(CGRect(x: 300, y: 200, width: 600, height: 560))]) != .overBar)
        #expect(Self.place([Self.quad(CGRect(x: -500, y: -500, width: 3000, height: 3000))]) == .strip)
        var met = 0
        for w in stride(from: 100.0, through: 1600, by: 150) {
            for h in stride(from: 100.0, through: 1200, by: 110) {
                for x in stride(from: -200.0, through: 1000, by: 170) {
                    let face = Self.quad(CGRect(x: x, y: 760 - h, width: w, height: h))
                    let place = Self.place([face])
                    if place != .strip, face.meets(Self.frame(place)) { met += 1 }
                }
            }
        }
        #expect(met == 0)
    }

    @Test("An edge crossing it, a grip in it and the view cube all move it; it goes nowhere it need not")
    func placeOfEdges() {
        let edge = ModelerOptionsPlace.Shape(points: [CGPoint(x: 600, y: 0), CGPoint(x: 600, y: 800)], isArea: false)
        #expect(Self.place([edge]) == .bottomLeft)
        let grip = ModelerOptionsPlace.Shape(points: [CGPoint(x: Self.frame(.overBar).midX, y: Self.frame(.overBar).midY)], isArea: false)
        #expect(Self.place([grip]) == .bottomLeft)
        #expect(Self.place([grip], was: .bottomRight) == .bottomRight)
        #expect(Self.place([], was: .bottomRight) == .overBar)
    }

    @Test("In four viewports only what each one shows is in the way")
    func clippedToItsViewport() {
        let pane = CGRect(x: 0, y: 0, width: 600, height: 400)
        let big = Self.quad(CGRect(x: -100, y: -100, width: 2000, height: 2000)).clipped(to: pane)
        #expect(big.count == 1 && !big[0].meets(Self.frame(.overBar)))
        #expect(big[0].meets(CGRect(x: 580, y: 380, width: 40, height: 40)))
        let edge = ModelerOptionsPlace.Shape(points: [CGPoint(x: 300, y: 200), CGPoint(x: 300, y: 900)], isArea: false).clipped(to: pane)
        #expect(edge.count == 1 && edge[0].points.last?.y == 400)
        #expect(Self.quad(CGRect(x: 700, y: 500, width: 50, height: 50)).clipped(to: pane).isEmpty)
    }

    @Test("A choice that shows another box grows it to the right: its left edge stays under the pointer")
    func leadingEdgeStays() {
        for place in ModelerOptionsPlace.allCases {
            let small = place.frame(CGSize(width: 330, height: 38), room: 440, in: Self.view, bar: 44, foot: 16, top: 30)
            let big = place.frame(CGSize(width: 440, height: 38), room: 440, in: Self.view, bar: 44, foot: 16, top: 30)
            if place == .bottomLeft || place == .bottomRight || place == .topLeft { #expect(small.minX == big.minX, "\(place)") }
            #expect(big.maxX <= Self.view.width)
        }
    }

    @Test("A face that runs behind the eye is cut there, so what is seen of it still counts")
    func nearPlane() throws {
        var camera = ModelerCamera.start
        camera.target = Vec3(0, 1, 0)
        camera.distance = 0.5
        let floor = ModelerInHand(points: [Vec3(-50, 0, -50), Vec3(50, 0, -50), Vec3(50, 0, 50), Vec3(-50, 0, 50)], isArea: true)
        let seen = floor.seen(by: camera, in: Self.view)
        #expect(seen.count >= 3)
        #expect(ModelerOptionsPlace.Shape(points: seen, isArea: true).meets(Self.frame(.overBar)))
    }

    @Test("What is in hand: the face being offset, and what is picked, each once")
    func inHand() throws {
        var s = try Self.offsetting()
        let top = try #require(ModelerOffsetTests.top(s.body))
        s.picks = [.face(top)]
        #expect(s.inHand.filter(\.isArea).count == 1)
        #expect(s.inHand.first?.points.count == 4)
    }
}
