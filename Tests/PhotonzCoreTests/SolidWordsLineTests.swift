import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Solid words laid out in one line stand in the lit room as one line
/// (`LitStageLaid.swift`,
/// `solid-words-stand-in-a-lit-room-as-neatly-as-fla`): one size, one
/// baseline, on the floor, where their flat words were drawn.
@Suite("Lit stage: solid words stand as one line of type")
struct SolidWordsLineTests {
    static let canvas = CGSize(width: 1280, height: 720)

    /// "It", "all", "clicks." as SF Pro sets them at 150 points: how wide
    /// each box is, all 181 tall with the baseline 146 down.
    static let widths: [CGFloat] = [83, 141, 388]
    static let box: CGFloat = 181, baseline = 1 - 146.0 / 181

    static func word(_ name: String, x: CGFloat, y: CGFloat, width: CGFloat, foot: Double = baseline, swing: Double = 0,
                     tip: Double = 0, depth: Double = 17.5, lift: Double = 0, moves: Bool = false) -> LitStagePiece {
        LitStagePiece(name: name, frame: CGRect(x: x, y: y, width: width, height: box), lift: lift,
                      solid: LitStageSolid(mesh: name, extent: Vec3(Double(width), Double(box), depth), tip: tip, swing: swing,
                                           laid: LaidSolid(foot: foot, baseline: baseline)),
                      moves: moves, reads: true)
    }

    static func line(x: CGFloat, y: CGFloat, foot: Double = baseline, swing: Double = 0) -> [LitStagePiece] {
        var at = x
        return zip(["It", "all", "clicks."], widths).map { name, width in
            defer { at += width + 40 }
            return word(name, x: at, y: y, width: width, foot: name == "clicks." ? foot : baseline, swing: swing)
        }
    }

    static func view(_ focalLength: Double = 50) -> SceneCamera {
        var view = SceneCamera()
        view.lens = CameraLens()
        view.perspective = 2 * atan(12.0 / focalLength) * 180 / .pi
        return view
    }

