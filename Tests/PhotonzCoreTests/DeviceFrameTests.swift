import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A picture or a clip shown inside a device
/// (`device-frames-show-a-recording-inside-a-macbook`): the layer keeps its
/// own content and says which device, which finish and how its picture fits
/// the screen; the model renderer draws the device.
@Suite("Device frames")
struct DeviceFrameTests {

    private func clip(frame: CGRect = CGRect(x: 0, y: 0, width: 1920, height: 1080)) -> Layer {
        Layer(name: "Recording", content: .image(ImageRef(pixelSize: CGSize(width: 1920, height: 1080))), frame: frame)
    }

    private func document(_ layers: [Layer]) -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        for layer in layers { document.addLayer(layer) }
        return document
    }

    @Test("A layer in a device reads back as it was, and a plain one writes no device")
    func roundTrip() throws {
        var layer = clip()
        layer.device = DeviceFrame(kind: .iPhone, finish: .dark, fit: .fit)
        let back = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        #expect(back == layer)
        #expect(back.isSolid)
        let json = try #require(String(data: JSONEncoder().encode(clip()), encoding: .utf8))
        #expect(!json.contains("device"))
        #expect(!clip().isSolid)
    }

    @Test("Only a picture or a clip wears a device, and a layer in one cannot also be extruded")
    func whoWearsOne() {
        #expect(clip().canWearDevice)
        let words = Layer(name: "W", content: .text(TextContent(string: "Hi")), frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        #expect(!words.canWearDevice)
        var extruded = clip()
        extruded.extrusion = Extrusion(depth: 10, bevel: 1, finish: .matte)
        #expect(!extruded.canWearDevice)
        var inDevice = clip()
        inDevice.device = DeviceFrame(kind: .iPad)
        #expect(!inDevice.canExtrude)
        #expect(inDevice.drawnDevice == DeviceFrame(kind: .iPad))
    }

    @Test("Every device's screen has the shape of the real one's pixels, within a percent")
    func screenShapes() {
        let pixels: [DeviceKind: Double] = [.macBookPro: 3024.0 / 1964, .display: 5120.0 / 2880,
                                            .iPhone: 1179.0 / 2556 * (142.8 / 142.8), .iPad: 2420.0 / 1668]
        for kind in DeviceKind.allCases {
            let shape = kind.shape
            let expected = pixels[kind] ?? 1
            // The phone's glass runs past its rounded pixel area; its slab is
            // what the screen is drawn on.
            let tolerance = kind == .iPhone ? 0.04 : 0.01
            #expect(abs(shape.screenAspect / expected - 1) < tolerance, "\(kind.title): \(shape.screenAspect) vs \(expected)")
            // The screen is inside the device, front on.
            let box = CGRect(x: 0, y: 0, width: 1000, height: 1000 / shape.aspect)
            let screen = shape.screenRect(in: box)
            #expect(box.insetBy(dx: -0.5, dy: -0.5).contains(screen), "\(kind.title)")
            #expect(screen.width > box.width * 0.85, "\(kind.title): the screen is most of the device's width")
        }
    }

    @Test("The screen's corners are a rectangle of its own size, the lid leaning back on a MacBook")
    func screenCorners() {
        for kind in DeviceKind.allCases {
            let shape = kind.shape
            let c = shape.screenCorners
            func distance(_ a: Point3D, _ b: Point3D) -> Double {
                ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) + (a.z - b.z) * (a.z - b.z)).squareRoot()
            }
            #expect(abs(distance(c[0], c[1]) - Double(shape.screenSize.width)) < 1e-6)
            #expect(abs(distance(c[1], c[2]) - Double(shape.screenSize.height)) < 1e-6)
            // Top is up (model space counts y up).
            #expect(c[0].y > c[3].y)
            // Every corner lies inside the device's bounds.
            let b = shape.bounds
            for p in c {
                #expect(p.x >= b.low.x - 1e-6 && p.x <= b.high.x + 1e-6)
                #expect(p.y >= b.low.y - 1e-6 && p.y <= b.high.y + 1e-6)
                #expect(p.z >= b.low.z - 1e-6 && p.z <= b.high.z + 1e-6)
            }
        }
        // A MacBook's screen top leans away from the viewer.
        let laptop = DeviceKind.macBookPro.shape.screenCorners
        #expect(laptop[0].z < laptop[3].z)
    }

    @Test("Placing a point turns it the way the model renderer turns a model")
    func placing() {
        let shape = DeviceKind.iPad.shape
        let box = CGRect(x: 100, y: 100, width: 800, height: 800 / shape.aspect)
        // At rest, the device's bounds fill the box across.
        let left = shape.place(Point3D(x: shape.bounds.low.x, y: shape.middle.y, z: shape.middle.z), in: box, pose: ModelPose())
        #expect(abs(left.x - Double(box.minX)) < 1e-6)
        #expect(abs(left.y - Double(box.midY)) < 1e-6)
        // A positive tip sends the top away (negative z), a positive swing the right side.
        let top = Point3D(x: 0, y: shape.bounds.high.y, z: 0)
        #expect(shape.place(top, in: box, pose: ModelPose(rotationX: 20)).z < 0)
        let right = Point3D(x: shape.bounds.high.x, y: 0, z: 0)
        #expect(shape.place(right, in: box, pose: ModelPose(rotationY: 20)).z < 0)
        // Same corners as a turned block of the same box.
        let corners = Extrusion.corners(box: box, depth: 0, pose: ModelPose(rotationX: 12, rotationY: -22))
        let topLeft = shape.place(Point3D(x: shape.bounds.low.x, y: shape.bounds.high.y, z: shape.middle.z), in: box,
                                  pose: ModelPose(rotationX: 12, rotationY: -22))
        #expect(corners.contains { abs($0.x - topLeft.x) < 1e-6 && abs($0.y - topLeft.y) < 1e-6 && abs($0.z - topLeft.z) < 1e-6 })
    }

    @Test("A picture is never stretched: fill keeps its middle, fit shows it whole with bars")
    func fitting() {
        // A 16:9 recording on a 1.54 screen.
        let fill = ScreenFit.fill.window(pictureAspect: 16.0 / 9, screenAspect: 1.54)
        // The window into the picture has the screen's shape, in the picture's pixels.
        let shown = (16.0 / 9 * fill.scale.x) / (1 * fill.scale.y)
        #expect(abs(shown - 1.54) < 1e-9)
        #expect(abs(fill.offset.x + fill.scale.x / 2 - 0.5) < 1e-9, "the middle is kept")
        #expect(fill.offset.y == 0 && fill.scale.y == 1)
        // A landscape recording on an upright phone, shown whole.
        let fit = ScreenFit.fit.window(pictureAspect: 16.0 / 9, screenAspect: 0.474)
        #expect(fit.scale.x == 1 && fit.offset.x == 0)
        #expect(fit.scale.y > 1 && fit.offset.y < 0)
        let barsShape = (16.0 / 9 * fit.scale.x) / fit.scale.y
        #expect(abs(barsShape - 0.474) < 1e-9)
        #expect(abs(fit.offset.y + fit.scale.y / 2 - 0.5) < 1e-9, "the bars are even")
        // Same shape: the whole picture, nothing cut and no bars.
        let same = ScreenFit.fill.window(pictureAspect: 1.5, screenAspect: 1.5)
        #expect(same.scale == CGPoint(x: 1, y: 1) && same.offset == .zero)
    }

    @Test("Automatic fitting fills a near shape and shows a far one whole")
    func automatic() {
        #expect(ScreenFit.automatic(pictureAspect: 16.0 / 9, screenAspect: 1.54) == .fill)
        #expect(ScreenFit.automatic(pictureAspect: 16.0 / 9, screenAspect: 16.0 / 9) == .fill)
        #expect(ScreenFit.automatic(pictureAspect: 16.0 / 9, screenAspect: 0.474) == .fit)
        #expect(ScreenFit.automatic(pictureAspect: 0.46, screenAspect: 0.474) == .fill)
        #expect(DeviceFrame(kind: .iPhone).fit(pictureAspect: 16.0 / 9) == .fit)
        #expect(DeviceFrame(kind: .iPhone, fit: .fill).fit(pictureAspect: 16.0 / 9) == .fill)
    }

    @Test("Putting a clip in a device fits the device where it was, turns it three quarter and lights the scene")
    func puttingIn() throws {
        var doc = document([clip()])
        let id = doc.layers[0].id
        let put = doc.putInDevice(id, DeviceFrame(kind: .macBookPro))
        #expect(put)
        let layer = try #require(doc.layer(id: id))
        let aspect = DeviceKind.macBookPro.shape.aspect
        #expect(abs(Double(layer.frame.width / layer.frame.height) - aspect) < 0.01)
        #expect(layer.frame.width <= 1920 * 0.6 + 1 && layer.frame.height <= 1080 * 0.6 + 1)
        #expect(abs(layer.frame.midX - 960) <= 1 && abs(layer.frame.midY - 540) <= 1)
        #expect(layer.turn3D?.rotationX == DeviceFrame.standardTip)
        #expect(layer.turn3D?.rotationY == DeviceFrame.standardSwing)
        #expect(doc.light != nil)
        // A layer already turned keeps its turn.
        var turned = clip()
        turned.turn3D = LayerTurn3D(rotationX: 0, rotationY: 30)
        var doc2 = document([turned])
        doc2.putInDevice(doc2.layers[0].id, DeviceFrame(kind: .iPad))
        #expect(doc2.layers[0].turn3D?.rotationY == 30)
        #expect(doc2.layers[0].turn3D?.rotationX == 0)
    }

    @Test("Changing the device keeps its middle and its area; taking it out puts the picture where the screen was")
    func changingAndTakingOut() throws {
        var doc = document([clip(frame: CGRect(x: 560, y: 315, width: 800, height: 450))])
        let id = doc.layers[0].id
        doc.putInDevice(id, DeviceFrame(kind: .macBookPro))
        let laptop = try #require(doc.layer(id: id)).frame
        doc.putInDevice(id, DeviceFrame(kind: .iPhone, finish: .dark))
        let phone = try #require(doc.layer(id: id)).frame
        #expect(abs(phone.midX - laptop.midX) <= 1 && abs(phone.midY - laptop.midY) <= 1)
        #expect(abs(Double(phone.width * phone.height) / Double(laptop.width * laptop.height) - 1) < 0.02)
        #expect(abs(Double(phone.width / phone.height) - DeviceKind.iPhone.shape.aspect) < 0.02)
        // The finish alone changes nothing about the box.
        doc.putInDevice(id, DeviceFrame(kind: .iPhone, finish: .light))
        #expect(try #require(doc.layer(id: id)).frame == phone)
        // Out again: the picture's own 16:9, as wide as the screen was, where it was.
        let screen = DeviceKind.iPhone.shape.screenRect(in: phone)
        doc.putInDevice(id, nil)
        let out = try #require(doc.layer(id: id))
        #expect(out.device == nil)
        #expect(out.turn3D?.rotationX ?? 0 == 0 && out.turn3D?.rotationY ?? 0 == 0, "square on again")
        #expect(abs(Double(out.frame.width / out.frame.height) - 16.0 / 9) < 0.01)
        #expect(abs(out.frame.width - screen.width) <= 1)
        #expect(abs(out.frame.midX - screen.midX) <= 1 && abs(out.frame.midY - screen.midY) <= 1)
        // A big laptop changed to a phone stays inside the canvas rather than keep its area.
        var big = document([clip()])
        let bigID = big.layers[0].id
        big.putInDevice(bigID, DeviceFrame(kind: .macBookPro))
        big.putInDevice(bigID, DeviceFrame(kind: .iPhone))
        let tall = try #require(big.layer(id: bigID)).frame
        #expect(tall.height <= 1080 * 0.8 + 1 && tall.width <= 1920 * 0.8 + 1)
        #expect(abs(Double(tall.width / tall.height) - DeviceKind.iPhone.shape.aspect) < 0.02)
        // Words cannot go in a device.
        var words = document([Layer(name: "W", content: .text(TextContent(string: "Hi")), frame: CGRect(x: 0, y: 0, width: 100, height: 40))])
        let wordsPut = words.putInDevice(words.layers[0].id, DeviceFrame(kind: .iPad))
        #expect(!wordsPut)
    }

    @Test("A layer in a device turns inside its picture, as a model does")
    func turnsInside() {
        var layer = clip()
        layer.device = DeviceFrame(kind: .iPad)
        layer.turn3D = LayerTurn3D(rotationX: 10, rotationY: -20, depth: 40)
        let affine = layer.spaceAffine()
        // Only toward or away from the camera: the card is not warped.
        let plain = LayerTurn3D(depth: 40).affine(pivot: layer.spacePivot)
        #expect(affine == plain)
    }

    @Test("set_device puts a clip in a device, changes it, and takes it out, in words an agent can read")
    func agent() throws {
        var doc = document([clip()])
        let id = doc.layers[0].id.uuidString
        guard case .setDevice(_, let call) = try AgentModelTests.request(
            "set_device", #"{"layer": "\#(id)", "device": "iphone", "finish": "dark", "fit": "fill"}"#).get()
        else { Issue.record("not a set_device request"); return }
        #expect(call.device == .iPhone && call.finish == .dark && call.fit == .some(.fill))
        try doc.agentSetDevice(call).get()
        let read = try #require(AgentDocumentRead.device(of: doc.layers[0]))
        #expect(read.device == "iphone" && read.finish == "dark" && read.fit == "fill" && read.auto == nil)
        #expect(read.tip == DeviceFrame.standardTip && read.swing == DeviceFrame.standardSwing)
        // auto goes back to choosing.
        try doc.agentSetDevice(AgentDeviceCall(layer: id, fit: .some(nil))).get()
        #expect(AgentDocumentRead.device(of: doc.layers[0])?.fit == "fit")
        #expect(AgentDocumentRead.device(of: doc.layers[0])?.auto == true)
        // Out.
        try doc.agentSetDevice(AgentDeviceCall(layer: id, remove: true)).get()
        #expect(doc.layers[0].device == nil)
        // Refusals say what to give.
        #expect(try AgentModelTests.refusal("set_device", #"{"layer": "A", "device": "watch"}"#)?.contains("macbook-pro") == true)
        #expect(try AgentModelTests.refusal("set_device", #"{"device": "ipad"}"#)?.contains("layer") == true)
        let words = Layer(name: "W", content: .text(TextContent(string: "Hi")), frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        var wordsDoc = document([words])
        let refused = wordsDoc.agentSetDevice(AgentDeviceCall(layer: words.id.uuidString, device: .iPad))
        if case .failure(let error) = refused { #expect(error.message.contains("picture or a clip")) } else { Issue.record("words accepted") }
    }

    @Test("A device's turn keys like any turn, and Ease out back settles it like a spring")
    func keyedSpring() throws {
        var doc = document([clip()])
        doc.durationMS = 5000
        let id = doc.layers[0].id
        doc.putInDevice(id, DeviceFrame(kind: .macBookPro))
        _ = try doc.agentSetKeys(AgentSetKeys(layer: id.uuidString, property: .rotationY, keys: [
            AgentKey(atMS: 0, value: .number(-30), curve: .easeOutBack), AgentKey(atMS: 3000, value: .number(10)),
        ])).get()
        let swings = stride(from: 0, through: 3000, by: 100).map { ms in
            doc.drawn(atTimeMS: ms).layer(id: id)?.turn3D?.rotationY ?? .nan
        }
        #expect(abs(swings[0] + 30) < 0.01)
        #expect(abs((swings.last ?? 0) - 10) < 0.01)
        // It passes its mark and comes back to rest on it.
        #expect((swings.max() ?? 0) > 10.5, "swings: \(swings)")
        // Still in its device, and still drawn turning inside its picture.
        #expect(doc.drawn(atTimeMS: 1500).layer(id: id)?.drawnDevice != nil)
    }
}
