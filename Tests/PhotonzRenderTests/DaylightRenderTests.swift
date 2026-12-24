import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A place under a real sun and sky, taken by a camera that meters
/// (`SkyModel`, `LitPhoto`, `LightTransport.Quality.place`).
@Suite("Daylit places")
struct DaylightRenderTests {
    typealias Shot = LightTransportMeasureTests.Shot

    static func box(_ a: Vec3, _ b: Vec3, _ hex: String = "#ECEAE4") -> LitSolid {
        .box(size: Vec3(abs(b.x - a.x), abs(b.y - a.y), abs(b.z - a.z)), at: (a + b) * 0.5, bevel: 0,
             material: LitMaterial(colorHex: hex, roughness: 0.95))
    }

    /// Midsummer in San Francisco.
    static func day(_ hour: Double, _ weather: Daylight.Weather = .clear) -> Daylight {
        var d = Daylight(place: .standard, year: 2026, month: 6, day: 21, hour: hour)
        d.weather = weather
        return d
    }

    /// A white room, 4 by 4 and 2.6 high, one window in its left wall.
    static func room(_ hour: Double, lamp: Double = 0, window: Bool = true) -> LitScene {
        let W = 2.0, H = 2.6, t = 0.2
        var s = [box(Vec3(-W - t, -0.2, -W - t), Vec3(W + t, 0, W + t), "#B9A88C"),
                 box(Vec3(-W - t, H, -W - t), Vec3(W + t, H + t, W + t)),
                 box(Vec3(-W - t, 0, -W - t), Vec3(W + t, H, -W)), box(Vec3(-W - t, 0, W), Vec3(W + t, H, W + t)),
                 box(Vec3(W, 0, -W), Vec3(W + t, H, W))]
        if window {
            s += [box(Vec3(-W - t, 0, -W), Vec3(-W, 0.9, W)), box(Vec3(-W - t, 2.2, -W), Vec3(-W, H, W)),
                  box(Vec3(-W - t, 0.9, -W), Vec3(-W, 2.2, -0.8)), box(Vec3(-W - t, 0.9, 0.6), Vec3(-W, 2.2, W))]
        } else {
            s.append(box(Vec3(-W - t, 0, -W), Vec3(-W, H, W)))
        }
        var scene = LitScene(camera: LitCamera(position: Vec3(1.2, 1.4, 1.7), target: Vec3(-0.4, 1.2, -2), fieldOfView: 60),
                             lights: [], solids: s, air: LitAir(density: 0, dust: 0), ambient: 0)
        if lamp > 0 { scene.lights = [.bulb(at: Vec3(0.9, 1.7, -1.2), lumens: lamp, kelvin: 2700)] }
        scene.lens = LitLens(bloom: 0, flare: 0, vignette: 0)
        scene.daylight = day(hour)
        scene.photo = .standard
        return scene
    }

    static func take(_ scene: LitScene, samples: Int = 64, bounces: Int = 7,
                     size: CGSize = CGSize(width: 320, height: 180),
                     with tracer: LightTransport? = nil) throws -> LightTransport.Frame {
        let lt = try #require(tracer ?? LightTransport())
        return try #require(lt.render(scene, size: size, quality: .placed(samples: samples, bounces: bounces)), "\(lt.lastFailure ?? "")")
    }

    /// Mean encoded red, green and blue.
    static func tone(_ image: CGImage) -> Vec3 {
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            ctx?.interpolationQuality = .high
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return Vec3(Double(bytes[0]), Double(bytes[1]), Double(bytes[2]))
    }

    // MARK: Real units

    /// Open ground under cloud, looked straight down at: its light is the
    /// sky's on it times its colour over pi, and the meter reads that.
    @Test func theMeterReadsTheGroundAsAMeterWould() throws {
        var scene = LitScene(camera: LitCamera(position: Vec3(0, 6, 0.01), target: .zero, fieldOfView: 40), lights: [],
                             solids: [Self.box(Vec3(-60, -0.5, -60), Vec3(60, 0, 60), "#BCBCBC")],
                             air: LitAir(density: 0, dust: 0), ambient: 0)
        scene.photo = .standard
        for (hour, weather) in [(12.0, Daylight.Weather.overcast), (10, .clear), (21, .clear)] {
            scene.daylight = Self.day(hour, weather)
            let sky = SkyModel(Self.day(hour, weather)), up = max(sin(sky.sunAltitude * .pi / 180), 0)
            let falling = SkyModelTestsLuma.lum(sky.skyOnGround + sky.sunLight * up)
            let want = LitPhoto.ev(scale: LitPhoto.scale(metered: falling * 0.5029 / .pi))
            let got = try #require(try Self.take(scene, samples: 8).ev)
            #expect(abs(got - want) < 0.25, "\(weather) at \(hour): EV \(got), \(want) worked out")
        }
    }

