import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// One take (`a-reel-that-flies-one-seamless-path-through-a-3d`): the camera
/// flies one smooth path through stops instead of cutting between set-ups.
@Suite("Camera flight")
struct CameraFlightTests {

    static let canvas = CGSize(width: 1920, height: 1080)

    /// Twelve seconds with three cards standing at different depths across
    /// the set, and a fourth standing between the first two, nearer.
    static func set() -> (doc: PhotonzDocument, cards: [UUID]) {
        var doc = PhotonzDocument(canvasSize: canvas)
        func card(_ name: String, _ frame: CGRect, depth: Double, turn: Double = 0) -> Layer {
            var layer = Layer(name: name, content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 4,
                                                                                 colorHex: "#3366FF")),
                              frame: frame)
            layer.turn3D = LayerTurn3D(rotationY: turn, depth: depth)
            return layer
        }
        doc.layers = [
            card("Left", CGRect(x: 100, y: 500, width: 300, height: 250), depth: 60),
            card("Middle", CGRect(x: 800, y: 300, width: 300, height: 250), depth: 200, turn: 20),
            card("Right", CGRect(x: 1500, y: 600, width: 300, height: 250), depth: 0),
        ]
        doc.durationMS = 12_000
        return (doc, doc.layers.map(\.id))
    }

    static func asks(_ cards: [UUID]) -> [CameraStopAsk] {
        [
            CameraStopAsk(target: .layers([cards[0]]), atMS: 0, holdMS: 1500, fill: 0.5, swing: -30, tip: 5),
            CameraStopAsk(target: .layers([cards[1]]), atMS: 4000, holdMS: 1500, fill: 0.6, swing: 10, tip: 20),
            CameraStopAsk(target: .layers([cards[2]]), atMS: 9000, holdMS: 3000, fill: 0.4, swing: 35, tip: -5),
        ]
    }

    /// Where a point lands on screen through the camera at `ms`.
    static func seen(_ doc: PhotonzDocument, _ p: Point3D, atMS ms: Int) -> CGPoint? {
        let camera = doc.shownCamera.shown(atMS: ms, cycleMS: doc.documentDurationMS)
        return Projection3D(camera: camera, canvas: doc.canvasSize).project(p)
    }

    @Test("At each stop its target is in the middle of the frame and fills the share asked for")
    func stopsFrameTheirTargets() throws {
        var (doc, cards) = Self.set()
        let flight = try doc.flyCamera(Self.asks(cards)).get()
        #expect(flight.stops.count == 3)
        for stop in flight.stops {
            for ms in [stop.atMS, stop.leaveMS] {
                let middle = try #require(Self.seen(doc, stop.target, atMS: ms))
                #expect(abs(middle.x - 960) < 1 && abs(middle.y - 540) < 1, "\(stop.name ?? "") centred at \(ms)")
            }
            // Its size on screen: the box measured at the target's depth,
            // square on to the camera, so it reads the fill at any angle.
            let camera = doc.shownCamera.shown(atMS: stop.atMS, cycleMS: 12_000)
            let away = try #require(Projection3D(camera: camera, canvas: Self.canvas).distance(to: stop.target))
            let eye = Self.canvas.height / 2 / tan(camera.perspective * .pi / 360)
            let share = max(stop.width / 1920, stop.height / 1080) * eye / away
            #expect(abs(share - stop.fill) < 0.01, "\(stop.name ?? "") fills \(share), asked \(stop.fill)")
        }
    }

    @Test("A stop on a layer reads where the layer stands in the set and how big it is")
    func stopsResolveLayers() throws {
        let (doc, cards) = Self.set()
        let stop = try doc.flightStop(CameraStopAsk(target: .layers([cards[0]]), atMS: 0)).get()
        #expect(abs(stop.x - 250) < 1e-6 && abs(stop.y - 625) < 1e-6 && abs(stop.z - 60) < 1e-6)
        #expect(abs(stop.width - 300) < 1e-6 && abs(stop.height - 250) < 1e-6)
        #expect(stop.layer == cards[0] && stop.name == "Left")
        // A turned card is narrower across and deep.
        let turned = try doc.flightStop(CameraStopAsk(target: .layers([cards[1]]), atMS: 0)).get()
        #expect(turned.width < 300 && abs(turned.z - 200) < 1)
    }

    @Test("Between stops the camera moves on a curve, never a straight dolly")
    func legsAreCurved() throws {
        var (doc, cards) = Self.set()
        let flight = try doc.flyCamera(Self.asks(cards)).get()
        let lens = doc.shownCamera
        for leg in 0..<2 {
            let eyes = flight.legEyes(leg, camera: lens)
            let a = try #require(eyes.first), b = try #require(eyes.last)
            let chord = b - a
            let off = eyes.map { p -> Double in
                let r = p - a
                let along = r.dot(chord) / chord.dot(chord)
                return (r - chord * along).length
            }.max() ?? 0
            #expect(off > chord.length * 0.03, "leg \(leg) bows \(off) off a chord of \(chord.length)")
        }
    }

    @Test("Speed only changes gradually: no step from one frame to the next")
    func smooth() throws {
        var (doc, cards) = Self.set()
        let flight = try doc.flyCamera(Self.asks(cards)).get()
        let rough = flight.roughness(fps: 30, camera: doc.shownCamera)
        #expect(rough < 0.2, "the largest frame to frame change in velocity is \(rough) of the fastest frame")
        #expect(flight.travel(camera: doc.shownCamera) > 500)
        // A cut, for scale: two stops a frame apart.
        let cut = CameraFlight(stops: [
            CameraStop(atMS: 0, holdMS: 1000, x: 0, y: 0, width: 300, height: 300),
            CameraStop(atMS: 1033, holdMS: 1000, x: 1500, y: 0, width: 300, height: 300),
        ], canvas: Self.canvas)
        #expect(cut.roughness() >= 0.9)
    }

    @Test("It says how far the camera moves in depth and how far it turns")
    func depthAndTurn() {
        // Same target, swung a quarter turn and pushed in: about 90 degrees
        // of turn, and the eye comes nearer the wall.
        let swung = CameraFlight(stops: [
            CameraStop(atMS: 0, holdMS: 500, x: 960, y: 540, width: 600, height: 400, fill: 0.4),
            CameraStop(atMS: 3000, holdMS: 500, x: 960, y: 540, width: 600, height: 400, fill: 0.8, swing: 80),
        ], bank: 0, canvas: Self.canvas)
        let turn = swung.turn()
        #expect(turn > 75 && turn < 95, "turned \(turn) degrees")
        #expect(swung.depthTravel() > 200, "moved \(swung.depthTravel()) in depth")
        // Sliding along the wall at one distance: no turn, no depth.
        let slid = CameraFlight(stops: [
            CameraStop(atMS: 0, x: 400, y: 540, width: 600, height: 400),
            CameraStop(atMS: 3000, x: 1500, y: 540, width: 600, height: 400),
        ], bank: 0, arc: 0, canvas: Self.canvas)
        #expect(slid.turn() < 1)
        #expect(slid.depthTravel() < 1)
    }

    @Test("Between the ramps it cruises at an even speed, whatever the curve")
    func evenSpeed() throws {
        var (doc, cards) = Self.set()
        let flight = try doc.flyCamera(Self.asks(cards), bank: 0, ramp: 0.2).get()
        let geometry = CameraFlight.Geometry(camera: doc.shownCamera, flight: flight)
        let leg = flight.leg(0, flight.path(geometry))
        let from = flight.stops[0].leaveMS, to = flight.stops[1].atMS
        let length = Double(to - from)
        var speeds: [Double] = []
        for share in stride(from: 0.3, through: 0.7, by: 0.05) {
            let ms = from + Int(length * share)
            let a = flight.place(leg: 0, atMS: ms, curve: leg), b = flight.place(leg: 0, atMS: ms + 33, curve: leg)
            speeds.append((b.eye - a.eye).length + (b.target - a.target).length)
        }
        let low = try #require(speeds.min()), high = try #require(speeds.max())
        #expect((high - low) / high < 0.05, "cruise speeds \(speeds)")
    }

    @Test("The eased share is still at both ends and climbs without a step")
    func travelledEases() {
        #expect(CameraFlight.travelled(0, ramp: 0.3) == 0)
        #expect(abs(CameraFlight.travelled(1, ramp: 0.3) - 1) < 1e-9)
        #expect(abs(CameraFlight.travelled(0.5, ramp: 0.3) - 0.5) < 1e-9)
        var last = 0.0, lastStep = 0.0, worst = 0.0
        for i in 1...1000 {
            let v = CameraFlight.travelled(Double(i) / 1000, ramp: 0.3)
            let step = v - last
            #expect(step >= 0)
            worst = max(worst, abs(step - lastStep))
            last = v
            lastStep = step
        }
        #expect(worst < 1e-4)
    }

    // MARK: Passing through a stop

    /// A flight past five stops it does not hold at, even time apart.
    static func past(holds: [Int] = [0, 0, 0, 0, 0], ramp: Double = CameraFlight.standardRamp, bank: Double = 0) -> CameraFlight {
        let xs: [Double] = [200, 700, 1200, 1500, 1700], ys: [Double] = [300, 500, 420, 700, 600]
        let swings: [Double] = [-30, -10, 10, 25, 40], fills: [Double] = [0.5, 0.6, 0.5, 0.6, 0.5]
        return CameraFlight(stops: (0..<5).map {
            CameraStop(atMS: $0 * 2000, holdMS: holds[$0], x: xs[$0], y: ys[$0], width: 400, height: 300,
                       fill: fills[$0], swing: swings[$0], tip: 10)
        }, bank: bank, ramp: ramp, canvas: canvas)
    }

    static func eyeSteps(_ flight: CameraFlight) -> [Double] {
        let eyes = flight.eyes()
        return zip(eyes.dropFirst(), eyes).map { ($0 - $1).length }
    }

    @Test("A stop with no hold is flown straight through: the camera never slows to a stop at it")
    func passesThrough() {
        for ramp in [0.15, 0.4, 0.5] {
            let steps = Self.eyeSteps(Self.past(ramp: ramp))
            let mean = steps.reduce(0, +) / Double(steps.count)
            for stop in 1...3 {
                let near = steps[(stop * 60 - 6)...(stop * 60 + 5)].min() ?? 0
                #expect(near > mean * 0.5, "ramp \(ramp): at stop \(stop + 1) it moves \(near) a frame against \(mean) on average")
            }
            // Away from the ends no frame drops a tenth on the one before it.
            let middle = Array(steps[45..<(steps.count - 45)])
            let worst = zip(middle, middle.dropFirst()).map { ($0 - $1) / $0 }.max() ?? 0
            #expect(worst <= 0.1, "ramp \(ramp): drops \(worst) between two frames")
        }
    }

    @Test("It passes each stop exactly, turning no corner there, and still rests at the ends and at a hold")
    func passesWithoutACorner() {
        let flight = Self.past(bank: 6)
        for stop in flight.stops {
            let pose = flight.pose(atMS: stop.atMS, camera: .default)
            #expect((pose.target - stop.target).length < 1e-6)
        }
        #expect(flight.roughness() < 0.15, "velocity changes \(flight.roughness()) of the fastest in one frame")
        let rolls = stride(from: 0, through: 8000, by: 33).map { flight.pose(atMS: $0, camera: .default).roll }
        #expect((zip(rolls.dropFirst(), rolls).map { abs($0 - $1) }.max() ?? 0) < 1)
        let steps = Self.eyeSteps(flight)
        let fastest = steps.max() ?? 0
        #expect(steps[0] < fastest * 0.1 && steps[steps.count - 1] < fastest * 0.1)
        // Held at the third stop, it comes to rest there and passes the second.
        let held = Self.eyeSteps(Self.past(holds: [0, 0, 600, 0, 0]))
        #expect((held[115...121].min() ?? 1) < fastest * 0.1)
        #expect((held[54...65].min() ?? 0) > fastest * 0.25)
    }

    @Test("A hold creeps in on its target, keeping it in the middle")
    func holdsCreep() throws {
        var (doc, cards) = Self.set()
        let flight = try doc.flyCamera(Self.asks(cards)).get()
        let stop = flight.stops[2]
        let lens = doc.shownCamera
        let arrive = flight.pose(atMS: stop.atMS, camera: lens), leave = flight.pose(atMS: stop.leaveMS, camera: lens)
        let near = (leave.eye - stop.target).length, far = (arrive.eye - stop.target).length
        #expect(abs(near / far - (1 - CameraFlight.standardCreep)) < 1e-6)
        // Before the first stop and after the last the camera is at rest there.
        #expect(flight.pose(atMS: stop.leaveMS + 500, camera: lens) == flight.pose(atMS: stop.leaveMS, camera: lens))
        #expect(flight.pose(atMS: -500, camera: lens) == flight.pose(atMS: 0, camera: lens))
    }

    @Test("It banks into a turn and comes level at the stops; bank 0 never rolls")
    func banks() throws {
        var (doc, cards) = Self.set()
        let flight = try doc.flyCamera(Self.asks(cards), bank: 10).get()
        let lens = doc.shownCamera
        let rolls = stride(from: flight.stops[0].leaveMS, through: flight.stops[1].atMS, by: 33).map {
            flight.pose(atMS: $0, camera: lens).roll
        }
        let most = rolls.map(abs).max() ?? 0
        #expect(most > 0.5 && most <= 10.001, "banks \(most) degrees at most")
        #expect(abs(flight.pose(atMS: flight.stops[1].atMS, camera: lens).roll) < 1e-6)
        let steps = zip(rolls.dropFirst(), rolls).map { abs($0 - $1) }.max() ?? 0
        #expect(steps < 1, "roll moves at most \(steps) degrees a frame")
        var level = Self.set().doc
        level.layers = doc.layers
        let flat = try level.flyCamera(Self.asks(cards), bank: 0).get()
        #expect(stride(from: 0, through: 12_000, by: 100).allSatisfy { flat.pose(atMS: $0, camera: lens).roll == 0 })
    }

    @Test("A leg that would pass through a piece is lifted clear of it")
    func clearsPieces() throws {
        var doc = PhotonzDocument(canvasSize: Self.canvas)
        func card(_ name: String, _ frame: CGRect, depth: Double) -> Layer {
            var layer = Layer(name: name, content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 4,
                                                                                 colorHex: "#3366FF")), frame: frame)
            layer.turn3D = LayerTurn3D(depth: depth)
            return layer
        }
        // Two small cards on the wall, and a big pane standing in front of
        // the space between them, which a flight rising from one to the
        // other flies straight through.
        doc.layers = [
            card("A", CGRect(x: 200, y: 500, width: 200, height: 150), depth: 0),
            card("B", CGRect(x: 1500, y: 500, width: 200, height: 150), depth: 0),
            card("Wall", CGRect(x: 450, y: 0, width: 1020, height: 1080), depth: 420),
        ]
        doc.durationMS = 8000
        let ids = doc.layers.map(\.id)
        let asks = [
            CameraStopAsk(target: .layers([ids[0]]), atMS: 0, holdMS: 1000, fill: 0.5, swing: 30),
            CameraStopAsk(target: .layers([ids[1]]), atMS: 5000, holdMS: 1000, fill: 0.5, swing: -30),
        ]
        let quad = try #require(doc.spaceCorners(of: ids[2]))
        // Without lifting, the leg goes through the pane.
        let unlifted = CameraFlight(stops: asks.map { try! doc.flightStop($0).get() }, canvas: Self.canvas)
        let before = unlifted.legEyes(0, camera: doc.shownCamera)
        #expect(zip(before, before.dropFirst()).contains { PhotonzDocument.segment($0, $1, crosses: quad) != nil })
        let flight = try doc.flyCamera(asks).get()
        #expect((flight.lifts.first ?? 0) != 0)
        let after = flight.legEyes(0, camera: doc.shownCamera)
        #expect(!zip(after, after.dropFirst()).contains { PhotonzDocument.segment($0, $1, crosses: quad) != nil })
        #expect(flight.roughness(camera: doc.shownCamera) < 0.25)
    }

    @Test("In a lit room a stop looks where the piece really stands, off the wall")
    func litRoomStands() throws {
        var (doc, cards) = Self.set()
        var light = SceneLight()
        light.real = .spot
        doc.light = light
        let stop = try doc.flightStop(CameraStopAsk(target: .layers([cards[0]]), atMS: 0)).get()
        let standing = LitStage.standingPoints(light: try #require(doc.light), canvas: Self.canvas)
        #expect(standing > 50)
        #expect(abs(stop.z - (60 + standing)) < 1e-6)
        let flight = try doc.flyCamera(Self.asks(cards)).get()
        #expect(flight.lit)
        // The room's camera looks at it: its target lies on the line of sight.
        let camera = doc.shownCamera.shown(atMS: 0, cycleMS: 12_000)
        let room = LitStage.camera(seenAs: camera, canvas: Self.canvas)
        let unit = LitStage.metresPerPoint(Self.canvas)
        let target = Vec3((stop.x - 960) * unit, -(stop.y - 540) * unit,
                          LitStage.standardLift * LitStage.wallHeight + 60 * unit)
        let toTarget = target - room.position
        let forward = room.basis.forward
        let along = toTarget.x * forward.x + toTarget.y * forward.y + toTarget.z * forward.z
        let length = sqrt(toTarget.x * toTarget.x + toTarget.y * toTarget.y + toTarget.z * toTarget.z)
        #expect(along / length > 0.9999, "the room's camera looks at the piece (cos \(along / length))")
    }

    @Test("A flight is kept in the document and read back the same")
    func codable() throws {
        var (doc, cards) = Self.set()
        try doc.flyCamera(Self.asks(cards)).get()
        let data = try JSONEncoder().encode(doc.camera)
        let back = try JSONDecoder().decode(SceneCamera.self, from: data)
        #expect(back == doc.camera)
        #expect(back.flight?.stops.count == 3)
        // A camera saved before flights reads with none.
        let old = try JSONDecoder().decode(SceneCamera.self, from: Data(#"{"perspective":45}"#.utf8))
        #expect(old.flight == nil && old.leavesTheCanvasAlone)
        #expect(back.moves && !back.leavesTheCanvasAlone)
        doc.stopFlying()
        #expect(doc.camera?.flight == nil)
    }

    @Test("A flight wants a clock, two stops, and time to travel between them")
    func refuses() {
        var (doc, cards) = Self.set()
        #expect((try? doc.flyCamera([Self.asks(cards)[0]]).get()) == nil)
        var crowded = Self.asks(cards)
        crowded[1].atMS = 1000 // before stop 1 leaves at 1.5 s
        #expect((try? doc.flyCamera(crowded).get()) == nil)
        var picture = doc
        picture.durationMS = nil
        #expect((try? picture.flyCamera(Self.asks(cards)).get()) == nil || picture.hasKeyClock)
    }
}

/// fly_camera, as an agent reaches it.
@Suite("Camera flight, for agents")
struct CameraFlightAgentTests {

    @Test("fly_camera flies through the layers it names and read_document gives the flight back")
    func flies() throws {
        var (doc, cards) = CameraFlightTests.set()
        let args: [String: AgentJSON] = [
            "stops": .array([
                .object(["seconds": 0, "hold": .number(1.5), "layer": .string(cards[0].uuidString), "fill": .number(0.5), "swing": -30]),
                .object(["seconds": 4, "hold": 1, "layers": .array([.string(cards[1].uuidString), .string(cards[2].uuidString)]), "tip": 20]),
                .object(["seconds": 9, "x": 960, "y": 540, "width": 600, "height": 400, "hold": 3]),
            ]),
            "bank": 8, "arc": .number(0.25),
        ]
        let request = try AgentTools.request(tool: "fly_camera", arguments: .object(args)).get()
        guard case .flyCamera(_, let call) = request else { Issue.record("not a flight: \(request)"); return }
        #expect(call.stops.count == 3 && call.bank == 8 && call.arc == 0.25)
        try doc.agentFlyCamera(call).get()
        let read = try #require(AgentDocumentRead.camera(of: doc, atMS: 0)?.flight)
        #expect(read.stops.count == 3 && read.stops[0].name == "Left" && read.stops[1].name == "2 layers")
        #expect(read.stops[2].name == "a point" && read.stops[2].hold == 3)
        #expect(read.roughness < 0.2)
        #expect(read.turn > 30 && read.depth > 0 && read.travel >= read.depth)
        // The values read back are where the flight has the camera.
        let camera = doc.shownCamera.shown(atMS: 6000, cycleMS: 12_000)
        #expect(doc.cameraValue(.cameraSwing, atDocumentTimeMS: 6000) == camera.swing)
        try doc.agentFlyCamera(AgentFlightCall(stop: true)).get()
        #expect(doc.camera?.flight == nil)
    }

    @Test("fly_camera says what is missing in words")
    func refuses() {
        func words(_ args: [String: AgentJSON]) -> String? {
            if case .failure(let error) = AgentTools.request(tool: "fly_camera", arguments: .object(args)) { return error.message }
            return nil
        }
        #expect(words([:])?.contains("two or more") == true)
        #expect(words(["stops": .array([.object(["seconds": 0, "x": 1, "y": 1]), .object(["x": 1, "y": 1])])])?.contains("seconds") == true)
        #expect(words(["stops": .array([.object(["seconds": 0]), .object(["seconds": 1, "x": 1, "y": 1])])])?.contains("a layer") == true)
    }
}

/// A flight's stops on the timeline's Camera row: a diamond where the camera
/// arrives at each and one where it leaves, dragged and deleted like keys.
@Suite("Camera flight on the Camera row")
struct CameraFlightRowTests {

    static func flown() throws -> PhotonzDocument {
        var (doc, cards) = CameraFlightTests.set()
        try doc.flyCamera(CameraFlightTests.asks(cards)).get()
        return doc
    }

    @Test("Each stop is a diamond where it arrives and one where it leaves, naming it")
    func diamonds() throws {
        let doc = try Self.flown()
        #expect(doc.hasCameraKeys)
        let moments = doc.cameraKeyMoments
        #expect(moments.map(\.ms) == [0, 1500, 4000, 5500, 9000, 12_000])
        #expect(moments[0].reading.contains("Left") && moments[2].reading.contains("Middle"))
        #expect(moments.allSatisfy { $0.properties.contains(.cameraSwing) })
    }

    @Test("Dragging an arrival moves the stop with its hold; it never passes a neighbour")
    func dragArrival() throws {
        var doc = try Self.flown()
        let moved = doc.moveCameraKeys(atMS: 4000, toMS: 3000)
        #expect(moved == 3000)
        let stop = try #require(doc.camera?.flight?.stops[1])
        #expect(stop.atMS == 3000 && stop.holdMS == 1500)
        #expect(doc.cameraKeyMoments.map(\.ms).contains(4500))
        // Not past the stop before it leaves, nor the next arriving.
        let early = doc.moveCameraKeys(atMS: 3000, toMS: 200)
        let landed = try #require(early)
        #expect(landed > 1500)
        let lateMove = doc.moveCameraKeys(atMS: landed, toMS: 8900)
        let late = try #require(lateMove)
        #expect(late + 1500 < 9000)
    }

    @Test("Dragging a departure changes how long it holds")
    func dragDeparture() throws {
        var doc = try Self.flown()
        let moved = doc.moveCameraKeys(atMS: 5500, toMS: 6000)
        #expect(moved == 6000)
        #expect(doc.camera?.flight?.stops[1].holdMS == 2000)
    }

    @Test("Deleting a stop's diamond takes the stop out; a flight left with one stop is gone")
    func delete() throws {
        var doc = try Self.flown()
        let removed = doc.removeCameraKeys(atMS: 4000)
        #expect(removed)
        #expect(doc.camera?.flight?.stops.count == 2)
        let gone = doc.removeCameraKeys(atMS: 0)
        #expect(gone)
        #expect(doc.camera?.flight == nil && !doc.hasCameraKeys)
    }
}

/// The flight drawn over the canvas: the path the camera looks along and its
/// numbered stops, seen through the camera at the playhead.
@Suite("Camera flight drawn on the canvas")
struct CameraFlightPathTests {

    @Test("At a stop the stop's mark sits in the middle of the picture, and the path runs through every stop")
    func marks() throws {
        var (doc, cards) = CameraFlightTests.set()
        try doc.flyCamera(CameraFlightTests.asks(cards)).get()
        let drawn = doc.flightOnCanvas(atMS: 4000)
        #expect(drawn.stops.count == 3)
        let middle = try #require(drawn.stops[1])
        #expect(abs(middle.x - 960) < 1 && abs(middle.y - 540) < 1)
        #expect(drawn.path.compactMap { $0 }.count > 40)
        // Nothing to draw without a flight.
        doc.stopFlying()
        #expect(doc.flightOnCanvas(atMS: 0).stops.isEmpty)
    }
}
