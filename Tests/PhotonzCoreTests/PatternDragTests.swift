import Foundation
@testable import PhotonzCore
import Testing

/// Position Pattern: a drag on a face carries the pattern with the hand, the
/// way SketchUp's Position Texture does, and Shift turns it about the face's
/// middle (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("A pattern dragged into place on a face")
struct PatternDragTests {

    /// Where `point` is in the pattern's own measure (size 1).
    private func patternAt(_ point: Vec3, _ place: MaterialPlacement) -> Vec3 {
        place.patternPoint(point, size: 1, facing: nil)
    }

    private func close(_ a: Vec3, _ b: Vec3, _ tolerance: Double = 1e-9) -> Bool {
        (a - b).length < tolerance
    }

    @Test func whatWasUnderTheHandStaysUnderItAsItSlides() {
        let top = ModelerPlane(origin: Vec3(0, 0.75, 0), normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        let start = MaterialPlacement(turn: 30, shiftAlong: 0.1, shiftAcross: -0.05)
        let from = Vec3(0.2, 0.75, 0.1)
        let drag = PatternDrag(start: start, plane: top, from: from, pivot: Vec3(0, 0.75, 0))
        let to = Vec3(0.55, 0.75, -0.3)
        let moved = drag.slid(to: to)
        #expect(close(patternAt(to, moved), patternAt(from, start)))
        #expect(moved.turn == start.turn, "sliding never turns it")
    }

    @Test func slidingOnAStandingFaceWithItsOwnPlacementFollowsTheHandBothWays() {
        // A wall facing +z, its pattern set on it (its own facing).
        let wall = ModelerPlane(origin: Vec3(0, 0, 0.5), normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0))
        let start = MaterialPlacement(turn: 0, facing: Vec3(0, 0, 1))
        let from = Vec3(0.1, 0.4, 0.5)
        let drag = PatternDrag(start: start, plane: wall, from: from, pivot: Vec3(0, 0.5, 0.5))
        let to = Vec3(-0.2, 0.9, 0.5)
        #expect(close(patternAt(to, drag.slid(to: to)), patternAt(from, start)))
    }

