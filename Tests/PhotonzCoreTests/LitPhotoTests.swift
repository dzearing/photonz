import Foundation
import Testing
@testable import PhotonzCore

/// The camera's numbers: exposure in EV, white in kelvins, lamps in lumens.
@Suite("A camera's exposure and white")
struct LitPhotoTests {
    @Test func exposureCountsInStops() {
        #expect(abs(LitPhoto.scale(ev: 4) / LitPhoto.scale(ev: 5) - 2) < 1e-9)
        #expect(abs(LitPhoto.ev(scale: LitPhoto.scale(ev: 11.5)) - 11.5) < 1e-9)
        // A sunlit scene, about 4000 candela a square metre, meters near 14.
        #expect(abs(LitPhoto.ev(scale: LitPhoto.scale(metered: 4)) - 13.7) < 1)
    }

    @Test func theDarkerThePlaceTheDarkerThePicture() {
        var last = 0.0
        for l in [1e-6, 1e-4, 1e-2, 1, 10] {
            let shown = l * LitPhoto.scale(metered: l)
            #expect(shown >= last && shown > 0.015, "\(l): \(shown)")
            last = shown
        }
    }

    /// A room lit by the moon alone reads as night: well below a lamplit
    /// one, and still there to be seen.
    @Test func moonlightIsNotLiftedToNoon() {
        func shown(_ l: Double) -> Double { l * LitPhoto.scale(metered: l) }
        let lamplit = 0.012, moonlit = 0.000_01
        #expect(shown(moonlit) < shown(lamplit) / 4)
        #expect(shown(moonlit) > shown(lamplit) / 12)
        // It eases in: no step anywhere from noon to a moonless night.
        var last = shown(100)
        for i in 1...140 {
            let next = shown(100 * pow(10, -Double(i) / 20))
            #expect(next <= last && next > last * 0.94)
            last = next
        }
    }

    @Test func whiteIsWhiteAt6500AndWarmBelow() {
        let day = LitPhoto.white(kelvin: 6500), lamp = LitPhoto.white(kelvin: 2700)
        #expect(abs(day.x - 1) < 0.05 && abs(day.z - 1) < 0.08, "\(day)")
        #expect(lamp.x / lamp.z > 4)
        for k in [2000.0, 2700, 4000, 5600, 9000] {
            #expect(abs(LitPhoto.kelvin(of: LitPhoto.white(kelvin: k)) - k) < k * 0.01)
        }
    }

    @Test func leftToJudgeItMeetsWarmLightPartWayAndTakesOutGreen() {
        let lamp = LitPhoto.judged(white: LitPhoto.white(kelvin: 2700))
        let k = LitPhoto.kelvin(of: lamp)
        #expect(k > 2850 && k < 3600, "\(k)")
        // Light a tenth too green comes out hardly green at all.
        let w = LitPhoto.white(kelvin: 5000), green = Vec3(w.x, w.y * 1.1, w.z)
        let seen = LitPhoto.judged(white: green), on = LitPhoto.white(kelvin: LitPhoto.kelvin(of: seen))
        let left = (1.1 * (w.y / (w.x * w.z).squareRoot()) / (seen.y / (seen.x * seen.z).squareRoot()))
            / ((w.y / (w.x * w.z).squareRoot()) / (on.y / (on.x * on.z).squareRoot()))
        #expect(abs(left - 1) < 0.03, "\(left)")
    }

    @Test func anOldOrOddFileStillOpens() throws {
        let p = try JSONDecoder().decode(LitPhoto.self, from: Data(#"{"look":"sepia","stops":1}"#.utf8))
        #expect(p == LitPhoto(stops: 1))
        #expect(LitPhoto(ev: .nan, stops: 90, kelvin: 1).bounded == LitPhoto(stops: 4, kelvin: 2000))
    }

    @Test func aBulbsLumensGoEveryWay() {
        // 1257 lumens is 100 candela every way: 0.1 in thousands.
        let b = LitLight.bulb(at: .zero, lumens: 1256.637, kelvin: 6500)
        #expect(abs(b.intensity - 0.1) < 0.006, "\(b.intensity)")
        #expect(LitLight.beam(at: .zero, toward: Vec3(0, -1, 0), lumens: 800, kelvin: 3000, cone: 40).intensity > b.intensity * 5)
    }
}
