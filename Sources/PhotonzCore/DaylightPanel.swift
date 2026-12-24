import Foundation

// MARK: - The Sun and Sky section, worked out
//
// What the panel says and draws of a day (`Daylight`): the place a Mac's own
// clock says it is in, the strip of the whole day in its own light, and the
// words of its date. Pure, so it is tested; the app draws it.

extension DaylightPlace {
    /// The city a time zone is named for ("America/Los_Angeles"), else one
    /// that keeps its clocks, else the standard place: where a model stands
    /// until someone says, found with nothing asked and nothing sent.
    public static func home(timeZone: String) -> DaylightPlace {
        let named = timeZone.split(separator: "/").last.map { plain(String($0)) } ?? ""
        if !named.isEmpty, let city = cities.first(where: { plain($0.name) == named }) { return city }
        return cities.first { $0.timeZone == timeZone } ?? .standard
    }
}

extension Daylight {
    /// Mid afternoon today at home, on this Mac's calendar.
    public static func today(_ date: Date, timeZone: TimeZone) -> Daylight {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return Daylight(place: .home(timeZone: timeZone.identifier), year: parts.year ?? 2026, month: parts.month ?? 6,
                        day: parts.day ?? 21).bounded
    }

    /// The day from midnight to midnight in its own light: `count` colours
    /// (sRGB, 0 to 1) spread evenly over it, dark by night, the horizon's own
    /// reds and golds at each end of the day and the sky's blue between.
    /// Brightness is by the eye's own scale, or everything but noon is black.
    public func strip(_ count: Int = 49) -> [Vec3] {
        guard count > 1 else { return [] }
        return (0..<count).map { i in
            var at = self
            at.hour = 24 * Double(i) / Double(count - 1)
            return Self.stripColor(altitude: at.sun.altitude, weather: weather)
        }
    }

    /// The heights of the sun the strip's skies are worked out at, closer
    /// together through a twilight; between them the colours run evenly. Once
    /// for each weather, since a sky takes milliseconds to make.
    private static let stripHeights: [Double] = [-20, -15, -12, -9.5, -7.5, -6, -4.5, -3, -1.5, 0, 1.5, 3, 5, 8, 12, 17, 24, 40, 90]
    private static let stripSkies: [Weather: [Vec3]] = Dictionary(uniqueKeysWithValues: Weather.allCases.map { weather in
        (weather, stripHeights.map { stripSky(altitude: $0, weather: weather) })
    })

    /// The colour a moment of the strip wears, by how high the sun stands.
    static func stripColor(altitude: Double, weather: Weather) -> Vec3 {
        guard let skies = stripSkies[weather], let first = skies.first, let last = skies.last else { return .zero }
        guard altitude > stripHeights[0] else { return first }
        guard let above = stripHeights.firstIndex(where: { $0 >= altitude }), above > 0 else { return last }
        let low = stripHeights[above - 1], high = stripHeights[above]
        return skies[above - 1].mixed(with: skies[above], by: (altitude - low) / (high - low))
    }

    private static func stripSky(altitude: Double, weather: Weather) -> Vec3 {
        let sky = SkyModel(sunAltitude: altitude, weather: weather)
        // Low sun: the horizon under it. High sun: the open sky.
        let up = LitEnvironment.smooth(4, 24, altitude)
        let low = sky.radiance(toward: Vec3(0.35, 0.06, -1)), open = sky.radiance(toward: Vec3(0.6, 0.75, 0.5))
        let seen = low.mixed(with: open, by: up)
        let light = 0.2126 * seen.x + 0.7152 * seen.y + 0.0722 * seen.z
        guard light > 0 else { return Vec3(0.03, 0.04, 0.08) }
        // A thousandth of a candela is night, a thousand is day (radiance 1
        // is a thousand candelas a square metre).
        let level = min(max((log10(light) + 6) / 6.4, 0), 1)
        let value = 0.045 + 0.9 * level * level
        let tint = seen * (1 / light)
        func channel(_ c: Double) -> Double {
            let linear = pow(value, 2.2) * pow(max(c, 0), 1.15)
            return min(max(pow(linear, 1 / 2.2), 0), 1)
        }
        // Moonless night is drawn as night is thought of: a deep blue.
        let night = Vec3(0.045, 0.06, 0.12), day = Vec3(channel(tint.x), channel(tint.y), channel(tint.z))
        return night.mixed(with: day, by: LitEnvironment.smooth(0.12, 0.45, level))
    }

