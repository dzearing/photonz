import Foundation

// set_daylight: an agent puts a modelled solid under the real sun and sky, by
// place, date and time (`Daylight`), stands the camera in it
// (`ModelContent.placeCamera`) and says how that camera exposes (`LitPhoto`).

/// The camera a place is photographed from, as an agent says it.
public struct AgentPlaceView: Hashable, Sendable {
    public var eye: Vec3?
    public var target: Vec3?
    public var fieldOfView: Double?

    public init(eye: Vec3? = nil, target: Vec3? = nil, fieldOfView: Double? = nil) {
        self.eye = eye
        self.target = target
        self.fieldOfView = fieldOfView
    }
}

/// A set_daylight call.
public struct AgentDaylightCall: Hashable, Sendable {
    public enum Time: Hashable, Sendable {
        case hour(Double)
        case moment(Daylight.Moment)
    }

    public struct Day: Hashable, Sendable {
        /// Nil keeps the year there.
        public var year: Int?
        public var month: Int
        public var day: Int
    }

    public var on: Bool?
    public var place: DaylightPlace?
    public var date: Day?
    public var time: Time?
    public var weather: Daylight.Weather?
    public var north: Double?
    /// Key the time and the stops at this moment.
    public var atMS: Int?
    public var ease: KeyEase?
    /// Its exposure by hand, or nil inside for the camera to meter.
    public var ev: Double??
    public var stops: Double?
    public var white: Double??
    public var look: LitPhoto.Look?
    public var view: AgentPlaceView?
    /// The model the view is of; the only one when left out.
    public var layer: String?

    public init() {}
}

extension PhotonzDocument {
    /// A set_daylight call made on this document, or why not in words.
    /// `size` is a place's own bounds in metres, for a view said in part.
    public mutating func agentSetDaylight(_ call: AgentDaylightCall,
                                          bounds: (UUID) -> (Vec3, Vec3)? = { _ in nil }) -> Result<Void, AgentToolError> {
        func fail(_ words: String) -> Result<Void, AgentToolError> { .failure(AgentToolError("set_daylight: \(words)")) }
        var doc = self
        if call.on == false {
            doc.setDaylight(on: false)
            self = doc
            return .success(())
        }
        guard !doc.placeLayers.isEmpty else {
            return fail("the sun and sky light a solid modelled with model_solid, and this document has none.")
        }
        doc.setDaylight(on: true)
        doc.setDaylight { day in
            if let place = call.place { day.place = place }
            if let date = call.date {
                day.year = date.year ?? day.year
                day.month = date.month
                day.day = date.day
            }
            if let weather = call.weather { day.weather = weather }
            if let north = call.north { day.north = north }
        }
        if let at = call.atMS {
            guard doc.hasKeyClock else {
                return fail("this picture has no clock to key on; leave seconds out to set the time itself.")
            }
            guard at <= max(doc.documentDurationMS, doc.motionCycleLengthMS) else {
                return fail("\(AgentDocumentRead.seconds(at)) s is past the end.")
            }
            guard call.time != nil || call.stops != nil else { return fail("say time or stops to key at seconds.") }
        }
        func set(_ property: MotionProperty, _ value: Double) -> String? {
            if let at = call.atMS {
                doc.keyLightValue(property, value, atDocumentTimeMS: at, ease: call.ease)
            } else {
                guard doc.lightKeyCount(property) == 0 else {
                    return "\(property == .lightHour ? "the time" : "stops") is keyed; give seconds to set it at a moment."
                }
                doc.setLightValue(property, value, atDocumentTimeMS: 0)
            }
            return nil
        }
        if let time = call.time {
            let hour: Double
            switch time {
            case .hour(let h): hour = h
            case .moment(let moment):
                guard let day = doc.light?.daylight, let found = day.time(of: moment) else {
                    return fail("the sun never makes a \(moment.title.lowercased()) there that day.")
                }
                hour = found
            }
            if let words = set(.lightHour, hour) { return fail(words) }
        }
        if let stops = call.stops, let words = set(.lightExposure, stops) { return fail(words) }
        doc.setPhoto { photo in
            if let ev = call.ev { photo.ev = ev }
            if let white = call.white { photo.kelvin = white }
            if let look = call.look { photo.look = look }
        }
        if let view = call.view {
            let places = doc.placeLayers
            let picked: Layer?
            if let said = call.layer {
                picked = UUID(uuidString: said).flatMap { id in places.first { $0.id == id } }
                guard picked != nil else { return fail("no modelled solid \(said); read_document lists them.") }
            } else {
                guard places.count == 1 else { return fail("there are \(places.count) modelled solids; say layer, the one the view is of.") }
                picked = places.first
            }
            guard let layer = picked, let model = layer.model else { return fail("no modelled solid to stand in.") }
            let (lo, hi) = bounds(layer.id) ?? (Vec3(-1, 0, -1), Vec3(1, 2, 1))
            var camera = model.placeCamera ?? .place(lo, hi)
            let eye = view.eye ?? camera.eye, target = view.target ?? camera.target
            guard camera.look(from: eye, at: target) else { return fail("the view's eye and target are the same point.") }
            if let angle = view.fieldOfView { camera.fieldOfView = min(max(angle, 5), 120) }
            camera.parallel = false
            doc.updateLayer(id: layer.id) { $0.model?.placeCamera = camera }
        }
        self = doc
        return .success(())
    }
}

