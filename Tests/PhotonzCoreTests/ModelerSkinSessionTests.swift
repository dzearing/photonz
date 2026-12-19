import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Curves and surfaces by hand: the pointer, the keys and the commands.
@Suite("Surfaces by hand")
struct ModelerSkinSessionTests {
    static let size = CGSize(width: 900, height: 600)

    private func session(_ paths: [ModelerSweepPath]) throws -> (ModelerSession, [Int]) {
        var b = ModelerBody()
        let ids = try paths.map { try b.addPath($0) }
        var s = ModelerSession(body: b)
        s.setTool(.select)
        if let (lo, hi) = s.body.bounds() { s.camera = .framing(lo, hi) }
        s.grid = 0
        return (s, ids)
    }
    private func at(_ s: ModelerSession, _ p: Vec3) throws -> (ModelerRay, CGPoint) {
        let c = try #require(s.camera.project(p, in: Self.size))
        return (s.camera.ray(at: c, in: Self.size), c)
    }
    private func click(_ s: inout ModelerSession, _ p: Vec3, _ change: ModelerPickChange = .replace) throws {
        let (r, _) = try at(s, p)
        s.pick(r, change)
    }
    private func land(_ s: inout ModelerSession, _ steps: [ModelerStep]?) throws {
        var b = s.body
        try b.run(try #require(steps))
        s.replaceBody(b)
    }
    private func mid(_ p: ModelerSweepPath, _ t: Double = 0.4) throws -> Vec3 { try #require(ModelerSkinCurve(p)).point(t) }

    @Test func theCommandWorksOutWhichSurface() throws {
        let cases: [([ModelerSweepPath], ModelerSkin.Kind)] = [
            (SkinKit.fender, .edges), (SkinKit.bonnet, .loft), (SkinKit.roof, .network),
            ([SkinKit.circle(.zero, 0.5)], .edges), (Array(SkinKit.bonnet.prefix(2)), .loft),
            ([SkinKit.circle(.zero, 0.5), SkinKit.circle(Vec3(0, 0, 1), 0.4)], .loft),
            // Two rails and the section between them, the section picked first.
            ([SkinKit.curve(Vec3(0, 0, 0), Vec3(0, 0.3, 0.2), Vec3(0, 0.3, 0.8), Vec3(0, 0, 1)),
              SkinKit.line(Vec3(0, 0, 0), Vec3(2, 0.2, 0)), SkinKit.line(Vec3(0, 0, 1), Vec3(2, 0.2, 1.2))], .rails),
        ]
        for (paths, kind) in cases {
            var (s, ids) = try session(paths)
            var pick = ModelerSkinPick()
            pick.curves = ids.map { .path($0) }
            s.setSkinPick(pick)
            #expect(s.suits(.surface))
            try land(&s, s.skinCommand(.surface))
            #expect(s.body.skins?.values.first?.kind == kind, "\(paths.count) curves made \(String(describing: s.body.skins?.values.first?.kind)), not \(kind)")
        }
    }

    @Test func clicksPickCurvesThenTheSurface() throws {
        var (s, ids) = try session(SkinKit.fender)
        for (k, p) in SkinKit.fender.enumerated() { try click(&s, try mid(p), k == 0 ? .replace : .add) }
        #expect(s.skinPick?.curves == ids.map { .path($0) } && s.skinPick?.countText == "4 curves")
        // Command takes one away; Shift puts it back.
        try click(&s, try mid(SkinKit.fender[2]), .remove)
        #expect(s.skinPick?.curves.count == 3)
        try click(&s, try mid(SkinKit.fender[2]), .toggle)
        try land(&s, s.skinCommand(.surface))
        let id = try #require(s.body.skins?.keys.first)
        // Clicked in its middle it is the surface, in an edge the curve.
        let middle = try #require(s.body.solvedSkins()[id]).jet(0.5, 0.5).p
        try click(&s, middle)
        #expect(s.skinPick?.surfaces == [id] && s.skinPick?.curves.isEmpty == true)
        #expect(((s.skinPick?.at[id] ?? .zero) - middle).length < 0.02)
        s.setPickMode(.edge)
        try click(&s, middle)
        #expect(s.skinPick == nil)
        // Nothing there: the pick is let go.
        s.setPickMode(nil)
        try click(&s, middle)
        try click(&s, Vec3(5, 5, 5))
        #expect(s.skinPick == nil)
        // Delete takes the surface and leaves its curves, one a surface
        // needs stays.
        try click(&s, try mid(SkinKit.fender[0]))
        #expect(!s.canDeletePick && s.deleteRefusal == "A surface is made from it")
        try click(&s, middle)
        try land(&s, s.deletePick())
        #expect(s.body.skins == nil && s.body.paths?.count == 4 && s.skinPick == nil)
        try click(&s, try mid(SkinKit.fender[0]))
        try land(&s, s.deletePick())
        #expect(s.body.paths?.count == 3)
    }

    @Test func aPointDraggedCarriesTheSurface() throws {
        var (s, ids) = try session(SkinKit.fender)
        var pick = ModelerSkinPick()
        pick.curves = ids.map { .path($0) }
        s.setSkinPick(pick)
        try land(&s, s.skinCommand(.surface))
        let id = try #require(s.body.skins?.keys.first)
        try click(&s, try mid(SkinKit.fender[0]))
        // The corner where the top and the door edge meet, dragged up its axis.
        let corner = Vec3(1.2, 0.75, 0)
        let (r, p) = try at(s, corner)
        s.move(r, at: p)
        #expect(s.pressesSomething)
        #expect(s.hoverSkin?.part == .point(.init(path: ids[0], index: 1)))
        s.press(r, at: p)
        s.lockAxis(.blue)
        let (r2, p2) = try at(s, corner + Vec3(0, 0.1, 0))
        s.drag(r2, at: p2)
        let shown = try #require(s.preview)
        #expect(try #require(shown.paths?[ids[0]]?.anchors.last).y > 0.83 && #require(shown.paths?[ids[1]]?.start).y > 0.83)
        #expect(shown.skins?[id] != nil && shown != s.body)
        // A typed distance goes exactly that far.
        for ch in "50mm" { s.type(ch) }
        try land(&s, s.enter())
        #expect(abs((s.body.paths?[ids[0]]?.anchors.last?.y ?? 0) - 0.8) < 1e-9)
        #expect(abs((s.body.paths?[ids[1]]?.start.y ?? 0) - 0.8) < 1e-9)
        #expect(s.skinPick?.point == .init(path: ids[0], index: 1), "the point stays picked to move again")
        // A click on a curve moves nothing.
        let (c, q) = try at(s, try mid(SkinKit.fender[3]))
        s.move(c, at: q)
        s.press(c, at: q)
        let left = s.release(c, at: q)
        #expect(left == nil && s.draft == nil && s.skinPick?.curves == [.path(ids[3])])
    }

    @Test func aWholeCurveMovesAndItsNeighboursFollow() throws {
        var (s, ids) = try session(SkinKit.fender)
        var pick = ModelerSkinPick()
        pick.curves = ids.map { .path($0) }
        s.setSkinPick(pick)
        try land(&s, s.skinCommand(.surface))
        s.setSkinPick(pick)
        pick.curves = [.path(ids[3])]
        s.setSkinPick(pick)
        s.setTool(.move)
        s.setSkinPick(pick)
        let (r, p) = try at(s, try mid(SkinKit.fender[3]))
        s.press(r, at: p)
        #expect(s.movingSkin != nil)
        s.lockAxis(.red)
        let (r2, p2) = try at(s, try mid(SkinKit.fender[3]) - Vec3(0.1, 0, 0))
        s.drag(r2, at: p2)
        for ch in "0.1m" { s.type(ch) }
        try land(&s, s.enter())
        #expect(abs((s.body.paths?[ids[3]]?.start.x ?? 0) + 0.1) < 1e-9)
        #expect(abs((s.body.paths?[ids[0]]?.start.x ?? 0) + 0.1) < 1e-9)
        #expect(s.body.skins?.count == 1)
    }

    @Test func surfacesMeetTrimAndJoin() throws {
        // Two patches over one shared line, flat and then climbing.
        let shared = SkinKit.line(Vec3(0, 0, 0), Vec3(1, 0, 0))
        let paths = [shared, SkinKit.line(Vec3(0, 0, 1), Vec3(1, 0, 1)), SkinKit.line(Vec3(0, 0, 0), Vec3(0, 0, 1)), SkinKit.line(Vec3(1, 0, 0), Vec3(1, 0, 1)),
                     SkinKit.line(Vec3(0, 0.6, -1), Vec3(1, 0.6, -1)), SkinKit.curve(Vec3(0, 0, 0), Vec3(0, 0, -0.4), Vec3(0, 0.4, -0.8), Vec3(0, 0.6, -1)),
                     SkinKit.curve(Vec3(1, 0, 0), Vec3(1, 0, -0.4), Vec3(1, 0.4, -0.8), Vec3(1, 0.6, -1)), SkinKit.circle(Vec3(0.5, 0.5, 0.5), 0.2, flat: true)]
        var (s, ids) = try session(paths)
        func make(_ k: [Int]) throws -> Int {
            let before = Set((s.body.skins ?? [:]).keys)
            var pick = ModelerSkinPick()
            pick.curves = k.map { .path(ids[$0]) }
            s.setSkinPick(pick)
            try land(&s, s.skinCommand(.surface))
            return try #require(s.body.skins?.keys.first { !before.contains($0) })
        }
        let flat = try make([0, 1, 2, 3]), rise = try make([0, 4, 5, 6])
        // The seam alone picked is enough; the later one bends to the first.
        var pick = ModelerSkinPick()
        pick.curves = [.path(ids[0])]
        s.setSkinPick(pick)
        #expect(s.pickedMeeting == .touch)
        try land(&s, s.skinCommand(.meetCurvature))
        #expect(s.pickedMeeting == .curvature)
        #expect(s.body.skins?[rise]?.seams?.map(\.surface) == [flat] && s.body.skinSeams().first?.meeting == .curvature)
        // Picking the first one does not turn it round into a circle.
        pick.curves = []
        pick.surfaces = [flat]
        s.setSkinPick(pick)
        try land(&s, s.skinCommand(.meetTangent))
        #expect(s.body.skins?[rise]?.seams?.first?.meeting == .tangent && s.body.skins?[flat]?.seams == nil)
        // Join from one takes both.
        s.setSkinPick(pick)
        try land(&s, s.skinCommand(.join))
        #expect(s.body.skinJoins?.values.first == [flat, rise])
        s.setSkinPick(pick)
        try land(&s, s.skinCommand(.separate))
        #expect(s.body.skinJoins == nil)
        // Trim keeps what was clicked: outside the circle.
        let whole = try #require(s.body.skinMeshes().first { $0.0 == flat }).1.area
        pick.curves = [.path(ids[7])]
        pick.at[flat] = Vec3(0.1, 0, 0.1)
        s.setSkinPick(pick)
        try land(&s, s.skinCommand(.trim))
        #expect(abs(try #require(s.body.skinMeshes().first { $0.0 == flat }).1.area - whole + .pi * 0.04) < 1e-3)
        // Neither command is offered for what does not suit it.
        pick.surfaces = []
        s.setSkinPick(pick)
        #expect(!s.suits(.trim) && !s.suits(.join) && !s.suits(.makeSmooth) && s.suits(.surface))
    }

    @Test func refusalsAreShort() {
        for words in ["the curves do not close a loop: curve 3 ends 20 cm from curve 4", "curve 1 misses curve 2 by 3 cm", "anything else"] {
            let label = ModelerSession.label(for: .wouldBreak(words), of: .skin(.join([])))
            #expect(label.count <= 30 && label != "That would break the solid", "\(label)")
        }
    }

    /// A curve with no surface on it is drawn as a loose line (the amber
    /// one), not as a dark edge lost on the dark ground; once a surface is
    /// made from it, it is that surface's edge.
    @Test func aCurveWaitingForASurfaceIsALooseLine() throws {
        var (b, c) = try SkinKit.body(SkinKit.fender)
        #expect(b.looseLines(detail: .standard).count == 4)
        #expect(b.edgeLines(detail: .standard, loose: false).isEmpty)
        try b.addSkin(.init(kind: .edges, curves: c))
        #expect(b.looseLines(detail: .standard).isEmpty)
        #expect(!b.edgeLines(detail: .standard, loose: false).isEmpty)
    }
}
