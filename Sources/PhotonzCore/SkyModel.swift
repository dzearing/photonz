import Foundation

// MARK: - The sky, from the air it is made of
//
// Sunlight scattered by the air (Rayleigh), by the dust and water in it (Mie)
// and coloured by ozone, worked out by walking the light through a round
// Earth's atmosphere, so noon, a red sunset, the Earth's shadow and the blue
// hour all come from one rule and no picture. Light scattered more than once
// is counted by Hillaire's closed form (A Scalable and Production Ready Sky
// and Atmosphere Rendering Technique, 2020). An overcast sky is the CIE
// standard overcast one, lit by the sun above the cloud.
//
// Brightness is in thousands: a radiance of 1 is a thousand candela a square
// metre, and light falling on a surface is in thousands of lux, so the sun
// at noon is about 100 and a full moon 0.00025. Red, green and blue are
// linear, and a white of (1, 1, 1) is 6500 K, the camera's daylight.

public struct SkyModel: Hashable, Sendable {
    /// How high the sun stands, in degrees; below nought it has set.
    public let sunAltitude: Double
    public let moonAltitude: Double
    /// How far round from the sun the moon stands, clockwise from above.
    public let moonTurn: Double
    public let weather: Daylight.Weather

    /// The sun's own light on a surface square to it: none once it is down
    /// or behind cloud.
    public let sunLight: Vec3
    /// The moon's, the same way.
    public let moonLight: Vec3
    /// The sky's light on level ground, the sun's and moon's own left out.
    public let skyOnGround: Vec3

    /// The sky by half the turn from the sun (across) and height (down from
    /// overhead, closer together near the horizon).
    private let table: [Vec3]
    private let moonTable: [Vec3]
    private let cloud: Vec3

    static let across = 33, down = 40

    public init(sunAltitude: Double, moonAltitude: Double = -90, moonTurn: Double = 0, moonLit: Double = 0,
                weather: Daylight.Weather) {
        self.sunAltitude = sunAltitude
        self.moonAltitude = moonAltitude
        self.moonTurn = moonTurn
        self.weather = weather
        let air = Air.made(haze: weather.haze)
        let clouded = weather == .overcast
        // The sun's light at the top of the air: 1361 watts a square metre,
        // about 133 thousand lux.
        let sun = Air.sunAbove
        // Its disc going down behind the horizon.
        let shown = LitEnvironment.smooth(-SunPosition.sunRadius, SunPosition.sunRadius, sunAltitude)
        sunLight = clouded ? .zero : air.reaching(altitude: max(sunAltitude, 0)) .times(sun) * shown
        // A full moon's is about 400,000 times less, a little warmer, and
        // falls away much faster than its lit face does.
        let phase = pow(min(max(moonLit, 0), 1), 2.6)
        let moon = Vec3(1.06, 1, 0.9).times(sun) * (phase / 420_000)
        let moonShown = LitEnvironment.smooth(-SunPosition.moonRadius, SunPosition.moonRadius, moonAltitude)
        moonLight = clouded ? .zero : air.reaching(altitude: max(moonAltitude, 0)).times(moon) * moonShown
        var table = air.sky(altitude: sunAltitude, light: sun)
        let level = Self.twilight(sunAltitude, model: Self.falling(table))
        if level != 1 { table = table.map { $0 * level } }
        let moonTable = moonAltitude > -10 && phase > 1e-4 ? air.sky(altitude: moonAltitude, light: moon) : []
        self.table = table
        self.moonTable = moonTable
        // Under cloud: what comes down through it is a share of all that
        // reaches its top.
        var onGround = Self.falling(table) + Self.falling(moonTable) + Air.night * .pi
        if clouded {
            let top = onGround + air.reaching(altitude: max(sunAltitude, 0)).times(sun)
                * (shown * max(sin(sunAltitude * .pi / 180), 0))
                + air.reaching(altitude: max(moonAltitude, 0)).times(moon) * (moonShown * max(sin(moonAltitude * .pi / 180), 0))
            // Cloud scatters every colour alike: nearly grey, a little cool.
            let grey = 0.2126 * top.x + 0.7152 * top.y + 0.0722 * top.z
            let through = (Vec3(0.95, 1, 1.09) * grey).mixed(with: top, by: 0.25) * 0.2
            onGround = through
            // The zenith's radiance that gives it: 9 / (7 pi) of the light.
            cloud = through * (9 / (7 * .pi))
        } else {
            cloud = .zero
        }
        skyOnGround = onGround
    }

