import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Depth of field across a turned layer, and the depth a piece is focused at
/// (`DepthOfField.swift`, task depth-of-field-softens-a-turned-window-toward-it).
///
/// A turned window is a plane at many depths at once: a real lens holds the
/// line at the focus depth sharp and lets the rest go soft with distance.
/// One radius per layer made the whole window soft or sharp together.
@Suite("Depth of field: a turned layer is soft by the depth of each part of it")
struct DepthOfFieldTests {

    static let canvas = CGSize(width: 400, height: 300)
    static let windowBox = CGRect(x: 100, y: 75, width: 200, height: 150)

    static func box(_ frame: CGRect = windowBox, name: String = "Window") -> Layer {
        Layer(name: name,
              content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: "#FF0000",
                                                     start: .zero,
                                                     end: CGPoint(x: frame.width, y: frame.height),
                                                     fillColorHex: "#FF0000")),
              frame: frame)
    }

    static func turned(_ layer: Layer) -> Affine3D {
        layer.spaceAffine() ?? .identity
    }

    // MARK: The field

    @Test("A card that only moved in depth is one softness all over, the radius it always had")
    func untilitedIsUniform() {
        var card = Self.box()
        card.turn3D = LayerTurn3D(depth: -200)
        let focus = CameraFocus(depth: 0, amount: 4)
        let field = focus.field(through: Self.turned(card))
        #expect(!field.varies(over: Self.windowBox))
        let middle = CGPoint(x: Self.windowBox.midX, y: Self.windowBox.midY)
        #expect(abs(field.radius(at: middle) - focus.blurRadius(atDepth: -200)) < 1e-9)
        #expect(abs(field.radius(at: CGPoint(x: 100, y: 75)) - 8) < 1e-9)
    }

    @Test("A window swung 30 degrees is sharp on the line at the focus and softer toward its far edge")
    func swungWindowGrowsSofter() {
        var window = Self.box()
        window.turn3D = LayerTurn3D(rotationY: 30)
        let turn = Self.turned(window)
        // Swung about its middle: the middle stays at depth 0, the right edge
        // goes back (rotateY positive swings the right edge away).
        let focus = CameraFocus(depth: 0, amount: 8)
        let field = focus.field(through: turn)
        #expect(field.varies(over: Self.windowBox))
        let y = Self.windowBox.midY
        let middle = field.radius(at: CGPoint(x: Self.windowBox.midX, y: y))
        let farQuarter = field.radius(at: CGPoint(x: Self.windowBox.maxX - Self.windowBox.width / 8, y: y))
        let farEdge = field.radius(at: CGPoint(x: Self.windowBox.maxX, y: y))
        #expect(middle < 1e-9, "the focus line runs through the middle")
        #expect(farQuarter > 0 && farEdge > farQuarter, "steadily softer toward the far edge")
        // Exactly the depth there, times the amount: 100 points out at 30
        // degrees is 50 points back.
        #expect(abs(farEdge - 50 * 8 / 100) < 1e-6)
        // The same depth as the renderer's layer order reads.
        #expect(abs(field.depth(at: CGPoint(x: Self.windowBox.midX, y: y))
                    - Space3D.depth(of: Self.windowBox, through: turn)) < 1e-9)
    }

    @Test("Focus on the near edge leaves it sharp and the far edge softest; the range over the box says so")
    func rangeOverTheBox() {
        var window = Self.box()
        window.turn3D = LayerTurn3D(rotationY: 30)
        let turn = Self.turned(window)
        let near = turn.apply(Point3D(CGPoint(x: Self.windowBox.minX, y: Self.windowBox.midY))).z
        let field = CameraFocus(depth: near, amount: 4).field(through: turn)
        let range = field.radii(over: Self.windowBox)
        #expect(range.lowerBound < 1e-9)
        #expect(abs(range.upperBound - 100 * 4 / 100) < 1e-6, "the far edge is 100 points behind the near one")
        // Racked past the far edge: no line in the box is sharp any more.
        let past = CameraFocus(depth: near - 150, amount: 4).field(through: turn).radii(over: Self.windowBox)
        #expect(past.lowerBound > 1)
    }

    @Test("Racking the focus across a turned window moves the sharp line across it steadily, never jumping")
    func rackMovesTheLine() {
        var window = Self.box()
        window.turn3D = LayerTurn3D(rotationY: 30)
        let turn = Self.turned(window)
        let near = turn.apply(Point3D(CGPoint(x: Self.windowBox.minX, y: 150))).z
        let far = turn.apply(Point3D(CGPoint(x: Self.windowBox.maxX, y: 150))).z
        var last: CGFloat?
        for step in 0...30 {
            let depth = near + (far - near) * Double(step) / 30
            let field = CameraFocus(depth: depth, amount: 4).field(through: turn)
            // Where along the middle row is sharpest.
            var sharpest = Self.windowBox.minX
            var least = Double.infinity
            for x in stride(from: Self.windowBox.minX, through: Self.windowBox.maxX, by: 1) {
                let radius = field.radius(at: CGPoint(x: x, y: 150))
                if radius < least { least = radius; sharpest = x }
            }
            if let last {
                #expect(sharpest >= last, "the line only ever moves one way")
                #expect(sharpest - last <= 8, "no jump: \(last) to \(sharpest)")
            }
            last = sharpest
        }
        #expect(last == Self.windowBox.maxX)
    }

    @Test("No blur at all is a field that blurs nothing anywhere")
    func noAmountNoBlur() {
        var window = Self.box()
        window.turn3D = LayerTurn3D(rotationY: 45)
        let field = CameraFocus(depth: 300, amount: 0).field(through: Self.turned(window))
        #expect(field.radii(over: Self.windowBox) == 0...0)
        #expect(!field.varies(over: Self.windowBox))
    }

    // MARK: The depth a piece is focused at

    static func keepingSpace(_ children: [Layer], name: String = "Pieces") -> Layer {
        var content = GroupContent(children: children)
        content.keeps3D = true
        return Layer(name: name, content: .group(content), frame: .zero)
    }

    @Test("A piece lifted in a group that keeps space is focused at its own depth")
    func liftedPiece() throws {
        var button = Self.box(CGRect(x: 150, y: 120, width: 60, height: 24), name: "Button")
        button.turn3D = LayerTurn3D(depth: 43)
        let document = PhotonzDocument(canvasSize: Self.canvas, layers: [Self.keepingSpace([button])])
        let depth = try #require(document.focusDepth(of: button.id))
        #expect(abs(depth - 43) < 1e-9)
    }

    @Test("A piece in a group grown to three times its size sits three times as deep, and that is the depth focus takes")
    func grownGroupMultipliesDepth() throws {
        // Lifted by a key, the way Compose Shot lifts a piece.
        var button = Self.box(CGRect(x: 150, y: 120, width: 60, height: 24), name: "Button")
        button.motions = [LayerMotion(property: .depth, from: .number(43), to: .number(43),
                                      timing: MotionTiming(startMS: 0, durationMS: 1000),
                                      curve: .linear, repeats: .forever)]
        var group = Self.keepingSpace([button])
        group.motions = [LayerMotion(property: .scale, from: .number(300), to: .number(300),
                                     timing: MotionTiming(startMS: 0, durationMS: 1000),
                                     curve: .linear, repeats: .forever)]
        let document = PhotonzDocument(canvasSize: Self.canvas, layers: [group])
        let shown = document.moved(toMotionTimeMS: 500)
        let depth = try #require(shown.focusDepth(of: button.id))
        #expect(abs(depth - 129) < 1e-6, "43 points lifted, grown three times: \(depth)")
        // ...which is where the renderer's own depth of the piece is.
        let piece = try #require(shown.layer(id: button.id))
        let chain = try #require(shown.spaceChain(of: button.id))
        let middle = CGPoint(x: piece.frame.midX + chain.offset.x, y: piece.frame.midY + chain.offset.y)
        #expect(abs(chain.steps[0].turn.apply(Point3D(middle)).z - depth) < 1e-6)
    }

    @Test("A piece on a turned card is focused at the depth of the card where the piece lands on it")
    func pieceOnATurnedCard() throws {
        let label = Self.box(CGRect(x: 250, y: 140, width: 40, height: 20), name: "Label")
        var card = Layer(name: "Card", content: .group(GroupContent(children: [Self.box(name: "Back"), label])),
                         frame: .zero)
        card.style.cornerRadius = 12 // a card of its own, not a pass-through
        card.turn3D = LayerTurn3D(rotationY: 30)
        let document = PhotonzDocument(canvasSize: Self.canvas, layers: [card])
        #expect(!card.drawsStraightThrough)
        let depth = try #require(document.focusDepth(of: label.id))
        // The card swings about its own middle (x 200); the label's middle,
        // at x 270, is on the side that went back.
        let cardTurn = try #require(card.spaceAffine())
        let expected = cardTurn.apply(Point3D(CGPoint(x: 270, y: 150))).z
        #expect(expected < -1)
        #expect(abs(depth - expected) < 1e-6)
    }

    @Test("A flat layer under a camera that never moved has no focus depth: depth of field does not reach it")
    func flatLayerHasNone() {
        let flat = Self.box()
        var document = PhotonzDocument(canvasSize: Self.canvas, layers: [flat])
        document.camera = SceneCamera(focus: CameraFocus(depth: 50, amount: 4))
        #expect(document.focusDepth(of: flat.id) == nil)
    }
}
