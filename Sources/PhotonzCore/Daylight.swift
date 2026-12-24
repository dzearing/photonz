import Foundation

// MARK: - Daylight: a place, a date, a time and the weather

/// The sun and the sky a model stands under, said the way a person would:
/// where on Earth, which day, what time by the clock there, and the weather.
/// Everything else (where the sun stands, how warm and how strong its light
/// is, the colour of the sky, whether the moon is up) follows from those.
public struct Daylight: Hashable, Codable, Sendable {
    public enum Weather: String, Codable, Sendable, CaseIterable {
        case clear, hazy, overcast

        public var title: String {
            switch self {
            case .clear: "Clear"
            case .hazy: "Hazy"
            case .overcast: "Overcast"
            }
        }

        /// How much dust and water hang in the air, against the cleanest air's 1.
        var haze: Double {
            switch self {
            case .clear: 8
            case .hazy: 45
            case .overcast: 8
            }
        }
    }

    /// A moment of the day a person asks for by name.
    public enum Moment: String, Codable, Sendable, CaseIterable {
        case sunrise, noon, goldenHour, sunset, blueHour, night

        public var title: String {
            switch self {
            case .sunrise: "Sunrise"
            case .noon: "Noon"
            case .goldenHour: "Golden Hour"
            case .sunset: "Sunset"
            case .blueHour: "Blue Hour"
            case .night: "Night"
            }
        }

        public init?(named text: String) {
            let key = DaylightPlace.plain(text)
            guard let found = Self.allCases.first(where: { $0.rawValue.lowercased() == key }) else { return nil }
            self = found
        }
    }

    public var place: DaylightPlace
    public var year: Int
    public var month: Int
    public var day: Int
    /// The time by the clock there, in hours: 13.5 is half past one.
    public var hour: Double
    public var weather: Weather
    /// Which way north lies on the model, in degrees clockwise seen from
    /// above, from the model's back (its -z): 90 is its right.
    public var north: Double

    public init(place: DaylightPlace = .standard, year: Int = 2026, month: Int = 6, day: Int = 21, hour: Double = 15,
                weather: Weather = .clear, north: Double = 0) {
        self.place = place
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.weather = weather
        self.north = north
    }

    public static let standard = Daylight()

    /// Every number held to its range, the day to one its month has.
    public var bounded: Daylight {
        var d = self
        d.place.latitude = place.latitude.isFinite ? min(max(place.latitude, -90), 90) : 0
        d.place.longitude = place.longitude.isFinite ? min(max(place.longitude, -180), 180) : 0
        d.year = min(max(year, 1800), 2200)
        d.month = min(max(month, 1), 12)
        d.day = min(max(day, 1), Self.days(in: d.month, of: d.year))
        d.hour = hour.isFinite ? min(max(hour, 0), 24) : 12
        let n = north.isFinite ? north.truncatingRemainder(dividingBy: 360) : 0
        d.north = n < 0 ? n + 360 : n
        return d
    }

