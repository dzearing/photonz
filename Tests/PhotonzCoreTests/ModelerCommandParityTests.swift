import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Every command in the Model menu makes the model an agent's step makes of
/// the same pick. Each case picks something, runs the command as the menu
/// does (a number typed and Return where it asks for one), and lands the
/// agent's step on the same model beside it: the two must be equal, and one
/// step each. A menu command with no case here fails.
@Suite("A menu command and the agent's step make the same model")
struct ModelerCommandParityTests {

    /// What the command made by hand, and what an agent says for it.
    struct Pair {
        var body: ModelerBody
        var steps: [ModelerStep]?
        var agent: String
    }

    static func session(_ body: ModelerBody) -> ModelerSession {
        var s = ModelerSession(body: body)
        s.setTool(.select)
        s.grid = 0
        return s
    }

    static func typed(_ s: inout ModelerSession, _ text: String) -> [ModelerStep]? {
        for ch in text { _ = s.type(ch) }
        return s.enter()
    }

    // MARK: What is picked

    static func box() throws -> ModelerBody {
        var b = ModelerBody()
        try b.run([.draw(.rectangle(center: .zero, width: 1, height: 1), on: nil), .pushPull(.last, by: 0.5, newFace: false)])
        return b
    }

    /// A sculpted ball with its front masked.
    /// Its regions kept, its mask gone.
    static func cleared(_ body: ModelerBody) throws -> ModelerBody {
        var b = body
        try b.run([.sculpt(.mask(.clear, on: .last))])
        return b
    }

    static func masked() throws -> ModelerBody {
        var b = ModelerBody()
        try b.run([.sculpt(.skeleton([SculptBall(center: .zero, radius: 0.5, parent: nil)], mirror: false, detail: 0.06, on: nil)),
                   .sculpt(.stroke(SculptStroke(brush: .mask, path: [Vec3(0, 0, 0.5)], radius: 0.3, strength: 1, symmetry: []), on: .last))])
        return b
    }

    static func top(_ b: ModelerBody) throws -> Int {
        try #require(b.faces.first { if case .plane(let p) = $0.value.surface { p.normal.y > 0.9 } else { false } }?.key)
    }