    /// The moment the time stands at, to within two minutes, for the strip's
    /// menu to tick.
    public var moment: Moment? {
        Moment.allCases.first { m in time(of: m).map { abs($0 - hour) < 2.0 / 60 } ?? false }
    }
}

extension LampSpec {
    /// The lamp of `kind` a person puts at a point of the model they clicked:
    /// where it goes and the way it faces, from the surface's outward normal.
    /// A lamp clicked on what it cannot meet stands, hangs or hugs as near as
    /// it can: a pendant from a table's underside, a sconce square to a wall.
    public static func placed(_ kind: LampKind, at point: Vec3, normal: Vec3) -> (lamp: LampSpec, at: Vec3) {
        var lamp = LampSpec(kind: kind)
        if abs(normal.x) + abs(normal.z) > 0.2 {
            let turn = (atan2(normal.x, normal.z) * 180 / .pi / 90).rounded() * 90
            lamp.facing = turn < 0 ? turn + 360 : turn
        }
        switch kind {
        case .strip:
            // Under a shelf it shines down; on top of one, up.
            lamp.up = normal.y > 0.5
            let size = kind.standardSize
            if normal.y < -0.5 { return (lamp, point - Vec3(0, size.y, 0)) }
            guard abs(normal.y) <= 0.5 else { return (lamp, point) }
            let out = Vec3(sin(lamp.facing * .pi / 180), 0, cos(lamp.facing * .pi / 180))
            return (lamp, point + out * (size.z / 2))
        default:
            return (lamp, point)
        }
    }
}

extension ModelerPicker {
    /// The point of the body `ray` meets first and which way its surface
    /// faces there, toward the eye: what a lamp is put on.
    public func landing(along ray: ModelerRay) -> (point: Vec3, normal: Vec3, t: Double)? {
        var best: (t: Double, normal: Vec3)?
        for tri in triangles {
            guard let t = Self.hit(ray, tri.a, tri.b, tri.c), t < (best?.t ?? .infinity) else { continue }
            let n = (tri.b - tri.a).cross(tri.c - tri.a).normalized
            best = (t, n.dot(ray.direction) > 0 ? n * -1 : n)
        }
        return best.map { (ray.point(at: $0.t), $0.normal, $0.t) }
    }
}

// MARK: - A lamp's dimmer, keyed by hand

extension PhotonzDocument {
    private func lamp(_ part: UUID, in id: UUID, atDocumentTimeMS ms: Int) -> (modeled: ModeledSolid, clock: Int, cycle: Int)? {
        guard let layer = layer(id: id), let modeled = layer.model?.modeled, modeled.partTree.node(part) != nil else { return nil }
        let owner = clockOwner(of: layer)
        return (modeled, clipKeyClock(owner, atDocumentMS: ms),
                owner.motionCycleMS(documentCycleMS: hasTime ? max(1, documentDurationMS) : motionCycleLengthMS))
    }

    /// How far up a lamp's dimmer (or a group's of lamps) is at a moment, in
    /// percent, its keys read.
    public func lampLevel(_ part: UUID, in id: UUID, atDocumentTimeMS ms: Int) -> Double? {
        lamp(part, in: id, atDocumentTimeMS: ms).map {
            $0.modeled.partValue(part, .light, atMS: $0.clock, cycleMS: $0.cycle)
        }
    }

