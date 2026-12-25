import CoreGraphics
import Foundation

// fly_camera: a one-take flight through stops, for agents
// (`CameraFlight`, `a-reel-that-flies-one-seamless-path-through-a-3d`).

/// A fly_camera call.
public struct AgentFlightCall: Hashable, Sendable {
    public var stops: [CameraStopAsk]
    public var bank: Double?
    public var creep: Double?
    public var ramp: Double?
    public var arc: Double?
    /// Takes the flight off instead.
    public var stop: Bool

    public init(stops: [CameraStopAsk] = [], bank: Double? = nil, creep: Double? = nil, ramp: Double? = nil,
                arc: Double? = nil, stop: Bool = false) {
        self.stops = stops
        self.bank = bank
        self.creep = creep
        self.ramp = ramp
        self.arc = arc
        self.stop = stop
    }
}

extension PhotonzDocument {
    /// A fly_camera call made on this document, or why not in words.
    public mutating func agentFlyCamera(_ call: AgentFlightCall, sizes: [UUID: Vec3] = [:]) -> Result<Void, AgentToolError> {
        if call.stop {
            guard camera?.flight != nil else { return .failure(AgentToolError("fly_camera: the camera is not flying.")) }
            stopFlying()
            return .success(())
        }
        switch flyCamera(call.stops, bank: call.bank ?? CameraFlight.standardBank,
                         creep: call.creep ?? CameraFlight.standardCreep,
                         ramp: call.ramp ?? CameraFlight.standardRamp, arc: call.arc ?? CameraFlight.standardArc,
                         sizes: sizes) {
        case .failure(let error): return .failure(AgentToolError("fly_camera: \(error.message)"))
        case .success: return .success(())
        }
    }
}

extension AgentDocumentRead {
    /// A flight as read_document and fly_camera give it back.
    public struct FlightRead: Codable, Hashable, Sendable {
        public var stops: [StopRead]
        public var bank: Double
        public var creep: Double
        public var ease: Double
        public var arc: Double
        /// Legs lifted toward the viewer to clear a piece, by leg (1 is from
        /// the first stop to the second), in points; nil where none was.
        public var lifted: [String: Double]?
        /// The largest change in the camera's velocity from one frame to the
        /// next, as a share of its fastest frame: a cut is 1 or more.
        public var roughness: Double
        /// How far the camera travels in all, toward and away from the wall
        /// in all (both in points), and how far it turns in all, in degrees.
        public var travel: Double
        public var depth: Double
        public var turn: Double
    }

    public struct StopRead: Codable, Hashable, Sendable {
        public var seconds: Double
        public var hold: Double?
        public var layer: String?
        public var name: String?
        public var x: Double
        public var y: Double
        public var z: Double
        public var fill: Double
        public var swing: Double?
        public var tip: Double?
        public var roll: Double?
    }

    public static func flight(of document: PhotonzDocument) -> FlightRead? {
        guard let flight = document.camera?.flight else { return nil }
        let lifted = Dictionary(uniqueKeysWithValues: flight.lifts.enumerated().compactMap { index, lift in
            abs(lift) > 0.5 ? ("\(index + 1)", tidy(lift)) : nil
        })
        return FlightRead(
            stops: flight.stops.map { stop in
                StopRead(seconds: seconds(stop.atMS), hold: stop.holdMS > 0 ? seconds(stop.holdMS) : nil,
                         layer: stop.layer?.uuidString, name: stop.name, x: tidy(stop.x), y: tidy(stop.y),
                         z: tidy(stop.z), fill: tidy(stop.fill), swing: stop.swing == 0 ? nil : tidy(stop.swing),
                         tip: stop.tip == 0 ? nil : tidy(stop.tip), roll: stop.roll == 0 ? nil : tidy(stop.roll))
            },
            bank: tidy(flight.bank), creep: tidy(flight.creep), ease: tidy(flight.ramp), arc: tidy(flight.arc),
            lifted: lifted.isEmpty ? nil : lifted,
            roughness: (flight.roughness(camera: document.shownCamera) * 1000).rounded() / 1000,
            travel: flight.travel(camera: document.shownCamera).rounded(),
            depth: flight.depthTravel(camera: document.shownCamera).rounded(),
            turn: flight.turn(camera: document.shownCamera).rounded())
    }
}

extension AgentTools {

    private static let stopProperties: [String: AgentJSON] = [
                        "seconds": ["type": "number", "minimum": 0, "description": "When the camera arrives, on the video's clock."],
                        "hold": ["type": "number", "minimum": 0, "description": "How long it stays, in seconds, creeping slowly in: 0 flies straight through without slowing. 1 to 2 for something to read."],
                        "layer": ["type": "string", "description": "A layer id from read_document: the stop looks at its middle where it stands at seconds, framed to its size."],
                        "layers": ["type": "array", "items": ["type": "string"], "description": "Several layer ids framed together, such as a row of panes."],
                        "x": ["type": "number", "description": "A point instead of a layer: across, in canvas points."],
                        "y": ["type": "number", "description": "A point: down, in canvas points."],
                        "z": ["type": "number", "description": "A point: its depth toward the viewer, as set_layer's depth."],
                        "width": ["type": "number", "exclusiveMinimum": 0, "description": "A point: the width of what is framed there, in points."],
                        "height": ["type": "number", "exclusiveMinimum": 0, "description": "A point: the height of what is framed there, in points."],
                        "fill": ["type": "number", "minimum": .number(0.05), "maximum": 1, "description": "How much of the frame it fills (its width of the frame's width or its height of the frame's height, whichever is more): 0.9 a close-up, 0.6 standard, 0.3 with room round it."],
                        "swing": ["type": "number", "minimum": -80, "maximum": 80, "description": "From which side, in degrees: positive from its right, negative from its left, 0 square on. Changing it from stop to stop is what makes the flight arc round."],
                        "tip": ["type": "number", "minimum": -80, "maximum": 80, "description": "From which height, in degrees: positive from above, negative from below (low and heroic)."],
                        "roll": ["type": "number", "description": "The camera's roll there, in degrees: positive turns the picture clockwise."],
    ]

