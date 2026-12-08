import Foundation

// How loud the mix gets, and what stops it running past what a file can hold
// (`docs/design/video-audio.md` §9).
//
// Sound adds up. Three things playing at the level they were recorded at are
// three times full scale where they overlap, and a sound file has no room for
// that: everything past the top is clipped off flat, which is not three sounds
// any more, it is noise. Before this existed the app said nothing about it —
// no meter, no mark on the export, and a written file you only found out about
// by listening to it.
//
// **One piece of arithmetic answers all of that**, and it is the same rule the
// rest of this module lives by: there is ONE plan (`PhotonzDocument.audioMix()`)
// and everything reads it rather than working anything out. Here the plan is
// read twice:
//
// * `reading(of:peaks:)` walks the whole mix and says the loudest it ever gets,
//   where that happens, and by how much it is over. That is what marks an
//   export before it is written.
// * `level(of:peaks:atMS:)` says how loud it is at ONE moment, which is what
//   the meter in the transport draws — so the meter moves while you drag the
//   playhead, not only while it plays, and it can be checked by a test.
//
// And `limited(_:peaks:)` hands back the same plan held under the ceiling, so
// the player and the exporter are both given a mix that cannot clip. Trimming
// an already-trimmed mix changes nothing, which is what lets it be applied
// wherever the plan is read without anybody having to track whether it was
// applied already.
//
// **It measures the sound, not the fader.** A layer at full level playing a
// quiet recording is quiet, and the only way to know that is to look at the
// shape of the file — which the app has already read to draw the waveform
// (`Waveform`). A file whose shape has not landed yet is counted as full
// scale, which is the safe way round: the guess is quieter than the truth,
// never louder.
//
// **It is a worst case, deliberately.** Peaks are summed rather than combined
// by power, so two sounds that happen to line up are assumed to line up. A
// ceiling that holds only for sounds that disagree is not a ceiling.

/// How loud a mix gets, and what it would take to keep it inside a file.
public struct AudioHeadroom: Hashable, Sendable {

    /// The loudest a written file is allowed to get: full scale, and not a
    /// fraction under it.
    ///
    /// Deliberately not "full scale minus a decibel for safety". A recording
    /// that already peaks at full scale is a perfectly legal file, and a
    /// ceiling under it would pull that file down on the way out for no reason
    /// anybody could hear or asked for. The rule is the plain one: a mix is
    /// allowed to reach the top and is not allowed to go past it.
    public static let ceiling: Double = 1

    /// The quietest the meter draws before it reads as silence.
    static let meterFloorDB: Double = -48

    /// The loudest the meter can draw, which is as loud as a fader goes.
    static let meterTopDB: Double = 6

    /// The loudest the mix ever gets. One is full scale; more than one is more
    /// than a file can hold.
    public let peak: Double
    /// The moment it gets there, on the document's own clock.
    public let atMS: Int
    /// How many of the sounds in the mix had no shape read yet and so were
    /// counted at full scale. Nought once the waveforms have landed.
    public let assumedFiles: Int
    /// The stretches that are over and how far each is brought down, in order
    /// and none touching. Empty where the mix fits.
    public let holds: [AudioHeadroomHold]

    public init(peak: Double, atMS: Int, assumedFiles: Int, holds: [AudioHeadroomHold] = []) {
        self.peak = peak.isFinite ? max(0, peak) : 0
        self.atMS = max(0, atMS)
        self.assumedFiles = max(0, assumedFiles)
        self.holds = holds
    }

    /// Whether this mix would be clipped if it were written as it stands.
    ///
    /// The slack is there so a mix that has already been held down to the
    /// ceiling does not read as over on the way back through.
    public var isOver: Bool { peak > Self.ceiling + 1e-9 }

    /// What the loudest stretch is multiplied by to bring it inside the
    /// ceiling: the deepest of the `holds`. One where it already fits.
    public var trim: Double {
        guard isOver, peak > 0 else { return 1 }
        return Self.ceiling / peak
    }

    /// The loudest moment in decibels, or nil where nothing makes a sound.
    public var peakDB: Double? {
        guard peak > 0 else { return nil }
        return 20 * log10(peak)
    }

    /// How far past the ceiling it goes, in decibels. Nil where it fits.
    public var overByDB: Double? {
        guard isOver else { return nil }
        return 20 * log10(peak / Self.ceiling)
    }