extension ModelerCamera {
    /// Stood at `eye` looking at `target`; false where they are one point.
    public mutating func look(from eye: Vec3, at target: Vec3) -> Bool {
        let d = eye - target, far = d.length
        guard far > 1e-4, far.isFinite else { return false }
        self.target = target
        distance = far
        pitch = asin(min(max(d.y / far, -1), 1))
        if abs(d.x) + abs(d.z) > 1e-9 { yaw = atan2(d.x, d.z) }
        return true
    }
}

extension AgentDocumentRead {
    /// The sun and sky, in set_daylight's words.
    public struct DaylightRead: Codable, Hashable, Sendable {
        public var place: String
        public var latitude: Double
        public var longitude: Double
        public var date: String
        public var time: String
        public var weather: String
        public var north: Double
        /// Degrees: the sun's compass direction and its height over the horizon.
        public var sunDirection: Double
        public var sunHeight: Double
        /// That day's own times, by the clock there.
        public var moments: [String: String]
        /// The camera's exposure: what was set, or auto.
        public var ev: String
        public var stops: Double
        public var white: String
        public var look: String
        /// The time and stops keyed, on the video's clock.
        public var keyed: [CameraKeyed]?
    }

    public static func daylight(of document: PhotonzDocument, atMS ms: Int = 0) -> DaylightRead? {
        guard let light = document.light, let day = document.daylight(atDocumentTimeMS: ms) else { return nil }
        let photo = light.photo ?? .standard, sun = day.sun
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        var moments: [String: String] = [:]
        for moment in Daylight.Moment.allCases {
            if let hour = day.time(of: moment) { moments[moment.rawValue] = Daylight.words(hour: hour) }
        }
        let keyed = AgentDocumentRead.light(of: document, atMS: ms)?.keyed?.filter { ["time", "stops"].contains($0.value) }
        return DaylightRead(place: day.place.name, latitude: day.place.latitude, longitude: day.place.longitude,
                            date: "\(day.year)-\(two(day.month))-\(two(day.day))", time: day.timeWords,
                            weather: day.weather.rawValue, north: tidy(day.north), sunDirection: tidy(sun.azimuth),
                            sunHeight: tidy(sun.altitude), moments: moments,
                            ev: photo.ev.map { "\(tidy($0))" } ?? "auto",
                            stops: tidy(document.lightValue(.lightExposure, atDocumentTimeMS: ms) ?? photo.stops),
                            white: photo.kelvin.map { "\(Int($0)) K" } ?? "auto", look: photo.look.rawValue,
                            keyed: keyed?.isEmpty == false ? keyed : nil)
    }
}

