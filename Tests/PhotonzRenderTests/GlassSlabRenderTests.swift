import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Glass on a turned window: the bars the flat card fails (`GlassSlab`,
/// `GlassSlabDrawing`, the sheen in `MaterialShading`).
@Suite("A turned window drawn as a lit pane of glass")
struct GlassSlabRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    static let canvas = CGSize(width: 960, height: 540)
    static let box = CGRect(x: 180, y: 80, width: 600, height: 380)
    static let light = SceneLight(angle: 128, altitude: 50)

    /// A dark window on a lavender set, turned by `tip` and `swing`, wearing
    /// `material` (nil: a flat card).
    static func scene(_ material: MaterialEffect?, tip: Double = 12, swing: Double = -20) -> PhotonzDocument {
        let set = Layer(name: "Set", content: .annotation({
            var c = AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: "#E9E3FB",
                                      end: CGPoint(x: canvas.width, y: canvas.height), fillColorHex: "#E9E3FB")
            c.start = .zero
            return c
        }()), frame: CGRect(origin: .zero, size: canvas))
        var content = AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: "#24232A",
                                        end: CGPoint(x: box.width, y: box.height),
                                        cornerRadii: CornerRadii(14), fillColorHex: "#24232A")
        content.start = .zero
        var window = Layer(name: "Window", content: .annotation(content), frame: box)
        window.style.cornerRadii = CornerRadii(14)
        if let material { window.style.effects = [.material(material)] }
        if tip != 0 || swing != 0 { window.turn3D = LayerTurn3D(rotationX: tip, rotationY: swing) }
        var doc = PhotonzDocument(canvasSize: canvas, layers: [set, window])
        doc.light = light
        return doc
    }

    static func draw(_ doc: PhotonzDocument) throws -> (CGImage, Pixels) {
        let image = try #require(DocumentRenderer().render(doc, store: ImageStore()))
        if let folder = ProcessInfo.processInfo.environment["PHOTONZ_GLASS_SHOTS"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(doc.layers[1].style.material?.finish.rawValue ?? "flat")-\(Int(doc.layers[1].turn3D?.rotationX ?? 0))-\(Int(doc.layers[1].turn3D?.rotationY ?? 0)).png")
            if let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(out, image, nil)
                CGImageDestinationFinalize(out)
            }
        }
        return (image, Pixels(image))
    }

    static func lightness(_ px: Pixels, _ p: CGPoint) -> Double {
        let x = Int(p.x), y = Int(p.y)
        let i = (y * px.width + x) * 4
        return (Double(px.data[i]) + Double(px.data[i + 1]) + Double(px.data[i + 2])) / 3
    }

    /// The window's sides as the camera sees them, worked out the way the renderer does.
    static func shape(_ doc: PhotonzDocument) throws -> GlassSlab.Shape {
        let layer = doc.layers[1]
        let turn = try #require(layer.spaceAffine())
        let thickness = try #require(layer.style.material).thickness(forBox: box.size)
        return try #require(GlassSlab.shape(box: box, radius: 14, thickness: thickness, turn: turn,
                                            projection: Projection3D(camera: doc.camera, canvas: canvas),
                                            light: light))
    }

    @Test("Turned, the window shows a lit edge along its lower and near sides, lighter than its face")
    func turnedShowsALitEdge() throws {
        let glass = Self.scene(MaterialEffect(finish: .glass))
        let (_, px) = try Self.draw(glass)
        let (_, flat) = try Self.draw(Self.scene(nil))
        let shape = try Self.shape(glass)
        let face = Self.lightness(px, CGPoint(x: Self.box.midX, y: Self.box.midY + 60))
        var lighter = 0, flatLighter = 0, count = 0
        for side in shape.sides {
            let q = side.quad
            let middle = CGPoint(x: (q[0].x + q[1].x + q[2].x + q[3].x) / 4, y: (q[0].y + q[1].y + q[2].y + q[3].y) / 4)
            count += 1
            if Self.lightness(px, middle) > face + 40 { lighter += 1 }
            if Self.lightness(flat, middle) > Self.lightness(flat, CGPoint(x: Self.box.midX, y: Self.box.midY + 60)) + 40,
               Self.lightness(flat, middle) < 200 { flatLighter += 1 }
        }
        print("glass sides lighter than the face: \(lighter) of \(count); face \(face)")
        #expect(count > 4)
        #expect(Double(lighter) / Double(count) > 0.9)
    }

    @Test("Square on, glass adds no edge: everything outside the window is the flat card's")
    func squareOnAddsNoEdge() throws {
        let (_, glass) = try Self.draw(Self.scene(MaterialEffect(finish: .glass), tip: 0, swing: 0))
        let (_, flat) = try Self.draw(Self.scene(nil, tip: 0, swing: 0))
        var differing = 0
        for y in stride(from: 0, to: glass.height, by: 2) {
            for x in stride(from: 0, to: glass.width, by: 2) {
                let p = CGPoint(x: x, y: y)
                guard !Self.box.insetBy(dx: -2, dy: -2).contains(p) else { continue }
                if abs(Self.lightness(glass, p) - Self.lightness(flat, p)) > 2 { differing += 1 }
            }
        }
        #expect(differing == 0)
    }

    @Test("The sheen: the face is brighter a third of the way in from the light's corner than at the far corner")
    func sheenAcrossTheFace() throws {
        let (_, px) = try Self.draw(Self.scene(MaterialEffect(finish: .glass), tip: 0, swing: 0))
        let (_, flat) = try Self.draw(Self.scene(nil, tip: 0, swing: 0))
        // Along the diagonal from the top left (the light's side) to the bottom right.
        func along(_ t: CGFloat) -> CGPoint {
            CGPoint(x: Self.box.minX + 30 + (Self.box.width - 60) * t, y: Self.box.minY + 30 + (Self.box.height - 60) * t)
        }
        let samples = stride(from: 0.05, through: 0.95, by: 0.05).map { Self.lightness(px, along(CGFloat($0))) }
        let flatSamples = stride(from: 0.05, through: 0.95, by: 0.05).map { Self.lightness(flat, along(CGFloat($0))) }
        let change = (samples.max() ?? 0) - (samples.min() ?? 0)
        let flatChange = (flatSamples.max() ?? 0) - (flatSamples.min() ?? 0)
        print("sheen: change across the face \(change) levels, flat card \(flatChange)")
        #expect(flatChange < 2)
        #expect(change > 20)
    }

    @Test("A keyed swing moves the edge smoothly, frame to frame")
    func keyedSwingIsSmooth() throws {
        var widths: [Double] = []
        for step in 0...6 {
            let doc = Self.scene(MaterialEffect(finish: .glass), tip: 12, swing: -22 + Double(step))
            let shape = try Self.shape(doc)
            let bottom = shape.sides.filter { ($0.quad[0].y + $0.quad[1].y) / 2 > Self.box.maxY - 20 && abs(($0.quad[0].x + $0.quad[1].x) / 2 - Self.box.midX) < 100 }
            let width = bottom.map { Double(abs($0.quad[3].y - $0.quad[0].y)) }.reduce(0, +) / Double(max(bottom.count, 1))
            widths.append(width)
        }
        for (a, b) in zip(widths, widths.dropFirst()) { #expect(abs(a - b) < 1) }
        if ProcessInfo.processInfo.environment["PHOTONZ_GLASS_SHOTS"] != nil {
            _ = try Self.draw(Self.scene(MaterialEffect(finish: .glass), tip: 12, swing: 20))
            _ = try Self.draw(Self.scene(MaterialEffect(finish: .glass), tip: -10, swing: 25))
            _ = try Self.draw(Self.scene(nil))
        }
    }
}