    /// What the transport and the export notice say, in plain words.
    public var label: String {
        guard let peakDB else { return "Silent" }
        if let overByDB {
            return String(format: "The mix is %.1f dB over and is being held down", overByDB)
        }
        return String(format: "The mix peaks at %.1f dB", peakDB)
    }

    // MARK: - Reading the plan

    /// The loudest the whole mix ever gets, and where.
    ///
    /// Walked in the same twenty millisecond buckets a waveform is kept in, so
    /// the answer is exactly as fine-grained as the shape it is read off and
    /// costs one pass over the sound in the document. Anyone asking after every
    /// edit keeps an `AudioHeadroomReader` instead, which reads only what the
    /// edit changed.
    public static func reading(of mix: [AudioMixSegment],
                               peaks: [UUID: Waveform]) -> AudioHeadroom {
        var reader = AudioHeadroomReader()
        return reader.reading(of: mix, peaks: peaks)
    }

    /// How loud the mix is at one moment: everything laid over it, added up.
    public static func level(of mix: [AudioMixSegment], peaks: [UUID: Waveform],
                             atMS ms: Int) -> Double {
        var total: Double = 0
        for segment in mix where segment.contains(ms: ms) {
            total += level(of: segment, shape: shape(of: segment, in: peaks), peaks: peaks, atMS: ms)
        }
        return total
    }

    /// The shape of the file a segment plays, or nil where it has not been read
    /// yet and the segment is to be counted at full scale.
    private static func shape(of segment: AudioMixSegment,
                              in peaks: [UUID: Waveform]) -> Waveform? {
        guard let shape = peaks[segment.sound.id], !shape.isEmpty else { return nil }
        return shape
    }

    /// One piece at one moment: how loud its file is where it is being read
    /// from, times how loud its level says it should play.
    private static func level(of segment: AudioMixSegment, shape: Waveform?, peaks: [UUID: Waveform],
                              atMS ms: Int) -> Double {
        let gain = segment.gain(atMS: ms)
        guard gain > 0 else { return 0 }
        // A piece sped up reads further into its file than it has been playing
        // for, which is exactly what makes its waveform draw the part it plays.
        let into = max(0, ms - segment.startMS)
        let speed = Double(max(1, segment.speedPercent)) / 100
        let sourceMS = segment.sourceInMS + Int(Double(into) * speed)
        if segment.stems != nil, let share = stemPeak(segment, shapes: peaks, sourceMS: sourceMS) {
            return gain * share
        }
        guard let shape else { return gain }
        return gain * Double(shape.peak(atSourceMS: sourceMS))
    }

    /// A stem's loudness at a point of its file, as its share of its take's
    /// there: the take's peak times this stem's peak over all its stems'.
    /// Stems that add up to the take at one level then read as loud as the
    /// take, where their own peaks added would read up to four times louder
    /// (`SoundStems.swift`). Nil until the take and every stem have been read.
    static func stemPeak(_ segment: AudioMixSegment, shapes: [UUID: Waveform], sourceMS: Int) -> Double? {
        guard let stems = segment.stems, let whole = shapes[stems.whole.id], !whole.isEmpty else { return nil }
        var total = 0.0, own = 0.0
        for part in stems.parts {
            guard let shape = shapes[part.id], !shape.isEmpty else { return nil }
            let peak = Double(shape.peak(atSourceMS: sourceMS))
            total += peak
            if part.id == segment.sound.id { own = peak }
        }
        guard total > 0 else { return 0 }
        return Double(whole.peak(atSourceMS: sourceMS)) * own / total
    }

    // MARK: - Holding it down

    /// The same plan, quiet enough to be written.
    ///
    /// A mix that already fits comes back untouched: nothing is ever quietly
    /// turned down. Where it is over, everything playing THERE is brought down
    /// by the same number, so the balance between the sounds at that moment
    /// survives, and it glides down just before and back up after
    /// (`AudioHeadroomHold`). Everywhere else is left exactly as mixed.
    ///
    /// Until 2026-12-08 the whole mix came down by its worst moment: a 1.7 s
    /// transition whoosh over a reel's music held the music 3 dB down for all
    /// thirty seconds, and turning the music up changed nothing anybody could
    /// hear, because the trim grew with it (`a-short-transition-sound-no-
    /// longer-turns-a-whole`).
    public static func limited(_ mix: [AudioMixSegment],
                               peaks: [UUID: Waveform]) -> [AudioMixSegment] {
        limited(mix, by: reading(of: mix, peaks: peaks))
    }

