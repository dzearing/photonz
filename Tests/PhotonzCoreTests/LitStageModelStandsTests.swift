import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A 3D model on a lit floor is in one world with it
/// (`a-model-stands-on-the-floor-in-one-shared-3d-wor`). The user, of the
/// sports car reel on 2026-12-17: "its wheels are not cemented on the ground.
/// What is going on, is this true 3d or a layer on a layer separately animated
/// in different coordinate systems?" Its tip had been keyed to look from
/// higher, which leaned the car 26 to 8 degrees against a level floor, and
/// the far tyres hung 60 to 216 pixels over it.
@Suite("Lit stage: a model stands on the floor in one shared world")
struct LitStageModelStandsTests {
    static let canvas = CGSize(width: 1920, height: 1080)
    static let seconds = 10
    /// A car-shaped box, in metres, and where its four tyres touch under it.
    static let size = Vec3(4.53, 1.15, 2.14)
    static let tyres = [(1.3, 0.84), (1.3, -0.84), (-1.3, 0.84), (-1.3, -0.84)].map { Vec3($0.0, -size.y / 2, $0.1) }

    static func car(_ frame: CGRect = CGRect(x: 192, y: 216, width: 1536, height: 648), modeled: Bool = false) -> Layer {
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        if modeled { content.modeled = ModeledSolid(body: ModelRef(fileExtension: "pzsolid")) }
        var car = Layer.model(content, poster: ImageRef(pixelSize: CGSize(width: 8, height: 8)), name: "Car", frame: frame)
        car.time = LayerTime(inMS: 0, outMS: seconds * 1000)
        return car
    }

