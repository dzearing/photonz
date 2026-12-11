import CoreGraphics
import Foundation
import ImageIO
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A group moves as one in 3D under real light
/// (`a-group-moves-as-one-in-3d-under-real-light-its`): a glass pane and a
/// label floating beside it, grouped, stand in the lit room as their own
/// pieces (the pane its glass block, the label a card), and the group's
/// position, depth, tip and swing carry them as one. Measured on the room the
/// renderer itself stands up, as `FaceOffsetMeasureTests` measures a sheet:
/// the label's corners projected against the points of the pane they lay
/// beside at rest, in pixels of a 1080p frame.
@Suite("Real light: a group moves as one", .serialized)
struct RealLightGroupTests {
    static let canvas = CGSize(width: 1920, height: 1080)

    /// A dark set, and a glass pane with "Ready" floating to its right, a
    /// little in front, grouped; lit by a spot from the upper left.
    static func document(at origin: CGPoint = CGPoint(x: 520, y: 330), turn: LayerTurn3D? = nil,
                         motions: [LayerMotion]? = nil) -> PhotonzDocument {
        var pane = RealLightDocumentTests.rect(CGRect(x: 0, y: 0, width: 420, height: 300), fill: "#DDE6EE", name: "Pane")
        pane.extrusion = Extrusion(depth: 30, bevel: 6, finish: .glass, edge: .round)
        var label = Layer(name: "Label", content: .text(TextContent(string: "Ready", fontSize: 72, colorHex: "#F4EFE6")),
                          frame: CGRect(x: 470, y: 100, width: 240, height: 90))
        label.turn3D = LayerTurn3D(depth: 40)
        var group = Layer(name: "Group", content: .group(GroupContent(children: [pane, label])),
                          frame: CGRect(origin: origin, size: .zero))
        group.turn3D = turn
        group.motions = motions
        var d = PhotonzDocument(canvasSize: canvas)
        d.layers = [RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: "#2E2B28", name: "Set"), group]
        d.turnLight(on: true)
        d.light?.angle = 140
        d.light?.altitude = 40
        d.light?.dust = 0
        d.setLightKind(.spot)
        d.light?.haze = 0
        return d
    }

    /// The room the renderer stood `document` up in, and the frame it drew.
    static func stage(_ document: PhotonzDocument, store: ImageStore = ImageStore())
        throws -> (scene: LitScene, pieces: [LitStagePiece], image: CGImage) {
        let watch = RealLightStageWatch()
        let image = try DocumentRenderer.$watchesStage.withValue(watch) {
            try #require(DocumentRenderer().render(document, store: store))
        }
        let seen = try #require(watch.last)
        return (seen.scene, seen.pieces, image)
    }

    static func solid(_ scene: LitScene, of piece: LitStagePiece?) throws -> LitSolid {
        let name = try #require(piece?.name)
        return try #require(scene.solids.first { $0.name == name })
    }

    static func cardCorners(_ card: LitSolid) -> [Vec3] {
        guard case let .cutout(w, h) = card.shape else { return [] }
        return [Vec3(-w / 2, h / 2, 0), Vec3(w / 2, h / 2, 0), Vec3(w / 2, -h / 2, 0), Vec3(-w / 2, -h / 2, 0)]
            .map { card.toWorld($0) }
    }

    /// The pane's block and the label's card in a stood room.
    static func paneAndLabel(_ stage: (scene: LitScene, pieces: [LitStagePiece], image: CGImage))
        throws -> (pane: LitSolid, label: LitSolid) {
        let pane = try solid(stage.scene, of: stage.pieces.first { $0.solid != nil })
        let label = try solid(stage.scene, of: stage.pieces.first { $0.solid == nil })
        return (pane, label)
    }

    /// The worst corner, in pixels of the 1080p frame, between the label as
    /// the room has it and where it belongs had it kept its place beside the
    /// pane it was laid by at rest.
    static func drift(rest: (pane: LitSolid, label: LitSolid), moved: (pane: LitSolid, label: LitSolid),
                      camera: LitCamera) throws -> Double {
        guard case let .mesh(_, a) = rest.pane.shape, case let .mesh(_, b) = moved.pane.shape else { return .infinity }
        let shares = cardCorners(rest.label).map { rest.pane.toLocal($0) }.map { Vec3($0.x / a.x, $0.y / a.y, $0.z / a.z) }
        let belongs = shares.map { moved.pane.toWorld(Vec3($0.x * b.x, $0.y * b.y, $0.z * b.z)) }
        var worst = 0.0
        for (p, q) in zip(cardCorners(moved.label), belongs) {
            let pa = try #require(camera.project(p, in: canvas)), pb = try #require(camera.project(q, in: canvas))
            worst = max(worst, Double(hypot(pa.x - pb.x, pa.y - pb.y)))
        }
        return worst
    }

    @Test func aGroupsMembersStandAsTheirOwnPieces() throws {
        let stage = try Self.stage(Self.document())
        // The pane is its glass block, the label a card of its own, cut to
        // its words rather than as big as the canvas.
        #expect(stage.pieces.count == 2)
        let (pane, label) = try Self.paneAndLabel(stage)
        guard case .mesh = pane.shape, case let .cutout(w, h) = label.shape else {
            Issue.record("pane \(pane.shape), label \(label.shape)")
            return
        }
        let unit = LitStage.metresPerPoint(Self.canvas)
        #expect(w < 300 * unit && h < 140 * unit, "label card \(w / unit) by \(h / unit) points")
        // The label keeps its own depth: it stands in front of the pane's face.
        #expect(label.position.z > pane.position.z)
    }

    @Test func turnedLiftedAndMovedTheLabelKeepsItsPlaceBesideThePane() throws {
        let rest = try Self.paneAndLabel(Self.stage(Self.document()))
        for turn in [LayerTurn3D(rotationX: 22), LayerTurn3D(rotationY: -32),
                     LayerTurn3D(rotationX: -15, rotationY: 28, depth: 160)] {
            let stage = try Self.stage(Self.document(at: CGPoint(x: 700, y: 420), turn: turn))
            let moved = try Self.paneAndLabel(stage)
            let px = try Self.drift(rest: rest, moved: moved, camera: stage.scene.camera)
            #expect(px < 1, "\(turn): \(px) px")
            // It really turned: the pane and the label alike.
            #expect((moved.pane.rotation - rest.pane.rotation).length > 1)
            #expect((moved.label.rotation - rest.label.rotation).length > 1)
        }
    }

    @Test func keyingTheGroupCarriesEveryMemberWithNoKeysOnThem() throws {
        let timing = MotionTiming(startMS: 0, durationMS: 2000)
        let motions = [
            LayerMotion(property: .position, from: .point(CGPoint(x: 300, y: 300)), to: .point(CGPoint(x: 800, y: 420)),
                        timing: timing, curve: .linear, repeats: .once),
            LayerMotion(property: .rotationY, from: .number(-30), to: .number(25), timing: timing, curve: .linear, repeats: .once),
            LayerMotion(property: .rotationX, from: .number(0), to: .number(15), timing: timing, curve: .linear, repeats: .once),
            LayerMotion(property: .depth, from: .number(0), to: .number(180), timing: timing, curve: .linear, repeats: .once),
        ]
        let keyed = Self.document(motions: motions)
        let rest = try Self.paneAndLabel(Self.stage(Self.document()))
        var previous: LitSolid?
        for ms in [0, 700, 1400, 2000] {
            let stage = try Self.stage(keyed.drawn(atTimeMS: ms))
            let moved = try Self.paneAndLabel(stage)
            let px = try Self.drift(rest: rest, moved: moved, camera: stage.scene.camera)
            #expect(px < 1, "at \(ms) ms: \(px) px")
            if let previous { #expect((moved.pane.position - previous.position).length > 0.01, "it moved by \(ms) ms") }
            previous = moved.pane
        }
    }

    @Test func aTurnedGroupIsDrawnTurned() throws {
        // The frame itself changes: the pane's glass and the label swing
        // away from the light together rather than holding still as a flat
        // card of the group.
        let flat = try Self.stage(Self.document()).image
        let turned = try Self.stage(Self.document(turn: LayerTurn3D(rotationY: -40))).image
        let a = LightTransportMeasureTests.Shot(flat), b = LightTransportMeasureTests.Shot(turned)
        // At the label's far edge, which swings toward the eye and across.
        var differs = 0.0
        for x in stride(from: 600.0, through: 1300, by: 50) {
            differs += abs(a.mean(CGPoint(x: x, y: 470), radius: 12) - b.mean(CGPoint(x: x, y: 470), radius: 12))
        }
        #expect(differs > 0.05, "summed difference \(differs)")
    }

    /// Frames of the pane and its label keyed as a group under a spot, for
    /// the task's reel: `PHOTONZ_GROUP_REEL_OUT=<folder>` writes
    /// `f<frame>.png` there, 24 a second for four seconds.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_GROUP_REEL_OUT"] != nil))
    func reelFrames() throws {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PHOTONZ_GROUP_REEL_OUT"] ?? "/tmp")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let timing = MotionTiming(startMS: 0, durationMS: 4000)
        let motions = [
            LayerMotion(property: .position, from: .point(CGPoint(x: 260, y: 360)), to: .point(CGPoint(x: 760, y: 300)),
                        timing: timing, curve: .easeInOut, repeats: .once),
            LayerMotion(property: .rotationY, from: .number(-40), to: .number(30), timing: timing, curve: .easeInOut, repeats: .once),
            LayerMotion(property: .rotationX, from: .number(12), to: .number(-8), timing: timing, curve: .easeInOut, repeats: .once),
            LayerMotion(property: .depth, from: .number(0), to: .number(160), timing: timing, curve: .easeInOut, repeats: .once),
        ]
        let keyed = Self.document(motions: motions)
        let renderer = DocumentRenderer(forStills: true)
        let store = ImageStore()
        for k in 0..<96 {
            let image = try #require(renderer.render(keyed.drawn(atTimeMS: k * 1000 / 24), store: store, scale: 0.5))
            let url = out.appendingPathComponent(String(format: "f%03d.png", k))
            let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, image, nil)
            #expect(CGImageDestinationFinalize(dest))
        }
    }
}