    public static func days(in month: Int, of year: Int) -> Int {
        switch month {
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    // MARK: The clock

    /// Hours the clocks there are ahead of Greenwich that day.
    var zoneOffset: Double {
        guard let zone = TimeZone(identifier: place.timeZone), !place.timeZone.isEmpty else {
            return (place.longitude / 15).rounded()
        }
        // Read at noon there, near enough: clocks change in the small hours.
        let noon = (SunPosition.julianDay(year: year, month: month, day: day, utcHour: 12) - 2_440_587.5) * 86_400
        let first = Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: noon)))
        return Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: noon - first))) / 3600
    }

    /// The time in Greenwich, in hours of the same date: past 24 or under 0
    /// where it is another day there.
    public var utcHour: Double { hour - zoneOffset }

    var julianDay: Double { SunPosition.julianDay(year: year, month: month, day: day, utcHour: utcHour) }

    /// Where the sun is seen, the air's bending counted.
    public var sun: SkyPosition {
        let at = trueSun
        return SkyPosition(azimuth: at.azimuth, altitude: at.altitude + SunPosition.refraction(altitude: at.altitude))
    }

    private var trueSun: SkyPosition {
        let jd = julianDay, e = SunPosition.equatorial(julianDay: jd)
        return SunPosition.horizontal(rightAscension: e.rightAscension, declination: e.declination, julianDay: jd,
                                      latitude: place.latitude, longitude: place.longitude)
    }

    /// Where the moon stands and how much of it is lit.
    public var moon: (at: SkyPosition, illuminated: Double) {
        let jd = julianDay, m = SunPosition.moon(julianDay: jd)
        var at = SunPosition.horizontal(rightAscension: m.rightAscension, declination: m.declination, julianDay: jd,
                                        latitude: place.latitude, longitude: place.longitude)
        at.altitude += SunPosition.refraction(altitude: at.altitude)
        return (at, m.illuminated)
    }

    // MARK: On the model

    /// The way to something in the sky, in the model's own axes (x right,
    /// y up, z toward the viewer).
    public func direction(to at: SkyPosition) -> Vec3 {
        let a = (at.azimuth + north) * .pi / 180, e = at.altitude * .pi / 180
        return Vec3(cos(e) * sin(a), sin(e), -cos(e) * cos(a))
    }

    public var toSun: Vec3 { direction(to: sun) }
    public var toMoon: Vec3 { direction(to: moon.at) }

    // MARK: Moments by name

    /// The time a named moment comes that day, or nil where the sun never
    /// gets there (a polar summer has no night).
    public func time(of moment: Moment) -> Double? {
        // The day's highest sun, found to the nearest half minute.
        var at = self
        func height(_ h: Double) -> Double {
            at.hour = h
            return at.trueSun.altitude
        }
        var noon = 12.0, top = -Double.infinity
        for i in 0...96 {
            let h = Double(i) / 4, a = height(h)
            if a > top { (noon, top) = (h, a) }
        }
        for i in -30...30 {
            let h = noon + Double(i) / 120
            guard (0...24).contains(h) else { continue }
            let a = height(h)
            if a > top { (noon, top) = (h, a) }
        }
        // The first time from `from` toward `to` the sun is at `altitude`.
        func crossing(_ altitude: Double, from: Double, to: Double) -> Double? {
            let step = to > from ? 0.1 : -0.1
            var h = from, was = height(from) - altitude
            while step > 0 ? h < to : h > to {
                let next = step > 0 ? min(h + step, to) : max(h + step, to)
                let now = height(next) - altitude
                if was * now <= 0, was != now {
                    var lo = h, hi = next
                    for _ in 0..<24 {
                        let mid = (lo + hi) / 2
                        if (height(mid) - altitude) * was > 0 { lo = mid } else { hi = mid }
                    }
                    return (lo + hi) / 2
                }
                (h, was) = (next, now)
            }
            return nil
        }
        switch moment {
        case .noon: return noon
        case .sunrise: return crossing(-0.833, from: noon, to: 0)
        case .sunset: return crossing(-0.833, from: noon, to: 24)
        case .goldenHour: return crossing(5, from: noon, to: 24)
        case .blueHour: return crossing(-5, from: noon, to: 24)
        case .night:
            guard let dark = crossing(-15, from: noon, to: 24) else {
                return height(24) < -12 ? 24 : nil
            }
            return dark
        }
    }

    /// What the time of day is called, for a label.
    public var timeWords: String { Self.words(hour: hour) }

    /// "6:05 AM".
    public static func words(hour: Double) -> String {
        let minutes = Int(((hour.isFinite ? hour : 0) * 60).rounded())
        let h = ((minutes / 60) % 24 + 24) % 24, m = ((minutes % 60) + 60) % 60
        return "\(h % 12 == 0 ? 12 : h % 12):\(m < 10 ? "0" : "")\(m) \(h < 12 ? "AM" : "PM")"
    }

    /// A time as a person types it: "18:30", "6:30 pm", "6pm", "18.5".
    public static func hour(from text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ".m", with: "m")
        s = s.replacingOccurrences(of: "m.", with: "m")
        var add: Double?
        if s.hasSuffix("am") || s.hasSuffix("pm") {
            add = s.hasSuffix("pm") ? 12 : 0
            s = String(s.dropLast(2)).trimmingCharacters(in: .whitespaces)
        }
        let parts = s.split(separator: ":")
        guard let first = parts.first, var h = Double(first) else { return nil }
        if parts.count == 2 {
            guard let m = Double(parts[1]), (0..<60).contains(m) else { return nil }
            h += m / 60
        } else if parts.count > 2 { return nil }
        if let add {
            guard h >= 1, h < 13 else { return nil }
            h = (h >= 12 ? h - 12 : h) + add
        }
        return (0...24).contains(h) ? h : nil
    }

    // MARK: Codable: every key optional

    private enum CodingKeys: String, CodingKey { case place, year, month, day, hour, weather, north }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let s = Daylight.standard
        place = ((try? c.decodeIfPresent(DaylightPlace.self, forKey: .place)) ?? nil) ?? s.place
        year = try c.decodeIfPresent(Int.self, forKey: .year) ?? s.year
        month = try c.decodeIfPresent(Int.self, forKey: .month) ?? s.month
        day = try c.decodeIfPresent(Int.self, forKey: .day) ?? s.day
        hour = try c.decodeIfPresent(Double.self, forKey: .hour) ?? s.hour
        // A weather a later version adds reads as clear.
        weather = ((try? c.decodeIfPresent(Weather.self, forKey: .weather)) ?? nil) ?? .clear
        north = try c.decodeIfPresent(Double.self, forKey: .north) ?? 0
    }
}
