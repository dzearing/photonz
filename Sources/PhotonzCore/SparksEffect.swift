import CoreGraphics
import Foundation

// MARK: - Sparks: a trail and a burst on a piece in the lit room
//
// Two entries in a layer's Effects list (`EffectKind.sparks`). A Trail is
// light that follows the piece as its own keys move it: one glowing ribbon
// with flecks shed off it. A Burst is sparks thrown from it at moments: when
// it lands, on the music's beat, or at times that were set. Both belong to
// the whole layer or to one part of a model.
//
// Nothing is kept frame to frame. Where every spark is comes from the moment
// asked about, the piece's own keys at moments before it and a fixed run of
// random numbers, so a file draws the same sparks every time and scrubbing
// back shows the same frame (`SparksEffect.sparks`).
//
// They are light, so they are drawn only where the scene is lit by a real
// one (`SceneLight.real`): as streaks in the room with the pieces, in front
// of some and behind others, lighting what is near them.

/// Which of the two it is.
public enum SparksKind: String, CaseIterable, Hashable, Codable, Sendable {
    case trail, burst

    public var title: String {
        switch self {
        case .trail: "Trail"
        case .burst: "Burst"
        }
    }
}

/// When a burst fires.
public enum SparksMoment: String, CaseIterable, Hashable, Codable, Sendable {
    /// Each time the piece's keys bring it to rest, so moving a key moves
    /// its burst.
    case landing
    /// On the music's beats, as they were when this was picked (`timesMS`).
    case beat
    /// On the first beat of each of its bars, kept the same way.
    case bar
    /// At moments that were set (`timesMS`).
    case times

    public var title: String {
        switch self {
        case .landing: "When It Lands"
        case .beat: "On Every Beat"
        case .bar: "On Every Bar"
        case .times: "At Set Times"
        }
    }
}

public struct SparksEffect: Hashable, Codable, Sendable {
    public var kind: SparksKind
    public var colorHex: String
    /// How many: the flecks alive on a trail, the sparks in one burst.
    public var amount: Double
    /// How long one lives, in seconds.
    public var life: Double
    /// How far they fly, in percent.
    public var spread: Double
    /// How hard they fall, in percent; below nought they rise.
    public var gravity: Double
    /// How many times brighter than a lit panel, as a glow's is.
    public var brightness: Double
    /// When a burst fires.
    public var fires: SparksMoment
    /// The moments a burst fires at, on the layer's own clock, when it does
    /// not fire by landing.
    public var timesMS: [Int]
    /// The part of a model they come from; nil is the whole layer.
    public var part: UUID?
    public var isOn: Bool

    public static let amountRange: ClosedRange<Double> = 0...100
    public static let lifeRange: ClosedRange<Double> = 0.1...3
    public static let spreadRange: ClosedRange<Double> = 0...100
    public static let gravityRange: ClosedRange<Double> = -100...100
    public static let brightnessRange: ClosedRange<Double> = 1...60
    /// The most moments one burst keeps: a long song's beats and more.
    public static let mostTimes = 2000
    /// A lamp's warm gold: reads as light on any set.
    public static let startingColor = "#FFB648"

    public init(kind: SparksKind, colorHex: String = SparksEffect.startingColor, amount: Double? = nil,
                life: Double? = nil, spread: Double? = nil, gravity: Double? = nil, brightness: Double = 24,
                fires: SparksMoment = .landing, timesMS: [Int] = [], part: UUID? = nil, isOn: Bool = true) {
        let trail = kind == .trail
        self.kind = kind
        self.colorHex = colorHex
        self.amount = Self.held(amount ?? (trail ? 24 : 40), Self.amountRange)
        self.life = Self.held(life ?? (trail ? 0.6 : 0.8), Self.lifeRange)
        self.spread = Self.held(spread ?? (trail ? 20 : 50), Self.spreadRange)
        self.gravity = Self.held(gravity ?? (trail ? 10 : 50), Self.gravityRange)
        self.brightness = Self.held(brightness, Self.brightnessRange)
        self.fires = fires
        self.timesMS = Self.tidied(timesMS)
        self.part = part
        self.isOn = isOn
    }

    public static func held(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
    }

    /// Moments in order, each once, no more than are kept.
    public static func tidied(_ times: [Int]) -> [Int] { Array(Set(times)).sorted().prefix(mostTimes).map { $0 } }

    /// Whether it draws anything at all.
    public var paints: Bool { isOn && amount >= 1 }

    private enum CodingKeys: String, CodingKey {
        case kind, colorHex, amount, life, spread, gravity, brightness, fires, timesMS, part, isOn
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) throws -> Double? { try c.decodeIfPresent(Double.self, forKey: key) }
        self.init(kind: try c.decode(SparksKind.self, forKey: .kind),
                  colorHex: try c.decodeIfPresent(String.self, forKey: .colorHex) ?? Self.startingColor,
                  amount: try number(.amount), life: try number(.life), spread: try number(.spread),
                  gravity: try number(.gravity), brightness: try number(.brightness) ?? 24,
                  fires: try c.decodeIfPresent(SparksMoment.self, forKey: .fires) ?? .landing,
                  timesMS: try c.decodeIfPresent([Int].self, forKey: .timesMS) ?? [],
                  part: try c.decodeIfPresent(UUID.self, forKey: .part),
                  isOn: try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(colorHex, forKey: .colorHex)
        try c.encode(amount, forKey: .amount)
        try c.encode(life, forKey: .life)
        try c.encode(spread, forKey: .spread)
        try c.encode(gravity, forKey: .gravity)
        try c.encode(brightness, forKey: .brightness)
        if kind == .burst { try c.encode(fires, forKey: .fires) }
        if !timesMS.isEmpty { try c.encode(timesMS, forKey: .timesMS) }
        try c.encodeIfPresent(part, forKey: .part)
        if !isOn { try c.encode(isOn, forKey: .isOn) }
    }
}