    /// A lamp's lumens in a closed white room: what the walls send back,
    /// round and round, is what an integrating sphere would hold.
    @Test func aLampGivesItsLumens() throws {
        var scene = Self.room(1, lamp: 800, window: false)
        for i in scene.solids.indices { scene.solids[i].material.colorHex = "#BCBCBC" }
        let ev = try #require(try Self.take(scene).ev)
        // 800 lm into 73.6 square metres of walls, half of it kept: 0.0109
        // klx falls on them directly and twice that in all.
        let light = 0.8 / 73.6 / (1 - 0.5029) * 0.5029 / .pi
        #expect(abs(ev - LitPhoto.ev(scale: LitPhoto.scale(metered: light))) < 0.5, "EV \(ev)")
    }

    // MARK: The camera

    @Test func aRoomIsNeverJustUnderexposed() throws {
        let noon = try Self.take(Self.room(13)), dusk = try Self.take(Self.room(21.1, lamp: 800)),
            night = try Self.take(Self.room(1, lamp: 800))
        let evs = try [noon, dusk, night].map { try #require($0.ev) }
        #expect(evs[0] > evs[2] + 3, "daylight is many stops up on one lamp: \(evs)")
        for f in [noon, dusk, night] {
            let t = Self.tone(f.image)
            #expect((75...205).contains(t.y), "\(t), EVs \(evs)")
        }
        // But a night still looks a little darker than a day.
        #expect(Self.tone(night.image).y < Self.tone(noon.image).y)
    }

    @Test func exposureAndWhiteAreWhatIsAskedFor() throws {
        var scene = Self.room(1, lamp: 800, window: false)
        for i in scene.solids.indices { scene.solids[i].material.colorHex = "#D8D8D8" }
        scene.photo = LitPhoto(ev: 4, kelvin: 2700, look: .neutral)
        let set = try Self.take(scene)
        #expect(abs((set.ev ?? 0) - 4) < 1e-6)
        let balanced = Self.tone(set.image)
        #expect(abs(balanced.x - balanced.z) < 26, "white at the lamp's own warmth: \(balanced)")
        scene.photo?.kelvin = 6500
        let warm = Self.tone(try Self.take(scene).image)
        #expect(warm.x - warm.z > 60, "left at daylight a lamp is orange: \(warm)")
        scene.photo?.stops = 1
        #expect(Self.tone(try Self.take(scene).image).y > warm.y + 15)
        // Left to itself the camera meets it part of the way.
        scene.photo = LitPhoto(look: .neutral)
        let auto = Self.tone(try Self.take(scene).image)
        #expect(auto.x - auto.z > 8 && auto.x - auto.z < warm.x - warm.z, "\(auto)")
    }

    // MARK: Clean light

    /// How far a flat stretch of wall strays from its own slow change, in
    /// levels out of 255: blotches are what is left.
    static func blotches(_ image: CGImage, in r: CGRect) -> Double {
        let shot = Shot(image)
        let step = 6, cols = Int(r.width) / step, rows = Int(r.height) / step
        func level(_ v: Double) -> Double { 255 * pow(max(v, 0), 1 / 2.2) }
        var cells = [[Double]]()
        for j in 0..<rows { cells.append((0..<cols).map { i in
            level(shot.mean(CGPoint(x: r.minX + Double(i * step + step / 2), y: r.minY + Double(j * step + step / 2)), radius: 2))
        }) }
        var sum = 0.0, n = 0.0
        for j in 1..<(rows - 1) { for i in 1..<(cols - 1) {
            let round = (cells[j][i - 1] + cells[j][i + 1] + cells[j - 1][i] + cells[j + 1][i]) / 4
            sum += (cells[j][i] - round) * (cells[j][i] - round)
            n += 1
        } }
        return (sum / max(n, 1)).squareRoot()
    }

    @Test func aRoomLitByOneWindowIsClean() throws {
        let size = CGSize(width: 640, height: 360)
        let f = try Self.take(Self.room(9.5), samples: 512, size: size)
        let wall = CGRect(x: 250, y: 90, width: 220, height: 120)
        let rough = Self.blotches(f.image, in: wall)
        print("[place] blotches \(rough) levels, specks \(RealLightSpeckTests.specks(Shot(f.image)))")
        #expect(rough < 0.6, "\(rough)")
        #expect(RealLightSpeckTests.specks(Shot(f.image), by: 0.12) < 0.05)
        if let dir = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] {
            LightTransportDumpTests.write(f.image, "place-room.png")
            _ = dir
        }
    }

