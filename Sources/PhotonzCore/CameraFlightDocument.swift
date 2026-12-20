import CoreGraphics
import Foundation

// A flight made on a document: stops asked for by layer (or by a point),
// resolved to where those layers stand in the set at the moment the camera
// reaches them, and legs lifted clear of whatever stands between
// (`CameraFlight`).

/// One stop as a person or an agent asks for it.
public struct CameraStopAsk: Hashable, Sendable {
    public enum Target: Hashable, Sendable {
        /// The middle of these layers together, framed to their size.
        case layers([UUID])
        /// A point in the set (document points, z toward the viewer as a
        /// layer's depth), framed as a box this size.
        case point(x: Double, y: Double, z: Double, width: Double, height: Double)
    }

    public var target: Target
    public var atMS: Int
    public var holdMS: Int
    public var fill: Double
    public var swing: Double
    public var tip: Double
    public var roll: Double

    public init(target: Target, atMS: Int, holdMS: Int = 0, fill: Double = 0.6,
                swing: Double = 0, tip: Double = 0, roll: Double = 0) {
        self.target = target
        self.atMS = atMS
        self.holdMS = holdMS
        self.fill = fill
        self.swing = swing
        self.tip = tip
        self.roll = roll
    }
}

extension PhotonzDocument {

    /// Where a layer's four corners stand in the set, clockwise from top
    /// left, in document points with z toward the viewer: carried through
    /// every card it is drawn on, as the renderer stands it, but not yet
    /// seen through the camera. Nil for a layer not in this document.
    public func spaceCorners(of id: UUID) -> [Point3D]? {
        guard let layer = layer(id: id) else { return nil }
        let origin = parentOrigin(of: id) ?? .zero
        var points = layer.transformedCorners.map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }
        guard let chain = spaceChain(of: id), let last = chain.steps.indices.last else {
            return points.map { Point3D($0) }
        }
        for index in 0..<last {
            let step = chain.steps[index]
            var carried: [CGPoint] = []
            for point in points {
                let flat = step.flatTurn.map { point.applying($0) } ?? point
                guard let landed = step.projection.project(step.turn.apply(Point3D(flat))) else { return nil }
                carried.append(landed)
            }
            points = carried
        }
        let outer = chain.steps[last]
        return points.map { point in
            let flat = outer.flatTurn.map { point.applying($0) } ?? point
            return outer.turn.apply(Point3D(flat))
        }
    }

    /// Whether this document is drawn as a lit room.
    var isLitRoom: Bool { light?.real != nil }

    /// How far a piece stands in front of where its depth puts it: a lit
    /// room stands every piece off the wall (`LitStage.standingPoints`).
    var flightStanding: Double {
        guard isLitRoom, let light else { return 0 }
        return LitStage.standingPoints(light: light, canvas: canvasSize)
    }

    /// A stop resolved: what it looks at, where that stands at the moment
    /// the camera arrives, and its size.
    /// A 3D model in a lit room is looked at where it really stands there:
    /// its own middle, well off the wall and turned as it is, its size in
    /// `sizes` (`DocumentRenderer.modelSizes`).
    public func flightStop(_ ask: CameraStopAsk, sizes: [UUID: Vec3] = [:]) -> Result<CameraStop, AgentToolError> {
        let standing = flightStanding
        switch ask.target {
        case let .point(x, y, z, width, height):
            guard [x, y, z, width, height].allSatisfy(\.isFinite), width > 0, height > 0 else {
                return .failure(AgentToolError("a point stop needs x, y, z and a width and height over 0."))
            }
            return .success(CameraStop(atMS: ask.atMS, holdMS: ask.holdMS, x: x, y: y, z: z + standing,
                                       width: width, height: height, fill: ask.fill, swing: ask.swing,
                                       tip: ask.tip, roll: ask.roll, name: "a point"))
        case let .layers(ids):
            guard !ids.isEmpty else { return .failure(AgentToolError("a stop needs a layer or a point.")) }
            let posed = drawn(atTimeMS: ask.atMS)
            if ids.count == 1, isLitRoom, sizes[ids[0]] != nil, let layer = layer(id: ids[0]),
               let stop = posed.flightStop(atModel: layer, ask, sizes: sizes) {
                return .success(stop)
            }
            var corners: [Point3D] = []
            for id in ids {
                guard layer(id: id) != nil else {
                    return .failure(AgentToolError("there is no layer \(id.uuidString) in this document."))
                }
                guard let found = posed.spaceCorners(of: id) ?? spaceCorners(of: id) else {
                    return .failure(AgentToolError("layer \(id.uuidString) is not drawn at that moment."))
                }
                corners += found
            }
            let xs = corners.map(\.x), ys = corners.map(\.y), zs = corners.map(\.z)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
                  let minZ = zs.min(), let maxZ = zs.max() else {
                return .failure(AgentToolError("that layer has no size."))
            }
            let name = ids.count == 1 ? layer(id: ids[0])?.name : "\(ids.count) layers"
            return .success(CameraStop(atMS: ask.atMS, holdMS: ask.holdMS, x: (minX + maxX) / 2, y: (minY + maxY) / 2,
                                       z: (minZ + maxZ) / 2 + standing, width: maxX - minX, height: maxY - minY,
                                       fill: ask.fill, swing: ask.swing, tip: ask.tip, roll: ask.roll,
                                       layer: ids.count == 1 ? ids[0] : nil, name: name))
        }
    }

    /// A stop that frames a 3D model by its own box in the room: aimed at its
    /// middle, with the width and height that, at the distance a flight
    /// stands from them, keep its nearest corner inside the share asked for.
    private func flightStop(atModel layer: Layer, _ ask: CameraStopAsk, sizes: [UUID: Vec3]) -> CameraStop? {
        guard let room = StageFloors.litRoom(of: self, sizes: sizes),
              let solid = room.scene.solids.first(where: { $0.name == layer.id.uuidString }),
              canvasSize.width > 0, canvasSize.height > 0 else { return nil }
        let unit = LitStage.metresPerPoint(canvasSize)
        func point(_ p: Vec3) -> Point3D {
            Point3D(x: p.x / unit + Double(canvasSize.width) / 2, y: Double(canvasSize.height) / 2 - p.y / unit,
                    z: p.z / unit)
        }
        var stop = CameraStop(atMS: ask.atMS, holdMS: ask.holdMS, x: 0, y: 0, width: 1, height: 1, fill: ask.fill,
                              swing: ask.swing, tip: ask.tip, roll: ask.roll, layer: layer.id, name: layer.name)
        let middle = point(solid.position), back = stop.back
        let s = stop.swing * .pi / 180
        let across = Point3D(x: cos(s), y: 0, z: -sin(s))
        let up = Point3D(x: across.y * back.z - across.z * back.y, y: across.z * back.x - across.x * back.z,
                         z: across.x * back.y - across.y * back.x)
        // How far the eye stands from something a canvas across at full fill.
        let flight = CameraFlight(stops: [stop], canvas: canvasSize, lit: true)
        let geometry = CameraFlight.Geometry(camera: shownCamera, flight: flight)
        let reach = max(geometry.eye * geometry.scale * geometry.zoom, 1e-6)
        let w = Double(canvasSize.width), h = Double(canvasSize.height)
        var wide = 1.0, tall = 1.0
        for corner in LitStage.corners(of: solid) {
            let p = point(corner) - middle
            let nearer = p.dot(back) * stop.fill / reach
            wide = max(wide, 2 * abs(p.dot(across)) + nearer * w)
            tall = max(tall, 2 * abs(p.dot(up)) + nearer * h)
        }
        (stop.x, stop.y, stop.z, stop.width, stop.height) = (middle.x, middle.y, middle.z, wide, tall)
        return stop
    }

    /// Every piece standing in the set at `ms` as a flat quad, for a flight
    /// to keep clear of: each layer drawn then, but not the ones left flat
    /// on the canvas (a camera in front of the canvas never reaches them).
    func flightObstacles(atMS ms: Int) -> [[Point3D]] {
        let posed = drawn(atTimeMS: ms)
        let standing = flightStanding
        var quads: [[Point3D]] = []
        func walk(_ list: [Layer]) {
            for layer in list where layer.isVisible && layer.isOnScreen(atTimeMS: ms) {
                if let group = layer.group, layer.drawsStraightThrough {
                    walk(group.children)
                    continue
                }
                guard let corners = posed.spaceCorners(of: layer.id), corners.count == 4,
                      corners.contains(where: { abs($0.z) > 0.5 }) else { continue }
                quads.append(corners.map { Point3D(x: $0.x, y: $0.y, z: $0.z + standing) })
            }
        }
        walk(posed.layers)
        return quads
    }

    /// Flies the camera through `asks`, in the order of their moments: the
    /// stops are resolved, every leg is lifted clear of what stands between
    /// its stops, and the flight goes on the camera over any keys on where it
    /// is and which way it looks. One flight per camera: flying again
    /// replaces it.
    @discardableResult
    public mutating func flyCamera(_ asks: [CameraStopAsk], bank: Double = CameraFlight.standardBank,
                                   creep: Double = CameraFlight.standardCreep,
                                   ramp: Double = CameraFlight.standardRamp,
                                   arc: Double = CameraFlight.standardArc,
                                   sizes: [UUID: Vec3] = [:]) -> Result<CameraFlight, AgentToolError> {
        guard hasKeyClock else { return .failure(AgentToolError("a flight needs a clock: fly the camera in a video.")) }
        guard asks.count >= 2 else { return .failure(AgentToolError("a flight needs two stops or more.")) }
        let end = max(documentDurationMS, motionCycleLengthMS)
        let ordered = asks.sorted { $0.atMS < $1.atMS }
        for (index, ask) in ordered.enumerated() {
            guard ask.atMS >= 0, ask.atMS <= end else {
                return .failure(AgentToolError("stop \(index + 1) at \(AgentDocumentRead.seconds(ask.atMS)) s is outside the video."))
            }
            if index > 0 {
                let before = ordered[index - 1]
                guard ask.atMS > before.atMS + before.holdMS else {
                    return .failure(AgentToolError("stop \(index + 1) arrives before stop \(index) has left: leave time to travel between them."))
                }
            }
        }
        var stops: [CameraStop] = []
        for ask in ordered {
            switch flightStop(ask, sizes: sizes) {
            case .failure(let error): return .failure(error)
            case .success(let stop): stops.append(stop)
            }
        }
        var flight = CameraFlight(stops: stops, bank: bank, creep: creep, ramp: ramp, arc: arc,
                                  canvas: canvasSize, lit: isLitRoom)
        flight.lifts = clearingLifts(for: flight)
        var camera = self.camera ?? .default
        camera.flight = flight
        self.camera = camera
        return .success(flight)
    }

    /// Takes the flight off the camera, leaving its keys as they were.
    public mutating func stopFlying() {
        guard var camera, camera.flight != nil else { return }
        camera.flight = nil
        self.camera = camera == .default ? nil : camera
    }

    /// How far each leg of `flight` has to be lifted toward the viewer so its
    /// eye passes through no piece standing between its stops: none where it
    /// passes nothing; else the first that clears of keeping low (its rise
    /// taken back, so it passes under what stands in front) and climbing
    /// over in steps.
    func clearingLifts(for flight: CameraFlight) -> [Double] {
        let legCount = max(0, flight.stops.count - 1)
        var lifts = [Double](repeating: 0, count: legCount)
        let margin = Double(canvasSize.height) * 0.04
        for leg in 0..<legCount {
            let from = flight.stops[leg].leaveMS, to = flight.stops[leg + 1].atMS
            let quads = flightObstacles(atMS: (from + to) / 2)
            guard !quads.isEmpty else { continue }
            let lens = (camera ?? .default).shown(atMS: (from + to) / 2, cycleMS: max(1, documentDurationMS))
            // How deep into a piece the leg goes at `lift`, or nil where it is clear.
            func blocked(_ lift: Double) -> Double? {
                var trial = flight
                trial.lifts = lifts
                trial.lifts[leg] = lift
                let eyes = trial.legEyes(leg, camera: lens)
                var deepest: Double?
                for (a, b) in zip(eyes, eyes.dropFirst()) {
                    for quad in quads {
                        guard let hit = Self.segment(a, b, crosses: quad) else { continue }
                        let top = (quad.map(\.z).max() ?? hit.z) + margin
                        deepest = max(deepest ?? 0, top - hit.z)
                    }
                }
                return deepest
            }
            guard blocked(0) != nil else { continue }
            let span = (flight.stops[leg + 1].target - flight.stops[leg].target).length
            let low = -flight.arc * span
            if low < 0, blocked(low) == nil {
                lifts[leg] = low
                continue
            }
            var lift = 0.0
            for _ in 0..<12 {
                guard let needed = blocked(lift) else { break }
                lift += max(needed * 2, margin)
            }
            lifts[leg] = lift
        }
        return lifts
    }

    /// Where the segment from `a` to `b` passes through the flat quad
    /// `quad`, or nil where it misses it.
    static func segment(_ a: Point3D, _ b: Point3D, crosses quad: [Point3D]) -> Point3D? {
        guard quad.count == 4 else { return nil }
        let e1 = quad[1] - quad[0], e2 = quad[3] - quad[0]
        let n = Point3D(x: e1.y * e2.z - e1.z * e2.y, y: e1.z * e2.x - e1.x * e2.z, z: e1.x * e2.y - e1.y * e2.x)
        let da = (a - quad[0]).dot(n), db = (b - quad[0]).dot(n)
        guard da * db < 0 || (da == 0 && db != 0) else { return nil }
        let t = da / (da - db)
        let hit = a + (b - a) * t
        // Inside: on the same side of every edge as the quad's middle.
        let middle = (quad[0] + quad[1] + quad[2] + quad[3]) * 0.25
        for i in 0..<4 {
            let p = quad[i], q = quad[(i + 1) % 4]
            let edge = q - p
            func side(_ x: Point3D) -> Double {
                let r = x - p
                let c = Point3D(x: edge.y * r.z - edge.z * r.y, y: edge.z * r.x - edge.x * r.z, z: edge.x * r.y - edge.y * r.x)
                return c.dot(n)
            }
            if side(hit) * side(middle) < 0 { return nil }
        }
        return hit
    }
}