// MARK: - When a piece lands

extension LayerMotion {
    /// The stretches this motion is changing over, each with the moment it
    /// has in effect arrived: the first key from which it never again strays
    /// more than a little from where it ends up, so a piece that overshoots
    /// and settles lands when it arrives, not when it has stopped quivering.
    var stretchesMoving: [(from: Int, to: Int, lands: Int)] {
        let keys = keyframes.sorted { $0.atMS < $1.atMS }
        func apart(_ a: MotionValue, _ b: MotionValue) -> Double {
            switch (a, b) {
            case let (.number(x), .number(y)): abs(x - y)
            case let (.point(x), .point(y)): hypot(Double(x.x - y.x), Double(x.y - y.y))
            default: a == b ? 0 : 1
            }
        }
        var out: [(from: Int, to: Int, lands: Int)] = []
        var start: Int?
        func close(at end: Int) {
            guard let first = start else { return }
            start = nil
            let run = keys[first...end]
            let home = keys[end].value
            let furthest = run.map { apart($0.value, home) }.max() ?? 0
            var lands = end
            while lands - 1 > first, apart(keys[lands - 1].value, home) <= furthest * 0.12 { lands -= 1 }
            out.append((keys[first].atMS, keys[end].atMS, keys[lands].atMS))
        }
        guard keys.count > 1 else { return [] }
        for i in 1..<keys.count {
            if apart(keys[i - 1].value, keys[i].value) > 1e-6 {
                if start == nil { start = i - 1 }
            } else {
                close(at: i - 1)
            }
        }
        close(at: keys.count - 1)
        return out
    }
}

extension Layer {
    /// The moments, on its own clock, its keys bring this layer (or `part`
    /// of its model, with the groups round the part) to rest after moving it.
    public func landingsMS(part: UUID? = nil) -> [Int] {
        let moving: Set<MotionProperty> = [.position, .depth, .scale, .rotation, .rotationX, .rotationY]
        var motions = (self.motions ?? []).filter { $0.isOn && moving.contains($0.property) }
        if let modeled = model?.modeled {
            var rows = Set<UUID>()
            if let part {
                rows.insert(part)
                modeled.partTree.ancestors(of: part).forEach { rows.insert($0.id) }
            } else if motions.allSatisfy(\.stretchesMoving.isEmpty) {
                // A model that only moves inside lands as its parts do.
                rows.formUnion((modeled.partKeys ?? []).map(\.part))
            }
            motions += (modeled.partKeys ?? []).filter { key in
                rows.contains(key.part) && [.moveX, .moveY, .moveZ, .turn, .size].contains(key.property)
            }.map(\.motion)
        }
        let stretches = motions.flatMap(\.stretchesMoving).sorted { $0.from < $1.from }
        var out: [(to: Int, lands: Int)] = []
        for s in stretches {
            // Still moving another way: it has not landed until both have.
            if let last = out.last, s.from < last.to + 40 {
                out[out.count - 1] = (max(last.to, s.to), max(last.lands, s.lands))
            } else {
                out.append((s.to, s.lands))
            }
        }
        return out.map(\.lands)
    }
}

extension LayerStyle {
    public func sparksEffect(at index: Int) -> SparksEffect? { effect(at: index)?.sparks }

    public mutating func updateSparksEffect(at index: Int, _ mutate: (inout SparksEffect) -> Void) {
        guard var sparks = sparksEffect(at: index) else { return }
        mutate(&sparks)
        effects[index] = .sparks(sparks)
    }
}

extension LayerStyle {
    /// This look as the next thing drawn takes it: without the trails and
    /// bursts, which belong to the piece they were put on and its keys.
    public var withoutSparks: LayerStyle {
        var out = self
        out.effects.removeAll { $0.sparks != nil }
        return out
    }
}

extension PhotonzDocument {
    /// Whose clock the layer `id`'s keys are on, and how far behind it they
    /// run: as far as it, and every group round it under that clip, was slid
    /// along (`LayerPartTime.shiftMS`).
    private func keyClock(of id: UUID) -> (owner: Layer, behindMS: Int)? {
        guard let layer = layer(id: id) else { return nil }
        let owner = clockOwner(of: layer)
        guard layer.time == nil, var path = path(of: id) else { return (owner, 0) }
        var behind = 0
        while path.count > 1, let here = self.layer(atPath: path), here.time == nil {
            behind += here.partTime?.shiftMS ?? 0
            path.removeLast()
        }
        return (owner, behind)
    }

    /// `ms` of the document on the clock the layer `id`'s keys are on.
    public func keyClockMS(_ id: UUID, atMS ms: Int) -> Int {
        keyClock(of: id).map { clipKeyClock($0.owner, atDocumentMS: ms) - $0.behindMS } ?? ms
    }