    /// Light followed seven times round a white room is nearly all of it.
    @Test func enoughBouncesAreFollowed() throws {
        let seven = try #require(try Self.take(Self.room(9.5), samples: 32).ev)
        var scene = Self.room(9.5)
        scene.photo?.ev = seven
        let a = Self.tone(try Self.take(scene).image), b = Self.tone(try Self.take(scene, bounces: 24).image)
        #expect(b.y - a.y < 8, "\(a) against \(b) followed all the way")
        #expect(b.y >= a.y - 1)
    }

    /// Aiming at the part of the sky a window shows changes the grain, not
    /// the light.
    @Test func aimingAtTheWindowKeepsTheLight() throws {
        let lt = try #require(LightTransport())
        var scene = Self.room(18.5)
        scene.photo?.ev = 8
        scene.photo?.kelvin = 6500
        let aimed = Self.tone(try Self.take(scene, samples: 256, with: lt).image)
        lt.aimsAtTheSkyThatShows = false
        let plain = Self.tone(try Self.take(scene, samples: 256, with: lt).image)
        #expect(abs(aimed.y - plain.y) < 2.5 && abs(aimed.x - plain.x) < 2.5 && abs(aimed.z - plain.z) < 2.5, "\(aimed) \(plain)")
    }

    @Test func theAimedTablesAreStillATable() throws {
        let map = EnvironmentMap(daylight: Self.day(16))
        var cells = [UInt32](repeating: 0, count: 64 * 32)
        cells[10 * 64 + 20] = 900
        cells[11 * 64 + 21] = 40
        let t = try #require(EnvironmentMap.aimed(probability: map.probability, width: map.width, height: map.height, cells: cells))
        let n = map.width * map.height
        #expect(abs(t[0..<n].reduce(0.0) { $0 + Double($1) } - 1) < 1e-3)
        for y in 0..<map.height {
            #expect(t[n + map.height + y * map.width + map.width - 1] == 1)
            if y > 0 { #expect(t[n + y] >= t[n + y - 1]) }
        }
        // Where the light came from is asked far more often, and everywhere
        // else still now and then.
        let hot = t[(10 * 8 + 4) * map.width + 20 * 8 + 4], was = map.probability[(10 * 8 + 4) * map.width + 20 * 8 + 4]
        #expect(hot > was * 20)
        #expect(zip(t[0..<n], map.probability).allSatisfy { $1 == 0 || $0 >= $1 * 0.09 })
        #expect(EnvironmentMap.aimed(probability: map.probability, width: map.width, height: map.height,
                                     cells: [UInt32](repeating: 0, count: 64 * 32)) == nil)
    }

    // MARK: The sun

    /// A shadow's edge is as soft as the sun is wide: half a degree, so it
    /// spreads with how far the shadow falls.
    @Test func shadowsSoftenWithDistance() throws {
        // A thin roof's edge 0.5 m and 5 m above the ground, looked at from
        // straight over with the camera under the roof.
        func spread(_ high: Double) throws -> Double {
            var day = Self.day(13)
            day.month = 6
            let to = day.toSun
            // Where the edge at x = 0 throws its shadow.
            let at = -to.x / to.y * high
            var scene = LitScene(camera: LitCamera(position: Vec3(at, 0.45, 0.001), target: Vec3(at, 0, 0), fieldOfView: 30), lights: [],
                                 solids: [Self.box(Vec3(-60, -0.5, -60), Vec3(60, 0, 60), "#BCBCBC"),
                                          Self.box(Vec3(-20, high, -20), Vec3(0, high + 0.02, 20))],
                                 air: LitAir(density: 0, dust: 0), ambient: 0)
            scene.daylight = day
            scene.photo = LitPhoto(ev: 14, look: .neutral)
            let size = CGSize(width: 480, height: 120)
            let shot = Shot(try Self.take(scene, samples: 256, size: size).image)
            let line = (0..<480).map { x in (40..<80).reduce(0.0) { $0 + Double(shot.linear[$1 * 480 + x]) } / 40 }
            let lo = line.min() ?? 0, hi = line.max() ?? 1
            let across = line.filter { $0 > lo + (hi - lo) * 0.1 && $0 < lo + (hi - lo) * 0.9 }.count
            // Metres on the ground: 30 degrees tall over 120 pixels.
            return Double(across) * (2 * 0.45 * tan(15 * .pi / 180)) / 120
        }
        let near = try spread(0.5), far = try spread(5)
        // 0.533 degrees at 5 m is 4.6 cm, its middle eight tenths about 3.4.
        #expect((0.02...0.06).contains(far), "\(far)")
        #expect(near < far * 0.35, "\(near) \(far)")
    }
}

enum SkyModelTestsLuma {
    static func lum(_ c: Vec3) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
}