    /// The same plan held down where this reading says it is over.
    public static func limited(_ mix: [AudioMixSegment], by headroom: AudioHeadroom) -> [AudioMixSegment] {
        let holds = headroom.holds
        guard !holds.isEmpty else { return mix }
        return mix.map { held($0, by: holds) }
    }

    /// One segment with every hold it plays under laid over its own level.
    static func held(_ segment: AudioMixSegment, by holds: [AudioHeadroomHold]) -> AudioMixSegment {
        let touching = holds.filter { $0.reachFromMS < segment.endMS && $0.reachToMS > segment.startMS }
        guard !touching.isEmpty else { return segment }
        let ramps = segment.ramps.isEmpty
            ? [AudioGainRamp(fromMS: segment.startMS, toMS: segment.endMS, fromGain: 1, toGain: 1)]
            : segment.ramps
        let corners = touching.flatMap(\.cornersMS)
        var out: [AudioGainRamp] = []
        for ramp in ramps {
            // Cut where a hold bends, so the hold is followed exactly: flat
            // under its held stretch and a straight glide either side.
            var points = [ramp.fromMS]
            points += corners.filter { $0 > ramp.fromMS && $0 < ramp.toMS }.sorted()
            points.append(ramp.toMS)
            if ramp.toMS == ramp.fromMS {
                let gain = AudioHeadroomHold.gain(atMS: ramp.fromMS, under: touching)
                out.append(AudioGainRamp(fromMS: ramp.fromMS, toMS: ramp.toMS,
                                         fromGain: ramp.fromGain * gain, toGain: ramp.toGain * gain))
                continue
            }
            for (from, to) in zip(points, points.dropFirst()) where to > from {
                out.append(AudioGainRamp(
                    fromMS: from, toMS: to,
                    fromGain: ramp.gain(atMS: from) * AudioHeadroomHold.gain(atMS: from, under: touching),
                    toGain: ramp.gain(atMS: to) * AudioHeadroomHold.gain(atMS: to, under: touching)))
            }
        }
        return AudioMixSegment(
            layerID: segment.layerID, sound: segment.sound,
            startMS: segment.startMS, lengthMS: segment.lengthMS,
            sourceInMS: segment.sourceInMS, sourceLengthMS: segment.sourceLengthMS,
            speedPercent: segment.speedPercent, ramps: out,
            voice: segment.voice, stems: segment.stems)
    }

    // MARK: - Drawing it

    /// Where a level sits on the meter, nought at the bottom and one at the top.
    ///
    /// In decibels rather than straight gain, because straight gain spends
    /// three quarters of the meter on the top six decibels and leaves a voice
    /// at a sensible level sitting on the floor. Forty eight decibels of range
    /// puts the ceiling a little under the top and gives the quiet end
    /// somewhere to move.
    public static func meterFraction(ofLevel level: Double) -> Double {
        guard level > 0, level.isFinite else { return 0 }
        let dB = 20 * log10(level)
        let through = (dB - meterFloorDB) / (meterTopDB - meterFloorDB)
        return min(max(0, through), 1)
    }
}

/// One stretch of a mix that is over, and how far it is brought down there:
/// a level line from one at its start, down under the loud moments, and back
/// to one at its end.
///
/// It follows the sound the way a limiter does: each twenty milliseconds is
/// brought down only as far as it needs (`AudioHeadroom.ceiling` over what it
/// adds up to), the level starts down a little ahead of a loud moment and
/// climbs back as fast as `releaseDBPerSecond` allows once it has passed. A
/// hit over music is held at its first crack and lets the music back up as
/// its tail dies away; a hold as deep as the crack for the hit's whole length
/// flattened it, and a watch heard no hit at all (2026-12-08).
public struct AudioHeadroomHold: Hashable, Sendable {
    /// How fast the level may come down ahead of a loud moment, in decibels
    /// per twenty milliseconds: a few buckets of warning, never a step.
    public static let attackDBPerBucket = 3.0
    /// How fast it climbs back once a loud moment has passed.
    public static let releaseDBPerSecond = 30.0

    /// Where the level bends, in order: the first and last at one.
    public let points: [Point]