    /// The document's moment of `ms` on that clock, or nil where it is cut
    /// out of what plays.
    public func documentMS(_ id: UUID, atKeyClockMS ms: Int) -> Int? {
        keyClock(of: id).map { $0.owner.documentTimeMS(atMotionClockMS: ms + $0.behindMS) } ?? ms
    }

    /// A burst on the layer `id` at `ms` of the document, or taken off there
    /// where one already fires: what "Burst at Playhead" does. A layer whose
    /// burst fires some other way keeps it and gets one at set times.
    public mutating func toggleBurst(layer id: UUID, atMS ms: Int) {
        let clock = keyClockMS(id, atMS: ms)
        updateLayer(id: id) { layer in
            guard let index = layer.style.effects.firstIndex(where: { $0.sparks?.kind == .burst && $0.sparks?.fires == .times }) else {
                layer.style.effects.append(.sparks(SparksEffect(kind: .burst, fires: .times, timesMS: [clock])))
                return
            }
            layer.style.updateSparksEffect(at: index) { $0.toggleTime(clock) }
        }
    }
}

extension SparksEffect {
    /// How near a moment a burst counts as being there, for the toggle.
    static let nearMS = 20

    public func fires(nearMS ms: Int) -> Bool { timesMS.contains { abs($0 - ms) <= Self.nearMS } }

    /// Told when to fire. `beats` are the music's, on its own clock, and `now`
    /// the moment it is asked at. Set times keep the moments it has, so
    /// asking again loses none and beats can be taken out one at a time.
    public mutating func fire(_ moment: SparksMoment, beats: [Int], at now: Int) {
        switch moment {
        case .landing: timesMS = []
        case .beat, .bar: timesMS = Self.tidied(beats)
        case .times: if timesMS.isEmpty { timesMS = [now] }
        }
        fires = moment
    }

    public mutating func toggleTime(_ ms: Int) {
        if fires(nearMS: ms) {
            timesMS.removeAll { abs($0 - ms) <= Self.nearMS }
        } else {
            timesMS = Self.tidied(timesMS + [ms])
        }
    }
}

extension LayerStyleSelection {
    /// The picked layers holding this kind of sparks at `index`.
    public func sparks(at index: Int, kind: SparksKind) -> LayerStyleSelection {
        LayerStyleSelection(members: members.filter { $0.style.sparksEffect(at: index)?.kind == kind },
                            selectionCount: selectionCount)
    }
}

// MARK: - Where the piece was

/// A document's sparks at the moment it is drawn at: what wears them, and
/// the top-level layer it is in as it stood at the moments before that they
/// are worked out from. Set only on the copy handed to the renderer.
public struct SparkSource: Hashable, Sendable {
    /// The top-level layer as it was drawn, `ageMS` before now.
    public struct Moment: Hashable, Sendable {
        public var ageMS: Int
        public var top: Layer
    }
    /// The layer wearing the effect.
    public var layer: UUID
    public var effect: SparksEffect
    public var seed: UInt64
    /// The document's moment, what a trail's flecks are counted from.
    public var atMS: Int
    /// Where a trail has been, now first.
    public var path: [Moment]
    /// Where each burst still alive went off, with a number of its own.
    public var bursts: [(Int, Moment)] { zip(burstNumbers, burstMoments).map { ($0, $1) } }
    var burstNumbers: [Int] = []
    var burstMoments: [Moment] = []

    func magnified(by scale: CGFloat) -> SparkSource {
        var out = self
        out.path = path.map { Moment(ageMS: $0.ageMS, top: $0.top.magnified(by: scale)) }
        out.burstMoments = burstMoments.map { Moment(ageMS: $0.ageMS, top: $0.top.magnified(by: scale)) }
        return out
    }
}

extension PhotonzDocument {
    /// Whether anything in it wears a trail or a burst that draws.
    public var hasSparks: Bool {
        allLayers.contains { $0.style.effects.contains { $0.sparks?.paints == true } }
    }