extension AgentTools {
    private static let point: AgentJSON = ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3]

    static let daylightTool = AgentTool(
        name: "set_daylight",
        description: "Light a modelled solid by the true sun, sky and moon of a place, date and time, through its windows, with its lamps (model_solid lamp). The layer becomes a photograph taken from view by a camera that meters itself. With seconds the time is keyed and a day passes. read_document gives it back under daylight. One undo step. How: recipes/modeling-light.md.",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents. Left out: the one you last made or opened, else the one in front."],
            "on": ["type": "boolean", "description": "False takes the sun and sky away and puts the model back as it was."],
            "place": ["type": "string", "description": "A city (Oslo, San Francisco), or \"latitude, longitude\"."],
            "date": ["type": "string", "description": "2026-06-21, or 06-21."],
            "time": ["type": ["string", "number"], "description": "By the clock there: 18:30, 6:30 pm, or that day's own sunrise, noon, goldenHour, sunset, blueHour or night."],
            "weather": ["type": "string", "enum": .array(Daylight.Weather.allCases.map { .string($0.rawValue) }), "description": "The sky: clear as it comes."],
            "north": ["type": "number", "description": "Where north lies on the model, degrees clockwise from its back (-z) seen from above. Turn it to choose which windows the sun finds."],
            "seconds": ["type": "number", "minimum": 0, "description": "Key time (and stops) at this moment of the video."],
            "ease": ["type": "string", "enum": ["linear", "easeIn", "easeOut", "easeInAndOut", "hold"], "description": "How the keys at seconds ease; the time runs evenly (linear) as it comes."],
            "view": ["type": "object", "description": "Where the camera stands, metres in the model: eye, target, fieldOfView (top to bottom, degrees; 55 to 65 for a room, 35 to 45 outdoors). Eye height is about 1.5.",
                     "properties": ["eye": point, "target": point, "fieldOfView": ["type": "number", "minimum": 5, "maximum": 120]],
                     "additionalProperties": false],
            "layer": ["type": "string", "description": "The modelled solid view is of, when there are several."],
            "stops": ["type": "number", "minimum": -4, "maximum": 4, "description": "Brighter or darker than the camera chose."],
            "ev": ["type": ["number", "string"], "description": "The exposure held by hand (EV at ISO 100: 15 full sun, 9 a bright room, 5 a lamplit one), or auto."],
            "white": ["type": ["number", "string"], "description": "What the camera takes as white, kelvins, or auto."],
            "look": ["type": "string", "enum": .array(LitPhoto.Look.allCases.map { .string($0.rawValue) }), "description": "filmic (as it comes) or neutral."],
        ]))

    static func daylightRequest(_ args: [String: AgentJSON], document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("set_daylight: \(words)")) }
        var call = AgentDaylightCall()
        call.on = args["on"]?.boolValue
        call.layer = args["layer"]?.stringValue
        if let said = args["place"]?.stringValue {
            guard let place = DaylightPlace(named: said) else {
                return fail("no city called \(said) here; give its \"latitude, longitude\" instead.")
            }
            call.place = place
        }
        if let said = args["date"]?.stringValue {
            let parts = said.split(separator: "-").map { Int($0) }
            guard parts.count == 2 || parts.count == 3, let day = parts.last ?? nil, let month = parts[parts.count - 2],
                  (1...12).contains(month), (1...31).contains(day), parts.count == 2 || parts[0] != nil else {
                return fail("date is 2026-06-21 or 06-21, not \(said).")
            }
            call.date = AgentDaylightCall.Day(year: parts.count == 3 ? parts[0] : nil, month: month, day: day)
        }
        if let raw = args["time"] {
            if let hour = raw.doubleValue {
                guard (0...24).contains(hour) else { return fail("time runs 0 to 24.") }
                call.time = .hour(hour)
            } else if let said = raw.stringValue {
                if let moment = Daylight.Moment(named: said) {
                    call.time = .moment(moment)
                } else if let hour = Daylight.hour(from: said) {
                    call.time = .hour(hour)
                } else {
                    return fail("time is 18:30, 6:30 pm, sunrise, noon, goldenHour, sunset, blueHour or night, not \(said).")
                }
            }
        }
        if let said = args["weather"]?.stringValue {
            guard let weather = Daylight.Weather(rawValue: said.lowercased()) else { return fail("weather is clear, hazy or overcast.") }
            call.weather = weather
        }
        if let north = args["north"]?.doubleValue {
            guard north.isFinite else { return fail("north is degrees.") }
            call.north = north
        }
        call.atMS = args["seconds"]?.doubleValue.map { Int(($0 * 1000).rounded()) }
        if let word = args["ease"]?.stringValue {
            guard let ease = KeyEase(rawValue: word), ease != .bezier else { return fail("ease is linear, easeIn, easeOut, easeInAndOut or hold.") }
            guard call.atMS != nil else { return fail("say seconds: ease shapes the keys at that moment.") }
            call.ease = ease
        }
        if let stops = args["stops"]?.doubleValue {
            guard LitPhoto.stopsRange.contains(stops) else { return fail("stops runs -4 to 4.") }
            call.stops = stops
        }
        /// A number in `range`, or auto.
        func number(_ name: String, _ range: ClosedRange<Double>) -> Result<Double??, AgentToolError> {
            guard let raw = args[name] else { return .success(nil) }
            if raw.stringValue?.lowercased() == "auto" { return .success(.some(nil)) }
            guard let n = raw.doubleValue, range.contains(n) else {
                return .failure(AgentToolError("set_daylight: \(name) is auto or a number from \(Int(range.lowerBound)) to \(Int(range.upperBound))."))
            }
            return .success(.some(n))
        }
        switch number("ev", LitPhoto.evRange) {
        case .success(let v): call.ev = v
        case .failure(let e): return .failure(e)
        }
        switch number("white", LitPhoto.kelvinRange) {
        case .success(let v): call.white = v
        case .failure(let e): return .failure(e)
        }
        if let said = args["look"]?.stringValue {
            guard let look = LitPhoto.Look(rawValue: said.lowercased()) else { return fail("look is filmic or neutral.") }
            call.look = look
        }
        if let said = args["view"] {
            guard let view = said.objectValue else { return fail("view is {\"eye\": [x,y,z], \"target\": [x,y,z], \"fieldOfView\": 60}.") }
            func triple(_ key: String) -> Vec3?? {
                guard let raw = view[key] else { return .some(nil) }
                guard let xs = raw.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
                return .some(Vec3(xs[0], xs[1], xs[2]))
            }
            guard let eye = triple("eye"), let target = triple("target") else { return fail("view's eye and target are [x, y, z] in metres.") }
            call.view = AgentPlaceView(eye: eye, target: target, fieldOfView: view["fieldOfView"]?.doubleValue)
        }
        return .success(.setDaylight(document: document, call: call))
    }
}
