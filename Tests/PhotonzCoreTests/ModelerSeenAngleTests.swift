import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Done leaves a model on the canvas from the side it was being looked at.
@Suite("Done leaves a model as it was seen")
struct ModelerSeenAngleTests {
    static let canvas = CGSize(width: 1200, height: 800)
    static let bounds = (Vec3(-2, 0, -1.5), Vec3(2, 2.5, 1.5))

    /// A document with one modelled solid `bounds` big, front on in `frame`.
    static func document(_ bounds: (Vec3, Vec3) = bounds, frame: CGRect = CGRect(x: 400, y: 150, width: 400, height: 250),
                         reads: Bool = true) -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument(canvasSize: canvas)
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        content.modeled = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension), colorHex: ModeledSolid.defaultColor)
        let layer = Layer.model(content, poster: ImageRef(pixelSize: frame.size), name: "Modelled Solid", frame: frame)
        doc.addLayer(layer)
        if reads { SolidOutlineBook.shared.keep(outline(bounds), for: content.asset.id) }
        return (doc, layer.id)
    }

    static func outline(_ b: (Vec3, Vec3)) -> SolidOutline { SolidOutline(pieces: [.init(points: corners(b))]) }

    static func corners(_ b: (Vec3, Vec3)) -> [Vec3] {
        [b.0.x, b.1.x].flatMap { x in [b.0.y, b.1.y].flatMap { y in [b.0.z, b.1.z].map { Vec3(x, y, $0) } } }
    }

    /// How much two outlines share, scaled to one size and laid middle on
    /// middle: shared over covered by either.
    static func overlap(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        func settled(_ points: [CGPoint]) -> [CGPoint] {
            let hull = SolidPlacement.hull(points)
            var area = 0.0, cx = 0.0, cy = 0.0
            for i in hull.indices {
                let p = hull[i], q = hull[(i + 1) % hull.count], w = Double(p.x * q.y - q.x * p.y)
                area += w / 2; cx += Double(p.x + q.x) * w / 6; cy += Double(p.y + q.y) * w / 6
            }
            let s = 100 / abs(area).squareRoot()
            return hull.map { CGPoint(x: (Double($0.x) - cx / area) * s, y: (Double($0.y) - cy / area) * s) }
        }
        let p = settled(a), q = settled(b)
        func holds(_ hull: [CGPoint], _ x: CGFloat, _ y: CGFloat) -> Bool {
            var sign: CGFloat = 0
            for i in hull.indices {
                let m = hull[i], n = hull[(i + 1) % hull.count]
                let c = (n.x - m.x) * (y - m.y) - (n.y - m.y) * (x - m.x)
                if c * sign < 0 { return false }
                if c != 0 { sign = c }
            }
            return true
        }
        var both = 0, either = 0
        for x in stride(from: CGFloat(-150), through: 150, by: 1) { for y in stride(from: CGFloat(-150), through: 150, by: 1) {
            let i = holds(p, x, y), j = holds(q, x, y)
            if i && j { both += 1 }
            if i || j { either += 1 }
        } }
        return Double(both) / Double(max(either, 1))
    }

    /// The six sides of a box whose corners land at `points` (`corners`'
    /// order), front, back, right, left, top, bottom, each as a share of the outline; a side seen from behind is 0.
    static func sides(_ points: [CGPoint]) -> [Double] {
        func area(_ p: [CGPoint]) -> Double {
            p.indices.reduce(0) { $0 + Double(p[$1].x * p[($1 + 1) % p.count].y - p[($1 + 1) % p.count].x * p[$1].y) / 2 }
        }
        // Corner number: 4 for x high, 2 for y high, 1 for z high. Each side
        // goes round clockwise as it is seen from outside (y runs down).
        let quads = [[1, 3, 7, 5], [4, 6, 2, 0], [5, 7, 6, 4], [0, 2, 3, 1], [3, 2, 6, 7], [0, 1, 5, 4]]
        let whole = abs(area(SolidPlacement.hull(points)))
        return quads.map { max(0, area($0.map { points[$0] })) / whole }
    }

    static func seen(_ camera: ModelerCamera, _ bounds: (Vec3, Vec3) = bounds) -> [CGPoint] {
        corners(bounds).compactMap { camera.project($0, in: CGSize(width: 1015, height: 780)) }
    }

    static func camera(_ yaw: Double, _ pitch: Double, target: Vec3 = Vec3(0, 1.25, 0), distance: Double = 10, parallel: Bool = false) -> ModelerCamera {
        ModelerCamera(target: target, yaw: yaw, pitch: pitch, distance: distance, parallel: parallel)
    }

    @Test("The outline is the one that was looked at, wherever that was from", arguments: [
        camera(0.6, 0.45), camera(-0.8, 0.3), camera(2.5, 0.5), camera(-2.6, -0.4), camera(.pi / 2, 0.4), camera(.pi, 0.2),
        camera(0, 0.6), camera(1.5, 0.05), camera(0.6, 1.5), camera(0.7, -1.2),
        camera(0.6, 0.45, target: Vec3(1.5, 0, 1)), camera(-0.5, 0.35, target: Vec3(-2, 2, 0), distance: 12),
        // The second look's.
        camera(0.152, 0.61), camera(2.496, 0.37),
        camera(0.6, 0.45, distance: 16), camera(0.6, 0.45, parallel: true), camera(0, .pi / 2, parallel: true),
    ])
    func outline(_ camera: ModelerCamera) throws {
        for frame in [CGRect(x: 400, y: 150, width: 400, height: 250), CGRect(x: 420, y: 300, width: 320, height: 200)] {
            var (doc, id) = Self.document(frame: frame)
            let turned = doc.standAsSeen(id, from: camera, bounds: Self.bounds)
            #expect(turned)
            let drawn = try #require(doc.drawnSolidPoints(of: id))
            let share = Self.overlap(Self.seen(camera), drawn)
            #expect(share >= 0.99, "\(share)")
            // Every side as much of the picture as it was.
            for (was, now) in zip(Self.sides(Self.seen(camera)), Self.sides(drawn)) {
                #expect(abs(was - now) < 0.01, "\(was) \(now)")
            }
            // The same corner of the box in the same place, so the same side
            // is toward the person and up is up.
            let from = Self.seen(camera), box = try #require(SolidPlacement.bounds(from)), now = try #require(SolidPlacement.bounds(drawn))
            let near = 0.01
            for (a, b) in zip(from, drawn) {
                #expect(abs((a.x - box.midX) / box.width - (b.x - now.midX) / now.width) < near)
                #expect(abs((a.y - box.midY) / box.height - (b.y - now.midY) / now.height) < near)
            }
            #expect(CGRect(origin: .zero, size: Self.canvas).insetBy(dx: -0.01, dy: -0.01).contains(now))
            #expect(abs(doc.layer(id: id)?.flatTurnDegrees ?? 180) <= 90.01, "never stood on its head to get there")
        }
    }

    @Test("Left front on, as it was, the box is nowhere near what was looked at")
    func before() throws {
        let (doc, id) = Self.document()
        let share = Self.overlap(Self.seen(Self.camera(0.6, 0.45)), try #require(doc.drawnSolidPoints(of: id)))
        #expect(share < 0.9, "\(share)")
    }

    @Test("Seen square on from the front nothing turns")
    func front() throws {
        var (doc, id) = Self.document()
        let was = try #require(doc.layer(id: id))
        doc.standAsSeen(id, from: Self.camera(0, 0, parallel: true), bounds: Self.bounds)
        let layer = try #require(doc.layer(id: id))
        #expect(layer.turn3D == nil && layer.transform.isIdentity && layer.frame == was.frame)
        #expect(try #require(doc.drawnSolidBox(of: id)).insetBy(dx: -0.01, dy: -0.01).contains(was.frame), "flat, it fills its box")
    }

    @Test("An angle Done gave follows the next look; one chosen by hand, or keyed, does not")
    func again() throws {
        var (doc, id) = Self.document()
        doc.standAsSeen(id, from: Self.camera(0.6, 0.45), bounds: Self.bounds)
        let first = doc
        // In again and out without turning it: nothing moves.
        let same = doc.standAsSeen(id, from: Self.camera(0.6, 0.45), bounds: Self.bounds, isNew: false)
        #expect(!same && doc == first)
        // Turned to the back, and put to Parallel.
        for camera in [Self.camera(2.6, 0.3), Self.camera(2.6, 0.3, parallel: true)] {
            let turned = doc.standAsSeen(id, from: camera, bounds: Self.bounds, isNew: false)
            #expect(turned)
            #expect(Self.overlap(Self.seen(camera), try #require(doc.drawnSolidPoints(of: id))) >= 0.99)
        }
        // Slid half off the picture on purpose, it stays there.
        doc.updateLayer(id: id) { $0.frame.origin.x = -200 }
        doc.standAsSeen(id, from: Self.camera(-0.5, 0.3), bounds: Self.bounds, isNew: false)
        #expect(doc.layer(id: id)?.frame.origin.x == -200)
        // By hand, and by a key.
        for change: (inout Layer) -> Void in [
            { $0.turn3D?.rotationY += 10 }, { $0.transform.rotation += 0.2 }, { $0.turn3D = nil },
            { $0.motions = [LayerMotion(property: .rotationY, from: .number(0), to: .number(90), timing: MotionTiming(startMS: 0, durationMS: 900))] },
        ] {
            var chosen = first
            chosen.updateLayer(id: id, change)
            let was = chosen
            let turned = chosen.standAsSeen(id, from: Self.camera(2.6, 0.3), bounds: Self.bounds, isNew: false)
            #expect(!turned && chosen == was)
        }
        // One this look did not begin, and Done never left, was put as it is.
        var (other, placed) = Self.document()
        let untouched = other
        let turned = other.standAsSeen(placed, from: Self.camera(2.6, 0.3), bounds: Self.bounds, isNew: false)
        #expect(!turned && other == untouched)
        #expect(first.layer(id: id)?.model?.seenThrough?.camera == Self.camera(0.6, 0.45), "a copy of it opens there")
    }

    @Test("Slid about the picture or made bigger it shows the same sides")
    func slides() throws {
        var (doc, id) = Self.document()
        doc.standAsSeen(id, from: Self.camera(0.6, 0.45), bounds: Self.bounds)
        let was = Self.sides(try #require(doc.drawnSolidPoints(of: id)))
        for move in [CGRect(x: 0, y: 0, width: 400, height: 250), CGRect(x: 800, y: 550, width: 200, height: 125)] {
            doc.updateLayer(id: id) { $0.frame = move }
            for (a, b) in zip(was, Self.sides(try #require(doc.drawnSolidPoints(of: id)))) { #expect(abs(a - b) < 1e-6) }
        }
        // The document's own camera sliding past still turns it a little.
        doc.camera = SceneCamera(x: 300)
        let passed = Self.sides(try #require(doc.drawnSolidPoints(of: id)))
        #expect(zip(was, passed).contains { abs($0 - $1) > 0.01 })
    }

    @Test("Partly out of sight, it is looked at straight on from the same side")
    func outOfSight() throws {
        for camera in [Self.camera(2.92, 0.53, target: Vec3(-3.6, 0.8, -1.2)), Self.camera(0.6, 0.45, target: Vec3(0, 6, 0))] {
            var (doc, id) = Self.document()
            doc.standAsSeen(id, from: camera, bounds: Self.bounds)
            let lens = try #require(doc.layer(id: id)?.model?.seenThrough)
            #expect(lens.eye.x == 0 && lens.eye.y == 0)
            // The sides that faced the eye are the ones that show.
            let middle = (Self.bounds.0 + Self.bounds.1) * 0.5, away = camera.eye - middle, half = (Self.bounds.1 - Self.bounds.0) * 0.5
            let faces = [away.z > half.z, away.z < -half.z, away.x > half.x, away.x < -half.x, away.y > half.y, away.y < -half.y]
            #expect(Self.sides(try #require(doc.drawnSolidPoints(of: id))).map { $0 > 0.001 } == faces)
        }
    }

    @Test("Left from inside it, or from right up against it, the whole of it is shown from outside")
    func inside() throws {
        for camera in [Self.camera(0.6, 0.2, distance: 0.5), Self.camera(0.6, 0.45, target: Vec3(2, 2.5, 1.5), distance: 0.4)] {
            var (doc, id) = Self.document()
            doc.standAsSeen(id, from: camera, bounds: Self.bounds)
            let points = try #require(doc.drawnSolidPoints(of: id)), box = try #require(SolidPlacement.bounds(points))
            #expect(points.count == 8 && CGRect(origin: .zero, size: Self.canvas).insetBy(dx: -0.01, dy: -0.01).contains(box))
            #expect(Self.sides(points).filter { $0 > 0.05 }.count >= 2, "\(Self.sides(points))")
        }
    }

    @Test("Turned, a model too big for the picture comes in whole", arguments: [true, false])
    func fits(_ reads: Bool) throws {
        let long = (Vec3(-0.5, 0, -4), Vec3(0.5, 1, 4))
        for camera in [Self.camera(.pi / 2, 0.1), Self.camera(0.9, 0.6), Self.camera(0.2, 0.3)] {
            var (doc, id) = Self.document(long, frame: CGRect(x: 350, y: 150, width: 500, height: 500), reads: reads)
            let turned = doc.standAsSeen(id, from: camera, bounds: long)
            #expect(turned)
            if !reads { SolidOutlineBook.shared.keep(Self.outline(long), for: try #require(doc.layer(id: id)?.model?.asset.id)) }
            let box = try #require(doc.drawnSolidBox(of: id))
            #expect(CGRect(origin: .zero, size: Self.canvas).insetBy(dx: -0.01, dy: -0.01).contains(box), "\(box)")
            #expect(max(box.width / 1200, box.height / 800) > 0.5, "not shrunk to nothing: \(box)")
        }
    }

    @Test("An angle somebody chose is kept, and so is one that is keyed")
    func keeps() {
        let iso = Self.camera(0.6, 0.45)
        func stays(_ change: (inout Layer) -> Void) {
            var (doc, id) = Self.document()
            doc.updateLayer(id: id, change)
            let was = doc
            let turned = doc.standAsSeen(id, from: iso, bounds: Self.bounds)
            #expect(!turned)
            #expect(doc == was)
        }
        stays { $0.turn3D = LayerTurn3D(rotationY: 30) }
        stays { $0.turn3D = LayerTurn3D() }
        stays { $0.transform.rotation = 0.3 }
        for turn in [MotionProperty.rotationX, .rotationY, .rotation] {
            stays { $0.motions = [LayerMotion(property: turn, from: .number(0), to: .number(90), timing: MotionTiming(startMS: 0, durationMS: 900))] }
        }
        // A picture taken from a camera of its own.
        var (doc, id) = Self.document()
        doc.setDaylight(on: true)
        let turned = doc.standAsSeen(id, from: iso, bounds: Self.bounds)
        #expect(!turned)
    }

    @Test("A sun and sky's photograph is never tilted, and the angle comes back when the sky goes")
    func sky() throws {
        var (doc, id) = Self.document()
        let turned = doc.standAsSeen(id, from: Self.camera(0.6, 0.45), bounds: Self.bounds)
        #expect(turned)
        let left = try #require(doc.layer(id: id))
        #expect(!left.transform.isIdentity)
        doc.setDaylight(on: true)
        #expect(doc.layer(id: id)?.transform.isIdentity == true)
        #expect(doc.layer(id: id)?.frame == CGRect(origin: .zero, size: Self.canvas), "it opens to the whole picture as it did")
        let box = try #require(doc.drawnSolidBox(of: id))
        #expect(abs(box.width - Self.canvas.width) < 0.01 && abs(box.height - Self.canvas.height) < 0.01, "its box is the photograph's, not the turned model's")
        doc.setDaylight(on: false)
        #expect(doc.layer(id: id) == left)
        #expect(left.chosenFlatTurnDegrees == 0, "it stands upright: nobody turned it")
        // Turned by hand since: theirs.
        doc.updateLayer(id: id) { $0.transform.rotation = 1 }
        #expect(abs((doc.layer(id: id)?.chosenFlatTurnDegrees ?? 0) - 180 / .pi) < 1e-9)
        doc.setDaylight(on: true)
        #expect(doc.layer(id: id)?.transform.rotation == 1)
        #expect(try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(doc)) == doc)
    }

    @Test("On a lit floor it stands upright, turned round to the same side")
    func upright() throws {
        var (doc, id) = Self.document()
        doc.light = SceneLight()
        doc.light?.real = LitLight.Kind.allCases.first
        doc.light?.floor = SceneFloor()
        let turned = doc.standAsSeen(id, from: Self.camera(0.6, 0.45), bounds: Self.bounds)
        #expect(turned)
        let layer = try #require(doc.layer(id: id))
        #expect(layer.turn3D?.rotationX == 0 && layer.transform.isIdentity)
        #expect(abs((layer.turn3D?.rotationY ?? 0) + 34) <= 1)
    }

    @Test("A floor put under it later stands it upright, the same side round")
    func floorLater() throws {
        var (doc, id) = Self.document()
        doc.standAsSeen(id, from: Self.camera(0.6, 0.45), bounds: Self.bounds)
        doc.setLightKind(LitLight.Kind.allCases.first)
        let unfloored = try #require(doc.layer(id: id))
        #expect(unfloored.transform.isIdentity == false, "no floor, no need")
        doc.setFloor(on: true)
        let layer = try #require(doc.layer(id: id))
        #expect(layer.turn3D?.rotationX == 0 && layer.transform.isIdentity)
        #expect(abs((layer.turn3D?.rotationY ?? 0) + 34) < 6, "\(layer.turn3D?.rotationY ?? 0)")
    }

    @Test("Undo takes back what it did, and the model keeps the side it was seen from")
    func undo() throws {
        let (doc, id) = Self.document()
        var history = History(document: doc)
        history.perform { $0.updateLayer(id: id) { $0.name = "Pushed" } }
        history.applyOutsideHistory { $0.standAsSeen(id, from: Self.camera(0.6, 0.45), bounds: Self.bounds) }
        let turn = try #require(history.current.layer(id: id)?.turn3D)
        history.undo()
        #expect(!history.canUndo, "one step, the push")
        #expect(history.current.layer(id: id)?.name == "Modelled Solid" && history.current.layer(id: id)?.turn3D == turn)
        history.redo()
        #expect(history.current.layer(id: id)?.name == "Pushed" && history.current.layer(id: id)?.turn3D == turn)
    }

    @Test("Four up it is the perspective viewport, alone the one that is up")
    func viewports() {
        let cameras = [Self.camera(0, 1.5, parallel: true), Self.camera(0, 0, parallel: true), Self.camera(1.5, 0, parallel: true), Self.camera(0.6, 0.45)]
        var view = ModelerViewSettings()
        view.layout = .four
        view.activate(0)
        #expect(view.leavingCamera(cameras) == cameras[3])
        view.layout = .one
        #expect(view.leavingCamera(cameras) == cameras[0])
        view.layout = .four
        // Another viewport turned to perspective, and picked, is the one.
        var other = cameras
        other[1] = Self.camera(-0.7, 0.2)
        view.activate(1)
        #expect(view.leavingCamera(other) == other[1])
        view.activate(0)
        #expect(view.leavingCamera(other) == other[3])
    }

    @Test("A turned model that grows stays where it stands")
    func grows() throws {
        var (doc, id) = Self.document()
        doc.standAsSeen(id, from: Self.camera(0.6, 0.45), bounds: Self.bounds)
        let layer = try #require(doc.layer(id: id))
        let taller = (Self.bounds.0, Vec3(2, 3.5, 1.5))
        var next = doc
        next.updateLayer(id: id) { $0.frame = ModelerPlacement.frame(layer.frame, from: Self.bounds, to: taller, turned: layer) }
        // The foot of the box, where it was drawn before and after.
        func foot(_ d: PhotonzDocument, _ b: (Vec3, Vec3)) throws -> [CGPoint] {
            SolidOutlineBook.shared.keep(Self.outline(b), for: try #require(d.layer(id: id)?.model?.asset.id))
            let points = try #require(d.drawnSolidPoints(of: id))
            return zip(Self.corners(b), points).filter { $0.0.y == 0 }.map(\.1)
        }
        let was = try foot(doc, Self.bounds), now = try foot(next, taller)
        for (a, b) in zip(was, now) { #expect(hypot(a.x - b.x, a.y - b.y) < 14, "\(a) \(b)") }
    }
}