    /// `shown`, this document drawn at `ms`, told where everything wearing
    /// sparks has been. `stand` draws the top-level layer at an index as it
    /// is at another moment; `lapMS` is how long a picture's motion takes to
    /// come round again, and it is always coming round: its first moment
    /// still has the last lap's sparks in the air, so it loops with no seam.
    func withSparksShown(_ shown: PhotonzDocument, atMS ms: Int, lapMS: Int? = nil,
                         stand: (Int, Int) -> Layer) -> PhotonzDocument {
        guard shown.light?.real != nil, hasSparks else { return shown }
        var sources: [SparkSource] = []
        // Past moments are asked for by a trail and a burst alike.
        var kept: [Int: Layer] = [:]
        for (index, top) in layers.enumerated() {
            guard let now = shown.layers.first(where: { $0.id == top.id }), now.isVisible else { continue }
            kept = [ms: now]
            func at(_ when: Int) -> Layer {
                if let hit = kept[when] { return hit }
                let lapped = lapMS.map { when >= 0 || $0 <= 0 ? when : when % $0 + $0 } ?? when
                let made = stand(index, lapped)
                kept[when] = made
                return made
            }
            // `parent` says when a moment of the clock above plays, and
            // `keys` when the groups round a layer are keyed.
            func look(_ layer: Layer, _ seen: Layer?, opens: Int, keys: [SparkKey], parent: ((Int) -> Int?)?) {
                guard let seen, seen.isVisible else { return }
                let behind = layer.partTime?.shiftMS ?? 0
                let plays: (Int) -> Int? = { clock in
                    if layer.time != nil { return layer.documentTimeMS(atMotionClockMS: clock) }
                    return parent.map { $0(clock + behind) } ?? clock
                }
                let opens = max(opens, layer.time?.inMS ?? 0)
                let keys = keys + SparkKey.of(layer, plays: plays)
                for (place, effect) in layer.style.effects.enumerated() {
                    guard let sparks = effect.sparks, sparks.paints else { continue }
                    let life = Int((sparks.life * 1000).rounded())
                    var source = SparkSource(layer: layer.id, effect: sparks,
                                             seed: SparkRandom.seed(layer.id, place), atMS: ms, path: [])
                    switch sparks.kind {
                    case .trail:
                        let reach = lapMS == nil ? min(life, ms - opens) : life
                        guard reach > 0 else { continue }
                        // Moments of the clock, close enough together that a
                        // turn is a curve, and the keys themselves, so the
                        // shape left behind holds still as it fades.
                        let step = max(20, life / 36)
                        var moments = Set(stride(from: (ms - reach + step - 1) / step * step, to: ms, by: step))
                        moments.formUnion([ms, ms - reach])
                        moments.formUnion(SparkKey.moments(keys, from: ms - reach, to: ms, apart: max(20, life / 40), lapMS: lapMS))
                        source.path = moments.sorted(by: >).map { SparkSource.Moment(ageMS: ms - $0, top: at($0)) }
                    case .burst:
                        let times = layer.burstMomentsMS(sparks)
                        for (number, time) in times.enumerated() {
                            guard let fired = plays(time), fired >= opens else { continue }
                            var age = ms - fired
                            if let lapMS, lapMS > 0 { age = (age % lapMS + lapMS) % lapMS }
                            guard age >= 0, age < life else { continue }
                            source.burstNumbers.append(number)
                            source.burstMoments.append(SparkSource.Moment(ageMS: age, top: at(ms - age)))
                        }
                        guard !source.burstMoments.isEmpty else { continue }
                    }
                    sources.append(source)
                }
                guard layer.isGroup else { return }
                for child in layer.children {
                    look(child, seen.children.first { $0.id == child.id }, opens: opens, keys: keys, parent: plays)
                }
            }
            look(top, now, opens: 0, keys: [], parent: nil)
        }
        guard !sources.isEmpty else { return shown }
        var out = shown
        out.shownSparks = sources
        return out
    }
}

/// A key of a piece a trail is bent at: when it plays, and whether the piece
/// jumps there.
struct SparkKey: Hashable {
    var atMS: Int
    var jumps = false

    static func of(_ layer: Layer, plays: (Int) -> Int?) -> [SparkKey] {
        (layer.motions ?? []).filter(\.isOn).flatMap { motion in
            let keys = motion.keyframes
            return keys.indices.compactMap { k in
                let held = k > 0 && motion.segmentCurve(leaving: keys[k - 1], arriving: keys[k]) == .steps(1)
                return plays(keys[k].atMS).map { SparkKey(atMS: $0, jumps: held) }
            }
        }
    }

    /// The moments to look at between `from` and `to`: one key every `apart`
    /// of the document's clock at most, with the moment before it where the
    /// piece jumps, and both sides of a lap. Picked by the clock rather than
    /// by how long ago it was, so the same ones are picked as a trail ages.
    static func moments(_ keys: [SparkKey], from: Int, to: Int, apart: Int, lapMS: Int?) -> Set<Int> {
        var all = keys
        if let lapMS, lapMS > 0 {
            let first = Int((Double(from) / Double(lapMS)).rounded(.down))
            all = (first...max(first, to / lapMS)).flatMap { lap in
                [SparkKey(atMS: lap * lapMS, jumps: true)] + keys.filter { (0...lapMS).contains($0.atMS) }
                    .map { SparkKey(atMS: $0.atMS + lap * lapMS, jumps: $0.jumps) }
            }
        }
        var out: Set<Int> = [], taken: Set<Int> = []
        for key in all.sorted(by: { ($0.jumps ? 0 : 1, $0.atMS) < ($1.jumps ? 0 : 1, $1.atMS) }) where key.atMS > from && key.atMS < to {
            guard taken.insert(Int((Double(key.atMS) / Double(apart)).rounded(.down))).inserted else { continue }
            out.insert(key.atMS)
            if key.jumps { out.insert(key.atMS - 1) }
        }
        return out.filter { $0 > from }
    }
}

// MARK: - The sparks themselves

/// Where a piece was in the room, and how far it reached each way, when a
/// spark left it. Metres.
public struct SparkOrigin: Hashable, Sendable {
    public var position: Vec3
    public var half: Vec3

    public init(position: Vec3, half: Vec3) {
        self.position = position
        self.half = half
    }

    /// `point`, or where it leaves the piece going `way` if it is inside: a
    /// light in there would light nothing but the piece.
    func clear(_ point: Vec3, toward way: Vec3) -> Vec3 {
        let off = point - position
        guard abs(off.x) < half.x * 1.2, abs(off.y) < half.y * 1.2, abs(off.z) < half.z * 1.2 + 1e-6 else { return point }
        let d = way.length > 1e-6 ? way.normalized : Vec3(0, 0, 1)
        let out = min(abs(d.x) > 1e-6 ? half.x / abs(d.x) : .infinity, abs(d.y) > 1e-6 ? half.y / abs(d.y) : .infinity,
                      abs(d.z) > 1e-6 ? half.z / abs(d.z) : .infinity)
        return out.isFinite ? position + d * (out * 1.25) : point
    }

