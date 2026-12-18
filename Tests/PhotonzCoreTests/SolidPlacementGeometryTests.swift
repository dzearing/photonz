import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Where a 3D model is drawn, worked out from its outermost points
/// (`SolidPlacement.swift`): the box its handles sit on, the room its picture
/// needs, and the frame that fills a box dragged out.
@Suite("Where a 3D model is drawn")
struct SolidPlacementGeometryTests {

    /// A document with one model layer whose shape is a box `size` big, its
    /// outline written down as the renderer would.
    static func document(_ size: Vec3 = Vec3(2, 1, 3.6), frame: CGRect = CGRect(x: 520, y: 412, width: 400, height: 200),
                         turn: LayerTurn3D? = nil) -> (PhotonzDocument, UUID) {
        let ref = ModelRef(fileExtension: "usdz")
        SolidOutlineBook.shared.keep(.box(size), for: ref.id)
        var layer = Layer.model(ModelContent(asset: ref, materials: []), poster: ImageRef(pixelSize: frame.size),
                                name: "Block", frame: frame)
        layer.turn3D = turn
        return (PhotonzDocument(canvasSize: CGSize(width: 1440, height: 1024), layers: [layer]), layer.id)
    }

    @Test("At rest the near face stands toward the viewer, so the box is bigger than the frame")
    func atRest() throws {
        let (doc, id) = Self.document()
        let box = try #require(doc.drawnSolidBox(of: id))
        // 400 wide, 720 deep: the near face is 360 in front of the plane, the
        // eye 512 / tan(22.5) = 1236 from it, so it is drawn 1236 / 876 as big.
        let grown = 1236.08 / (1236.08 - 360)
        #expect(abs(Double(box.width) - 400 * grown) < 0.5)
        #expect(abs(Double(box.height) - 200 * grown) < 0.5)
        #expect(abs(box.midX - 720) < 0.01 && abs(box.midY - 512) < 0.01)
    }

    @Test("Nothing is cut at any 15 degrees of tip and swing, from a quarter to four times the size, under any camera")
    func neverClips() throws {
        let outline = SolidOutline.box(Vec3(2, 1, 3.6))
        let canvas = CGSize(width: 1440, height: 1024)
        var turns = 0
        for camera in [SceneCamera(), SceneCamera(perspective: 0), SceneCamera(perspective: 100), SceneCamera(tip: 28, swing: -35)] {
            var doc = PhotonzDocument(canvasSize: canvas, layers: [])
            doc.camera = camera
            for scale in [0.25, 0.5, 1, 2, 4] as [CGFloat] {
                let box = CGRect(x: 900 - 200 * scale, y: 700 - 100 * scale, width: 400 * scale, height: 200 * scale)
                for tip in stride(from: -180.0, to: 180, by: 15) {
                    for swing in stride(from: -180.0, to: 180, by: 15) {
                        let solid = try #require(PosedSolid(outline, box: box, pose: ModelPose(rotationX: tip, rotationY: swing)))
                        let view = ModelView(projection: doc.projection, depth: 0)
                        let drawn = solid.onPlane(view)
                        // Every corner is in front of the eye, and in the picture.
                        #expect(drawn.count == 8)
                        let room = solid.room(past: box, view)
                        let picture = box.insetBy(dx: -room, dy: -room)
                        #expect(drawn.allSatisfy { picture.contains($0) })
                        turns += 1
                    }
                }
            }
        }
        #expect(turns == 4 * 5 * 24 * 24)
    }

    @Test("Sizing from a corner keeps the far corner still and the proportions, at any turn")
    func sizedFromACorner() throws {
        for swing in stride(from: 0.0, to: 180, by: 30) {
            var (doc, id) = Self.document(turn: LayerTurn3D(rotationX: -20, rotationY: swing))
            let start = try #require(doc.drawnSolidBox(of: id))
            for k in [0.25, 0.6, 1.7] as [CGFloat] {
                // Its top left corner dragged, the bottom right held.
                let size = CGSize(width: start.width * k, height: start.height * k)
                let target = CGRect(x: start.maxX - size.width, y: start.maxY - size.height, width: size.width, height: size.height)
                let frame = try #require(doc.solidFrame(of: id, drawnIn: target))
                #expect(abs(frame.width / frame.height - 2) < 1e-6, "its front's own proportions")
                var after = doc
                after.updateLayer(id: id) { $0.frame = frame }
                let box = try #require(after.drawnSolidBox(of: id))
                #expect(abs(box.maxX - target.maxX) < 0.1 && abs(box.maxY - target.maxY) < 0.1, "swing \(swing) by \(k)")
                #expect(min(abs(box.width - target.width), abs(box.height - target.height)) < 0.1, "swing \(swing) by \(k)")
            }
            doc.layers = []
        }
    }

    @Test("A box nobody changed gives back the very same frame")
    func unchanged() throws {
        let (doc, id) = Self.document(turn: LayerTurn3D(rotationY: 33))
        let box = try #require(doc.drawnSolidBox(of: id))
        #expect(doc.solidFrame(of: id, drawnIn: box) == CGRect(x: 520, y: 412, width: 400, height: 200))
    }

