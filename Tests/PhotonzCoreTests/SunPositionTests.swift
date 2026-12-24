import Foundation
import Testing
@testable import PhotonzCore

/// Where the sun and the moon stand, against published almanac figures
/// (NOAA's solar calculator and the worked examples in Meeus, Astronomical
/// Algorithms).
@Suite("Sun and moon position")
struct SunPositionTests {
    static func daylight(_ lat: Double, _ lon: Double, _ zone: String, _ y: Int, _ m: Int, _ d: Int, _ hour: Double) -> Daylight {
        Daylight(place: DaylightPlace(name: "Test", latitude: lat, longitude: lon, timeZone: zone),
                 year: y, month: m, day: d, hour: hour)
    }

    @Test func julianDayMatchesMeeus() {
        // Meeus, chapter 7: 1957 October 4.81 is 2436116.31.
        #expect(abs(SunPosition.julianDay(year: 1957, month: 10, day: 4, utcHour: 0.81 * 24) - 2_436_116.31) < 1e-6)
        #expect(abs(SunPosition.julianDay(year: 2000, month: 1, day: 1, utcHour: 12) - 2_451_545) < 1e-9)
    }

    @Test func sunsDeclinationAndEquationOfTimeMatchMeeus() {
        // Meeus, example 25.a: 1992 October 13 at 0h TD, the sun's apparent
        // place is RA 13h 13m 31s, declination -7 degrees 47 minutes 06 seconds.
        let s = SunPosition.equatorial(julianDay: 2_448_908.5)
        #expect(abs(s.declination + 7.785) < 0.01)
        #expect(abs(s.rightAscension - 198.38) < 0.01)
    }

    @Test func noonAtTheEquinoxStandsAtTheColatitude() {
        // Greenwich, 2026-03-20: the sun crosses due south at 90 - 51.48
        // degrees, a little after noon by the clock (equation of time 7.5 min).
        let day = Self.daylight(51.4769, 0, "Europe/London", 2026, 3, 20, 12 + 7.5 / 60)
        let sun = day.sun
        #expect(abs(sun.altitude - 38.5) < 0.25, "\(sun)")
        #expect(abs(sun.azimuth - 180) < 0.5, "\(sun)")
    }

    @Test func midsummerNoonInSeattle() {
        // NOAA: Seattle 47.61, -122.33, 2026-06-21, solar noon 13:11 PDT,
        // altitude 65.8.
        let day = Self.daylight(47.61, -122.33, "America/Los_Angeles", 2026, 6, 21, 13 + 11.0 / 60)
        #expect(abs(day.sun.altitude - 65.8) < 0.2, "\(day.sun)")
        #expect(abs(day.sun.azimuth - 180) < 1, "\(day.sun)")
    }

    @Test func theSunRisesInTheEastAndSetsInTheWest() {
        for (lat, lon, zone) in [(40.71, -74.01, "America/New_York"), (-33.87, 151.21, "Australia/Sydney"),
                                 (1.35, 103.82, "Asia/Singapore")] {
            let morning = Self.daylight(lat, lon, zone, 2026, 4, 10, 8).sun
            let evening = Self.daylight(lat, lon, zone, 2026, 4, 10, 17).sun
            #expect(morning.azimuth > 45 && morning.azimuth < 135, "\(zone) \(morning)")
            #expect(evening.azimuth > 225 && evening.azimuth < 315, "\(zone) \(evening)")
        }
        // South of the tropics the midday sun is in the north.
        let noon = Self.daylight(-33.87, 151.21, "Australia/Sydney", 2026, 6, 21, 12).sun
        #expect(noon.azimuth < 20 || noon.azimuth > 340, "\(noon)")
    }

    @Test func sunriseAndSunsetMatchTheAlmanac() throws {
        // London, 2026-06-21: 04:43 and 21:21 BST. New York, 2026-12-21:
        // 07:17 and 16:32 EST.
        let london = Self.daylight(51.507, -0.128, "Europe/London", 2026, 6, 21, 12)
        let rise = try #require(london.time(of: .sunrise)), set = try #require(london.time(of: .sunset))
        #expect(abs(rise - (4 + 43.0 / 60)) < 0.05, "\(rise)")
        #expect(abs(set - (21 + 21.0 / 60)) < 0.05, "\(set)")
        let york = Self.daylight(40.71, -74.01, "America/New_York", 2026, 12, 21, 12)
        #expect(abs(try #require(york.time(of: .sunrise)) - (7 + 17.0 / 60)) < 0.05)
        #expect(abs(try #require(york.time(of: .sunset)) - (16 + 32.0 / 60)) < 0.05)
    }