    func toward(_ other: SparkOrigin, _ t: Double) -> SparkOrigin {
        SparkOrigin(position: position + (other.position - position) * t, half: half + (other.half - half) * t)
    }
}

/// One streak of light in the room, from where it is to where it was: a
/// spark smeared along the way it flew, or a length of a trail.
public struct LitSpark: Hashable, Codable, Sendable {
    public var from: Vec3
    public var to: Vec3
    public var fromRadius: Double
    public var toRadius: Double
    /// How much light it gives off at each end, beside a lit panel's 1.
    public var fromLight: Double
    public var toLight: Double
    /// Its colour as written, 0 to 1 red, green and blue.
    public var rgb: Vec3
    /// A length of a trail: it runs into the next with no seam.
    public var isTrail: Bool
}

/// A light standing in for the sparks round it, so they light what is near.
public struct LitSparkLight: Hashable, Codable, Sendable {
    public var position: Vec3
    public var rgb: Vec3
    public var intensity: Double
    public var radius: Double
}

/// Every spark in a room at a moment.
public struct LitSparks: Hashable, Codable, Sendable {
    public var streaks: [LitSpark] = []
    public var lights: [LitSparkLight] = []
    public init() {}

    public var isEmpty: Bool { streaks.isEmpty }
    /// The most drawn at once.
    public static let most = 4000
    /// The most lights they stand in the room, brightest first.
    public static let mostLights = 24

    public mutating func add(_ other: LitSparks) {
        streaks = Array((streaks + other.streaks).prefix(Self.most))
        lights = Array((lights + other.lights).sorted { $0.intensity > $1.intensity }.prefix(Self.mostLights))
    }
}

/// A fixed run of random numbers, the same on every Mac and every launch.
struct SparkRandom {
    private var rng: DustRandom
    init(_ seed: UInt64, _ a: Int, _ b: Int = 0) {
        rng = DustRandom(seed: seed ^ (UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15)
                                 ^ (UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F))
        _ = rng.next()
    }
    mutating func unit() -> Double { rng.unit() }
    /// A way, every one as likely.
    mutating func way() -> Vec3 {
        let z = 1 - 2 * unit(), a = 2 * Double.pi * unit(), r = max(0, 1 - z * z).squareRoot()
        return Vec3(r * cos(a), z, r * sin(a))
    }

    static func seed(_ id: UUID, _ place: Int) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        withUnsafeBytes(of: id.uuid) { for byte in $0 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 } }
        return hash ^ (UInt64(place) &* 0xFF51_AFD7_ED55_8CCD)
    }
}

extension SparksEffect {
    /// How far one at full spread flies off a burst in its first second,
    /// were nothing to slow it, in metres: the lit wall is three high.
    static let burstSpeed = 7.0, trailSpeed = 2.6
    /// How quickly the air slows it, and how hard full gravity pulls.
    static let drag = 3.2, pull = 5.0
    /// How long the shutter that smears a spark is open, in seconds.
    static let shutter = 1.0 / 20
    /// A spark's size on a piece a hand wide, in metres.
    static let sparkRadius = 0.0085
    /// How much light on what is near one lit panel's worth of sparks throws.
    static let lightPerSpark = 0.006, lightPerTrail = 0.16

    /// How much light is left in one `u` of the way through its life: full
    /// as it leaves, gone by the end, never switched off.
    static func glow(_ u: Double) -> Double { u <= 0 ? 1 : u >= 1 ? 0 : pow(1 - u, 1.5) }
    static func size(_ u: Double) -> Double { u <= 0 ? 1 : u >= 1 ? 0 : pow(1 - u, 0.6) }

    /// Its colour as it cools: what it burns at to begin with, then deeper, as
    /// metal goes from yellow to red. Any colour deepens its own way.
    static func cooled(_ rgb: Vec3, _ u: Double) -> Vec3 {
        let most = max(rgb.x, rgb.y, rgb.z), deeper = 1 + 1.4 * min(max(u, 0), 1)
        guard most > 0 else { return rgb }
        func ink(_ v: Double) -> Double { most * pow(v / most, deeper) }
        return Vec3(ink(rgb.x), ink(rgb.y), ink(rgb.z))
    }

    /// Where one is `age` seconds after leaving `start` at `speed`: slowed by
    /// the air, pulled down, and bounced once off a floor.
    func flown(_ start: Vec3, _ speed: Vec3, _ age: Double, floor: Double?, radius: Double) -> Vec3 {
        let k = Self.drag
        var p = start + speed * ((1 - exp(-k * age)) / k)
        p.y -= gravity / 100 * Self.pull * age * age / 2
        if let floor, p.y < floor + radius, start.y >= floor {
            p.y = floor + radius + (floor + radius - p.y) * 0.3
        }
        return p
    }