    @Test("A turned camera and a group carry the box with the object, and back")
    func insideAGroupUnderACamera() throws {
        var (doc, id) = Self.document(turn: LayerTurn3D(rotationY: 33))
        var layer = try #require(doc.layer(id: id))
        let loose = try #require(doc.drawnSolidBox(of: id))
        layer.frame.origin = CGPoint(x: 20, y: 12)
        doc.layers = [Layer(name: "Group", content: .group(GroupContent(children: [layer])),
                            frame: CGRect(x: 500, y: 400, width: 0, height: 0))]
        let grouped = try #require(doc.drawnSolidBox(of: id))
        #expect(abs(grouped.minX - loose.minX) < 0.01 && abs(grouped.maxY - loose.maxY) < 0.01)
        doc.camera = SceneCamera(x: 50, zoom: 130, tip: 20, swing: -30)
        let seen = try #require(doc.drawnSolidBox(of: id))
        let target = CGRect(x: seen.minX, y: seen.minY, width: seen.width * 0.7, height: seen.height * 0.7)
        let frame = try #require(doc.solidFrame(of: id, drawnIn: target))
        doc.updateLayer(id: id) { $0.frame = frame.offsetBy(dx: -500, dy: -400) }
        let there = try #require(doc.drawnSolidBox(of: id))
        #expect(abs(there.minX - target.minX) < 0.1 && abs(there.minY - target.minY) < 0.1)
    }

