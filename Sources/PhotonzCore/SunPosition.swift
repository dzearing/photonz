import Foundation

// MARK: - Where the sun and the moon stand
//
// The low precision formulas of Meeus, Astronomical Algorithms (chapters 7,
// 12, 13, 25, 47 and 48): the sun within a hundredth of a degree, the moon
// within a third of one, for a few centuries round now. Angles in degrees.

/// A body in the sky: how far round from north (clockwise, 90 is east) and
/// how high over the horizon it stands, in degrees.
public struct SkyPosition: Hashable, Sendable {
    public var azimuth: Double
    public var altitude: Double

    public init(azimuth: Double, altitude: Double) {
        self.azimuth = azimuth
        self.altitude = altitude
    }
}

public enum SunPosition {
    /// The sun's half width in the sky, in degrees: what softens a shadow.
    public static let sunRadius = 0.2666
    /// The moon's.
    public static let moonRadius = 0.2590

    static func wrap(_ d: Double) -> Double {
        let r = d.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }
    private static func sind(_ d: Double) -> Double { sin(d * .pi / 180) }
    private static func cosd(_ d: Double) -> Double { cos(d * .pi / 180) }
    private static func deg(_ r: Double) -> Double { r * 180 / .pi }

    /// The Julian day of a moment by the Gregorian calendar.
    public static func julianDay(year: Int, month: Int, day: Int, utcHour: Double) -> Double {
        var y = year, m = month
        if m <= 2 { y -= 1; m += 12 }
        let a = Int((Double(y) / 100).rounded(.down))
        let b = 2 - a + Int((Double(a) / 4).rounded(.down))
        return (365.25 * Double(y + 4716)).rounded(.down) + (30.6001 * Double(m + 1)).rounded(.down)
            + Double(day) + utcHour / 24 + Double(b) - 1524.5
    }

    /// The sun's apparent right ascension and declination.
    public static func equatorial(julianDay jd: Double) -> (rightAscension: Double, declination: Double) {
        let t = (jd - 2_451_545) / 36_525
        let mean = 280.466_46 + 36_000.769_83 * t + 0.000_303_2 * t * t
        let anomaly = 357.529_11 + 35_999.050_29 * t - 0.000_153_7 * t * t
        let centre = (1.914_602 - 0.004_817 * t) * sind(anomaly) + (0.019_993 - 0.000_101 * t) * sind(2 * anomaly)
            + 0.000_289 * sind(3 * anomaly)
        let node = 125.04 - 1934.136 * t
        let longitude = mean + centre - 0.005_69 - 0.004_78 * sind(node)
        let tilt = 23.439_291 - 0.013_004_2 * t + 0.002_56 * cosd(node)
        return (wrap(deg(atan2(cosd(tilt) * sind(longitude), cosd(longitude)))),
                deg(asin(sind(tilt) * sind(longitude))))
    }

    /// The moon's right ascension and declination, and how much of its face
    /// is lit, 0 to 1.
    public static func moon(julianDay jd: Double) -> (rightAscension: Double, declination: Double, illuminated: Double) {
        let t = (jd - 2_451_545) / 36_525
        let lp = 218.316_447_7 + 481_267.881_234_21 * t
        let d = 297.850_192_1 + 445_267.111_403_4 * t
        let m = 357.529_109_2 + 35_999.050_290_9 * t
        let mp = 134.963_396_4 + 477_198.867_505_5 * t
        let f = 93.272_095 + 483_202.017_523_3 * t
        // The largest terms of the moon's longitude and latitude.
        let lon = lp + 6.288_774 * sind(mp) + 1.274_027 * sind(2 * d - mp) + 0.658_314 * sind(2 * d)
            + 0.213_618 * sind(2 * mp) - 0.185_116 * sind(m) - 0.114_332 * sind(2 * f)
            + 0.058_793 * sind(2 * d - 2 * mp) + 0.057_066 * sind(2 * d - m - mp) + 0.053_322 * sind(2 * d + mp)
            + 0.045_758 * sind(2 * d - m) - 0.040_923 * sind(m - mp) - 0.034_72 * sind(d) - 0.030_383 * sind(m + mp)
        let lat = 5.128_122 * sind(f) + 0.280_602 * sind(mp + f) + 0.277_693 * sind(mp - f)
            + 0.173_237 * sind(2 * d - f) + 0.055_413 * sind(2 * d - mp + f) + 0.046_271 * sind(2 * d - mp - f)
            + 0.032_573 * sind(2 * d + f)
        let tilt = 23.439_291 - 0.013_004_2 * t
        let ra = deg(atan2(sind(lon) * cosd(tilt) - tan(lat * .pi / 180) * sind(tilt), cosd(lon)))
        let dec = deg(asin(sind(lat) * cosd(tilt) + cosd(lat) * sind(tilt) * sind(lon)))
        // The phase, from how far apart the two stand as seen from here.
        let sun = equatorial(julianDay: jd)
        let apart = sind(sun.declination) * sind(dec) + cosd(sun.declination) * cosd(dec) * cosd(sun.rightAscension - ra)
        let elongation = acos(min(max(apart, -1), 1))
        let phase = atan2(149_598_000 * sin(elongation), 385_000 - 149_598_000 * cos(elongation))
        return (wrap(ra), dec, (1 + cos(phase)) / 2)
    }

    /// Where something at a right ascension and declination stands over a
    /// place at a moment.
    public static func horizontal(rightAscension: Double, declination: Double, julianDay jd: Double, latitude: Double,
                                  longitude: Double) -> SkyPosition {
        let t = (jd - 2_451_545) / 36_525
        let sidereal = 280.460_618_37 + 360.985_647_366_29 * (jd - 2_451_545) + 0.000_387_933 * t * t
        let hour = sidereal + longitude - rightAscension
        let altitude = asin(min(max(sind(latitude) * sind(declination) + cosd(latitude) * cosd(declination) * cosd(hour), -1), 1))
        // Meeus counts from the south; this counts from the north.
        let azimuth = atan2(sind(hour), cosd(hour) * sind(latitude) - tan(declination * .pi / 180) * cosd(latitude))
        return SkyPosition(azimuth: wrap(deg(azimuth) + 180), altitude: deg(altitude))
    }

    /// How much the air lifts something seen at a true altitude, in degrees
    /// (Saemundsson), nothing well below the horizon.
    public static func refraction(altitude: Double) -> Double {
        guard altitude > -1.5, altitude < 90 else { return 0 }
        return max(1.02 / tan((altitude + 10.3 / (altitude + 5.11)) * .pi / 180) / 60, 0)
    }
}
