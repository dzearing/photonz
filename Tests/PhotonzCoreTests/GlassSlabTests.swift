import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Glass: a picture turned in space as a thick pane caught in the scene
/// light, its sides worked out from the turn (`GlassSlab`).
@Suite("A turned picture as a lit pane of glass")
struct GlassSlabTests {

    let canvas = CGSize(width: 1920, height: 1080)
    let window = CGRect(x: 340, y: 143, width: 1240, height: 814)
    /// The product shot's light: from the top left, fairly high.
    let light = SceneLight(angle: 128, altitude: 50)

    func turn(tip: Double = 0, swing: Double = 0) -> Affine3D {
        LayerTurn3D(rotationX: tip, rotationY: swing).affine(pivot: CGPoint(x: window.midX, y: window.midY))
    }

    var camera: Projection3D { Projection3D(camera: nil, canvas: canvas) }

    func centre(of quad: [CGPoint]) -> CGPoint {
        CGPoint(x: quad.map(\.x).reduce(0, +) / CGFloat(quad.count), y: quad.map(\.y).reduce(0, +) / CGFloat(quad.count))
    }

    @Test("Glass is a fourth finish, a pane rather than a pillow, and the plus adds it in one press")
    func glassIsAFinish() throws {
        #expect(MaterialFinish.glass.title == "Glass")
        #expect(MaterialFinish.glass.isPane)
        #expect(!MaterialFinish.frosted.isPane)
        #expect(AddableEffect.allCases.contains(.glass))
        #expect(AddableEffect.glass.title == "Glass")
        #expect(AddableEffect.glass.kind == .material)
        guard case .material(let made) = AddableEffect.glass.newEffect else {
            Issue.record("the Glass row did not make a material")
            return
        }
        #expect(made.finish == .glass)
        #expect(made.thickness == nil)
        // A window keeps its picture: the bevel is a thin edge, not half the window.
        let size = CGSize(width: 1240, height: 814)
        #expect(abs(made.curve(forBox: size) - 814.0 / 70) < 1e-9)
        #expect(MaterialEffect(finish: .glass, roundness: 30).curve(forBox: size) == 30)
    }

    @Test("Glass stands a twelfth of its short side thick, the other finishes none unless given one")
    func thicknessDefaults() {
        let size = CGSize(width: 1240, height: 814)
        #expect(abs(MaterialEffect(finish: .glass).thickness(forBox: size) - 814.0 / 12) < 1e-9)
        #expect(MaterialEffect(finish: .glass).thickness(forBox: CGSize(width: 40, height: 40)) == 6)
        #expect(MaterialEffect(finish: .glass).thickness(forBox: CGSize(width: 4000, height: 4000)) == 120)
        #expect(MaterialEffect(finish: .glossy).thickness(forBox: size) == 0)
        #expect(MaterialEffect(finish: .matte, thickness: 24).thickness(forBox: size) == 24)
        #expect(MaterialEffect(finish: .glass, thickness: 0).thickness(forBox: size) == 0)
        #expect(MaterialEffect(thickness: 900).thickness == 200)
        #expect(MaterialEffect(thickness: -3).thickness == 0)
    }

    @Test("Glass added to a window arrives with its bevel and thickness written down for that window")
    func glassArrivesSettled() throws {
        var document = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        let shot = Layer(name: "Window", content: .annotation(AnnotationContent(shape: .rectangle)), frame: window)
        document.layers.append(shot)
        #expect(document.addEffect(.glass, layerIDs: [shot.id]) == 1)
        let material = try #require(document.layer(id: shot.id)?.style.material)
        #expect(material.finish == .glass)
        #expect(material.roundness == 11.6)
        #expect(material.thickness == 67.8)
        // A second press is refused: a surface is made of one thing.
        #expect(document.addEffect(.material, layerIDs: [shot.id]) == 0)
        // Every other finish is left to itself.
        #expect(MaterialEffect(finish: .glossy).settled(forBox: window.size) == MaterialEffect(finish: .glossy))
        #expect(MaterialEffect(finish: .glass, roundness: 4, thickness: 9).settled(forBox: window.size).thickness == 9)
    }