    /// The sky over a model at a moment.
    public init(_ day: Daylight) {
        let moon = day.moon, sun = day.sun
        self.init(sunAltitude: sun.altitude, moonAltitude: moon.at.altitude, moonTurn: moon.at.azimuth - sun.azimuth,
                  moonLit: moon.illuminated, weather: day.weather)
    }

    /// What the sky's light is multiplied by once the sun is down. The colours
    /// and the shape of a twilight are the air's; how much of it is left is
    /// what meters read (P. K. Seidelmann, Explanatory Supplement to the
    /// Astronomical Almanac, 1992), because the last of it is light scattered
    /// many times, which a walk of forty steps counts roughly.
    private static func twilight(_ altitude: Double, model: Vec3) -> Double {
        guard altitude < 0, altitude > -19 else { return 1 }
        let now = 0.2126 * model.x + 0.7152 * model.y + 0.0722 * model.z
        guard now > 0 else { return 1 }
        let x = altitude / 90
        func read(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double { a + x * (b + x * (c + x * d)) }
        let log = altitude > -5 ? read(2.88, 21.81, -258.11, -858.36)
            : altitude > -12 ? read(2.70, 12.17, -431.69, -1899.83)
            : read(13.84, 262.72, 1447.42, 2797.93)
        let read = pow(10, log) / 1000 * LitEnvironment.smooth(-19, -17, altitude)
        return pow(read / now, LitEnvironment.smooth(0, -3, altitude))
    }

    // MARK: Looking

    /// The sky's light toward `d`, with the sun over -z and +y up. The sun's
    /// and moon's own discs are left out. Below the horizon it is the haze at
    /// the horizon.
    public func radiance(toward d: Vec3) -> Vec3 {
        let n = d.normalized
        if weather == .overcast {
            return cloud * ((1 + 2 * max(n.y, 0)) / 3)
        }
        let turn = abs(atan2(n.x, -n.z)) / .pi
        var c = Self.look(table, turn: turn, height: n.y) + Air.night
        if !moonTable.isEmpty {
            var t = atan2(n.x, -n.z) - moonTurn * .pi / 180
            t -= (t / (2 * .pi)).rounded() * 2 * .pi
            c = c + Self.look(moonTable, turn: abs(t) / .pi, height: n.y)
        }
        return c
    }

    /// The row a height (the direction's y) falls at: rows crowd toward the
    /// horizon, where the sky changes fastest.
    private static func row(_ y: Double) -> Double {
        (1 - (min(max(y, 0), 1)).squareRoot()) * Double(down - 1)
    }
    static func height(row: Int) -> Double {
        let s = 1 - Double(row) / Double(down - 1)
        return s * s
    }

    private static func look(_ table: [Vec3], turn: Double, height: Double) -> Vec3 {
        guard !table.isEmpty else { return .zero }
        // Columns crowd toward the sun.
        let u = min(max(turn, 0), 1).squareRoot() * Double(across - 1), v = row(height)
        let i = min(Int(u), across - 2), j = min(Int(v), down - 2)
        let fu = u - Double(i), fv = v - Double(j)
        let a = table[j * across + i].mixed(with: table[j * across + i + 1], by: fu)
        let b = table[(j + 1) * across + i].mixed(with: table[(j + 1) * across + i + 1], by: fu)
        return a.mixed(with: b, by: fv)
    }

    /// All a table's light on level ground.
    private static func falling(_ table: [Vec3]) -> Vec3 {
        guard !table.isEmpty else { return .zero }
        var sum = Vec3.zero
        let rows = 40, turns = 36
        for j in 0..<rows {
            // Even steps of the height squared are even shares of the light
            // on level ground.
            let y = ((Double(j) + 0.5) / Double(rows)).squareRoot()
            for i in 0..<turns { sum = sum + look(table, turn: (Double(i) + 0.5) / Double(turns), height: y) }
        }
        return sum * (.pi / Double(rows * turns))
    }
}

extension Vec3 {
    func times(_ b: Vec3) -> Vec3 { Vec3(x * b.x, y * b.y, z * b.z) }
    func over(_ b: Vec3) -> Vec3 { Vec3(x / b.x, y / b.y, z / b.z) }
    var exped: Vec3 { Vec3(exp(x), exp(y), exp(z)) }
}

/// The atmosphere as numbers: how much a kilometre of it scatters and takes
/// up at each height, red, green and blue.
private struct Air {
    static let ground = 6360.0, top = 6460.0
    /// The sun's light above the air, in thousands of lux: 6000 K, so it is
    /// about 5500 K once it is down through clean air.
    static let sunAbove = Vec3(141, 132, 128)
    /// Starlight and airglow, the light of a sky with neither sun nor moon.
    static let night = Vec3(0.55e-6, 0.6e-6, 0.8e-6)