    @Test func aPolarSummerHasNoSunset() {
        let tromso = Self.daylight(69.65, 18.96, "Europe/Oslo", 2026, 6, 21, 12)
        #expect(tromso.time(of: .sunset) == nil)
        #expect(tromso.time(of: .noon) != nil)
    }

    @Test func goldenHourIsLowAndBlueHourIsBelow() throws {
        var day = Self.daylight(47.61, -122.33, "America/Los_Angeles", 2026, 9, 21, 12)
        day.hour = try #require(day.time(of: .goldenHour))
        #expect(day.sun.altitude > 2 && day.sun.altitude < 8, "\(day.sun)")
        #expect(day.hour > 12)
        day.hour = try #require(day.time(of: .blueHour))
        #expect(day.sun.altitude < -3 && day.sun.altitude > -8, "\(day.sun)")
    }

    @Test func theMoonsPlaceAndPhaseMatchMeeus() {
        // Meeus, example 47.a: 1992 April 12 at 0h TD: RA 134.688,
        // declination 13.768. Example 48.a: illuminated 0.6786.
        let m = SunPosition.moon(julianDay: 2_448_724.5)
        #expect(abs(m.rightAscension - 134.688) < 0.4, "\(m)")
        #expect(abs(m.declination - 13.768) < 0.3, "\(m)")
        #expect(abs(m.illuminated - 0.6786) < 0.02, "\(m)")
    }

    @Test func aNewMoonIsDarkAndAFullMoonBright() {
        // 2026-08-12: the total solar eclipse, so the moon is new. 2026-03-03:
        // a total lunar eclipse, so it is full.
        #expect(SunPosition.moon(julianDay: SunPosition.julianDay(year: 2026, month: 8, day: 12, utcHour: 17.6)).illuminated < 0.01)
        #expect(SunPosition.moon(julianDay: SunPosition.julianDay(year: 2026, month: 3, day: 3, utcHour: 11.6)).illuminated > 0.99)
    }

    @Test func northTurnsTheSunOnTheModel() {
        // The model's own axes: x right, y up, z toward the viewer; north is
        // away from the viewer (-z) until it is turned.
        var day = Self.daylight(47.61, -122.33, "America/Los_Angeles", 2026, 6, 21, 13.18)
        let south = day.toSun
        #expect(south.z > 0.3 && abs(south.x) < 0.02 && south.y > 0.9, "\(south)")
        // North turned a quarter clockwise seen from above points right (+x),
        // so the sun in the south comes from the left.
        day.north = 90
        let west = day.toSun
        #expect(west.x < -0.3 && abs(west.z) < 0.02, "\(west)")
    }

    @Test func clocksGoForward() {
        // The same hour by the clock is an hour earlier by the sun in summer.
        let winter = Self.daylight(51.5, 0, "Europe/London", 2026, 1, 15, 12)
        let summer = Self.daylight(51.5, 0, "Europe/London", 2026, 7, 15, 12)
        #expect(abs(winter.utcHour - 12) < 1e-9)
        #expect(abs(summer.utcHour - 11) < 1e-9)
    }

    @Test func aPlaceIsFoundByName() throws {
        let paris = try #require(DaylightPlace(named: "paris"))
        #expect(abs(paris.latitude - 48.86) < 0.1 && abs(paris.longitude - 2.35) < 0.1)
        #expect(paris.timeZone == "Europe/Paris")
        let typed = try #require(DaylightPlace(named: "47.6, -122.3"))
        #expect(typed.latitude == 47.6 && typed.longitude == -122.3)
        #expect(DaylightPlace(named: "nowhere at all") == nil)
        #expect(DaylightPlace(named: "99, 200") == nil)
        #expect(DaylightPlace.search("san").count >= 3)
    }

    @Test func itReadsBackAsWritten() throws {
        var day = Self.daylight(47.61, -122.33, "America/Los_Angeles", 2026, 6, 21, 13.25)
        day.weather = .hazy
        day.north = 30
        let back = try JSONDecoder().decode(Daylight.self, from: JSONEncoder().encode(day))
        #expect(back == day)
        // Whatever a later app adds or drops reads as the standard.
        let bare = try JSONDecoder().decode(Daylight.self, from: Data("{\"weather\":\"sandstorm\"}".utf8))
        #expect(bare.weather == .clear)
    }
}