    @Test("A thickness saves, opens back, grows with the document, and old documents read none")
    func thicknessRoundTrips() throws {
        var style = LayerStyle()
        style.effects = [.material(MaterialEffect(finish: .glass, thickness: 30))]
        let data = try JSONEncoder().encode(style)
        let back = try JSONDecoder().decode(LayerStyle.self, from: data)
        #expect(back.effects == style.effects)
        let old = #"{"finish":"frosted","isOn":true}"#
        let read = try JSONDecoder().decode(MaterialEffect.self, from: Data(old.utf8))
        #expect(read.thickness == nil)
        #expect(read.finish == .frosted)
        guard case .material(let doubled) = LayerEffect.material(MaterialEffect(finish: .glass, thickness: 30)).magnified(by: 2) else {
            Issue.record("magnifying lost the material")
            return
        }
        #expect(doubled.thickness == 60)
    }

    @Test("With no turn in space the light in the layer's frame is exactly what it was")
    func lightUnturnedIsUnchanged() {
        for rotation in [0.0, 30, -75] {
            let old = MaterialEffect.lightDirection(light, layerRotationDegrees: rotation)
            let new = MaterialEffect.lightDirection(light, layerRotationDegrees: rotation, turn: .identity)
            let none = MaterialEffect.lightDirection(light, layerRotationDegrees: rotation, turn: nil)
            #expect(abs(old.x - new.x) < 1e-12 && abs(old.y - new.y) < 1e-12 && abs(old.z - new.z) < 1e-12)
            #expect(abs(old.x - none.x) < 1e-12 && abs(old.y - none.y) < 1e-12)
        }
        // The scene's own direction: from the top left is left (x < 0) and up (y < 0 on a y-down canvas).
        let scene = MaterialEffect.sceneLightDirection(light)
        #expect(scene.x < 0 && scene.y < 0 && scene.z > 0)
    }

    @Test("The light follows the turn: a pane tipped back faces a light from above more squarely")
    func lightFollowsTheTurn() {
        let fromAbove = SceneLight(angle: 90, altitude: 30)
        let flat = MaterialEffect.lightDirection(fromAbove, layerRotationDegrees: 0, turn: nil)
        let tipped = MaterialEffect.lightDirection(fromAbove, layerRotationDegrees: 0, turn: turn(tip: 30).m)
        #expect(tipped.z > flat.z + 0.2)
        // Swinging the right edge away brings a light from the right round toward the face.
        let fromRight = SceneLight(angle: 0, altitude: 30)
        let swungAway = MaterialEffect.lightDirection(fromRight, layerRotationDegrees: 0, turn: turn(swing: 30).m)
        let swungIn = MaterialEffect.lightDirection(fromRight, layerRotationDegrees: 0, turn: turn(swing: -30).m)
        #expect(swungAway.z > swungIn.z)
    }

