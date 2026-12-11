import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A group moves as one in a lit room (`a-group-moves-as-one-in-3d-under-
/// real-light-its`): its members stand as their own pieces, and the group's
/// position, depth, tip and swing carry them all as one rigid thing.
@Suite("Lit stage: a group moves as one")
struct LitStageGroupTests {
    static let canvas = CGSize(width: 1920, height: 1080)
    static let pane = SolidPrimitive(kind: .box, depth: 0.05, height: 250.0 / 300.0)

    static func paneLayer(_ frame: CGRect) -> Layer {
        var layer = Layer(name: "Pane", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#FFFFFF")),
                          frame: frame)
        layer.model = ModelContent(asset: ModelRef(fileExtension: "usdz"), primitive: pane)
        return layer
    }

    static func label(_ frame: CGRect) -> Layer {
        Layer(name: "Label", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#222222")),
              frame: frame)
    }

    static func group(_ children: [Layer], at origin: CGPoint = .zero, turn: LayerTurn3D? = nil) -> Layer {
        var layer = Layer(name: "Group", content: .group(GroupContent(children: children)),
                          frame: CGRect(origin: origin, size: .zero))
        layer.turn3D = turn
        return layer
    }

    /// A pane and a label floating beside it, the label a little in front.
    static func pair(at origin: CGPoint = CGPoint(x: 500, y: 300), turn: LayerTurn3D? = nil) -> Layer {
        var tag = label(CGRect(x: 360, y: 40, width: 200, height: 60))
        tag.turn3D = LayerTurn3D(depth: 40)
        return group([paneLayer(CGRect(x: 0, y: 0, width: 300, height: 250)), tag], at: origin, turn: turn)
    }

    static func pieces(_ group: Layer) -> [LitStagePiece] {
        let e = pane.mesh(detail: .coarse).extent
        return PhotonzDocument.litMembers(of: group, canvas: canvas).map { member in
            let layer = member.layer
            let solid = layer.model.map { _ in
                LitStageSolid(mesh: layer.name, extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                              tip: layer.modelPose.rotationX, swing: layer.modelPose.rotationY, primitive: pane)
            }
            return LitStagePiece(name: layer.name, frame: layer.frame, lift: layer.turn3D?.depth ?? 0, solid: solid,
                                 foot: layer.frame.maxY, top: layer.frame.minY, carried: member.carried)
        }
    }

