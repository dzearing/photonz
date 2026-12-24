import Foundation
import Testing
@testable import PhotonzCore

/// The sky's light, against what light meters read outdoors.
@Suite("Sky model")
struct SkyModelTests {
    static func lum(_ c: Vec3) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
    static func sky(_ altitude: Double, _ weather: Daylight.Weather = .clear) -> SkyModel {
        SkyModel(sunAltitude: altitude, weather: weather)
    }
    /// Light on open level ground, in thousands of lux.
    static func onGround(_ s: SkyModel) -> (sun: Double, sky: Double) {
        (lum(s.sunLight) * max(sin(s.sunAltitude * .pi / 180), 0), lum(s.skyOnGround))
    }

    @Test func aClearMiddayIsAsBrightAsItIs() {
        // Direct sun square on at sea level: 80 to 110 thousand lux; the blue
        // sky adds 8 to 20.
        let s = Self.sky(60)
        #expect((80...112).contains(Self.lum(s.sunLight)), "\(Self.lum(s.sunLight))")
        #expect((7...22).contains(Self.lum(s.skyOnGround)), "\(Self.lum(s.skyOnGround))")
    }

    @Test func theLightFallsThroughTheEveningAsMetersReadIt() {
        // Level ground: sunset about 400 lux, the end of civil twilight (sun
        // 6 degrees down) about 3.4, of nautical (12 down) about 0.008.
        let set = Self.onGround(Self.sky(-0.8)).sky * 1000
        #expect((150...1000).contains(set), "\(set)")
        let civil = Self.onGround(Self.sky(-6)).sky * 1000
        #expect((1...10).contains(civil), "\(civil)")
        let nautical = Self.onGround(Self.sky(-12)).sky * 1000
        #expect((0.002...0.05).contains(nautical), "\(nautical)")
    }

    @Test func itFallsSmoothly() {
        // A film scrubbed through dusk never steps: a third of a degree
        // (two minutes) never takes a third of the light.
        var last = Self.onGround(Self.sky(4)).sky
        var a = 3.7
        while a > -18 {
            let now = Self.onGround(Self.sky(a)).sky
            #expect(now < last * 1.02 && now > last * 0.64, "at \(a): \(last) then \(now)")
            last = now
            a -= 0.3
        }
    }

    @Test func aHighSunIsWhiteAndALowOneOrange() {
        let high = Self.sky(60).sunLight, low = Self.sky(4).sunLight
        #expect(high.z / high.x > 0.8, "\(high)")
        #expect(low.z / low.x < 0.4, "\(low)")
        #expect(low.y / low.x < 0.8 && low.y / low.x > 0.3, "\(low)")
        #expect(Self.lum(low) < Self.lum(high) * 0.45)
    }

    @Test func theSkyIsBlueOverheadAndPalerLow() {
        let s = Self.sky(45)
        let up = s.radiance(toward: Vec3(0, 1, 0)), low = s.radiance(toward: Vec3(0, 0.05, 1).normalized)
        #expect(up.z / up.x > 2, "\(up)")
        #expect(low.z / low.x < up.z / up.x)
        #expect(Self.lum(low) > Self.lum(up))
    }

    @Test func blueHourIsBlue() {
        // The ozone overhead keeps a twilight sky blue when the sun is down.
        let up = Self.sky(-5).radiance(toward: Vec3(0, 1, 0))
        #expect(up.z / up.x > 1.6, "\(up)")
        // And toward where the sun went, it is still warm.
        let s = SkyModel(sunAltitude: -3, weather: .clear)
        let west = s.radiance(toward: Vec3(0, 0.03, -1).normalized)
        #expect(west.x > west.z, "\(west)")
    }

    @Test func hazeSpreadsTheSunsLightIntoTheSky() {
        let clear = Self.sky(40), hazy = Self.sky(40, .hazy)
        #expect(Self.lum(hazy.sunLight) < Self.lum(clear.sunLight) * 0.8)
        #expect(Self.lum(hazy.skyOnGround) > Self.lum(clear.skyOnGround) * 1.3)
        let clearUp = clear.radiance(toward: Vec3(0, 1, 0)), hazyUp = hazy.radiance(toward: Vec3(0, 1, 0))
        #expect(hazyUp.z / hazyUp.x < clearUp.z / clearUp.x, "haze is paler")
    }

    @Test func anOvercastSkyHasNoSunAndIsBrightestOverhead() {
        let s = Self.sky(50, .overcast)
        #expect(Self.lum(s.sunLight) == 0)
        // 10 to 25 thousand lux under a bright overcast.
        #expect((8...28).contains(Self.lum(s.skyOnGround)), "\(Self.lum(s.skyOnGround))")
        let up = Self.lum(s.radiance(toward: Vec3(0, 1, 0)))
        let low = Self.lum(s.radiance(toward: Vec3(0, 0.02, 1).normalized))
        #expect(abs(up / low - 3) < 0.5, "\(up / low)")
    }

    @Test func aFullMoonLightsTheNight() {
        // About a quarter of a lux, and the stars' own light under none.
        let full = SkyModel(sunAltitude: -40, moonAltitude: 60, moonLit: 1, weather: .clear)
        let none = SkyModel(sunAltitude: -40, moonAltitude: -30, moonLit: 1, weather: .clear)
        let lux = Self.lum(full.moonLight) * 1000
        #expect((0.12...0.4).contains(lux), "\(lux)")
        #expect(Self.lum(none.moonLight) == 0)
        let dark = Self.lum(none.skyOnGround) * 1000
        #expect((0.0002...0.01).contains(dark), "\(dark)")
        // A half moon gives far less than half.
        let half = SkyModel(sunAltitude: -40, moonAltitude: 60, moonLit: 0.5, weather: .clear)
        #expect(Self.lum(half.moonLight) < Self.lum(full.moonLight) * 0.25)
    }

    @Test func theSkyIsBrightestRoundTheSun() {
        let s = SkyModel(sunAltitude: 30, weather: .clear)
        // The model keeps the sun at -z; look at it and away from it.
        let near = s.radiance(toward: Vec3(0, 0.56, -1).normalized), far = s.radiance(toward: Vec3(0, 0.56, 1).normalized)
        #expect(Self.lum(near) > Self.lum(far) * 2)
    }
}