    /// The trail at a moment, from where the piece has been: `path`'s ages in
    /// seconds, now first.
    func trail(_ path: [(age: Double, at: SparkOrigin)], atSeconds now: Double, floor: Double?,
               seed: UInt64) -> LitSparks {
        var out = LitSparks()
        guard paints, let head = path.first, path.count > 1, let oldest = path.last else { return out }
        let rgb = LitColor.rgb(colorHex)
        // The ribbon: as thick as the piece is small, thinning to nothing.
        let wide = min(max(min(head.at.half.x, head.at.half.y) * 0.6, 0.006), 0.06)
        func share(_ age: Double) -> Double { min(max(age / life, 0), 1) }
        var parts = [(light: Double, middle: Vec3)](repeating: (0, .zero), count: 3)
        for (a, b) in zip(path, path.dropFirst()) {
            let run = (a.at.position - b.at.position).length
            // Nothing that flies goes that far in a thousandth of a second: it
            // jumped, at a held key or a loop's lap.
            guard run > 1e-5, b.age - a.age > 0.0015 || run < 0.05 else { continue }
            let u0 = share(a.age), u1 = share(b.age)
            let l0 = brightness * 0.5 * pow(1 - u0, 1.8), l1 = brightness * 0.5 * pow(1 - u1, 1.8)
            out.streaks.append(LitSpark(from: a.at.position, to: b.at.position,
                                        fromRadius: wide * (1 - 0.85 * u0), toRadius: wide * (1 - 0.85 * u1),
                                        fromLight: l0, toLight: l1, rgb: rgb, isTrail: true))
            let light = (l0 + l1) / 2 * run, at = (a.at.position + b.at.position) * 0.5
            let third = min(Int(u0 * 3), 2)
            parts[third] = (parts[third].light + light, parts[third].middle + at * light)
        }
        let last = path.first { ($0.at.position - head.at.position).length > 1e-3 }?.at.position ?? oldest.at.position
        for part in parts where part.light > 0 {
            out.lights.append(LitSparkLight(position: head.at.clear(part.middle * (1 / part.light), toward: last - head.at.position),
                                            rgb: rgb, intensity: part.light * Self.lightPerTrail, radius: max(wide, 0.02)))
        }
        // The flecks it sheds, one every so often by the clock, each born
        // where the piece was then.
        func origin(_ age: Double) -> (SparkOrigin, speed: Double)? {
            guard age >= 0, age <= oldest.age else { return nil }
            for (a, b) in zip(path, path.dropFirst()) where age <= b.age {
                let gap = max(b.age - a.age, 1e-6)
                return (a.at.toward(b.at, (age - a.age) / gap), (a.at.position - b.at.position).length / gap)
            }
            return nil
        }
        let every = life / max(amount.rounded(), 1)
        let newest = Int((now / every).rounded(.down))
        let fleck = Self.fleck(for: head.at)
        for k in 0...Int(amount.rounded()) {
            let number = newest - k
            let age = now - Double(number) * every
            var r = SparkRandom(seed, number)
            let lives = life * (0.55 + 0.45 * r.unit())
            guard number >= 0, age < lives, let (from, speed) = origin(age) else { continue }
            // One standing still sheds nothing.
            let moving = min(speed / 0.15, 1)
            guard moving > 0.02 else { continue }
            let way = r.way()
            let start = from.position + Vec3(way.x * from.half.x, way.y * from.half.y, way.z * from.half.z) * 0.5
            out.streaks.append(streak(start: start, speed: r.way() * (Self.trailSpeed * spread / 100 * (0.3 + 0.7 * r.unit())),
                                      age: age, lives: lives, radius: fleck * (0.6 + 0.7 * r.unit()),
                                      light: brightness * moving, floor: floor, rgb: rgb))
        }
        return out
    }

    /// One burst, `age` seconds after it went off from `origin`.
    func burst(from origin: SparkOrigin, age: Double, number: Int, floor: Double?, seed: UInt64) -> LitSparks {
        var out = LitSparks()
        guard paints, age >= 0, age < life else { return out }
        let rgb = LitColor.rgb(colorHex)
        let fleck = Self.fleck(for: origin)
        var groups = [(light: Double, middle: Vec3)](repeating: (0, .zero), count: 3)
        for k in 0..<Int(amount.rounded()) {
            var r = SparkRandom(seed, number + 1, k + 1)
            let lives = life * (0.5 + 0.5 * r.unit())
            var way = r.way()
            // A little more up than down, as sparks off a blow are.
            way = (way + Vec3(0, 0.3, 0)).normalized
            let speed = Self.burstSpeed * spread / 100 * (0.3 + 0.7 * r.unit())
            // Most are fine, a few are fat.
            let size = fleck * (0.55 + 0.9 * pow(r.unit(), 2))
            guard age < lives else { continue }
            let start = origin.position + Vec3(way.x * origin.half.x, way.y * origin.half.y, way.z * origin.half.z) * 1.05
            let made = streak(start: start, speed: way * speed, age: age, lives: lives, radius: size,
                              light: brightness, floor: floor, rgb: rgb)
            out.streaks.append(made)
            // By which way they went, a third of the way round each.
            let third = min(max(Int((atan2(way.y, way.x) / (2 * .pi) + 0.5) * 3), 0), 2)
            let light = made.fromLight * made.fromRadius / max(fleck, 1e-6)
            groups[third] = (groups[third].light + light, groups[third].middle + made.from * light)
        }
        for group in groups where group.light > 0 {
            let at = group.middle * (1 / group.light)
            out.lights.append(LitSparkLight(position: origin.clear(at, toward: at - origin.position), rgb: rgb,
                                            intensity: group.light * Self.lightPerSpark, radius: 0.03))
        }
        return out
    }