    /// At 610, 550 and 465 nanometres, where a picture's red, green and blue
    /// are. Wider apart (680 and 440, the usual ones) a twilight goes violet.
    static let rayleigh = Vec3(0.008_96, 0.013_56, 0.0265)
    static let ozone = Vec3(0.0027, 0.001_88, 0.000_2)
    static let mieScatter = 0.003_996, mieTaken = 0.000_444
    static let forward = 0.8

    let haze: Double
    /// How much light gets from a height to the top of the air (across: how
    /// high the way out climbs; down: height).
    private var out: [Vec3] = []
    private var many: [Vec3] = []
    private static let outW = 128, outH = 32, manyN = 24

    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [Double: Air] = [:]

    /// The air for a haze, worked out once.
    static func made(haze: Double) -> Air {
        lock.lock()
        defer { lock.unlock() }
        if let found = kept[haze] { return found }
        let air = Air(haze: haze)
        kept[haze] = air
        return air
    }

    private init(haze: Double) {
        self.haze = haze
        out = [Vec3](repeating: .zero, count: Self.outW * Self.outH)
        for j in 0..<Self.outH {
            let r = Self.ground + (Self.top - Self.ground) * pow(Double(j) / Double(Self.outH - 1), 2)
            for i in 0..<Self.outW { out[j * Self.outW + i] = walked(r: r, mu: Self.climb(i, r)) }
        }
        many = [Vec3](repeating: .zero, count: Self.manyN * Self.manyN)
        for j in 0..<Self.manyN {
            let r = Self.ground + 0.01 + (Self.top - Self.ground - 0.02) * pow(Double(j) / Double(Self.manyN - 1), 2)
            for i in 0..<Self.manyN {
                many[j * Self.manyN + i] = secondOnwards(r: r, muSun: Double(i) / Double(Self.manyN - 1) * 1.4 - 0.4)
            }
        }
    }

    /// Scattering by air, by haze, and all that is lost, at `h` kilometres.
    private func at(_ h: Double) -> (rayleigh: Vec3, mie: Double, lost: Vec3) {
        let a = exp(-max(h, 0) / 8), m = exp(-max(h, 0) / 1.2) * haze
        let o = max(0, 1 - abs(h - 25) / 15)
        let r = Self.rayleigh * a
        let lost = r + Self.ozone * o
        let taken = (Self.mieScatter + Self.mieTaken) * m
        return (r, Self.mieScatter * m, Vec3(lost.x + taken, lost.y + taken, lost.z + taken))
    }