    static func scene(_ pieces: [LitStagePiece], floor: Bool = false) -> LitScene {
        var light = SceneLight(haze: 0)
        light.real = .spot
        if floor { light.floor = SceneFloor() }
        return LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: pieces, seconds: 0)
    }

    static func solid(_ scene: LitScene, _ name: String) throws -> LitSolid {
        try #require(scene.solids.first { $0.name == name })
    }

    static func cardCorners(_ card: LitSolid) -> [Vec3] {
        guard case let .cutout(w, h) = card.shape else { return [] }
        return [Vec3(-w / 2, h / 2, 0), Vec3(w / 2, h / 2, 0), Vec3(w / 2, -h / 2, 0), Vec3(-w / 2, -h / 2, 0)]
            .map { card.toWorld($0) }
    }

    /// The worst corner, in pixels of a 1080p frame, between the label as the
    /// room has it and where it would be had it kept its place on the pane
    /// it was laid beside at rest.
    static func drift(rest: LitScene, moved: LitScene) throws -> Double {
        let paneAtRest = try solid(rest, "Pane"), paneMoved = try solid(moved, "Pane")
        // As shares of the pane's size: a group stood nearer is grown about
        // the eye, pane and label alike.
        guard case let .mesh(_, a) = paneAtRest.shape, case let .mesh(_, b) = paneMoved.shape else { return .infinity }
        let onPane = cardCorners(try solid(rest, "Label")).map { paneAtRest.toLocal($0) }
            .map { Vec3($0.x / a.x, $0.y / a.y, $0.z / a.z) }
        let belongs = onPane.map { paneMoved.toWorld(Vec3($0.x * b.x, $0.y * b.y, $0.z * b.z)) }
        let drawn = cardCorners(try solid(moved, "Label"))
        var worst = 0.0
        for (a, b) in zip(drawn, belongs) {
            let pa = try #require(moved.camera.project(a, in: canvas))
            let pb = try #require(moved.camera.project(b, in: canvas))
            worst = max(worst, Double(hypot(pa.x - pb.x, pa.y - pb.y)))
        }
        return worst
    }

    @Test func aGroupHoldingASolidStandsAsItsMembers() {
        let members = PhotonzDocument.litMembers(of: Self.pair())
        #expect(members.map(\.layer.name) == ["Pane", "Label"])
        // On the canvas where the group puts them.
        #expect(members[0].layer.frame == CGRect(x: 500, y: 300, width: 300, height: 250))
        #expect(members[1].layer.frame == CGRect(x: 860, y: 340, width: 200, height: 60))
        // Each keeps its own depth; the group's is in its move.
        #expect(members[1].layer.turn3D?.depth == 40)
        #expect(members.allSatisfy { $0.carried.count == 1 })
        // Drawn alone inside its group, unturned, at the same place.
        let drawn = members[1].drawn
        #expect(drawn.group?.children.map(\.name) == ["Label"])
        #expect(drawn.turn3D == nil)
    }

    @Test func aGroupTurnedInSpaceCarriesItsTurnAboutItsMiddle() {
        let turned = Self.pair(turn: LayerTurn3D(rotationX: 20, rotationY: -30, depth: 120))
        let move = PhotonzDocument.litMembers(of: turned)[0].carried[0]
        #expect(move.tip == 20 && move.swing == -30 && move.depth == 120)
        // The middle of what the group holds, on the canvas.
        let box = turned.localBounds
        #expect(abs(move.pivot.x - box.midX) < 1e-9 && abs(move.pivot.y - box.midY) < 1e-9)
    }

    @Test func aFlatGroupOfWordsStaysOneCard() {
        let flat = Self.group([Self.label(CGRect(x: 0, y: 0, width: 100, height: 40)),
                               Self.label(CGRect(x: 0, y: 50, width: 100, height: 40))], at: CGPoint(x: 10, y: 10))
        let members = PhotonzDocument.litMembers(of: flat)
        #expect(members.count == 1)
        #expect(members[0].layer.isGroup && members[0].carried.isEmpty)
    }

    @Test func aGroupThatMustBeOnePictureStaysOneCard() {
        var screen = Self.pair()
        if case .group(var g) = screen.content { g.isFrame = true; screen.content = .group(g) }
        #expect(!screen.standsApartInLight)
        var flatTurned = Self.pair()
        flatTurned.transform.rotation = 15
        #expect(!flatTurned.standsApartInLight)
        var rounded = Self.pair()
        rounded.style.cornerRadius = 20
        #expect(!rounded.standsApartInLight)
        // Its shadow and its fade do not hold it together.
        var shadowed = Self.pair()
        shadowed.style.shadows = [ShadowStyle()]
        shadowed.style.opacity = 0.5
        #expect(shadowed.standsApartInLight)
        #expect(PhotonzDocument.litMembers(of: shadowed).allSatisfy { $0.drawn.style.shadows.isEmpty })
    }

    @Test func aGroupsMembersAreStoodWithItsPivotInTheMiddleAndSlidToWhereItIs() {
        let group = Self.pair()
        let members = PhotonzDocument.litMembers(of: group, canvas: Self.canvas)
        let pivot = LitStageCarry(group: group, offset: .zero).pivot
        let move = members[0].carried[0]
        #expect(move.pivot == CGPoint(x: 960, y: 540))
        #expect(abs(move.slide.x - (pivot.x - 960)) < 1e-9 && abs(move.slide.y - (pivot.y - 540)) < 1e-9)
        // The same members wherever the group is put.
        var elsewhere = group
        elsewhere.frame.origin = CGPoint(x: 820, y: 90)
        let moved = PhotonzDocument.litMembers(of: elsewhere, canvas: Self.canvas)
        #expect(moved.map(\.layer.frame) == members.map(\.layer.frame))
        #expect(moved.map(\.drawn) == members.map(\.drawn))
    }

    @Test func aStillGroupsMembersLandOnTheirOwnFrames() throws {
        // Stood in the middle and slid back, each member lands on screen
        // where it is laid out, but for the little parallax of standing off
        // its group's plane.
        let group = Self.pair()
        let scene = Self.scene(Self.pieces(group))
        let label = try Self.solid(scene, "Label")
        let frame = CGRect(x: 860, y: 340, width: 200, height: 60)
        let want = [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                    CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)]
        var worst = 0.0
        for (corner, at) in zip(Self.cardCorners(label), want) {
            let p = try #require(scene.camera.project(corner, in: Self.canvas))
            worst = max(worst, Double(hypot(p.x - at.x, p.y - at.y)))
        }
        let pane = try Self.solid(scene, "Pane")
        let middle = try #require(scene.camera.project(pane.position, in: Self.canvas))
        let paneOff = Double(hypot(middle.x - 650, middle.y - 425))
        // The label stands 40 points in front of its group's plane, and the
        // group was slid 310 points from the middle: 5.2 px of parallax
        // (measured 2026-12-11), about what the unlit perspective's own
        // growth toward the eye moves it by. The pane, on the plane, lands.
        #expect(worst < 6, "label corners off by \(worst) px")
        #expect(paneOff < 1, "pane middle off by \(paneOff) px")
    }

    @Test(arguments: [
        LayerTurn3D(rotationX: 25),
        LayerTurn3D(rotationY: -35),
        LayerTurn3D(depth: 200),
        LayerTurn3D(rotationX: -18, rotationY: 30, depth: 150),
        LayerTurn3D(rotationX: 40, rotationY: 50, depth: -80, pivotDepth: -60),
    ])
    func theLabelKeepsItsPlaceOnThePane(turn: LayerTurn3D) throws {
        let rest = Self.scene(Self.pieces(Self.pair()))
        // Moved across the canvas, and turned and lifted.
        let moved = Self.scene(Self.pieces(Self.pair(at: CGPoint(x: 700, y: 380), turn: turn)))
        let px = try Self.drift(rest: rest, moved: moved)
        let inPlace = try Self.drift(rest: rest, moved: Self.scene(Self.pieces(Self.pair(turn: turn))))
        #expect(px < 1, "\(px) px")
        #expect(inPlace < 1, "\(inPlace) px in place")
        // And it really did move: the group did not stand still.
        let a = try Self.solid(rest, "Label"), b = try Self.solid(moved, "Label")
        #expect((a.position - b.position).length > 0.05)
        if turn.rotationX != 0 || turn.rotationY != 0 {
            #expect((b.rotation - a.rotation).length > 1, "the label turned with its group")
        }
    }

    @Test func aGroupsDepthChangesNothingOnScreen() throws {
        // As a lone piece's depth does not: it stands nearer the eye, grown
        // about it, covering exactly what it covered.
        let rest = Self.scene(Self.pieces(Self.pair()))
        let lifted = Self.scene(Self.pieces(Self.pair(turn: LayerTurn3D(depth: 220))))
        for name in ["Pane", "Label"] {
            let a = try Self.solid(rest, name), b = try Self.solid(lifted, name)
            #expect(b.position.z > a.position.z + 0.2, "\(name) stands nearer")
            let pa = try #require(rest.camera.project(a.position, in: Self.canvas))
            let pb = try #require(lifted.camera.project(b.position, in: Self.canvas))
            #expect(hypot(pa.x - pb.x, pa.y - pb.y) < 0.01, "\(name)")
        }
    }

    @Test func aGroupTippedBackNeverGoesThroughTheWall() throws {
        // Tipped hard about its middle, the top of the pane would swing back
        // past the wall: the group stands further out as one instead.
        let tipped = Self.scene(Self.pieces(Self.pair(turn: LayerTurn3D(rotationX: 70))))
        for name in ["Pane", "Label"] {
            let back = LitStage.corners(of: try Self.solid(tipped, name)).map(\.z).min() ?? 0
            #expect(back >= LitStage.nearestLift - 1e-9, "\(name) at \(back)")
        }
        let rest = Self.scene(Self.pieces(Self.pair()))
        let px = try Self.drift(rest: rest, moved: tipped)
        #expect(px < 1, "\(px) px")
    }

    @Test func aMemberNeverRestsOnAnotherPieceNorHoldsOneUp() throws {
        // A plinth just under the group's pane: alone the pane would come to
        // rest on it; in its group it stays in the group's shape.
        var plinth = LitStagePiece(name: "Plinth", frame: CGRect(x: 420, y: 556, width: 460, height: 200), lift: 0,
                                   solid: LitStageSolid(mesh: "Plinth", extent: Vec3(1, 0.4, 0.6),
                                                        primitive: SolidPrimitive(kind: .box, depth: 0.6, height: 0.4)))
        plinth.foot = nil
        let without = Self.scene(Self.pieces(Self.pair()), floor: true)
        let with = Self.scene(Self.pieces(Self.pair()) + [plinth], floor: true)
        let a = try Self.solid(without, "Pane"), b = try Self.solid(with, "Pane")
        #expect((a.position - b.position).length < 1e-9)
    }
}