    @Test func theMiddleOfTheFaceStaysPutAsItTurns() {
        let top = ModelerPlane(origin: Vec3(0, 1, 0), normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        let start = MaterialPlacement(turn: 10, shiftAlong: 0.2, shiftAcross: 0.3)
        let middle = Vec3(0.4, 1, -0.2)
        let drag = PatternDrag(start: start, plane: top, from: middle + Vec3(0.3, 0, 0), pivot: middle)
        // A quarter turn of the hand about the middle, anticlockwise seen
        // from above: +x to -z.
        let turned = drag.turned(to: middle + Vec3(0, 0, -0.3), snapping: false)
        #expect(abs(turned.turn - 100) < 1e-6, "turned by the hand's quarter turn: \(turned.turn)")
        #expect(close(patternAt(middle, turned), patternAt(middle, start)))
    }

    @Test func aPointOnThePatternGoesRoundWithTheHand() {
        // What was under the hand at the press, the same distance from the
        // middle, ends up under the hand after the turn.
        let top = ModelerPlane(origin: Vec3(0, 1, 0), normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        let start = MaterialPlacement(turn: 0)
        let middle = Vec3(0, 1, 0)
        let from = Vec3(0.5, 1, 0)
        let drag = PatternDrag(start: start, plane: top, from: from, pivot: middle)
        let to = Vec3(0.5 * cos(.pi / 3), 1, -0.5 * sin(.pi / 3))
        let turned = drag.turned(to: to, snapping: false)
        #expect(close(patternAt(to, turned), patternAt(from, start), 1e-6))
    }

    @Test func aFaceLookingTheOtherWayTurnsTheWayTheHandGoes() {
        // The underside, whose pattern's facing is up: seen from below the
        // hand's anticlockwise is the pattern's clockwise.
        let under = ModelerPlane(origin: .zero, normal: Vec3(0, -1, 0), u: Vec3(1, 0, 0))
        let start = MaterialPlacement(turn: 0)
        let drag = PatternDrag(start: start, plane: under, from: Vec3(0.5, 0, 0), pivot: .zero)
        let to = Vec3(0, 0, 0.5)
        let turned = drag.turned(to: to, snapping: false)
        #expect(close(patternAt(to, turned), patternAt(Vec3(0.5, 0, 0), start), 1e-6))
    }

    @Test func shiftSnapsTheTurnToFifteenDegrees() {
        let top = ModelerPlane(origin: .zero, normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        let drag = PatternDrag(start: MaterialPlacement(turn: 0), plane: top, from: Vec3(1, 0, 0), pivot: .zero)
        let a = 37.0 * .pi / 180
        let turned = drag.turned(to: Vec3(cos(a), 0, -sin(a)), snapping: true)
        #expect(abs(turned.turn - 30) < 1e-9)
        let middle = drag.turned(to: Vec3(cos(a), 0, -sin(a)), snapping: true)
        #expect(close(patternAt(.zero, middle), patternAt(.zero, drag.start)))
    }

    @Test func aFaceSquareToThePatternsRunCanSlideButNotTurn() {
        // The whole model's pattern runs level (facing up); a wall shows it
        // edge on, so turning about the wall's middle has no meaning there.
        let wall = ModelerPlane(origin: Vec3(0, 0, 0.5), normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0))
        let drag = PatternDrag(start: MaterialPlacement(), plane: wall, from: Vec3(0.2, 0.3, 0.5), pivot: Vec3(0, 0.3, 0.5))
        #expect(!drag.canTurn)
        #expect(drag.turned(to: Vec3(0, 0.8, 0.5), snapping: false) == drag.start)
        // Along the run it still follows the hand.
        let moved = drag.slid(to: Vec3(0.6, 0.3, 0.5))
        #expect(abs(moved.shiftAlong - 0.4) < 1e-9)
    }

    @Test func theHandOffTheFaceLandsOnItsPlane() {
        let top = ModelerPlane(origin: Vec3(0, 1, 0), normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        let drag = PatternDrag(start: MaterialPlacement(), plane: top, from: Vec3(0, 1, 0), pivot: Vec3(0, 1, 0))
        let ray = ModelerRay(origin: Vec3(2, 3, 0), direction: Vec3(0, -1, 0))
        let at = drag.point(along: ray)
        #expect(at.map { close($0, Vec3(2, 1, 0)) } == true)
        // A ray running alongside the face meets it nowhere.
        #expect(drag.point(along: ModelerRay(origin: Vec3(0, 2, 0), direction: Vec3(1, 0, 0))) == nil)
    }

    @Test func aSurfaceTakingItsOwnCopyKeepsWhereThePatternLay() {
        // A face wearing the whole model's boards gets its own copy to move,
        // with the whole model's facing kept, so nothing jumps on the press.
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body", "Face3", "Face4"])
        content.wear(.rawWood, on: nil)
        content.setPattern(MaterialPattern(kind: .stripes), on: nil)
        content.setPlacement(MaterialPlacement(turn: 20), on: nil)
        let moved = MaterialPlacement(turn: 20, shiftAlong: 0.3)
        content.placePattern(moved, on: "Face3")
        #expect(content.placement(for: "Face3") == moved.bounded)
        #expect(content.placement(for: "Face3").facing == nil, "the whole model's facing, not the face's")
        #expect(content.pattern(for: "Face3")?.kind == .stripes)
        #expect(content.ownMaterial(for: "Face3") == .rawWood)
        // The rest of the model is left where it lay.
        #expect(content.placement(for: "Face4").turn == 20)
        #expect(content.placement(for: "Face4").shiftAlong == 0)
        #expect(content.placement(for: nil).shiftAlong == 0)
        // The whole model's, with nil.
        content.placePattern(MaterialPlacement(shiftAcross: 0.1), on: nil)
        #expect(content.placement(for: nil).shiftAcross == 0.1)
    }

    @Test func aSurfaceWithNoPatternTakesNoPlacement() {
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body", "Face3"])
        content.wear(.rawWood, on: nil)
        let before = content
        content.placePattern(MaterialPlacement(shiftAlong: 1), on: "Face3")
        #expect(content == before)
    }
}
