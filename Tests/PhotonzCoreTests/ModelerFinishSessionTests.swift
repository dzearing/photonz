import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Panels, thickness, shells and changing rounds by hand: the pointer, the
/// commands and the numbers in the panel.
@Suite("Panels and shells by hand")
struct ModelerFinishSessionTests {
    static let size = CGSize(width: 900, height: 600)

    private func session(_ b: ModelerBody) -> ModelerSession {
        var s = ModelerSession(body: b)
        s.setTool(.select)
        if let (lo, hi) = s.body.bounds() { s.camera = .framing(lo, hi) }
        s.grid = 0
        return s
    }
    private func ray(_ s: ModelerSession, _ p: Vec3) throws -> ModelerRay {
        s.camera.ray(at: try #require(s.camera.project(p, in: Self.size)), in: Self.size)
    }
    private func land(_ s: inout ModelerSession, _ steps: [ModelerStep]?) throws {
        var b = s.body
        try b.run(try #require(steps))
        s.replaceBody(b)
    }
    /// A sheet bowed toward z, and a round curve in front of it.
    private func sheet() throws -> (body: ModelerBody, surface: Int, curve: Int) {
        var b = ModelerBody()
        func rib(_ y: Double) -> ModelerSweepPath { SkinKit.curve(Vec3(-0.6, y, 0), Vec3(-0.3, y, 0.15), Vec3(0.3, y, 0.15), Vec3(0.6, y, 0)) }
        let ribs = try [0.0, 0.4, 0.8].map { try b.addPath(rib($0)) }
        let id = try b.addSkin(ModelerSkin(kind: .loft, curves: ribs.map { .path($0) }))
        let c = try b.addPath(SkinKit.circle(Vec3(0, 0.4, 0.5), 0.2))
        return (b, id, c)
    }

    /// The outline of a door stands in front of the body it will be cut from:
    /// looked at straight on, a click on it is the outline, not the body.
    @Test func aCurveInFrontOfASmoothBodyIsPickedOverIt() throws {
        var (b, _) = try ModelerPanelTests.pebble()
        let line = try b.addPath(ModelerPanelTests.door(-0.41, 0.28, 0.3, 0.72, corner: 0.06, z: 1))
        var s = session(b)
        let away = ModelerRay(origin: Vec3(0.3, 0.5, 6), direction: Vec3(0, 0, -1)), inside = ModelerRay(origin: Vec3(0, 0.5, 6), direction: Vec3(0, 0, -1))
        s.pick(away)
        #expect(s.skinPick?.curves == [.path(line)] && s.cagePick == nil)
        s.pick(inside)
        #expect(s.cagePick != nil && s.skinPick == nil)
        // From behind, the body hides it.
        s.pick(ModelerRay(origin: Vec3(0.3, 0.5, -6), direction: Vec3(0, 0, 1)))
        #expect(s.skinPick == nil && s.cagePick != nil)
    }

    @Test func aPickedCurveCutsAPanelWhoseGapIsTyped() throws {
        let (b, surface, curve) = try sheet()
        var s = session(b)
        #expect(!s.suits(.cutPanel) && s.finishFacts?.thickness == nil)
        var pick = ModelerSkinPick()
        pick.curves = [.path(curve)]
        s.setSkinPick(pick)
        #expect(s.suits(.cutPanel))
        try land(&s, s.skinCommand(.cutPanel))
        let panel = try #require(s.body.finishes?[surface]?.panels?.keys.first)
        // Its middle clicked is the panel, beside it the surface.
        s.pick(try ray(s, Vec3(0, 0.32, 0.1125)))
        #expect(s.skinPick?.panels == [panel] && s.skinPick?.countText == "1 panel")
        #expect(s.skinFacts?.panel == panel && abs((s.skinFacts?.area ?? 0) - .pi * 0.197 * 0.197) < 0.004)
        #expect(!s.skinMarks.picked.isEmpty)
        s.pick(try ray(s, Vec3(0.45, 0.3, 0.05)))
        #expect(s.skinPick?.surfaces == [surface])
        // Its numbers are the cut's, and typing one lands on it.
        s.pick(try ray(s, Vec3(0, 0.32, 0.1125)))
        let was = try #require(s.finishFacts)
        #expect(was.gap == 0.004 && was.roll == 0.002 && was.depth == 0.012)
        #expect(abs((was.narrowest ?? 0) - 0.004) < 1e-4 && abs((was.widest ?? 0) - 0.004) < 1e-4)
        try land(&s, s.finishSteps(.init(gap: 0.008)))
        #expect(s.finishFacts?.gap == 0.008 && abs((s.finishFacts?.narrowest ?? 0) - 0.008) < 1e-4)
        #expect(s.skinPick?.panels == [panel])
        try land(&s, s.thicknessSteps(0.01))
        #expect(s.finishFacts?.thickness == 0.01 && s.finishFacts?.depth == nil)
        // Delete takes the panel out, and the surface it left puts it back.
        try land(&s, s.deletePick())
        #expect(s.body.finishes?[surface]?.panels?[panel]?.gone == true && s.skinPick == nil)
        s.pickSkins([surface])
        #expect(s.suits(.putBack))
        try land(&s, s.skinCommand(.putBack))
        #expect(s.body.finishes?[surface]?.panels?[panel]?.gone == nil && !s.suits(.putBack))
        // Deleting the curve takes the cut off with it.
        s.setSkinPick(pick)
        #expect(!s.suits(.cutPanel))
        try land(&s, s.deletePick())
        #expect(s.body.finishes?[surface]?.cuts == nil && s.body.paths?[curve] == nil)
    }

    @Test func aPanelOnASmoothObjectIsPickedBeforeItsCage() throws {
        var b = ModelerBody()
        let cage = try b.addCage(.box(centre: Vec3(0, 0.3, 0), size: Vec3(1, 0.6, 0.6)))
        let curve = try b.addPath(SkinKit.circle(Vec3(0, 0.3, 1), 0.1))
        var s = session(b)
        var pick = ModelerSkinPick()
        pick.curves = [.path(curve)]
        s.setSkinPick(pick)
        try land(&s, s.skinCommand(.cutPanel))
        let panel = try #require(s.body.finishes?[cage]?.panels?.keys.first)
        let front = try #require(s.body.finishedPieces().first { $0.id == panel }).center
        s.pick(try ray(s, front + Vec3(0.02, 0.02, 0)))
        #expect(s.skinPick?.panels == [panel] && s.cagePick == nil)
        // In face mode the cage behind it is what is shaped.
        s.setPickMode(.face)
        s.pick(try ray(s, front + Vec3(0.02, 0.02, 0)))
        #expect(s.cagePick?.cage == cage && s.finishFacts?.target == cage)
        // Drawn cut, and not whole under it.
        #expect(s.body.withoutCages.cages?[cage] != nil)
        #expect(s.body.mesh(detail: .coarse).surfaces.contains { $0.name == "Panel\(panel)" })
    }

    @Test func aSharedEdgeIsSoftenedByHandAndItsRadiiChange() throws {
        var b = ModelerBody()
        func rib(_ p: Vec3, _ q: Vec3) throws -> Int { try b.addPath(SkinKit.line(p, q)) }
        let edge = try rib(Vec3(0, 0.5, 0), Vec3(1, 0.5, 0))
        let back = try rib(Vec3(0, 0.5, -0.5), Vec3(1, 0.5, -0.5)), foot = try rib(Vec3(0, 0, 0), Vec3(1, 0, 0))
        let top = try b.addSkin(ModelerSkin(kind: .loft, curves: [.path(back), .path(edge)]))
        _ = try b.addSkin(ModelerSkin(kind: .loft, curves: [.path(edge), .path(foot)]))
        var s = session(b)
        var pick = ModelerSkinPick()
        pick.curves = [.path(edge)]
        s.setSkinPick(pick)
        #expect(s.suits(.soften) && s.skinFacts?.softened == nil)
        try land(&s, s.skinCommand(.soften))
        let size = try #require(s.skinFacts?.softened?.radii.first?.radius)
        #expect(size > 0.01 && size < 0.25)
        try land(&s, s.softSeamSteps(radii: [.init(at: 0, radius: 0.04), .init(at: 0.5, radius: 0.1), .init(at: 1, radius: 0.04)], meets: .curvature))
        let soft = try #require(s.skinFacts?.softened)
        #expect(soft.radii.count == 3 && soft.meets == .curvature && soft.angle < 0.1)
        #expect(s.body.finishes?.count == 1 && s.body.finishes?.values.first?.blends?.count == 1)
        // The round clicked picks the edge it stands for.
        s.pick(try ray(s, Vec3(0.5, 0.47, -0.03)))
        #expect(s.skinPick?.curves == [.path(edge)])
        try land(&s, s.softSeamSteps(radii: nil, meets: .tangent))
        #expect(s.body.finishes == nil && s.body.skins?[top] != nil)
    }

    @Test func shellFollowsThePointerOrANumber() throws {
        var b = ModelerBody()
        try b.run([.draw(.rectangle(center: .zero, width: 1, height: 1), on: nil), .pushPull(.last, by: 0.5, newFace: false)])
        let top = try #require(b.faces.first { f in
            if case .plane(let p) = f.value.surface { p.normal.y > 0.9 } else { false }
        }?.key)
        var s = session(b)
        var started = s.startShell()
        #expect(!started)
        s.pickFace(top)
        started = s.startShell()
        #expect(started && s.draft != nil)
        // In from the rim by as far as the pointer is, the wall shown.
        s.move(try ray(s, Vec3(0.4, 0.5, 0)), at: .zero)
        #expect(s.readout == "0.1 m in")
        #expect(abs((s.preview?.volume(detail: .standard) ?? 0) - (0.5 - 0.8 * 0.8 * 0.4)) < 1e-6)
        // Outside the face it grows out.
        s.move(try ray(s, Vec3(0.55, 0.5, 0)), at: .zero)
        #expect(s.readout == "0.05 m out")
        s.move(try ray(s, Vec3(0.4, 0.5, 0)), at: .zero)
        for ch in "0.02" { _ = s.type(ch) }
        try land(&s, s.enter())
        #expect(abs(s.body.volume(detail: .standard) - (0.5 - 0.96 * 0.96 * 0.48)) < 1e-6)
        #expect(s.draft == nil)
        // Given the number it lands at once.
        var t = session(b)
        t.pickFace(top)
        try land(&t, t.shellSteps(0.02))
        #expect(abs(t.body.volume(detail: .standard) - s.body.volume(detail: .standard)) < 1e-9)
    }

    @Test func smallSizesReadInMillimetresOrInches() {
        #expect(ModelerUnits(.metres).fine(0.004) == "4" && ModelerUnits(.metres).fineMark == "mm" && ModelerUnits(.metres).fineLength("2.5") == 0.0025)
        #expect(ModelerUnits(.feetAndInches).fine(0.0254 / 8) == "0.125" && ModelerUnits(.inches).fineMark == "in")
        #expect(ModelerUnits(.centimetres).fineLength("1 cm") == 0.01)
        #expect(ModelerUnits(.metres).fineSpan(0.003966, 0.004027) == "3.97 to 4.03 mm")
        #expect(ModelerUnits(.metres).fineSpan(0.004, 0.0040001) == "4 mm")
    }
}