    /// The lowest a way out can point and still miss the ground.
    private static func grazing(_ r: Double) -> Double { -(max(1 - (ground / r) * (ground / r), 0)).squareRoot() }
    /// Ways out crowd toward the grazing one, where a sunset happens.
    private static func climb(_ i: Int, _ r: Double) -> Double {
        let t = Double(i) / Double(outW - 1), g = grazing(r)
        return g + (1 - g) * t * t
    }

    private static func toTop(_ r: Double, _ mu: Double) -> Double {
        -r * mu + (max(r * r * (mu * mu - 1) + top * top, 0)).squareRoot()
    }
    private static func toGround(_ r: Double, _ mu: Double) -> Double? {
        guard mu < 0 else { return nil }
        let q = r * r * (mu * mu - 1) + ground * ground
        return q >= 0 ? -r * mu - q.squareRoot() : nil
    }

    private func walked(r: Double, mu: Double) -> Vec3 {
        let far = Self.toTop(r, mu), n = 64
        var sum = Vec3.zero
        for k in 0..<n {
            // Steps crowd near the start, where the air is thickest.
            let a = Double(k) / Double(n), b = Double(k + 1) / Double(n)
            let t0 = far * a * a, t1 = far * b * b, t = (t0 + t1) / 2
            let h = (r * r + t * t + 2 * r * mu * t).squareRoot() - Self.ground
            sum = sum + at(h).lost * (t1 - t0)
        }
        return (sum * -1).exped
    }

    /// How much light from outside reaches a point along a way `mu`, none
    /// where the Earth is in it, its edge softened by the sun's width.
    private func through(r: Double, mu: Double) -> Vec3 {
        let g = Self.grazing(r)
        let wide = 0.004_65
        guard mu > g - wide else { return .zero }
        let edge = min(max((mu - g + wide) / (2 * wide), 0), 1)
        let u = (max((mu - g) / (1 - g), 0)).squareRoot() * Double(Self.outW - 1)
        let v = (min(max((r - Self.ground) / (Self.top - Self.ground), 0), 1)).squareRoot() * Double(Self.outH - 1)
        let i = min(Int(u), Self.outW - 2), j = min(Int(v), Self.outH - 2)
        let a = out[j * Self.outW + i].mixed(with: out[j * Self.outW + i + 1], by: u - Double(i))
        let b = out[(j + 1) * Self.outW + i].mixed(with: out[(j + 1) * Self.outW + i + 1], by: u - Double(i))
        return a.mixed(with: b, by: v - Double(j)) * edge
    }

    /// The share of the light above the air that reaches the ground from
    /// something `altitude` degrees high.
    func reaching(altitude: Double) -> Vec3 {
        through(r: Self.ground + 0.05, mu: sin((max(altitude, 0) + 0.3) * .pi / 180))
    }

    /// Light scattered twice and more at a point, for light of 1 from
    /// outside, over 4 pi (Hillaire's psi).
    private func secondOnwards(r: Double, muSun: Double) -> Vec3 {
        var second = Vec3.zero, passed = Vec3.zero
        let ways = 8
        for i in 0..<ways { for j in 0..<ways {
            let mu = 1 - 2 * (Double(i) + 0.5) / Double(ways), phi = 2 * .pi * (Double(j) + 0.5) / Double(ways)
            let flat = (max(1 - mu * mu, 0)).squareRoot()
            let ground = Self.toGround(r, mu)
            let far = ground ?? Self.toTop(r, mu), n = 20
            var through = Vec3(1, 1, 1)
            let sunFlat = (max(1 - muSun * muSun, 0)).squareRoot()
            // The way there against the way to the sun.
            let facing = mu * muSun + flat * cos(phi) * sunFlat
            for k in 0..<n {
                let dt = far / Double(n), t = (Double(k) + 0.5) * dt
                let q = (r * r + t * t + 2 * r * mu * t).squareRoot()
                let a = at(q - Self.ground)
                let muS = (r * muSun + t * facing) / q
                let scatter = Vec3(a.rayleigh.x + a.mie, a.rayleigh.y + a.mie, a.rayleigh.z + a.mie)
                let step = (a.lost * -dt).exped
                let whole = (Vec3(1, 1, 1) - step).over(a.lost).times(through)
                second = second + whole.times(scatter).times(self.through(r: q, mu: muS)) * (1 / (4 * .pi))
                passed = passed + whole.times(scatter)
                through = through.times(step)
            }
            if ground != nil {
                // Off the ground, which gives back a fifth.
                let q = Self.ground, muS = (r * muSun + far * facing) / q
                second = second + through.times(self.through(r: q + 0.01, mu: muS)) * (max(muS, 0) * 0.2 / .pi)
            }
        } }
        let share = 1 / Double(ways * ways)
        second = second * share
        passed = passed * share
        return second.over(Vec3(1 - passed.x, 1 - passed.y, 1 - passed.z))
    }

