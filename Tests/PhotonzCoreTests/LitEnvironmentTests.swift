import Foundation
import Testing
@testable import PhotonzCore

/// The light all round a real-light scene (`ambient-light-that-feels-natural-
/// a-studio-or-sky`): a studio's soft boxes, a sky, a dark room's window,
/// made from a handful of numbers, never stored.
@Suite("Lit environment")
struct LitEnvironmentTests {

    /// Directions spread evenly over the whole sphere.
    static func sphere(_ n: Int = 4000) -> [Vec3] {
        (0..<n).map { i in
            let y = 1 - 2 * (Double(i) + 0.5) / Double(n)
            let r = (1 - y * y).squareRoot()
            let phi = Double(i) * 2.399963229728653
            return Vec3(r * cos(phi), y, r * sin(phi))
        }
    }

    static func luminance(_ c: Vec3) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    /// What a white floor facing up would reflect under the dome alone: its
    /// irradiance over pi.
    static func upwardBrightness(_ env: LitEnvironment) -> Double {
        let dirs = sphere(8000).filter { $0.y > 0 }
        let sum = dirs.reduce(0.0) { $0 + luminance(env.radiance(toward: $1)) * $1.y }
        return sum / Double(dirs.count) * 2
    }

    @Test func aDirectionAndItsPlaceOnTheMapRoundTrip() {
        for d in Self.sphere(200) {
            let (u, v) = LitEnvironment.mapPosition(of: d)
            #expect(u >= 0 && u < 1 && v >= 0 && v <= 1)
            let back = LitEnvironment.direction(u: u, v: v)
            #expect((back - d).length < 1e-9)
        }
        // Straight up is the top row, the far wall the middle of the map.
        #expect(LitEnvironment.mapPosition(of: Vec3(0, 1, 0)).v < 1e-9)
        let ahead = LitEnvironment.mapPosition(of: Vec3(0, 0, -1))
        #expect(abs(ahead.u - 0.5) < 1e-9 && abs(ahead.v - 0.5) < 1e-9)
    }

    @Test func everyDomeIsFiniteAndNeverNegative() {
        for kind in LitEnvironment.Kind.procedural {
            let env = LitEnvironment(kind)
            for d in Self.sphere(1500) {
                let c = env.radiance(toward: d)
                #expect(c.x.isFinite && c.y.isFinite && c.z.isFinite, "\(kind)")
                #expect(c.x >= 0 && c.y >= 0 && c.z >= 0, "\(kind)")
            }
        }
    }

    @Test func everyDomeLightsAFloorWithoutAnyOtherLight() {
        for kind in LitEnvironment.Kind.procedural {
            let b = Self.upwardBrightness(LitEnvironment(kind))
            // A dark room with a window is dim by nature, and a sunset's
            // low sun barely reaches a floor, never black; the rest light a
            // floor about as a lit set does.
            let low = kind == .windowRoom ? 0.03 : kind == .sunset ? 0.12 : 0.25
            #expect(b > low && b < 2.5, "\(kind): \(b)")
        }
    }

    @Test func aStudioHasSoftBoxesThatStandOutOfADimRoom() {
        let env = LitEnvironment(.studio)
        let lum = Self.sphere(20000).map { Self.luminance(env.radiance(toward: $0)) }.sorted()
        let median = lum[lum.count / 2], top = lum[lum.count - 20]
        // A mirror shows bright boxes against a dim studio: what makes metal
        // read as metal.
        #expect(top > median * 25, "top \(top) median \(median)")
        // The boxes are a small share of the sphere.
        let bright = lum.filter { $0 > median * 10 }.count
        #expect(Double(bright) / Double(lum.count) < 0.12)
        #expect(Double(bright) / Double(lum.count) > 0.01)
    }

    @Test func anOvercastSkyIsBrightestOverheadAndTheGroundIsDarker() {
        let env = LitEnvironment(.overcast)
        let up = Self.luminance(env.radiance(toward: Vec3(0, 1, 0)))
        let horizon = Self.luminance(env.radiance(toward: Vec3(1, 0.02, 0).normalized))
        let ground = Self.luminance(env.radiance(toward: Vec3(0.3, -1, 0).normalized))
        // The standard overcast sky: three times as bright at the zenith.
        #expect(abs(up / horizon - 3) < 0.4, "\(up / horizon)")
        #expect(ground < horizon)
        // Even all round: no direction on the sky is far brighter than another.
        let sky = Self.sphere(4000).filter { $0.y > 0.05 }.map { Self.luminance(env.radiance(toward: $0)) }
        #expect((sky.max() ?? 0) < up * 1.01)
    }