    static func scene(_ pieces: [LitStagePiece], among: [LitStagePiece]? = nil, sweep: Double? = 0.25) -> LitScene {
        var light = SceneLight(haze: 0)
        light.real = .area
        light.floor = SceneFloor(sweep: sweep)
        return LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: pieces, seconds: 0, view: view(),
                              floorPieces: among ?? pieces)
    }

    /// Where the front face of a stood word lands on the canvas.
    static func face(_ name: String, in scene: LitScene) throws -> CGRect {
        let solid = try #require(scene.solids.first { $0.name == name })
        guard case let .mesh(_, size) = solid.shape else { throw Missing() }
        let corners = try [(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)].map { x, y in
            try #require(scene.camera.project(solid.toWorld(Vec3(size.x * x, size.y * y, size.z / 2)), in: canvas))
        }
        return Space3D.bounds(of: corners)
    }

    /// A stood word's baseline over the floor, in metres.
    static func gap(_ name: String, in scene: LitScene, foot: Double = baseline) throws -> Double {
        let solid = try #require(scene.solids.first { $0.name == name })
        let floor = try #require(StageFloors.floorTop(of: scene))
        return LitStage.lowest(of: solid, laid: LaidSolid(foot: foot)) - floor
    }

    struct Missing: Error {}

    @Test(arguments: [CGPoint(x: 20, y: 420), CGPoint(x: 140, y: 420), CGPoint(x: 560, y: 520), CGPoint(x: 300, y: 60)])
    func theyAreOneSizeWithTheirOwnGapsWhereverTheyAreLaid(_ at: CGPoint) throws {
        let words = Self.line(x: at.x, y: at.y)
        let scene = Self.scene(words)
        let faces = try words.map { try Self.face($0.name, in: scene) }
        // On screen: where each flat word was drawn.
        for (word, face) in zip(words, faces) {
            #expect(abs(face.height - word.frame.height) < word.frame.height * 0.01, "\(word.name) \(face)")
            #expect(abs(face.minX - word.frame.minX) < 0.4 && abs(face.maxX - word.frame.maxX) < 0.4, "\(word.name) \(face)")
        }
        for (a, b) in zip(faces, faces.dropFirst()) { #expect(abs(b.minX - a.maxX - 40) < 40 * 0.03) }
        // And in the room: one height, one distance off.
        let stood = words.compactMap { word in scene.solids.first { $0.name == word.name } }
        let sizes = stood.compactMap { solid -> Double? in
            if case let .mesh(_, size) = solid.shape { size.y } else { nil }
        }
        #expect(sizes.count == 3)
        #expect((sizes.max() ?? 1) / (sizes.min() ?? 0) < 1.001)
        #expect(Set(stood.map { ($0.position.z * 10_000).rounded() }).count == 1)
    }

    @Test func theirBaselineTouchesTheFloor() throws {
        for y in [220.0, 420, 520] {
            let scene = Self.scene(Self.line(x: 140, y: y))
            for name in ["It", "all", "clicks."] { #expect(abs(try Self.gap(name, in: scene)) < 0.001, "\(name) at \(y)") }
        }
    }

    @Test func overAFloorSomethingElseHoldsLowerTheLineSettlesOntoIt() throws {
        // A block whose foot is 30 points under the words' baseline.
        let words = Self.line(x: 140, y: 420)
        let low = SolidPrimitive(kind: .box, depth: 0.5, height: 1)
        let e = low.mesh(detail: .coarse).extent
        let block = LitStagePiece(name: "block", frame: CGRect(x: 1000, y: 446, width: 150, height: 150), lift: 0,
                                  solid: LitStageSolid(mesh: "block", extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                                       primitive: low))
        let scene = Self.scene(words + [block])
        for word in words { #expect(abs(try Self.gap(word.name, in: scene)) < 0.001, "\(word.name)") }
        // With one of them carried about by its keys the line stays in line.
        var moving = words
        moving[2].moves = true
        let held = Self.scene(moving + [block])
        let gaps = try words.map { try Self.gap($0.name, in: held) }
        #expect((gaps.max() ?? 1) - (gaps.min() ?? 0) < 0.001, "\(gaps)")
    }

    @Test func aLineWithADescenderStandsOnItAndKeepsOneBaseline() throws {
        let hang = 30.0 / 181
        let words = Self.line(x: 140, y: 420, foot: Self.baseline - hang)
        let scene = Self.scene(words)
        #expect(abs(try Self.gap("clicks.", in: scene, foot: Self.baseline - hang)) < 0.001)
        let baselines = try words.map { try Self.gap($0.name, in: scene) }
        #expect((baselines.max() ?? 1) - (baselines.min() ?? 0) < 0.001, "\(baselines)")
        #expect((baselines.min() ?? 0) > 0.05, "nothing is cut off by the floor")
        // The word with the y comes in later: the others do not step then.
        let early = Self.scene(Array(words.prefix(2)), among: words)
        #expect(abs(try Self.gap("It", in: early) - (baselines.first ?? 0)) < 0.001)
    }

    @Test func aDeepBlockClearsTheWallAndStillCoversWhatItCovered() throws {
        let deep = Self.word("It", x: 200, y: 300, width: 400, swing: -40, depth: 300)
        let scene = Self.scene([deep], sweep: nil)
        let solid = try #require(scene.solids.first { $0.name == "It" })
        #expect((LitStage.corners(of: solid).map(\.z).min() ?? 0) >= LitStage.nearestLift - 1e-6)
        let middle = try #require(scene.camera.project(LitStage.faceMiddle(of: solid), in: Self.canvas))
        #expect(abs(middle.x - 400) < 0.1 && abs(middle.y - 390.5) < 0.1)
    }

    @Test func theFocusOnTheirDepthLandsOnTheirFaces() throws {
        let words = Self.line(x: 140, y: 420)
        // A deep object at the same depth used to pull the focus off them.
        let ball = SolidPrimitive(kind: .sphere)
        let e = ball.mesh(detail: .coarse).extent
        let object = LitStagePiece(name: "ball", frame: CGRect(x: 850, y: 200, width: 400, height: 400), lift: 0,
                                   solid: LitStageSolid(mesh: "ball", extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                                        primitive: ball))
        let pieces = words + [object]
        let scene = Self.scene(pieces)
        let depth = LitStage.focusDepth(0, pieces: pieces, scene: scene, canvas: Self.canvas)
        let z = LitStage.standardLift * LitStage.wallHeight + depth * LitStage.metresPerPoint(Self.canvas)
        let solid = try #require(scene.solids.first { $0.name == "clicks." })
        #expect(abs(z - LitStage.faceMiddle(of: solid).z) < 0.001)
    }

    // MARK: Square on a floor

    static func document(floor: Bool) -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument(canvasSize: canvas)
        let words = Layer(name: "Words", content: .text(TextContent(string: "It", fontSize: 150)),
                          frame: CGRect(x: 140, y: 420, width: 83, height: 181))
        doc.addLayer(words)
        if floor {
            doc.setLightKind(.area)
            doc.setFloor(on: true)
        }
        return (doc, words.id)
    }

    @Test func wordsExtrudedOverAFloorStandSquare() {
        var (doc, id) = Self.document(floor: true)
        doc.extrude(id, .look(.satin, letterHeight: 108))
        #expect(doc.layer(id: id)?.turn3D == nil)
        // With no floor they are shown from an angle, as before.
        var (bare, other) = Self.document(floor: false)
        bare.extrude(other, .look(.satin, letterHeight: 108))
        #expect(bare.layer(id: other)?.turn3D?.rotationY == Extrusion.standardSwing)
    }

    @Test func aFloorPutUnderThemStandsThemSquareUnlessAPersonTurnedThem() {
        for floorFirst in [false, true] {
            var (doc, id) = Self.document(floor: false)
            doc.extrude(id, .look(.satin, letterHeight: 108))
            if floorFirst { doc.setFloor(on: true); doc.setLightKind(.area) } else { doc.setLightKind(.area); doc.setFloor(on: true) }
            #expect(doc.layer(id: id)?.turn3D == nil)
        }
        var (doc, id) = Self.document(floor: false)
        doc.extrude(id, .look(.satin, letterHeight: 108))
        doc.updateLayer(id: id) { $0.turn3D?.rotationY = -8 }
        doc.setLightKind(.area)
        doc.setFloor(on: true)
        #expect(doc.layer(id: id)?.turn3D?.rotationY == -8 && doc.layer(id: id)?.turn3D?.rotationX == Extrusion.standardTip)
    }

    /// A floor over eye level is seen from underneath and hides every word on
    /// it: a line laid high on the canvas drew a black picture.
    @Test("A line laid anywhere up the canvas is never hidden by its floor", arguments: [Double?.none, 0.25])
    func theFloorStaysUnderTheEye(sweep: Double?) throws {
        var last: Double?
        for y in stride(from: CGFloat(500), through: 20, by: -10) {
            let scene = Self.scene(Self.line(x: 300, y: y), sweep: sweep)
            let floor = try #require(scene.solids.first { $0.name == LitStage.floorName })
            let top = LitStage.floorTop(floor)
            #expect(top < scene.camera.position.y - 0.05, "at \(y): \(top)")
            for name in ["It", "all", "clicks."] {
                let word = try #require(scene.solids.first { $0.name == name })
                #expect(top < word.position.y, "\(name) at \(y)")
            }
            // Nor does it jump as the line is dragged up.
            if let last { #expect(abs(top - last) < 0.06, "at \(y): \(last) to \(top)") }
            last = top
        }
    }
}