    private static let stopItem: AgentJSON = [
        "type": "object", "properties": .object(stopProperties),
        "required": ["seconds"], "additionalProperties": false,
    ]

    static let flightTools: [AgentTool] = [
        AgentTool(
            name: "fly_camera",
            description: "One take: the camera flies one smooth path through stops instead of cutting. Each stop looks at a layer or a point from a side and a height, filling a share of the frame, and holds there creeping in. Between stops it arcs, rises, comes down, banks and clears pieces in the way; it eases at stops it holds and flies through others. The lens stays set_camera's. stop: true takes it off. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "stops": ["type": "array", "minItems": 2, "description": "Where it goes, two or more, each with its own moment; the camera arrives at seconds and leaves hold later. Leave time between one stop leaving and the next arriving: that is the flight.",
                          "items": stopItem],
                "bank": ["type": "number", "minimum": 0, "maximum": 30, "description": "The most the camera banks into a turn, in degrees: 6 as standard, 0 stays level."],
                "creep": ["type": "number", "minimum": 0, "maximum": .number(0.3), "description": "How much nearer it creeps over a hold, as a share of the way: 0.05 as standard, 0 holds dead still."],
                "ease": ["type": "number", "minimum": .number(0.1), "maximum": .number(0.5), "description": "How much of each leg is spent speeding up and slowing down, each end it rests at: 0.4 as standard, 0.5 eases all the way, 0.15 a fast cruise that brakes late."],
                "arc": ["type": "number", "minimum": 0, "maximum": 1, "description": "How far it rises away through the middle of a leg, as a share of the distance between the stops: 0.15 as standard, 0 a low skim, 0.4 a big climb that shows the whole set on the way."],
                "stop": ["type": "boolean", "description": "true takes the flight off, leaving the camera's keys as they were."],
            ])),
    ]

    static let flightToolNames: Set<String> = Set(flightTools.map(\.name))

    static func flightRequest(_ name: String, _ args: [String: AgentJSON],
                              document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
        var call = AgentFlightCall(bank: args["bank"]?.doubleValue, creep: args["creep"]?.doubleValue,
                                   ramp: args["ease"]?.doubleValue, arc: args["arc"]?.doubleValue,
                                   stop: args["stop"]?.boolValue ?? false)
        if call.stop { return .success(.flyCamera(document: document, call: call)) }
        guard let list = args["stops"]?.arrayValue, list.count >= 2 else {
            return fail("give stops, two or more, or stop: true to take the flight off.")
        }
        for (index, item) in list.enumerated() {
            let number = index + 1
            guard let stop = item.objectValue else { return fail("stop \(number) is an object.") }
            guard let at = stop["seconds"]?.doubleValue, at.isFinite, at >= 0 else {
                return fail("stop \(number) needs seconds: when the camera arrives.")
            }
            let target: CameraStopAsk.Target
            var ids: [String] = []
            if let one = stop["layer"]?.stringValue { ids.append(one) }
            ids += (stop["layers"]?.arrayValue ?? []).compactMap(\.stringValue)
            if !ids.isEmpty {
                var layers: [UUID] = []
                for id in ids {
                    guard let uuid = UUID(uuidString: id) else { return fail("stop \(number): \(id) is not a layer id from read_document.") }
                    layers.append(uuid)
                }
                target = .layers(layers)
            } else if let x = stop["x"]?.doubleValue, let y = stop["y"]?.doubleValue {
                let width = stop["width"]?.doubleValue ?? 400, height = stop["height"]?.doubleValue ?? 300
                guard width > 0, height > 0 else { return fail("stop \(number): width and height are over 0.") }
                target = .point(x: x, y: y, z: stop["z"]?.doubleValue ?? 0, width: width, height: height)
            } else {
                return fail("stop \(number) needs a layer, layers, or a point (x and y).")
            }
            let hold = stop["hold"]?.doubleValue ?? 0
            guard hold.isFinite, hold >= 0 else { return fail("stop \(number): hold is 0 seconds or more.") }
            call.stops.append(CameraStopAsk(target: target, atMS: ms(at), holdMS: ms(hold),
                                            fill: stop["fill"]?.doubleValue ?? 0.6,
                                            swing: stop["swing"]?.doubleValue ?? 0, tip: stop["tip"]?.doubleValue ?? 0,
                                            roll: stop["roll"]?.doubleValue ?? 0))
        }
        return .success(.flyCamera(document: document, call: call))
    }
}