    @Test func aSunsetIsWarmLowAndBlueOverhead() {
        let env = LitEnvironment(.sunset)
        let dirs = Self.sphere(20000)
        let brightest = dirs.max { Self.luminance(env.radiance(toward: $0)) < Self.luminance(env.radiance(toward: $1)) }
        let sun = try? #require(brightest)
        // The sun is low.
        #expect((sun?.y ?? 1) < 0.15 && (sun?.y ?? -1) > 0)
        let zenith = env.radiance(toward: Vec3(0, 1, 0))
        #expect(zenith.z > zenith.x)
        let low = env.radiance(toward: (sun ?? Vec3(1, 0, 0)) * 0.9 + Vec3(0, 0.1, 0))
        #expect(low.x > low.z * 1.5)
        // A sun bright enough to cast a shadow: far brighter than the sky.
        #expect(Self.luminance(env.radiance(toward: sun ?? .zero)) > Self.luminance(zenith) * 100)
    }

    @Test func aDarkRoomIsLitOnlyThroughItsWindow() {
        let env = LitEnvironment(.windowRoom)
        let lum = Self.sphere(20000).map { Self.luminance(env.radiance(toward: $0)) }
        let bright = lum.filter { $0 > 0.5 }.count
        let share = Double(bright) / Double(lum.count)
        #expect(share > 0.01 && share < 0.08, "\(share)")
        let dark = lum.filter { $0 < 0.05 }.count
        #expect(Double(dark) / Double(lum.count) > 0.85)
    }

    @Test func turningTheDomeTurnsItRoundTheVertical() {
        var turned = LitEnvironment(.studio)
        turned.turn = 90
        let plain = LitEnvironment(.studio)
        // Turned 90 degrees, what was ahead (the far wall) is seen to the
        // right, whichever way round: the turned dome toward d is the plain
        // dome toward d turned back.
        for d in Self.sphere(300) {
            let a = turned.radiance(toward: d)
            let r = 90 * Double.pi / 180
            let back = Vec3(d.x * cos(r) - d.z * sin(r), d.y, d.x * sin(r) + d.z * cos(r))
            let b = plain.radiance(toward: back)
            #expect((a - b).length < 1e-9)
        }
        #expect(turned != plain)
    }

    @Test func intensityScalesTheLight() {
        var twice = LitEnvironment(.overcast)
        twice.intensity = 2
        let d = Vec3(0.2, 0.7, -0.3).normalized
        let a = LitEnvironment(.overcast).radiance(toward: d), b = twice.radiance(toward: d)
        #expect((b - a * 2).length < 1e-12)
        var none = twice
        none.intensity = 0
        #expect(none.radiance(toward: d) == .zero)
    }

    @Test func aPictureIsNotDrawnHere() {
        let env = LitEnvironment(.picture, picturePath: "/tmp/sky.exr")
        #expect(env.radiance(toward: Vec3(0, 1, 0)) == .zero)
        #expect(env.isProcedural == false)
        #expect(LitEnvironment(.studio).isProcedural)
    }

    @Test func boundedHoldsTheNumbers() {
        var env = LitEnvironment(.sunset)
        env.intensity = .nan
        env.turn = 400
        let b = env.bounded
        #expect(b.intensity == 1)
        #expect(abs(b.turn - 40) < 1e-9)
        env.intensity = 50
        #expect(env.bounded.intensity == LitEnvironment.mostIntensity)
        env.turn = -30
        #expect(abs(env.bounded.turn - 330) < 1e-9)
    }

    @Test func itRoundTripsAndOldScenesReadWithoutOne() throws {
        var env = LitEnvironment(.windowRoom)
        env.turn = 45
        env.intensity = 1.5
        let data = try JSONEncoder().encode(env)
        #expect(try JSONDecoder().decode(LitEnvironment.self, from: data) == env)

        let scene = LitScene(camera: LitCamera(position: Vec3(0, 0, 3), target: .zero, fieldOfView: 40),
                             lights: [], solids: [])
        var json = try #require(String(data: JSONEncoder().encode(scene), encoding: .utf8))
        #expect(!json.contains("environment"))
        let old = try JSONDecoder().decode(LitScene.self, from: Data(json.utf8))
        #expect(old.environment == nil)
        var lit = scene
        lit.environment = env
        json = try #require(String(data: JSONEncoder().encode(lit), encoding: .utf8))
        #expect(try JSONDecoder().decode(LitScene.self, from: Data(json.utf8)).environment == env)
    }

    @Test func everyKindHasAShortName() {
        for kind in LitEnvironment.Kind.allCases {
            #expect(!kind.title.isEmpty && kind.title.count <= 20)
        }
        #expect(LitEnvironment.Kind(named: "studio") == .studio)
        #expect(LitEnvironment.Kind(named: "Overcast sky") == .overcast)
        #expect(LitEnvironment.Kind(named: "window room") == .windowRoom)
        #expect(LitEnvironment.Kind(named: "dark room") == .windowRoom)
        #expect(LitEnvironment.Kind(named: "nonsense") == nil)
    }
}