extension CameraFlight {
    /// The eye along leg `leg`, sampled evenly in time.
    func legEyes(_ leg: Int, camera: SceneCamera, samples: Int = 120) -> [Point3D] {
        guard leg + 1 < stops.count else { return [] }
        var lens = camera
        lens.flight = nil
        if !(lens.perspective > 1e-3) { lens.perspective = SceneCamera.defaultPerspective }
        let geometry = Geometry(camera: lens, flight: self)
        let from = stops[leg].leaveMS, to = stops[leg + 1].atMS
        let legs = LegBook(self, geometry)
        return (0...samples).map {
            pose(atMS: from + Int((Double(to - from) * Double($0) / Double(samples)).rounded()), legs: legs).eye
        }
    }
}

extension PhotonzDocument {
    /// The flight drawn over the canvas at `ms`: the path the camera looks
    /// along from its first stop to its last, and each stop's mark, seen
    /// through the camera at that moment, in canvas points. A point behind
    /// the camera is nil, so a line is broken there rather than drawn across.
    public func flightOnCanvas(atMS ms: Int, samplesPerLeg: Int = 24) -> (path: [CGPoint?], stops: [CGPoint?]) {
        guard let flight = camera?.flight, let first = flight.stops.first, let last = flight.stops.last else {
            return ([], [])
        }
        let camera = shownCamera.shown(atMS: ms, cycleMS: max(1, documentDurationMS))
        let seen = Projection3D(camera: camera, canvas: canvasSize)
        let lens = shownCamera.shown(atMS: ms, cycleMS: max(1, documentDurationMS))
        let span = max(1, last.leaveMS - first.atMS)
        let count = max(2, samplesPerLeg * flight.stops.count)
        let path = (0...count).map { i -> CGPoint? in
            let at = first.atMS + span * i / count
            return seen.project(flight.pose(atMS: at, camera: lens).target)
        }
        return (path, flight.stops.map { seen.project($0.target) })
    }
}