    static func film(_ layers: [Layer]) -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: canvas, layers: layers)
        document.durationMS = seconds * 1000
        var light = SceneLight(haze: 0)
        light.real = .area
        light.floor = SceneFloor(sweep: 0.6)
        document.light = light
        return document
    }

    static func key(_ document: inout PhotonzDocument, _ layer: Layer, _ property: MotionProperty,
                    _ from: Double, _ to: Double) throws {
        _ = try document.agentSetKeys(AgentSetKeys(layer: layer.id.uuidString, property: property, keys: [
            AgentKey(atMS: 0, value: .number(from)), AgentKey(atMS: seconds * 1000, value: .number(to))])).get()
    }

    struct Contact {
        /// The furthest any tyre's contact point lands from the floor under it, in 1080p pixels.
        var pixels = 0.0
        /// The most the car leans against the floor, in degrees.
        var lean = 0.0
        var scales: [Double] = []
        var floors: [Double] = []
    }

    /// Every tyre against the floor at 41 moments of the film.
    static func contact(_ document: PhotonzDocument, _ layer: Layer) throws -> Contact {
        var read = Contact()
        for step in 0...40 {
            let shown = document.drawn(atTimeMS: seconds * 1000 * step / 40)
            let room = try #require(StageFloors.litRoom(of: shown, sizes: [layer.id: size])?.scene)
            let floor = try #require(StageFloors.floorTop(of: room))
            let solid = try #require(room.solids.first { $0.name == layer.id.uuidString })
            guard case let .mesh(_, stood) = solid.shape else { Issue.record("not a solid"); continue }
            let k = stood.x / size.x
            for tyre in tyres {
                let foot = solid.toWorld(tyre * k)
                let at = try #require(room.camera.project(foot, in: canvas))
                let under = try #require(room.camera.project(Vec3(foot.x, floor, foot.z), in: canvas))
                read.pixels = max(read.pixels, Double(hypot(at.x - under.x, at.y - under.y)))
            }
            read.lean = max(read.lean, acos(min(max(solid.rotationRows.1.y, -1), 1)) * 180 / .pi)
            read.scales.append(k)
            read.floors.append(floor)
        }
        return read
    }

    static func spread(_ values: [Double]) -> Double { (values.max() ?? 0) - (values.min() ?? 0) }

    @Test("Turned on the floor it keeps its size, its place and all four tyres down, and the floor holds still")
    func aTurnKeepsItPlanted() throws {
        let car = Self.car()
        var film = Self.film([car])
        try Self.key(&film, car, .rotationY, 52, -72)
        let read = try Self.contact(film, car)
        #expect(read.pixels < 1, "\(read.pixels) px off the floor")
        #expect(read.lean < 0.2)
        #expect(Self.spread(read.scales) < 1e-9, "one size: \(read.scales)")
        #expect(Self.spread(read.floors) < 1e-9, "one floor: \(read.floors)")
    }

    @Test("Through any camera move, orbit, height, dolly, its tyres stay within a pixel of the floor")
    func anyCameraMoveKeepsItPlanted() throws {
        let car = Self.car()
        for turns in [false, true] {
            var film = Self.film([car])
            if turns { try Self.key(&film, car, .rotationY, 52, -72) }
            try film.flyCamera([
                CameraStopAsk(target: .layers([car.id]), atMS: 0, fill: 0.8, swing: -60, tip: 26),
                CameraStopAsk(target: .layers([car.id]), atMS: 5000, fill: 0.4, swing: 10, tip: 50),
                CameraStopAsk(target: .layers([car.id]), atMS: 10_000, fill: 0.9, swing: 70, tip: 4),
            ], sizes: [car.id: Self.size]).get()
            let read = try Self.contact(film, car)
            #expect(read.pixels < 1, "\(read.pixels) px off the floor")
            #expect(read.lean < 0.2)
            #expect(Self.spread(read.floors) < 1e-9)
        }
    }

    @Test("A flight to a model looks at its own middle and keeps the whole of it inside the share asked for")
    func aFlightFramesTheModelWhereItStands() throws {
        let car = Self.car()
        for (swing, tip) in [(0.0, 26.0), (-60, 8), (45, 40)] {
            var film = Self.film([car])
            try film.flyCamera([
                CameraStopAsk(target: .layers([car.id]), atMS: 0, fill: 0.8, swing: swing, tip: tip),
                CameraStopAsk(target: .layers([car.id]), atMS: 9000, fill: 0.8, swing: swing, tip: tip),
            ], sizes: [car.id: Self.size]).get()
            let room = try #require(StageFloors.litRoom(of: film.drawn(atTimeMS: 0), sizes: [car.id: Self.size])?.scene)
            let solid = try #require(room.solids.first { $0.name == car.id.uuidString })
            let middle = try #require(room.camera.project(solid.position, in: Self.canvas))
            #expect(abs(middle.x - 960) < 1 && abs(middle.y - 540) < 1, "middle at \(middle)")
            let points = try LitStage.corners(of: solid).map { try #require(room.camera.project($0, in: Self.canvas)) }
            let wide = points.map { abs($0.x - 960) }.max()! / 960, tall = points.map { abs($0.y - 540) }.max()! / 540
            #expect(abs(max(wide, tall) - 0.8) < 0.02, "fills \(wide) by \(tall) from \(swing), \(tip)")
        }
    }

    @Test("The way the reel did it, its own tip keyed to look from higher, fails the bar and watch_video names it")
    func aTippedModelIsNamed() throws {
        let car = Self.car()
        var film = Self.film([car])
        try Self.key(&film, car, .rotationY, 52, -72)
        try Self.key(&film, car, .rotationX, -26, -8)
        let read = try Self.contact(film, car)
        #expect(read.pixels > 50 && read.lean > 20, "\(read.pixels) px, \(read.lean) degrees")
        let found = StageFloors.offTheFloor(in: film, timesMS: Array(stride(from: 0, to: 10_000, by: 200)),
                                            sizes: [car.id: Self.size])
        #expect(found.count == 1)
        let one = try #require(found.first)
        guard case .leans(let degrees) = one.fault else { Issue.record("\(one)"); return }
        #expect(abs(degrees - 26) < 0.5 && one.fromMS == 0 && one.toMS == 9800)

        var measured = AgentWatchTests.measured(faults: false)
        measured.offTheFloor = found
        let report = VideoWatchReport.make(measured).report
        #expect(report.stageFloors?.first?.floor == 2)
        let said = report.problems.joined(separator: "\n")
        #expect(said.contains("Car leans up to 26.0 degrees against the floor") && said.contains("fly_camera"), "\(said)")
    }

    @Test("A model hanging over the floor is named and set_model floor stands it there; planted or on a plinth it is not")
    func aHangingModelIsNamedAndStood() throws {
        let car = Self.car(CGRect(x: 300, y: 530, width: 700, height: 180))
        let low = StageFloorsTests.pane("Low", frame: CGRect(x: 1400, y: 560, width: 200, height: 166), depth: 0)
        var film = Self.film([car, low])
        let times = [0, 500, 1000, 1500], sizes = [car.id: Self.size]
        let found = StageFloors.offTheFloor(in: film, timesMS: times, sizes: sizes)
        #expect(found.count == 1)
        guard case .hangs? = found.first?.fault else { Issue.record("\(found)"); return }
        var call = AgentModelScreenCall(layer: car.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        call.floor = true
        try film.agentSetModel(call).get()
        #expect(film.layer(id: car.id)?.model?.standsOnFloor == true)
        #expect(StageFloors.offTheFloor(in: film, timesMS: times, sizes: sizes).isEmpty)
        #expect(try Self.contact(film, car).pixels < 1)
        // Turning, it still stands there.
        try Self.key(&film, car, .rotationY, 40, -40)
        #expect(try Self.contact(film, car).pixels < 1)
        // Alone, the floor is at its foot.
        #expect(StageFloors.offTheFloor(in: Self.film([car]), timesMS: times, sizes: sizes).isEmpty)
    }

    @Test("A solid modelled here rests on a floor just under it without being told, still or turning")
    func aModelledSolidRests() throws {
        let car = Self.car(CGRect(x: 300, y: 480, width: 700, height: 180), modeled: true)
        let low = StageFloorsTests.pane("Low", frame: CGRect(x: 1400, y: 560, width: 200, height: 166), depth: 0)
        var film = Self.film([car, low])
        #expect(try Self.contact(film, car).pixels < 1)
        try Self.key(&film, car, .rotationY, 40, -40)
        #expect(try Self.contact(film, car).pixels < 1)
    }

    @Test("set_model floor is read from a call, kept in the document and read back; an older model has none")
    func floorReadsAndWrites() throws {
        let car = Self.car()
        guard case let .success(.setModel(_, call)) = AgentTools.modelRequest(
            "set_model", ["layer": .string(car.id.uuidString), "floor": .bool(true)], document: nil)
        else { Issue.record("refused"); return }
        #expect(call.floor == true && !call.touchesScreen)
        var film = Self.film([car])
        try film.agentSetModel(call).get()
        let again = try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(film))
        #expect(again.layer(id: car.id)?.model?.standsOnFloor == true)
        #expect(AgentDocumentRead.model(of: try #require(again.layer(id: car.id)))?.floor == true)
        #expect(AgentDocumentRead.model(of: car)?.floor == nil)
    }
}