    /// How big a spark off a piece is: a little bigger off a big one.
    static func fleck(for origin: SparkOrigin) -> Double {
        sparkRadius * min(max((max(origin.half.x, origin.half.y) / 0.1).squareRoot(), 0.7), 1.8)
    }

    private func streak(start: Vec3, speed: Vec3, age: Double, lives: Double, radius: Double, light: Double,
                        floor: Double?, rgb: Vec3) -> LitSpark {
        let u = age / lives, r = radius * Self.size(u)
        let now = flown(start, speed, age, floor: floor, radius: radius)
        let was = flown(start, speed, max(age - Self.shutter, 0), floor: floor, radius: radius)
        return LitSpark(from: now, to: was, fromRadius: r, toRadius: r * 0.3,
                        fromLight: light * Self.glow(u), toLight: light * Self.glow(u) * 0.3, rgb: Self.cooled(rgb, u), isTrail: false)
    }
}

extension SparkSource {
    /// Its sparks in the room: `origin` says where the piece was, given the
    /// top-level layer at a moment; `floor` is how high the floor stands.
    public func sparks(floor: Double?, origin: (Moment) -> SparkOrigin?) -> LitSparks {
        var out = LitSparks()
        switch effect.kind {
        case .trail:
            let path = path.compactMap { moment in origin(moment).map { (age: Double(moment.ageMS) / 1000, at: $0) } }
            out = effect.trail(path, atSeconds: Double(atMS) / 1000, floor: floor, seed: seed)
        case .burst:
            for (number, moment) in bursts {
                guard let from = origin(moment) else { continue }
                out.add(effect.burst(from: from, age: Double(moment.ageMS) / 1000, number: number, floor: floor,
                                     seed: seed))
            }
        }
        return out
    }
}

// MARK: - Where a piece was, in the room

/// The lit room as sparks see it: where each piece stands now, and so where
/// it stood at the moments before, worked out from how far its frame, depth
/// and turn were from what they are. The place it stands now is the room's
/// own, so a trail always starts at the piece as it is drawn.
public struct SparkStage {
    /// One piece as it stands now: the member of the document it is, and
    /// the piece and solid it was stood as.
    public struct Stood {
        public var member: LitMember
        public var piece: LitStagePiece
        public var solid: LitSolid

        public init(member: LitMember, piece: LitStagePiece, solid: LitSolid) {
            self.member = member
            self.piece = piece
            self.solid = solid
        }
    }

    let canvas: CGSize
    let unit: Double, eye: Double, standing: Double
    let stood: [UUID: Stood]
    /// The middle and half size of a part (or group of parts) of a model as
    /// it was built, from the middle of the model's box, in its own units.
    let partBox: (Layer, UUID) -> (middle: Vec3, half: Vec3, modelMiddle: Vec3)?

    public init(canvas: CGSize, light: SceneLight, view: SceneCamera?, stood: [UUID: Stood],
                partBox: @escaping (Layer, UUID) -> (middle: Vec3, half: Vec3, modelMiddle: Vec3)? = { _, _ in nil }) {
        self.canvas = canvas
        unit = LitStage.metresPerPoint(canvas)
        eye = LitStage.eyeDistance(for: view)
        standing = LitStage.standingPoints(light: light, canvas: canvas) * unit
        self.stood = stood
        self.partBox = partBox
    }