    @Test("A pane square on to the camera, or with no thickness, shows no side at all")
    func squareOnShowsNothing() {
        #expect(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: .identity,
                                projection: camera, light: light) == nil)
        // Pushed toward the camera but not turned is still square on.
        let lifted = LayerTurn3D(depth: 140).affine(pivot: CGPoint(x: window.midX, y: window.midY))
        #expect(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: lifted,
                                projection: camera, light: light) == nil)
        #expect(GlassSlab.shape(box: window, radius: 22, thickness: 0, turn: turn(tip: 12, swing: 20),
                                projection: camera, light: light) == nil)
    }

    @Test("Tipped back and swung, the pane shows its lower edge and the side that came toward the viewer")
    func showsTheNearSides() throws {
        let shape = try #require(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: turn(tip: 12, swing: 20),
                                                 projection: camera, light: light))
        let centres = shape.sides.map { centre(of: $0.quad) }
        let mid = CGPoint(x: window.midX, y: window.midY)
        // Something along the bottom, something along the left (the right swung away)...
        #expect(centres.contains { $0.y > mid.y + 300 })
        #expect(centres.contains { $0.x < mid.x - 500 })
        // ...and nothing along the top, which tipped away.
        #expect(!centres.contains { $0.y < mid.y - 380 && abs($0.x - mid.x) < 400 })
        // Swung the other way, the right side shows instead.
        let other = try #require(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: turn(tip: 12, swing: -20),
                                                 projection: camera, light: light))
        #expect(other.sides.map { centre(of: $0.quad) }.contains { $0.x > mid.x + 500 })
        // The sides are as wide as a thick pane turned that far shows: several pixels, not a hairline.
        let bottom = try #require(shape.sides.first { centre(of: $0.quad).y > mid.y + 300 && abs(centre(of: $0.quad).x - mid.x) < 300 })
        let width = abs(bottom.quad[3].y - bottom.quad[0].y)
        #expect(width > 6 && width < 40)
    }

    @Test("The side facing the light is lit and the one turned from it is not")
    func sidesAreLitByTheLight() throws {
        let shape = try #require(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: turn(tip: 12, swing: 20),
                                                 projection: camera, light: light))
        let mid = CGPoint(x: window.midX, y: window.midY)
        let left = shape.sides.filter { centre(of: $0.quad).x < mid.x - 550 && abs(centre(of: $0.quad).y - mid.y) < 300 }
        let bottom = shape.sides.filter { centre(of: $0.quad).y > mid.y + 350 && abs(centre(of: $0.quad).x - mid.x) < 500 }
        #expect(!left.isEmpty && !bottom.isEmpty)
        let leftLight = left.map(\.diffuse).reduce(0, +) / Double(left.count)
        let bottomLight = bottom.map(\.diffuse).reduce(0, +) / Double(bottom.count)
        #expect(leftLight > bottomLight + 0.3)
    }

    @Test("A keyed swing moves the sides smoothly: a hundredth of a degree moves no corner a pixel")
    func followsAKeyedTurnWithoutJitter() throws {
        var previous: GlassSlab.Shape?
        for step in 0...40 {
            let swing = 22 - Double(step) * 0.2
            let shape = try #require(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: turn(tip: 12, swing: swing),
                                                     projection: camera, light: light))
            if let previous {
                #expect(shape.front.count == previous.front.count)
                let moved = zip(shape.front, previous.front).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
                #expect(moved < 4)
            }
            previous = shape
        }
        let a = try #require(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: turn(tip: 12, swing: 18),
                                             projection: camera, light: light))
        let b = try #require(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: turn(tip: 12, swing: 18.01),
                                             projection: camera, light: light))
        let moved = zip(a.sides.flatMap(\.quad), b.sides.flatMap(\.quad)).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
        #expect(a.sides.count == b.sides.count)
        #expect(moved < 0.5)
    }

    @Test("A mirrored picture still shows its sides on the outside")
    func mirroredKeepsItsSidesOutside() throws {
        let flip = LayerTransform(flipHorizontal: true).affineTransform(around: CGPoint(x: window.midX, y: window.midY))
        let plain = try #require(GlassSlab.shape(box: window, radius: 22, thickness: 40, turn: turn(tip: 12, swing: 20),
                                                 projection: camera, light: light))
        let mirrored = try #require(GlassSlab.shape(box: window, radius: 22, thickness: 40, flat: flip,
                                                    turn: turn(tip: 12, swing: 20), projection: camera, light: light))
        #expect(plain.sides.count == mirrored.sides.count)
    }

    @Test("The sheen sits a third of the way in square on and slides as the pane turns")
    func sheenSlides() {
        let square = MaterialEffect.lightDirection(light, layerRotationDegrees: 0, turn: nil)
        let rest = GlassSlab.sheenCentre(light: square, eye: (0, 0, 1), squareOn: square)
        #expect(abs(rest - 0.32) < 1e-9)
        func eye(_ m: Matrix3) -> (x: Double, y: Double, z: Double) {
            let back = m.inverted ?? .identity
            let e = back.apply(Point3D(x: 0, y: 0, z: 1))
            return (e.x, -e.y, e.z)
        }
        func at(_ swing: Double) -> Double {
            let m = turn(tip: 12, swing: swing).m
            return GlassSlab.sheenCentre(light: MaterialEffect.lightDirection(light, layerRotationDegrees: 0, turn: m),
                                         eye: eye(m), squareOn: square)
        }
        var last = at(0)
        var moved = 0.0
        for swing in stride(from: 0.0, through: 30, by: 1) {
            let m = turn(tip: 12, swing: swing).m
            let local = MaterialEffect.lightDirection(light, layerRotationDegrees: 0, turn: m)
            let now = GlassSlab.sheenCentre(light: local, eye: eye(m), squareOn: square)
            #expect(abs(now - last) < 0.03)
            moved += abs(now - last)
            last = now
        }
        print("sheen centre from swing 0 to 30:", at(0), at(30))
        #expect(moved > 0.02)
    }

    @Test("A rounded outline runs clockwise and stays on the box")
    func outlineIsRounded() {
        let outline = GlassSlab.outline(of: window, radius: 22)
        #expect(outline.count == 4 * (GlassSlab.stepsPerCorner + 1))
        #expect(Space3D.signedArea(outline) > 0)
        for point in outline {
            #expect(point.x >= window.minX - 1e-6 && point.x <= window.maxX + 1e-6)
            #expect(point.y >= window.minY - 1e-6 && point.y <= window.maxY + 1e-6)
        }
        #expect(GlassSlab.outline(of: window, radius: 0).count == 4)
    }
}