    public struct Point: Hashable, Sendable {
        public let ms: Int
        public let gain: Double
        public init(ms: Int, gain: Double) {
            self.ms = ms
            self.gain = gain.isFinite ? min(max(0, gain), 1) : 1
        }
    }

    public init(points: [Point]) { self.points = points }

    /// Where the level first leaves one and last comes back to it.
    public var fromMS: Int { points.first?.ms ?? 0 }
    public var toMS: Int { points.last?.ms ?? 0 }
    /// The deepest it goes.
    public var gain: Double { points.map(\.gain).min() ?? 1 }

    var reachFromMS: Int { fromMS }
    var reachToMS: Int { toMS }
    var cornersMS: [Int] { points.map(\.ms) }

    /// This hold's level at a moment: one outside it.
    public func gain(atMS ms: Int) -> Double {
        guard let first = points.first, let last = points.last, ms > first.ms, ms < last.ms else { return 1 }
        var low = 0, high = points.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if points[mid].ms <= ms { low = mid } else { high = mid }
        }
        let a = points[low], b = points[high]
        guard b.ms > a.ms else { return min(a.gain, b.gain) }
        return a.gain + (b.gain - a.gain) * Double(ms - a.ms) / Double(b.ms - a.ms)
    }

    /// The level every hold together sets at a moment: the lowest of them.
    public static func gain(atMS ms: Int, under holds: [AudioHeadroomHold]) -> Double {
        holds.reduce(1) { min($0, $1.gain(atMS: ms)) }
    }

    /// The holds a mix needs, from how loud each twenty millisecond bucket of
    /// it adds up to (`AudioHeadroomReader`).
    static func holds(sums: UnsafeBufferPointer<Double>, ceiling: Double) -> [AudioHeadroomHold] {
        let slack = 1e-9
        guard sums.contains(where: { $0 > ceiling + slack }) else { return [] }
        let count = sums.count
        // What each bucket needs, then the climb back after a loud one and the
        // warning ahead of it.
        var g = [Double](repeating: 1, count: count)
        let release = pow(10, releaseDBPerSecond * Double(Waveform.bucketMS) / 1000 / 20)
        let attack = pow(10, attackDBPerBucket / 20)
        var previous = 1.0
        for b in 0..<count {
            let need = sums[b] > ceiling + slack ? ceiling / sums[b] : 1
            previous = min(need, previous * release, 1)
            g[b] = previous
        }
        var next = 1.0
        for b in stride(from: count - 1, through: 0, by: -1) {
            next = min(g[b], next * attack, 1)
            g[b] = next
        }
        // The level at each bucket's edge is the lower of the two buckets it
        // joins, so a straight line between edges never rises above what any
        // moment inside a bucket needs.
        func edge(_ b: Int) -> Double {
            min(b > 0 ? g[b - 1] : 1, b < count ? g[b] : 1)
        }
        var holds: [AudioHeadroomHold] = []
        var b = 0
        while b <= count {
            guard edge(b) < 1 else { b += 1; continue }
            // One bucket before, at one (a bucket before the start of the
            // document, where the very first bucket is already over).
            var run: [Point] = [Point(ms: (b - 1) * Waveform.bucketMS, gain: 1)]
            while b <= count, edge(b) < 1 {
                run.append(Point(ms: b * Waveform.bucketMS, gain: edge(b)))
                b += 1
            }
            run.append(Point(ms: b * Waveform.bucketMS, gain: 1))
            holds.append(AudioHeadroomHold(points: simplified(run)))
        }
        return holds
    }

    /// Fewer points for the same line: a run of points is kept as one straight
    /// stretch while that stretch is nowhere above them and no more than about
    /// a quarter of a decibel under.
    static func simplified(_ points: [Point]) -> [Point] {
        guard points.count > 2 else { return points }
        var kept = [points[0]]
        var start = 0
        var end = 2
        while end < points.count {
            let a = points[start], z = points[end]
            let fits = (start + 1..<end).allSatisfy { k in
                let p = points[k]
                let line = a.gain + (z.gain - a.gain) * Double(p.ms - a.ms) / Double(max(1, z.ms - a.ms))
                return line <= p.gain + 1e-12 && line >= p.gain * 0.97
            }
            if fits {
                end += 1
            } else {
                kept.append(points[end - 1])
                start = end - 1
                end = start + 2
            }
        }
        kept.append(points[points.count - 1])
        return kept
    }
}