    static func cage(_ pick: (Int, ModelerCage) -> ModelerCagePick) throws -> (ModelerSession, Int) {
        var b = ModelerBody()
        let id = try b.addCage(.box())
        var s = session(b)
        s.setCagePick(pick(id, try #require(b.cages?[id])))
        return (s, id)
    }

    static func words(_ e: ModelerCage.EdgeKey) -> String { "[\(e.a), \(e.b)]" }
    static func words(_ p: Vec3) -> String { "[\(p.x), \(p.y), \(p.z)]" }

    static func skins(_ s: inout ModelerSession, curves: [Int] = [], surfaces: [Int] = [], panels: [Int] = []) {
        var pick = ModelerSkinPick()
        pick.curves = curves.map { .path($0) }
        pick.surfaces = surfaces
        pick.panels = panels
        s.setSkinPick(pick)
    }

    /// A bowed sheet, and a round curve in front of it.
    static func sheet(cut: Bool = false) throws -> (body: ModelerBody, surface: Int, curve: Int, panel: Int) {
        var b = ModelerBody()
        func rib(_ y: Double) -> ModelerSweepPath { SkinKit.curve(Vec3(-0.6, y, 0), Vec3(-0.3, y, 0.15), Vec3(0.3, y, 0.15), Vec3(0.6, y, 0)) }
        let ribs = try [0.0, 0.4, 0.8].map { try b.addPath(rib($0)) }
        let id = try b.addSkin(ModelerSkin(kind: .loft, curves: ribs.map { .path($0) }))
        let c = try b.addPath(SkinKit.circle(Vec3(0, 0.4, 0.5), 0.2))
        if cut { try b.run(AgentModelerTests.call(#"{"steps": [{"cutPanel": \#(id), "with": \#(c)}]}"#).steps) }
        return (b, id, c, b.finishes?[id]?.panels?.keys.first ?? -1)
    }

    /// Two surfaces that share a straight edge at a corner.
    static func corner() throws -> (body: ModelerBody, edge: Int, first: Int, second: Int) {
        var b = ModelerBody()
        let edge = try b.addPath(SkinKit.line(Vec3(0, 0.5, 0), Vec3(1, 0.5, 0)))
        let back = try b.addPath(SkinKit.line(Vec3(0, 0.5, -0.5), Vec3(1, 0.5, -0.5)))
        let foot = try b.addPath(SkinKit.line(Vec3(0, 0, 0), Vec3(1, 0, 0)))
        let first = try b.addSkin(ModelerSkin(kind: .loft, curves: [.path(back), .path(edge)]))
        let second = try b.addSkin(ModelerSkin(kind: .loft, curves: [.path(edge), .path(foot)]))
        return (b, edge, first, second)
    }

    static func rings(surface: Bool) throws -> (body: ModelerBody, curves: [Int], surface: Int) {
        var b = ModelerBody()
        let ids = try [SkinKit.circle(.zero, 0.5), SkinKit.circle(Vec3(0, 0, 1), 0.4)].map { try b.addPath($0) }
        let made = surface ? try b.addSkin(ModelerSkin(kind: .loft, curves: ids.map { .path($0) })) : -1
        return (b, ids, made)
    }

    static func blended() throws -> (body: ModelerBody, sweep: Int) {
        var b = ModelerBody()
        let steps = try AgentModelerTests.call(ModelerBlendStepTests.squareCirclePath).steps
        let drawn = try b.run(Array(steps.prefix(3)))
        let made = try b.run([.followFace(.id(drawn[0]), along: .path(drawn[2]), hold: .follow, capped: true, into: .found, ease: .easeInOut)])
        let sweep = try #require(made.first)
        // A curve drawn first, so that every ease in the menu is a change.
        try b.run([.blendSweep(sweep, ease: nil, turns: nil, curve: .custom(x1: 0.8, y1: 0, x2: 1, y2: 0.2))])
        return (b, sweep)
    }

    // MARK: Each command

    static let cases: [AppCommandID: @Sendable () throws -> [Pair]] = [
        .modelerDivide: {
            var s = session(try box())
            let edge = try #require(s.body.edges.keys.min())
            s.pickExactly([.edge(edge)])
            let at = try #require(s.body.edgeMiddle(edge))
            return [Pair(body: s.body, steps: s.dividePickedStep(into: 3).map { [$0] }, agent: #"{"divide": \#(words(at)), "into": 3}"#)]
        },
        .modelerMakeSharp: {
            var b = try box()
            let edge = try #require(b.softenableEdges(ofFace: try top(b)).min())
            let at = try #require(b.edgeMiddle(edge))
            try b.run([.soften(.ids([edge]), ModelerSoftening(.round, size: 0.05))])
            var s = session(b)
            s.pickExactly([.edge(edge)])
            return [Pair(body: b, steps: s.softenSteps(nil), agent: #"{"soften": [\#(words(at))], "shape": "sharp"}"#)]
        },
        .modelerShell: {
            var s = session(try box())
            let face = try top(s.body)
            s.pickExactly([.face(face)])
            s.startShell()
            return [Pair(body: s.body, steps: typed(&s, "0.02"), agent: #"{"shell": [\#(face)], "thickness": 0.02}"#)]
        },
        .modelerReverseFaces: {
            var b = ModelerBody()
            try b.run([.draw(.rectangle(center: .zero, width: 1, height: 1), on: nil)])
            let face = try #require(b.faces.keys.first)
            var s = session(b)
            s.pickExactly([.face(face)])
            return [Pair(body: b, steps: s.reverseSteps(), agent: #"{"reverse": \#(face)}"#)]
        },
        .modelerBlend: {
            let (b, sweep) = try blended()
            let s = session(b)
            let eases = ModelerBlendEase.allCases.map { ease in
                Pair(body: b, steps: s.blendSteps(ease), agent: #"{"blend": \#(sweep), "ease": "\#(ease.rawValue)"}"#)
            }
            let turn = ModelerSession.turnSeam(of: sweep, by: ModelerSession.seamTurn, in: b)
            // The seam of a surface through closed curves turns the same way.
            let (rb, curves, surface) = try rings(surface: true)
            var t = session(rb)
            skins(&t, surfaces: [surface])
            let turned = [(ModelerSkinCommand.turnLeft, -0.0625), (.turnRight, 0.0625)].map { command, by in
                Pair(body: rb, steps: t.skinCommand(command),
                     agent: #"{"surface": "loft", "curves": \#(curves), "turn": [0, \#(by)], "reshape": \#(surface)}"#)
            }
            return eases + [Pair(body: b, steps: turn.map { [$0] }, agent: #"{"blend": \#(sweep), "turn": 0.0625}"#)] + turned
        },
        .modelerMakeSmooth: {
            var s = session(try box())
            let face = try top(s.body)
            s.pickExactly([.face(face)])
            let (b, surface, _, _) = try sheet()
            var t = session(b)
            skins(&t, surfaces: [surface])
            return [Pair(body: s.body, steps: s.cageCommand(.makeSmooth)?.steps, agent: #"{"smooth": \#(face)}"#),
                    Pair(body: b, steps: t.skinCommand(.makeSmooth), agent: #"{"smooth": [\#(surface)]}"#)]
        },
        .modelerExtrude: {
            var (s, id) = try cage { id, _ in ModelerCagePick(cage: id, faces: [0]) }
            _ = s.startCagePull(.extrude)
            return [Pair(body: s.body, steps: typed(&s, "0.35"), agent: #"{"cage": \#(id), "do": "extrude", "faces": [0], "distance": 0.35}"#)]
        },
        .modelerInset: {
            var (s, id) = try cage { id, _ in ModelerCagePick(cage: id, faces: [0]) }
            _ = s.startCagePull(.inset)
            return [Pair(body: s.body, steps: typed(&s, "0.2"), agent: #"{"cage": \#(id), "do": "inset", "faces": [0], "distance": 0.2}"#)]
        },
        .modelerLoopCut: {
            var (s, id) = try cage { ModelerCagePick(cage: $0, edges: [ModelerCage.EdgeKey($1.faces[0][0], $1.faces[0][1])]) }
            let edge = try #require(s.cagePick?.edges.first)
            s.startCageLoopCut()
            return [Pair(body: s.body, steps: typed(&s, "3"), agent: #"{"cage": \#(id), "do": "loopCut", "edge": \#(words(edge)), "count": 3}"#)]
        },
        .modelerSlide: {
            var b = ModelerBody()
            var box = ModelerCage.box()
            let ring = try box.loopCut(through: ModelerCage.EdgeKey(0, 1), count: 1)
            let id = try b.addCage(box)
            var s = session(b)
            s.setCagePick(ModelerCagePick(cage: id, edges: Set(ring)))
            _ = s.startCagePull(.slide)
            let edges = ring.sorted().map(words).joined(separator: ", ")
            return [Pair(body: b, steps: s.cageCommand(.slide, amount: 0.25)?.steps,
                         agent: #"{"cage": \#(id), "do": "slide", "edges": [\#(edges)], "factor": 0.25}"#)]
        },
        .modelerCrease: {
            var (s, id) = try cage { ModelerCagePick(cage: $0, edges: [ModelerCage.EdgeKey($1.faces[0][0], $1.faces[0][1])]) }
            let edge = try #require(s.cagePick?.edges.first)
            _ = s.startCagePull(.crease)
            return [Pair(body: s.body, steps: typed(&s, "30"), agent: #"{"cage": \#(id), "do": "crease", "edges": [\#(words(edge))], "weight": 0.3}"#)]
        },
        .modelerMerge: {
            let (s, id) = try cage { ModelerCagePick(cage: $0, points: Set($1.faces[0].prefix(2))) }
            let points = try #require(s.cagePick?.points).sorted()
            return [Pair(body: s.body, steps: s.cageCommand(.merge)?.steps, agent: #"{"cage": \#(id), "do": "merge", "points": \#(points)}"#)]
        },
        .modelerDissolve: {
            var b = ModelerBody()
            var box = ModelerCage.box()
            let ring = try box.loopCut(through: ModelerCage.EdgeKey(0, 1), count: 1)
            let id = try b.addCage(box)
            var s = session(b)
            s.setCagePick(ModelerCagePick(cage: id, edges: Set(ring)))
            return [Pair(body: b, steps: s.cageCommand(.dissolve)?.steps,
                         agent: #"{"cage": \#(id), "do": "dissolve", "edges": [\#(ring.sorted().map(words).joined(separator: ", "))]}"#)]
        },
        .modelerBridge: {
            var b = ModelerBody()
            let one = ModelerCage.box()
            let n = one.points.count
            let two = ModelerCage(points: one.points + one.points.map { $0 + Vec3(5, 0, 0) },
                                  faces: one.faces + one.faces.map { $0.map { $0 + n } })
            let id = try b.addCage(two)
            let made = try #require(b.cages?[id])
            let right = try #require(made.faces.indices.first { (made.centre(of: $0) - Vec3(1, 0, 0)).length < 1e-9 })
            let left = try #require(made.faces.indices.first { (made.centre(of: $0) - Vec3(4, 0, 0)).length < 1e-9 })
            var s = session(b)
            s.setCagePick(ModelerCagePick(cage: id, faces: [right, left]))
            return [Pair(body: b, steps: s.cageCommand(.bridge)?.steps,
                         agent: #"{"cage": \#(id), "do": "bridge", "faces": \#([right, left].sorted())}"#)]
        },
        .modelerSmoothness: {
            let (s, id) = try cage { id, _ in ModelerCagePick(cage: id, faces: [0]) }
            return [Pair(body: s.body, steps: s.cageLevelsStep(view: 3, render: nil).map { [$0] }, agent: #"{"cage": \#(id), "do": "levels", "view": 3}"#),
                    Pair(body: s.body, steps: s.cageLevelsStep(view: nil, render: 4).map { [$0] }, agent: #"{"cage": \#(id), "do": "levels", "render": 4}"#)]
        },
        .modelerSurface: {
            var b = ModelerBody()
            let ids = try SkinKit.fender.map { try b.addPath($0) }
            var s = session(b)
            skins(&s, curves: ids)
            return [Pair(body: b, steps: s.skinCommand(.surface), agent: #"{"surface": "fill", "curves": \#(ids)}"#)]
        },
        .modelerSolidFromSections: {
            let (b, curves, _) = try rings(surface: false)
            var s = session(b)
            skins(&s, curves: curves)
            return [Pair(body: b, steps: s.skinCommand(.sectionsSolid), agent: #"{"surface": "loft", "curves": \#(curves), "ends": true}"#)]
        },
        .modelerKeepSectionHeight: {
            var b = ModelerBody()
            let section = try b.addPath(SkinKit.curve(Vec3(0, 0, 0), Vec3(0, 0.3, 0.2), Vec3(0, 0.3, 0.8), Vec3(0, 0, 1)))
            let rails = try [SkinKit.line(Vec3(0, 0, 0), Vec3(2, 0.2, 0)), SkinKit.line(Vec3(0, 0, 1), Vec3(2, 0.2, 1.2))].map { try b.addPath($0) }
            let plain = #"{"surface": "rails", "curves": [\#(section)], "rails": \#(rails)}"#
            let id = try #require(try b.run(AgentModelerTests.call(#"{"steps": [\#(plain)]}"#).steps).last)
            var s = session(b)
            skins(&s, surfaces: [id])
            let on = String(plain.dropLast()) + #", "keepHeight": true, "reshape": \#(id)}"#
            var held = b
            try held.run(AgentModelerTests.call(#"{"steps": [\#(on)]}"#).steps)
            var t = session(held)
            skins(&t, surfaces: [id])
            #expect(!s.keepsSectionHeight && t.keepsSectionHeight)
            return [Pair(body: b, steps: s.skinCommand(.keepHeight), agent: on),
                    Pair(body: held, steps: t.skinCommand(.keepHeight), agent: String(plain.dropLast()) + #", "reshape": \#(id)}"#)]
        },
        .modelerTrim: {
            let (b, surface, curve, _) = try sheet()
            var s = session(b)
            var pick = ModelerSkinPick()
            pick.curves = [.path(curve)]
            pick.surfaces = [surface]
            // Clicked beside the circle: that side is kept.
            pick.at = [surface: Vec3(0.45, 0.3, 0.05)]
            s.setSkinPick(pick)
            return [Pair(body: b, steps: s.skinCommand(.trim), agent: #"{"trim": \#(surface), "with": \#(curve), "keep": [0.45, 0.3, 0.05]}"#)]
        },
        .modelerRemoveTrim: {
            var (b, surface, curve, _) = try sheet()
            try b.run(AgentModelerTests.call(#"{"steps": [{"trim": \#(surface), "with": \#(curve), "keep": "outside"}]}"#).steps)
            var s = session(b)
            skins(&s, surfaces: [surface])
            return [Pair(body: b, steps: s.skinCommand(.removeTrim), agent: #"{"trim": \#(surface), "with": "none"}"#)]
        },
        .modelerJoin: {
            let (b, _, first, second) = try corner()
            var s = session(b)
            skins(&s, surfaces: [first, second])
            return [Pair(body: b, steps: s.skinCommand(.join), agent: #"{"join": [\#(first), \#(second)]}"#)]
        },
        .modelerSeparate: {
            var (b, _, first, second) = try corner()
            try b.run(AgentModelerTests.call(#"{"steps": [{"join": [\#(first), \#(second)]}]}"#).steps)
            let join = try #require(b.skinJoins?.keys.first)
            var s = session(b)
            skins(&s, surfaces: [first])
            return [Pair(body: b, steps: s.skinCommand(.separate), agent: #"{"unjoin": \#(join)}"#)]
        },
        .modelerMeet: {
            return try [(ModelerSkinCommand.meetTouching, "touching"), (.meetTangent, "tangent"), (.meetCurvature, "curvature")].map { command, how in
                var (b, edge, first, second) = try corner()
                // Met another way first: touching is how they start.
                let other = how == "touching" ? "tangent" : "touching"
                try b.run(AgentModelerTests.call(#"{"steps": [{"surface": \#(second), "meet": "\#(other)"}]}"#).steps)
                var s = session(b)
                skins(&s, curves: [edge])
                return Pair(body: b, steps: s.skinCommand(command),
                     agent: #"{"surface": \#(second), "meet": [{"curve": \#(edge), "how": "\#(how)", "to": \#(first)}]}"#)
            }
        },
        .modelerSoftenEdge: {
            let (b, edge, _, _) = try corner()
            var s = session(b)
            skins(&s, curves: [edge])
            let agent = #"{"soften": {"curve": \#(edge)}, "size": 0.06, "meet": "tangent"}"#
            let now = s.askNow(.soften, 0.06)
            s.startAsk(.soften)
            return [Pair(body: b, steps: typed(&s, "60"), agent: agent), Pair(body: b, steps: now, agent: agent)]
        },
        .modelerCutPanel: {
            let (b, surface, curve, _) = try sheet()
            var s = session(b)
            skins(&s, curves: [curve])
            s.startAsk(.cutPanel)
            var usual = s
            return [Pair(body: b, steps: typed(&s, "6"), agent: #"{"cutPanel": \#(surface), "with": \#(curve), "gap": 0.006}"#),
                    // Return with nothing typed is the agent's own standard.
                    Pair(body: b, steps: usual.enter(), agent: #"{"cutPanel": \#(surface), "with": \#(curve)}"#)]
        },
        .modelerKeepOnlyPanel: {
            let (b, _, _, panel) = try sheet(cut: true)
            var s = session(b)
            skins(&s, panels: [panel])
            return [Pair(body: b, steps: s.skinCommand(.keepPanel), agent: #"{"panel": \#(panel), "only": true}"#)]
        },
        .modelerPutPanelsBack: {
            var (b, surface, _, panel) = try sheet(cut: true)
            try b.run(AgentModelerTests.call(#"{"steps": [{"panel": \#(panel), "open": true}]}"#).steps)
            var s = session(b)
            skins(&s, surfaces: [surface])
            return [Pair(body: b, steps: s.skinCommand(.putBack), agent: #"{"panel": \#(panel), "open": false}"#)]
        },
        .modelerRemoveCut: {
            let (b, surface, curve, panel) = try sheet(cut: true)
            let cut = try #require(b.finishes?[surface]?.cuts?.keys.first)
            let agent = #"{"cutPanel": \#(cut), "with": "none"}"#
            var s = session(b), t = session(b)
            skins(&s, panels: [panel])
            skins(&t, curves: [curve])
            return [Pair(body: b, steps: s.skinCommand(.removeCut), agent: agent), Pair(body: b, steps: t.skinCommand(.removeCut), agent: agent)]
        },
        .modelerRemesh: {
            let b = try box()
            return [Pair(body: b, steps: [.sculpt(.remesh(detail: nil))], agent: #"{"remesh": true}"#),
                    Pair(body: b, steps: [.sculpt(.remesh(detail: 0.05))], agent: #"{"remesh": true, "detail": 0.05}"#)]
        },
        .modelerSymmetry: {
            let b = try masked()
            return [Pair(body: b, steps: [.sculpt(.symmetry(true, on: .last))], agent: #"{"symmetry": "x"}"#)]
        },
        .modelerCopySide: {
            var b = try masked()
            try b.run([.sculpt(.stroke(SculptStroke(brush: .draw, path: [Vec3(-0.45, 0, 0)], radius: 0.2, strength: 1, symmetry: []), on: .last))])
            return SculptSideWord.allCases.map {
                Pair(body: b, steps: [.sculpt(.copySide(right: $0 == .right, on: .last))], agent: #"{"copySide": "\#($0.rawValue)"}"#)
            }
        },
        .modelerMask: {
            let b = try masked()
            return SculptMaskChange.allCases.map { Pair(body: b, steps: [.sculpt(.mask($0, on: .last))], agent: #"{"mask": "\#($0.rawValue)"}"#) }
        },
        .modelerRegion: {
            let b = try masked()
            var parted = b
            try parted.run([.sculpt(.region(.fromMask, on: .last))])
            var hidden = parted
            try hidden.run([.sculpt(.region(.hide(1), on: .last))])
            return try SculptRegionWord.allCases.map { word in
                let from = word == .fromMask ? b : word == .showAll ? hidden : word == .mask ? try cleared(parted) : parted
                return Pair(body: from, steps: word.change(1).map { [.sculpt(.region($0, on: .last))] },
                            agent: word.needsRegion ? #"{"regions": "\#(word.rawValue)", "region": 1}"# : #"{"regions": "\#(word.rawValue)"}"#)
            }
        },
        .modelerExtract: {
            let b = try masked()
            return [Pair(body: b, steps: [.sculpt(.extract(thickness: 0.05, name: nil, on: .last))], agent: #"{"extract": 0.05}"#)]
        },
        .modelerThicken: {
            let (b, surface, _, _) = try sheet()
            var s = session(b)
            skins(&s, surfaces: [surface])
            s.startAsk(.thicken)
            var out = s
            let (rb, sweep) = try blended()
            var t = session(rb)
            t.startAsk(.thicken, target: sweep)
            return [Pair(body: b, steps: typed(&s, "12"), agent: #"{"thicken": \#(surface), "thickness": 0.012}"#),
                    Pair(body: b, steps: typed(&out, "-8"), agent: #"{"thicken": \#(surface), "thickness": -0.008}"#),
                    Pair(body: rb, steps: typed(&t, "2"), agent: #"{"thicken": \#(sweep), "thickness": 0.002}"#)]
        },
    ]

    /// Rows that make no step of their own.
    static let noStep: [AppCommandID: String] = [
        .modelerBrush: "takes up a brush", .modelerMakeSkin: "puts the balls down for a brush; drawing them made the step",
        .modelerPickMode: "chooses what a click picks", .modelerPickWholeSolid: "changes the pick",
        .modelerRoundCorners: "a choice Offset is made with", .modelerKeepLevel: "a choice Follow Path is made with",
        .modelerLeaveOutline: "a choice Push Pull is made with",
        .modelerLeaveCopy: "a choice Move and Rotate are made with", .modelerPositionPattern: "changes what a drag does",
        .modelerEditPart: "opens a part", .modelerShowOnlyThis: "what is shown", .modelerSetHinge: "its own window (ModelerPartHingeTests)",
        .group: "arrange's (ModelerPartsArrangeTests)", .ungroup: "arrange's (ModelerPartsArrangeTests)",
        .makeComponent: "arrange's (ModelerPartsArrangeTests)", .makeUnique: "arrange's (ModelerPartsArrangeTests)",
        .modelerAddShape: "the shape is steps an agent can say itself (ModelerStartShape.steps)",
        .modelerAddLamp: "both go through the one lamp call (EditorState.modelLamp)",
    ]

    @Test("Every Model menu command has a case here, or makes no step")
    func everyCommandIsCompared() {
        for id in Set(ModelerMenu.rows.compactMap(\.command)) {
            #expect((Self.cases[id] != nil) != (Self.noStep[id] != nil), "\(id.rawValue) is not compared with the agent's step")
        }
    }

    @Test("By hand and by an agent, the same model", arguments: AppCommandID.allCases.filter { cases[$0] != nil })
    func sameModel(_ id: AppCommandID) throws {
        let make = try #require(Self.cases[id])
        let pairs = try make()
        for pair in pairs {
            let steps = try #require(pair.steps, "\(id.rawValue) made nothing of its pick")
            var hand = pair.body, agent = pair.body
            try hand.run(steps)
            try agent.run(AgentModelerTests.call(#"{"steps": [\#(pair.agent)]}"#).steps)
            #expect(hand != pair.body, "\(id.rawValue) changed nothing: \(pair.agent)")
            #expect(hand == agent, "\(id.rawValue) and \(pair.agent) differ: \(steps)")
        }
    }

    // MARK: Commands that show their number first

    @Test("Cut Panel shows its gap and the cut at once; typing changes both; Escape leaves the model; the new panel is picked")
    func cutPanelAsks() throws {
        let (b, surface, curve, _) = try Self.sheet()
        var s = Self.session(b)
        let early = s.startAsk(.cutPanel)
        #expect(!early, "nothing is picked")
        Self.skins(&s, curves: [curve])
        let began = s.startAsk(.cutPanel)
        #expect(began && s.readout == "Gap 4 mm" && s.cageCommandUnderWay && s.pressesSomething)
        #expect(s.preview?.finishes?[surface]?.cuts?.values.first?.gap == 0.004 && s.body == b)
        for ch in "12" { _ = s.type(ch) }
        #expect(s.readout == "Gap 12 mm" && s.preview?.finishes?[surface]?.cuts?.values.first?.gap == 0.012)
        s.deleteTyped()
        #expect(s.preview?.finishes?[surface]?.cuts?.values.first?.gap == 0.001)
        s.cancel()
        #expect(s.ask == nil && s.preview == nil && s.body == b && s.readout == nil)
        s.startAsk(.cutPanel)
        // A click lands it like Return does.
        let landed = s.press(ModelerRay(origin: Vec3(0, 0.4, 5), direction: Vec3(0, 0, -1)), at: .zero)
        var after = b
        try after.run(try #require(landed))
        s.replaceBody(after)
        #expect(s.skinPick?.panels == after.finishes?[surface]?.panels?.keys.sorted() && s.ask == nil)
    }

    @Test("A radius or a gap that makes no sense lands nothing and is asked for again; a thickness may go outward")
    func refusesSilly() throws {
        let (b, edge, _, _) = try Self.corner()
        var s = Self.session(b)
        Self.skins(&s, curves: [edge])
        s.startAsk(.soften)
        #expect(s.readout?.hasPrefix("Radius ") == true)
        let zero = Self.typed(&s, "0")
        #expect(zero == nil && s.ask != nil && s.typed.isEmpty)
        s.cancel()
        let (sheet, _, curve, _) = try Self.sheet()
        var t = Self.session(sheet)
        Self.skins(&t, curves: [curve])
        t.startAsk(.cutPanel)
        let below = Self.typed(&t, "-3")
        #expect(below == nil && t.ask != nil)
    }

    // MARK: Picking and copies

    @Test("Pick Whole Solid picks what three clicks pick")
    func picksTheWholeSolid() throws {
        var b = try Self.box()
        try b.run([.draw(.rectangle(center: Vec3(4, 0, 0), width: 1, height: 1), on: nil), .pushPull(.last, by: 0.5, newFace: false)])
        var s = Self.session(b)
        let nothing = s.pickWholeSolid()
        #expect(!nothing)
        let ray = ModelerRay(origin: Vec3(0.1, 5, 0.1), direction: Vec3(0, -1, 0))
        s.pick(ray)
        var clicked = s
        let did = s.pickWholeSolid()
        clicked.pickConnected(ray)
        #expect(did && Set(s.picks) == Set(clicked.picks))
        #expect(s.picks.filter { if case .face = $0 { true } else { false } }.count == 6)
    }

    @Test("Leave the Outline makes what an agent's newFace makes, and ends with the tool")
    func leavesTheOutline() throws {
        let b = try Self.box()
        let face = try Self.top(b)
        var s = Self.session(b)
        s.toggleLeaveOutline()
        #expect(s.tool == .pushPull && s.leavesOutline)
        let ray = ModelerRay(origin: Vec3(0.1, 5, 0.1), direction: Vec3(0, -1, 0))
        s.move(ray, at: .zero)
        s.holdOption(false)
        _ = s.press(ray, at: .zero)
        _ = s.release(ray, at: .zero)
        let steps = try #require(Self.typed(&s, "0.3"))
        var hand = b, agent = b
        try hand.run(steps)
        try agent.run(AgentModelerTests.call(#"{"steps": [{"pushPull": \#(face), "distance": 0.3, "newFace": true}]}"#).steps)
        #expect(hand == agent && hand.faces.count > 6)
        s.setTool(.select)
        #expect(!s.leavesOutline && !s.copyFace)
    }

    @Test("Leave a Copy is what tapping Option with Move in hand does")
    func leavesACopy() {
        var s = Self.session(ModelerBody())
        #expect(!s.leavesACopy)
        s.toggleLeaveCopy()
        #expect(s.leavesACopy && (s.tool == .move || s.tool == .rotate))
        s.toggleLeaveCopy()
        #expect(!s.leavesACopy)
    }
}