    @Test("A model nobody has read is its frame, as it always was")
    func unread() {
        let layer = Layer.model(ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: []),
                                poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)), name: "M",
                                frame: CGRect(x: 10, y: 10, width: 100, height: 50))
        let doc = PhotonzDocument(canvasSize: CGSize(width: 400, height: 300), layers: [layer])
        #expect(doc.drawnSolidBox(of: layer.id) == nil)
        #expect(doc.canvasContentBounds(of: layer.id) == layer.frame)
        #expect(doc.hitTest(CGPoint(x: 50, y: 30))?.id == layer.id)
        #expect(layer.modelRoom == 50)
    }

    @Test("A keyed part carries its own points, and one faded out is not there")
    func keyedParts() throws {
        let part = UUID()
        let outline = SolidOutline(pieces: [
            SolidOutline.Piece(points: [Vec3(-1, -1, 0), Vec3(1, 1, 0)]),
            SolidOutline.Piece(part: part, points: [Vec3(-1, 1, 0), Vec3(1, 1.5, 0)]),
        ])
        #expect(outline.extent == Vec3(2, 2.5, 0))
        var lifted = ModelerPartPose.identity
        lifted.t = Vec3(0, 3, 0)
        #expect(outline.points(posed: [part: lifted]).map(\.y).max() == 4.5)
        lifted.opacity = 0
        #expect(outline.points(posed: [part: lifted]).map(\.y).max() == 1)
    }

    @Test("A press lands on the drawn object, a band takes it in by its drawn box, and others line up with that box")
    func pickedWhereItIsDrawn() throws {
        let (doc, id) = Self.document(turn: LayerTurn3D(rotationY: 90))
        let box = try #require(doc.drawnSolidBox(of: id))
        #expect(box.width > 700)
        #expect(doc.hitTest(CGPoint(x: box.minX + 5, y: 512))?.id == id)
        #expect(doc.hitTest(CGPoint(x: box.minX - 10, y: 512)) == nil)
        #expect(doc.layerIDs(fullyInside: CGRect(x: 500, y: 400, width: 440, height: 230)).isEmpty,
                "a band round its frame alone does not take the whole object in")
        #expect(doc.layerIDs(fullyInside: box.insetBy(dx: -2, dy: -2)) == [id])
        #expect(doc.snapPeers(excluding: UUID()).contains(box))
        #expect(doc.canvasContentBounds(of: id) == box)
    }

    @Test("A solid offers no skew or distort")
    func noReshape() throws {
        let (doc, id) = Self.document()
        #expect(try !#require(doc.layer(id: id)).canBeReshaped)
        var words = Layer(name: "Words", content: .text(TextContent(string: "Hi")), frame: CGRect(x: 0, y: 0, width: 80, height: 40))
        #expect(words.canBeReshaped)
        words.extrusion = Extrusion(depth: 20, bevel: 0, finish: .matte)
        #expect(!words.canBeReshaped)
    }

    // MARK: Among other layers

    @Test("Moved to a spot, carried with others or aligned, a model lands by the box you see")
    func landsBySight() throws {
        var (doc, id) = Self.document(turn: LayerTurn3D(rotationX: -25, rotationY: 40))
        doc.moveLayer(id: id, toCanvasOrigin: CGPoint(x: 60, y: 90))
        let box = try #require(doc.drawnSolidBox(of: id))
        #expect(abs(box.minX - 60) < 0.1 && abs(box.minY - 90) < 0.1, "\(box)")
        // Put where it already is, it does not creep.
        let frame = doc.layer(id: id)?.frame
        doc.moveLayer(id: id, toCanvasOrigin: box.origin)
        #expect(doc.layer(id: id)?.frame == frame)
    }

    /// A turned model changes size as it crosses the picture, so an edge worked
    /// out from where it was is not where it lands.
    @Test("Lined up right, centred, or spaced out, a model's drawn edge is the one that lands",
          arguments: [LayerAlignment.right, .horizontalCenter, .bottom, .verticalCenter])
    func linesUpBySight(_ edge: LayerAlignment) throws {
        var (doc, id) = Self.document(turn: LayerTurn3D(rotationX: -25, rotationY: 40))
        let other = Layer(name: "Far", content: .image(ImageRef(pixelSize: CGSize(width: 100, height: 60))),
                          frame: CGRect(x: 1300, y: 900, width: 100, height: 60))
        doc.layers.append(other)
        doc.moveLayer(id: id, toCanvasOrigin: CGPoint(x: 40, y: 30))
        let all = try #require(doc.drawnSolidBox(of: id)).union(other.frame)
        doc.lineUp([id, other.id], to: edge)
        let box = try #require(doc.drawnSolidBox(of: id)), far = try #require(doc.layer(id: other.id)).frame
        for b in [box, far] {
            switch edge {
            case .right: #expect(abs(b.maxX - all.maxX) < 0.1, "\(b)")
            case .bottom: #expect(abs(b.maxY - all.maxY) < 0.1, "\(b)")
            case .horizontalCenter: #expect(abs(b.midX - all.midX) < 0.1, "\(b)")
            default: #expect(abs(b.midY - all.midY) < 0.1, "\(b)")
            }
        }
    }

    @Test("Center on the Artboard puts the middle of the drawn box in the middle")
    func centresBySight() throws {
        var (doc, id) = Self.document(turn: LayerTurn3D(rotationX: -25, rotationY: 40))
        doc.moveLayer(id: id, toCanvasOrigin: CGPoint(x: 40, y: 30))
        let centred = doc.centerOnArtboard(ids: [id])
        #expect(centred)
        let box = try #require(doc.drawnSolidBox(of: id))
        #expect(abs(box.midX - 720) < 0.1 && abs(box.midY - 512) < 0.1, "\(box)")
        #expect(!doc.canCenterOnArtboard(ids: [id]))
    }

    @Test("A model offers no corner radius: there is no flat box to round")
    func noCorners() throws {
        let (doc, id) = Self.document()
        #expect(try #require(doc.layer(id: id)).hasCorners == false)
    }

    // MARK: One press

    @Test("Sit on Floor with no floor puts the lowest thing you see on the bottom of the picture")
    func sitsOnTheBottom() throws {
        var (doc, id) = Self.document(turn: LayerTurn3D(rotationX: -25, rotationY: 40))
        let before = try #require(doc.drawnSolidBox(of: id))
        let frame = try #require(doc.frameOnTheBottom(of: id))
        doc.updateLayer(id: id) { $0.frame = frame }
        let box = try #require(doc.drawnSolidBox(of: id))
        #expect(abs(box.maxY - 1024) < 0.1)
        #expect(abs(box.midX - before.midX) < 0.1)
        #expect(!doc.hasLitFloor && !doc.sitsOnLitFloor(id))
    }

    @Test("Frame to Fit centres it, as big as goes, at any turn", arguments: [
        LayerTurn3D(), LayerTurn3D(rotationX: -25, rotationY: 40), LayerTurn3D(rotationX: 70, rotationY: -120),
    ])
    func framesToFit(_ turn: LayerTurn3D) throws {
        var (doc, id) = Self.document(frame: CGRect(x: 40, y: 700, width: 120, height: 60), turn: turn)
        let frame = try #require(doc.frameToFit(of: id))
        doc.updateLayer(id: id) { $0.frame = frame }
        let box = try #require(doc.drawnSolidBox(of: id))
        #expect(abs(box.midX - 720) < 1 && abs(box.midY - 512) < 1)
        let clear = 1024 * 0.08
        let filled = max(box.width / (1440 - 2 * clear), box.height / (1024 - 2 * clear))
        #expect(filled > 0.99 && filled < 1.01, "\(filled)")
        #expect(CGRect(x: 0, y: 0, width: 1440, height: 1024).contains(box))
    }

    @Test("A drag worked out again and again settles on the box it is really drawn in")
    func settles() throws {
        let (doc, id) = Self.document(turn: LayerTurn3D(rotationX: -25, rotationY: 40))
        let start = try #require(doc.drawnSolidBox(of: id))
        let target = CGRect(x: start.minX, y: start.minY, width: start.width * 1.4, height: start.height * 1.4)
        let box = try #require(doc.settledSolidBox(of: id, drawnIn: target))
        #expect(abs(box.minX - start.minX) < 0.1 && abs(box.minY - start.minY) < 0.1)
        #expect(abs(box.width - target.width) < 0.5)
    }
}