    /// What the diamond beside its Light row shows.
    public func lampKeyDiamond(_ part: UUID, in id: UUID, atDocumentTimeMS ms: Int) -> KeyDiamond {
        guard let now = lamp(part, in: id, atDocumentTimeMS: ms), let motion = now.modeled.partMotion(part, .light) else { return .dormant }
        return motion.keyIndex(near: now.clock) == nil ? .betweenKeys : .onKey
    }

    /// A key at `ms` holding `percent`.
    public mutating func keyLamp(_ part: UUID, in id: UUID, to percent: Double, atDocumentTimeMS ms: Int) {
        guard percent.isFinite, lamp(part, in: id, atDocumentTimeMS: ms) != nil else { return }
        startKeyLap()
        guard let clock = lamp(part, in: id, atDocumentTimeMS: ms)?.clock else { return }
        updateLayer(id: id) {
            $0.model?.modeled?.settingPartKey(part, .light, atMS: clock, value: min(max(percent, 0), 100))
        }
    }

    /// The diamond clicked: on a key, that key goes; else a key is put down
    /// holding what the dimmer shows.
    public mutating func toggleLampKey(_ part: UUID, in id: UUID, atDocumentTimeMS ms: Int) {
        guard let now = lamp(part, in: id, atDocumentTimeMS: ms) else { return }
        if lampKeyDiamond(part, in: id, atDocumentTimeMS: ms) == .onKey {
            updateLayer(id: id) { _ = $0.model?.modeled?.removingPartKeys(part, .light, atMS: now.clock) }
        } else if let level = lampLevel(part, in: id, atDocumentTimeMS: ms) {
            keyLamp(part, in: id, to: level, atDocumentTimeMS: ms)
        }
    }
}

// MARK: - The date as a person reads and types it

extension Daylight {
    private static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// Days since 1 January 1970, for stepping the date a day at a time across
    /// months and years. (Howard Hinnant's civil calendar arithmetic.)
    public var dayNumber: Int {
        get { Self.dayNumber(year: year, month: month, day: day) }
        set {
            let z = min(max(newValue, Self.dayNumber(year: 1900, month: 1, day: 1)), Self.dayNumber(year: 2100, month: 12, day: 31))
            (year, month, day) = Self.civil(z)
        }
    }

    /// "21 Jun 2026".
    public var dateWords: String { Self.dateWords(dayNumber: dayNumber) }

    public static func dateWords(dayNumber: Int) -> String {
        let (y, m, d) = civil(dayNumber)
        return "\(d) \(monthNames[min(max(m, 1), 12) - 1]) \(y)"
    }

    /// A date as a person types it: "21 Jun 2026", "June 21", "2026-06-21".
    /// Without a year it is the one the light already has.
    public static func dayNumber(from text: String, year: Int) -> Int? {
        let parts = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard (2...3).contains(parts.count) else { return nil }
        var y = year, m: Int?, d: Int?
        if let named = parts.firstIndex(where: { $0.first?.isLetter == true }) {
            let name = parts[named]
            guard name.count >= 3 else { return nil }
            m = monthNames.firstIndex { name.hasPrefix($0.lowercased()) }.map { $0 + 1 }
            for (i, part) in parts.enumerated() where i != named {
                let digits = part.prefix { $0.isNumber }
                guard let n = Int(digits) else { return nil }
                if n > 31 { y = n } else if d == nil { d = n } else { y = 2000 + n }
            }
        } else if parts.count == 3, let first = Int(parts[0]), first > 31 {
            (y, m, d) = (first, Int(parts[1]), Int(parts[2]))
        }
        guard let m, let d, (1900...2100).contains(y), (1...12).contains(m), d >= 1 else { return nil }
        let number = dayNumber(year: y, month: m, day: d)
        return civil(number) == (y, m, d) ? number : nil
    }

    private static func dayNumber(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }

    private static func civil(_ number: Int) -> (Int, Int, Int) {
        let z = number + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }
}