    /// Where what wears `source` was at `moment`, or nil where it was not
    /// there at all.
    public func origin(of source: SparkSource, at moment: SparkSource.Moment) -> SparkOrigin? {
        var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)
        // As it stands now: a group that has landed flat is one card, and was
        // one a moment ago for this, however it was turned.
        let apart: (Layer) -> Bool = { $0.isGroup && stood[$0.id] == nil }
        for member in PhotonzDocument.litMembers(of: moment.top, canvas: canvas, apart: apart) {
            guard let now = stood[member.layer.id], member.layer.isVisible, !member.fade.isGone else { continue }
            guard let wears = Self.box(of: source.layer, in: member) else { continue }
            guard let made = origin(member, now: now, box: wears, part: source.effect.part) else { continue }
            lo = Vec3(min(lo.x, made.position.x - made.half.x), min(lo.y, made.position.y - made.half.y),
                      min(lo.z, made.position.z - made.half.z))
            hi = Vec3(max(hi.x, made.position.x + made.half.x), max(hi.y, made.position.y + made.half.y),
                      max(hi.z, made.position.z + made.half.z))
        }
        guard lo.x.isFinite, hi.x.isFinite, lo.x <= hi.x else { return nil }
        return SparkOrigin(position: (lo + hi) * 0.5, half: (hi - lo) * 0.5)
    }

    /// The part of `member`'s own canvas space the layer called `id` covers:
    /// all of it when the member is that layer or inside it, the layer's own
    /// box when it is drawn inside the member's card, nil when it is neither.
    static func box(of id: UUID, in member: LitMember) -> CGRect? {
        // A plain group has no box of its own: it is as big as what it holds.
        func reach(_ layer: Layer, _ frame: CGRect) -> CGRect {
            guard layer.isGroup, frame.width <= 0 || frame.height <= 0 else { return frame }
            let held = layer.children.filter(\.isVisible).map { reach($0, $0.frame.offsetBy(dx: frame.minX, dy: frame.minY)) }
            return held.dropFirst().reduce(held.first ?? frame) { $0.union($1) }
        }
        if member.layer.id == id || member.drawnInside.contains(id) { return reach(member.layer, member.layer.frame) }
        func find(_ layers: [Layer], _ at: CGPoint) -> CGRect? {
            for layer in layers {
                let frame = layer.frame.offsetBy(dx: at.x, dy: at.y)
                if layer.id == id { return layer.isVisible ? reach(layer, frame) : nil }
                if let hit = find(layer.children, frame.origin) { return hit }
            }
            return nil
        }
        return find(member.layer.children, member.layer.frame.origin)
    }

    private func origin(_ was: LitMember, now: Stood, box: CGRect, part: UUID?) -> SparkOrigin? {
        // Where it stands before its groups carry it, now...
        let moves = now.piece.carried
        var still = now.solid
        if !moves.isEmpty {
            if let solid = now.piece.solid {
                guard let made = LitStage.standSolid(solid, piece: now.piece, frame: now.piece.frame.standardized,
                                                     canvas: canvas, unit: unit, standing: standing, eye: eye) else { return nil }
                still = made
            } else {
                still = LitStage.standCard(now.piece, frame: now.piece.frame.standardized, canvas: canvas, unit: unit,
                                           standing: standing, eye: eye).card
            }
        }
        let off = moves.isEmpty ? .zero
            : now.solid.position - LitStage.carry(still, by: moves, canvas: canvas, unit: unit, standing: standing,
                                                  eye: eye).position
        // ...and then: as much across, up and toward the eye as its frame
        // and depth have moved, each point on its own line to the eye.
        let here = now.member.layer, then = was.layer
        // A card's middle is its picture's, which can be the whole canvas; a
        // solid is laid out in its layer's frame.
        let drawn = now.piece.solid == nil ? now.piece.frame.standardized : here.frame
        let s0 = max((eye - still.position.z) / eye, 1e-6)
        let z = min(still.position.z + ((then.turn3D?.depth ?? 0) - (here.turn3D?.depth ?? 0)) * unit, eye * 0.8)
        let s = (eye - z) / eye
        var past = still
        past.position = Vec3((still.position.x / s0 + Double(box.midX - drawn.midX) * unit) * s,
                             (still.position.y / s0 - Double(box.midY - drawn.midY) * unit) * s, z)
        if now.piece.solid != nil {
            let pose = then.modelPose
            past.rotation = Vec3(-pose.rotationX, pose.rotationY, -then.flatTurnDegrees)
        }
        let grew = now.piece.solid == nil || drawn.width <= 0 || drawn.height <= 0 ? s / s0
            : Double(min(box.width / drawn.width, box.height / drawn.height)) * s / s0
        var point = Vec3.zero
        var half = LightHalf.of(past) * grew
        if now.piece.solid == nil {
            half = Vec3(Double(box.width) / 2 * unit * (eye - still.position.z) / eye,
                        Double(box.height) / 2 * unit * (eye - still.position.z) / eye, 0) * grew
        }
        // A part that is not there (the look pasted onto another piece, or the
        // part taken away) is the whole piece.
        if let part, then.model?.modeled?.partTree.node(part) != nil {
            guard case let .mesh(_, size) = past.shape, let extent = now.piece.solid?.extent,
                  let at = partBox(here, part) else { return nil }
            let scale = extent.x > 0 ? size.x / extent.x : extent.y > 0 ? size.y / extent.y : 1
            let modeled = then.model?.modeled
            let poses = modeled?.shownPoses ?? [:]
            // A group of parts goes with a part in it: one with no keys of
            // its own, where there is one, so it is the group's own move.
            let keyed = Set((modeled?.partKeys ?? []).map(\.part))
            let inside = modeled?.partTree.parts(in: part).map(\.id) ?? []
            let own = poses[part] ?? (inside.filter { !keyed.contains($0) } + inside).lazy.compactMap { poses[$0] }.first
            if let own, own.opacity <= 0.01 { return nil }
            point = ((own ?? .identity).apply(at.middle) - at.modelMiddle) * (scale * grew)
            half = at.half * (scale * grew)
        }
        // Its turned box's reach each way.
        let carried = LitStage.carry(past, by: was.carried, canvas: canvas, unit: unit, standing: standing, eye: eye)
        let (r0, r1, r2) = carried.rotationRows
        func reach(_ r: Vec3) -> Double { abs(r.x) * half.x + abs(r.y) * half.y + abs(r.z) * half.z }
        return SparkOrigin(position: carried.toWorld(point) + off, half: Vec3(reach(r0), reach(r1), reach(r2)))
    }
}

private enum LightHalf {
    static func of(_ solid: LitSolid) -> Vec3 {
        switch solid.shape {
        case let .cutout(w, h): Vec3(w / 2, h / 2, 0)
        case let .mesh(_, size): size * 0.5
        case let .box(size, _): size * 0.5
        case let .extrudedText(_, _, h, d, _): Vec3(h / 2, h / 2, d / 2)
        }
    }
}

extension PhotonzDocument {
    /// Every spark in the room at the moment this document is drawn at.
    public func litSparks(in stage: SparkStage, floor: Double?) -> LitSparks? {
        guard let shownSparks, !shownSparks.isEmpty else { return nil }
        var out = LitSparks()
        for source in shownSparks { out.add(source.sparks(floor: floor) { stage.origin(of: source, at: $0) }) }
        return out.isEmpty ? nil : out
    }
}