    private func manyTimes(r: Double, muSun: Double) -> Vec3 {
        let n = Self.manyN
        let u = min(max((muSun + 0.4) / 1.4, 0), 1) * Double(n - 1)
        let v = (min(max((r - Self.ground) / (Self.top - Self.ground), 0), 1)).squareRoot() * Double(n - 1)
        let i = min(Int(u), n - 2), j = min(Int(v), n - 2)
        let a = many[j * n + i].mixed(with: many[j * n + i + 1], by: u - Double(i))
        let b = many[(j + 1) * n + i].mixed(with: many[(j + 1) * n + i + 1], by: u - Double(i))
        return a.mixed(with: b, by: v - Double(j))
    }

    /// The whole sky for a light `altitude` degrees up, `light` bright above
    /// the air (`SkyModel.table`).
    func sky(altitude: Double, light: Vec3) -> [Vec3] {
        let W = SkyModel.across, H = SkyModel.down
        var table = [Vec3](repeating: .zero, count: W * H)
        guard altitude > -19 else { return table }
        let r = Self.ground + 0.05, muSun = sin(altitude * .pi / 180), flatSun = cos(altitude * .pi / 180)
        // The last of twilight is let go, not cut.
        let fade = LitEnvironment.smooth(-19, -17, altitude)
        table.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: H) { j in
                let mu = max(SkyModel.height(row: j), 0.0005), flat = (max(1 - mu * mu, 0)).squareRoot()
                let far = Self.toTop(r, mu), n = 40
                for i in 0..<W {
                    let s = Double(i) / Double(W - 1), turn = s * s * .pi
                    let facing = mu * muSun + flat * flatSun * cos(turn)
                    let air = 3 / (16 * .pi) * (1 + facing * facing)
                    let g = Self.forward
                    let dust = 3 / (8 * .pi) * (1 - g * g) * (1 + facing * facing)
                        / ((2 + g * g) * pow(max(1 + g * g - 2 * g * facing, 1e-6), 1.5))
                    var through = Vec3(1, 1, 1), sum = Vec3.zero
                    for k in 0..<n {
                        let a = Double(k) / Double(n), b = Double(k + 1) / Double(n)
                        let t0 = far * a * a, t1 = far * b * b, t = (t0 + t1) / 2, dt = t1 - t0
                        let q = (r * r + t * t + 2 * r * mu * t).squareRoot()
                        let here = at(q - Self.ground)
                        let muS = (r * muSun + t * facing) / q
                        let lit = self.through(r: q, mu: muS), more = manyTimes(r: q, muSun: muS)
                        let once = (here.rayleigh * air + Vec3(1, 1, 1) * (here.mie * dust)).times(lit)
                        let again = Vec3(here.rayleigh.x + here.mie, here.rayleigh.y + here.mie, here.rayleigh.z + here.mie).times(more)
                        let step = (here.lost * -dt).exped
                        sum = sum + (once + again).times((Vec3(1, 1, 1) - step).over(here.lost)).times(through)
                        through = through.times(step)
                    }
                    out[j * W + i] = sum.times(light) * fade
                }
            }
        }
        return table
    }
}
