import Foundation

// Hearing a song: its tempo, every beat, where each bar starts, its sections
// and how its energy rises and falls (the beats task, 2026-12-01; research in
// queue/audits/2026-11-28-sizzle-research.md section 4, where editors cut on
// bar lines and Final Cut Pro's Beat Detection gives song parts, bars and
// beats).
//
// Everything here is plain arithmetic on numbers already read off the file.
// The decoding and the Fourier transform live in PhotonzMedia
// (`MusicListener`); what comes in is one small row of numbers per frame of
// about twelve milliseconds, and what goes out is a `MusicAnalysis` of a few
// kilobytes that is kept beside the sound, never in the document.
//
// The method, start to end:
// 1. Onset strength: how much new sound starts in each frame, summed over the
//    spectrum (spectral flux on a log scale), and the same for the bass and
//    for the top (a kick and a snare or hat).
// 2. Tempo: the periodicity of that strength in windows of a few seconds,
//    weighted towards the tempos music is usually written in, then followed
//    across the song so it may change where the evidence holds.
// 3. Beats: the run of beats that best lines up with the onsets while keeping
//    to the tempo (dynamic programming, after Ellis 2007), each beat then
//    pulled onto its own attack.
// 4. Bars: the beat of the bar where harmony and timbre change and the kick
//    lands, tried at three and four beats to the bar.
// 5. Sections: where a run of bars stops sounding like the bars before it,
//    named by how much is going on in it.

/// One row per frame of what was heard: the input to `MusicAnalysis.make`.
public struct MusicFeatures: Sendable, Hashable {

    /// Twelve pitch classes, C first, then four bands of loudness.
    public static let timbreWidth = 16

    public var framesPerSecond: Double
    /// When frame 0 is heard, in seconds of the file.
    public var firstFrameSeconds: Double
    /// How much new sound starts in each frame, over the whole spectrum.
    public var onset: [Float]
    /// The same under about 150 Hz: a kick.
    public var lowOnset: [Float]
    /// The same over about 1.5 kHz: a snare, a clap, a hat.
    public var highOnset: [Float]
    /// How loud each frame is (root mean square of the samples).
    public var loudness: [Float]
    /// `timbreWidth` numbers per frame, frame after frame.
    public var timbre: [Float]

    public var count: Int { onset.count }

    public init(framesPerSecond: Double, firstFrameSeconds: Double, onset: [Float], lowOnset: [Float],
                highOnset: [Float], loudness: [Float], timbre: [Float]) {
        self.framesPerSecond = framesPerSecond
        self.firstFrameSeconds = firstFrameSeconds
        self.onset = onset
        self.lowOnset = lowOnset
        self.highOnset = highOnset
        self.loudness = loudness
        self.timbre = timbre
    }
}

/// Turns one spectrum after another into `MusicFeatures`, a frame at a time,
/// so a whole song never sits in memory as a spectrogram.
public struct MusicOnsetReader: Sendable {

    public let sampleRate: Double
    public let fftSize: Int
    public let hop: Int

    private var previous: [Float] = []
    private var previousBands: [Float] = []
    private var onset: [Float] = []
    private var lowOnset: [Float] = []
    private var highOnset: [Float] = []
    private var loudness: [Float] = []
    private var timbre: [Float] = []
    private let low: Range<Int>
    private let high: Range<Int>
    /// Each bin's pitch class, or -1 outside the range chords are heard in.
    private let pitchClass: [Int]
    /// Each bin's band, 0 to 3.
    private let band: [Int]
    /// The first bin of each of the narrow bands the onset strength is
    /// summed over, and one past the last: spaced evenly in pitch, so a kick
    /// has as much say as a hi hat (linear bins give the top octave half of
    /// the spectrum).
    private let onsetBands: [Int]

    /// How strongly magnitudes are squashed before they are compared: a
    /// quiet attack counts nearly as much as a loud one.
    static let compression: Float = 1000

    public init(sampleRate: Double, fftSize: Int, hop: Int) {
        self.sampleRate = sampleRate
        self.fftSize = fftSize
        self.hop = hop
        let bins = fftSize / 2 + 1
        let width = sampleRate / Double(fftSize)
        func bin(_ hz: Double) -> Int { min(bins, max(0, Int((hz / width).rounded()))) }
        low = bin(30)..<max(bin(30) + 1, bin(150))
        high = bin(1500)..<bins
        pitchClass = (0..<bins).map { index in
            let hz = Double(index) * width
            guard hz >= 55, hz <= 2000 else { return -1 }
            let midi = 69 + 12 * log2(hz / 440)
            return ((Int(midi.rounded()) % 12) + 12) % 12
        }
        band = (0..<bins).map { index in
            let hz = Double(index) * width
            return hz < 200 ? 0 : hz < 800 ? 1 : hz < 3200 ? 2 : 3
        }
        let lowest = 30.0, highest = min(Self.onsetTopHz, sampleRate / 2)
        var edges: [Int] = []
        for k in 0...Self.onsetBandCount {
            let edge = bin(lowest * pow(highest / lowest, Double(k) / Double(Self.onsetBandCount)))
            if let last = edges.last, edge <= last { continue }
            edges.append(edge)
        }
        onsetBands = edges
    }

    static let onsetBandCount = 40
    /// Hats and cymbals live above this, between the beats as often as on them.
    static let onsetTopHz = 11_000.0

    /// One frame: the magnitude of each bin (a full scale sine reads about
    /// one) and how loud the frame's samples were.
    public mutating func add(magnitudes: [Float], rms: Float) {
        let bins = magnitudes.count
        var lows: Float = 0, highs: Float = 0
        var bands = [Float](repeating: 0, count: max(0, onsetBands.count - 1))
        for k in bands.indices {
            let lo = onsetBands[k], hi = min(bins, onsetBands[k + 1])
            guard hi > lo else { continue }
            var sum: Float = 0
            for index in lo..<hi { sum += max(0, magnitudes[index]) }
            bands[k] = log1p(Self.compression * sum / Float(hi - lo))
        }
        var all: Float = 0
        // The first frame is heard against silence, so a song that starts on
        // its first beat has that beat.
        if previousBands.isEmpty { previousBands = [Float](repeating: 0, count: bands.count) }
        if previous.isEmpty { previous = [Float](repeating: 0, count: bins) }
        if previousBands.count == bands.count {
            for k in bands.indices where bands[k] > previousBands[k] { all += bands[k] - previousBands[k] }
        }
        if previous.count == bins {
            // The kick and the top are measured on the plain level, not
            // squashed, so a soft pad's attack reads as soft and a stretch
            // with no drums reads as one.
            for index in 0..<bins {
                // The loudest of the bin and its neighbours a frame ago, so a
                // note that bends a little is not heard as a new one.
                var was = previous[index]
                if index > 0 { was = max(was, previous[index - 1]) }
                if index + 1 < bins { was = max(was, previous[index + 1]) }
                let rise = max(0, magnitudes[index]) - was
                guard rise > 0 else { continue }
                if low.contains(index) { lows += rise }
                if high.contains(index) { highs += rise }
            }
        }
        onset.append(all / Float(max(1, bands.count)))
        lowOnset.append(lows / Float(max(1, low.count)))
        highOnset.append(highs / Float(max(1, high.count)))
        loudness.append(max(0, rms.isFinite ? rms : 0))
        var row = [Float](repeating: 0, count: MusicFeatures.timbreWidth)
        var chroma: Float = 0
        for index in 0..<min(bins, pitchClass.count) {
            let energy = magnitudes[index] * magnitudes[index]
            if pitchClass[index] >= 0 {
                row[pitchClass[index]] += energy
                chroma += energy
            }
            row[12 + band[index]] += energy
        }
        if chroma > 1e-9 { for index in 0..<12 { row[index] /= chroma } }
        for index in 12..<16 { row[index] = log10(row[index] + 1e-7) / 7 + 1 }
        timbre.append(contentsOf: row)
        previous = magnitudes.map { max(0, $0) }
        previousBands = bands
    }

    public var finished: MusicFeatures {
        MusicFeatures(framesPerSecond: sampleRate / Double(hop),
                      firstFrameSeconds: Double(fftSize) / 2 / sampleRate,
                      onset: onset, lowOnset: lowOnset, highOnset: highOnset, loudness: loudness, timbre: timbre)
    }
}

/// What Photonz heard in a piece of music, on the file's own clock.
///
/// Kept beside the sound the way a waveform is, never in the document: a few
/// kilobytes for a three minute song.
public struct MusicAnalysis: Codable, Hashable, Sendable {

    /// Bumped when the method changes, so a kept analysis made the old way is
    /// heard again.
    public static let currentVersion = 3
    /// One energy reading per this long.
    public static let energyStepMS = 250

    /// A part of the song: a run of whole bars.
    public struct Section: Codable, Hashable, Sendable {
        /// intro, build, drop, breakdown, groove or outro.
        public var kind: String
        /// Into `barsMS`; `endBar` is one past the last.
        public var startBar: Int
        public var endBar: Int

        public init(kind: String, startBar: Int, endBar: Int) {
            self.kind = kind
            self.startBar = startBar
            self.endBar = endBar
        }
    }

    /// From `startMS` on, the music runs at `bpm`.
    public struct TempoSpan: Codable, Hashable, Sendable {
        public var startMS: Int
        public var bpm: Double

        public init(startMS: Int, bpm: Double) {
            self.startMS = startMS
            self.bpm = bpm
        }
    }

    public var version: Int
    public var durationMS: Int
    /// The beat most of the song keeps, nil where none was heard.
    public var bpm: Double?
    public var beatsPerBar: Int
    /// Every beat, in milliseconds of the file.
    public var beatsMS: [Int]
    /// Which beats start a bar, as indices into `beatsMS`.
    public var downbeats: [Int]
    public var sections: [Section]
    /// One span per tempo heard, first at the first beat.
    public var tempos: [TempoSpan]
    /// How much is going on, nought to one, every `energyStepMS`.
    public var energy: [Float]

    public init(version: Int = currentVersion, durationMS: Int, bpm: Double?, beatsPerBar: Int, beatsMS: [Int],
                downbeats: [Int], sections: [Section], tempos: [TempoSpan], energy: [Float]) {
        self.version = version
        self.durationMS = durationMS
        self.bpm = bpm
        self.beatsPerBar = beatsPerBar
        self.beatsMS = beatsMS
        self.downbeats = downbeats
        self.sections = sections
        self.tempos = tempos
        self.energy = energy
    }

    /// Nothing with a beat: a sound too short, or with no repeat in it.
    public static func silent(durationMS: Int) -> MusicAnalysis {
        MusicAnalysis(durationMS: durationMS, bpm: nil, beatsPerBar: 4, beatsMS: [], downbeats: [], sections: [],
                      tempos: [], energy: [])
    }

    /// The same music heard only up to `ms`: what a loop played round to be
    /// heard keeps of itself.
    public func cut(toMS ms: Int) -> MusicAnalysis {
        let kept = beatsMS.prefix { $0 < ms - 10 }
        let keptDownbeats = downbeats.filter { $0 < kept.count }
        let bars = keptDownbeats.count
        let steps = max(1, (ms + Self.energyStepMS - 1) / Self.energyStepMS)
        return MusicAnalysis(durationMS: ms, bpm: bpm, beatsPerBar: beatsPerBar, beatsMS: Array(kept),
                             downbeats: keptDownbeats,
                             sections: bars > 0 ? [Section(kind: "groove", startBar: 0, endBar: bars)] : [],
                             tempos: tempos.filter { $0.startMS < ms }, energy: Array(energy.prefix(steps)))
    }

    /// Where each bar starts, in milliseconds of the file.
    public var barsMS: [Int] { downbeats.compactMap { beatsMS.indices.contains($0) ? beatsMS[$0] : nil } }

    /// Where bar `index` ends: the next bar's start, or one bar's worth of
    /// beats on from its own.
    public func barEndMS(_ index: Int) -> Int {
        let bars = barsMS
        guard bars.indices.contains(index) else { return durationMS }
        if index + 1 < bars.count { return bars[index + 1] }
        let start = downbeats[index]
        let last = min(beatsMS.count - 1, start + beatsPerBar)
        if last > start, start + beatsPerBar < beatsMS.count { return beatsMS[last] }
        let step = bpm.map { Int(60_000 / $0) } ?? 500
        return min(durationMS, bars[index] + step * beatsPerBar)
    }

    /// The energy of each bar, nought to one: the mean of the readings inside it.
    public var barEnergy: [Float] {
        barsMS.indices.map { energy(fromMS: barsMS[$0], toMS: barEndMS($0)) }
    }

    /// The mean energy over a stretch of the file.
    public func energy(fromMS start: Int, toMS end: Int) -> Float {
        let lo = max(0, start / Self.energyStepMS)
        let hi = min(energy.count, max(lo + 1, (end + Self.energyStepMS - 1) / Self.energyStepMS))
        guard lo < hi else { return 0 }
        return energy[lo..<hi].reduce(0, +) / Float(hi - lo)
    }

    /// The section a bar is in.
    public func section(ofBar bar: Int) -> Section? {
        sections.first { bar >= $0.startBar && bar < $0.endBar }
    }

    // MARK: Hearing it

    /// Everything, from the frames.
    public static func make(_ features: MusicFeatures, durationMS: Int) -> MusicAnalysis {
        let fps = features.framesPerSecond
        let energy = energyCurve(features, durationMS: durationMS)
        let novelty = MusicBeatTracking.beatNovelty(features)
        guard let periods = MusicBeatTracking.periods(novelty, fps: fps) else {
            return MusicAnalysis(durationMS: durationMS, bpm: nil, beatsPerBar: 4, beatsMS: [], downbeats: [],
                                 sections: [], tempos: [], energy: energy)
        }
        var frames = MusicBeatTracking.beats(novelty, periods: periods)
        frames = MusicBeatTracking.withinTheMusic(frames, loudness: features.loudness, periods: periods)
        frames = MusicBeatTracking.carriedThroughQuietParts(frames, features: features, periods: periods)
        var beatFrames = MusicBeatTracking.refined(frames, novelty: novelty, periods: periods)
        let loudest = features.loudness.max() ?? 0
        let start = features.loudness.firstIndex { $0 > loudest * 0.0056 }.map(Double.init)
        beatFrames = MusicBeatTracking.onTheGrid(beatFrames, heard: MusicBeatTracking.drummed(frames, features: features),
                                                 musicStarts: start)
            // Frame 0 is heard half a window in, so a beat at the very start
            // of the file sits a frame or two before it.
            .filter { $0 >= -features.firstFrameSeconds * fps - 0.5 && $0 <= Double(features.count - 1) }
        let beatsMS = beatFrames.map { max(0, Int(((features.firstFrameSeconds + $0 / fps) * 1000).rounded())) }
        guard beatsMS.count >= 4 else {
            return MusicAnalysis(durationMS: durationMS, bpm: nil, beatsPerBar: 4, beatsMS: [], downbeats: [],
                                 sections: [], tempos: [], energy: energy)
        }
        let tempos = MusicBeatTracking.tempos(beatsMS: beatsMS)
        let bpm = MusicBeatTracking.mainBPM(tempos, beatsMS: beatsMS)
        let (beatsPerBar, downbeats) = MusicBars.downbeats(beatFrames: beatFrames, features: features,
                                                           tempos: tempos, beatsMS: beatsMS)
        var analysis = MusicAnalysis(durationMS: durationMS, bpm: bpm, beatsPerBar: beatsPerBar, beatsMS: beatsMS,
                                     downbeats: downbeats, sections: [], tempos: tempos, energy: energy)
        analysis.sections = MusicSections.sections(analysis, features: features)
        return analysis
    }

    /// Loudness on a decibel scale, the loudest stretch one and forty
    /// decibels under it nought, smoothed over half a second.
    static func energyCurve(_ features: MusicFeatures, durationMS: Int) -> [Float] {
        let steps = max(1, (durationMS + energyStepMS - 1) / energyStepMS)
        let fps = features.framesPerSecond
        var power = [Double](repeating: 0, count: steps)
        var counts = [Int](repeating: 0, count: steps)
        for (frame, rms) in features.loudness.enumerated() {
            let ms = (features.firstFrameSeconds + Double(frame) / fps) * 1000
            let step = min(steps - 1, max(0, Int(ms) / energyStepMS))
            power[step] += Double(rms * rms)
            counts[step] += 1
        }
        var decibels = power.indices.map { index -> Double in
            let mean = counts[index] > 0 ? power[index] / Double(counts[index]) : 0
            return 10 * log10(mean + 1e-12)
        }
        // Half a second either side.
        let reach = 2
        decibels = decibels.indices.map { index in
            let lo = max(0, index - reach), hi = min(decibels.count - 1, index + reach)
            return decibels[lo...hi].reduce(0, +) / Double(hi - lo + 1)
        }
        guard let loudest = decibels.max(), loudest > -100 else { return [Float](repeating: 0, count: steps) }
        return decibels.map { Float(min(1, max(0, ($0 - (loudest - 40)) / 40))) }
    }
}

/// Tempo and beats from the onset strength.
enum MusicBeatTracking {

    static let slowestBPM = 55.0
    static let fastestBPM = 215.0
    /// Where the weighting of tempos is centred, and how wide it is in octaves.
    static let likeliestBPM = 105.0
    static let spreadOctaves = 0.7
    /// How hard a beat is held to the tempo (Ellis's tightness).
    static let tightness: Float = 100

    /// What the beat is followed by: every attack, with the kick's counted
    /// again, since the kick is on the beat in most music and an open hat or
    /// a chord stab between beats is not.
    static func beatNovelty(_ features: MusicFeatures) -> [Float] {
        let all = novelty(features.onset, fps: features.framesPerSecond)
        let low = novelty(features.lowOnset, fps: features.framesPerSecond)
        guard low.count == all.count else { return all }
        return zip(all, low).map { $0 + kickWeight * $1 }
    }

    static let kickWeight: Float = 0

    /// The onset strength with its slow swell taken away and scaled so a
    /// typical attack reads about one.
    static func novelty(_ onset: [Float], fps: Double) -> [Float] {
        let n = onset.count
        guard n > 0 else { return [] }
        let reach = max(1, Int((fps * 0.1).rounded()))
        var sums = [Double](repeating: 0, count: n + 1)
        for index in 0..<n { sums[index + 1] = sums[index] + Double(onset[index]) }
        var out = [Float](repeating: 0, count: n)
        for index in 0..<n {
            let lo = max(0, index - reach), hi = min(n, index + reach + 1)
            let mean = (sums[hi] - sums[lo]) / Double(hi - lo)
            out[index] = max(0, onset[index] - Float(mean))
        }
        let meanSquare = out.reduce(0) { $0 + Double($1 * $1) } / Double(n)
        let scale = sqrt(meanSquare)
        guard scale > 1e-9 else { return [Float](repeating: 0, count: n) }
        return out.map { $0 / Float(scale) }
    }

    /// The beat period at every frame, in frames, or nil where nothing in the
    /// sound repeats.
    static func periods(_ novelty: [Float], fps: Double) -> [Double]? {
        let n = novelty.count
        let shortest = Int((fps * 60 / fastestBPM).rounded(.down))
        let longest = Int((fps * 60 / slowestBPM).rounded(.up))
        guard n > longest * 5, shortest >= 2 else { return nil }
        let window = min(n, max(longest * 6, Int(fps * 12)))
        let hop = max(1, Int(fps))
        var starts = Array(stride(from: 0, through: max(0, n - window), by: hop))
        if starts.isEmpty { starts = [0] }
        let lags = Array(shortest...longest)
        // The repeat a loop or a bar makes, looked for between one and six
        // seconds.
        let loopShortest = Int(fps * 1.0), loopLongest = min(window - 1, Int(fps * 6))
        // Each window's weighted periodicity, best lag first.
        var scores: [[Double]] = []
        var anyBeat = false
        // Softened by a frame or two, so a beat that falls between whole
        // frames repeats at one lag rather than half at each of two.
        let soft = smoothed(smoothed(novelty))
        for start in starts {
            let slice = Array(soft[start..<min(n, start + window)])
            let acf = autocorrelation(slice, upTo: max(longest * 2 + 2, loopLongest))
            guard acf[0] > 1e-9 else {
                scores.append([Double](repeating: 0, count: lags.count))
                continue
            }
            let loop = loopPeriod(acf, from: loopShortest, to: loopLongest)
            var row = lags.map { lag -> Double in
                let comb = acf[lag] + 0.5 * acf[2 * lag]
                return max(0, comb / acf[0]) * weight(lag: Double(lag), fps: fps)
            }
            // A beat divides the bar: a dotted or tresillo figure three
            // quarters of a beat long repeats often, but never evenly into
            // the loop the music makes, so it is not the beat.
            if let loop {
                for (index, lag) in lags.enumerated() {
                    let parts = loop / Double(lag)
                    let even = Self.beatsInALoop.contains { abs(parts - $0) / $0 < 0.03 }
                    if !even { row[index] *= 0.25 }
                }
            }
            if (row.max() ?? 0) > 0.12 { anyBeat = true }
            scores.append(row)
        }
        guard anyBeat else { return nil }
        // A window with a weak beat (a held pad, a quiet intro) has little
        // say, so the tempo is carried through it from its neighbours rather
        // than pulled about by whatever repeats in it.
        let strongest = max(1e-9, scores.map { $0.max() ?? 0 }.max() ?? 1)
        scores = scores.map { row in
            let top = row.max() ?? 0
            guard top > 1e-9 else { return [Double](repeating: 1, count: row.count) }
            let say = min(1, top / strongest * 1.5)
            return row.map { say * $0 / top + (1 - say) }
        }
        // The path of lags through the windows that best fits every window
        // while changing tempo as little as it can.
        let changeCost = 15.0
        var cost = scores[0].map { -log($0 + 0.02) }
        var back = [[Int]]()
        let logLags = lags.map { log2(Double($0)) }
        for row in scores.dropFirst() {
            var next = [Double](repeating: .infinity, count: lags.count)
            var from = [Int](repeating: 0, count: lags.count)
            for j in lags.indices {
                var best = Double.infinity, bestI = j
                for i in lags.indices {
                    let c = cost[i] + changeCost * abs(logLags[i] - logLags[j])
                    if c < best { best = c; bestI = i }
                }
                next[j] = best - log(row[j] + 0.02)
                from[j] = bestI
            }
            back.append(from)
            cost = next
        }
        var state = cost.indices.min { cost[$0] < cost[$1] } ?? 0
        var path = [Int](repeating: 0, count: starts.count)
        path[starts.count - 1] = state
        for index in stride(from: starts.count - 2, through: 0, by: -1) {
            state = back[index][state]
            path[index] = state
        }
        // Each window's lag made exact between its neighbours, then spread
        // over the frames between window centres.
        let exact = path.indices.map { index -> Double in
            let row = scores[index], j = path[index]
            guard j > 0, j + 1 < row.count else { return Double(lags[j]) }
            let a = row[j - 1], b = row[j], c = row[j + 1]
            let d = a - 2 * b + c
            let shift = abs(d) > 1e-12 ? max(-0.5, min(0.5, 0.5 * (a - c) / d)) : 0
            return Double(lags[j]) + shift
        }
        let centres = starts.map { Double($0) + Double(min(window, n - $0)) / 2 }
        var periods = [Double](repeating: exact[0], count: n)
        var k = 0
        for frame in 0..<n {
            let at = Double(frame)
            while k + 1 < centres.count, centres[k + 1] <= at { k += 1 }
            if at <= centres[0] { periods[frame] = exact[0] } else if k + 1 >= centres.count {
                periods[frame] = exact[centres.count - 1]
            } else {
                let share = (at - centres[k]) / max(1, centres[k + 1] - centres[k])
                // A real change jumps rather than glides: take the nearer
                // window when the two disagree by more than a few percent.
                if abs(exact[k + 1] - exact[k]) / exact[k] > 0.04 {
                    periods[frame] = share < 0.5 ? exact[k] : exact[k + 1]
                } else {
                    periods[frame] = exact[k] + (exact[k + 1] - exact[k]) * share
                }
            }
        }
        return periods
    }

    /// How likely a beat this many frames long is before anything is heard:
    /// a bell on a log scale around `likeliestBPM`.
    static func weight(lag: Double, fps: Double) -> Double {
        let bpm = fps * 60 / lag
        let octaves = log2(bpm / likeliestBPM) / spreadOctaves
        return exp(-0.5 * octaves * octaves)
    }

    static func smoothed(_ x: [Float]) -> [Float] {
        guard x.count > 2 else { return x }
        var out = x
        for index in 1..<(x.count - 1) { out[index] = 0.25 * x[index - 1] + 0.5 * x[index] + 0.25 * x[index + 1] }
        return out
    }

    /// How many beats a bar, or a loop of two or four, may hold.
    static let beatsInALoop: [Double] = [2, 3, 4, 6, 8, 12, 16]

    /// The period the music repeats at, in frames: the shortest strong
    /// repeat between the two lags, nil where nothing repeats clearly.
    static func loopPeriod(_ acf: [Double], from lo: Int, to hi: Int) -> Double? {
        guard hi > lo + 2, acf[0] > 1e-9 else { return nil }
        var peaks: [(lag: Int, value: Double)] = []
        for lag in (lo + 1)..<hi where acf[lag] >= acf[lag - 1] && acf[lag] >= acf[lag + 1] {
            peaks.append((lag, acf[lag]))
        }
        guard let best = peaks.max(by: { $0.value < $1.value }), best.value / acf[0] > 0.2 else { return nil }
        guard let chosen = peaks.first(where: { $0.value >= best.value * 0.9 }) else { return nil }
        let a = acf[chosen.lag - 1], b = acf[chosen.lag], c = acf[chosen.lag + 1]
        let d = a - 2 * b + c
        let shift = abs(d) > 1e-12 ? max(-0.5, min(0.5, 0.5 * (a - c) / d)) : 0
        return Double(chosen.lag) + shift
    }

    static func autocorrelation(_ x: [Float], upTo lags: Int) -> [Double] {
        let n = x.count
        var out = [Double](repeating: 0, count: lags + 1)
        for lag in 0...lags where lag < n {
            var sum: Float = 0
            x.withUnsafeBufferPointer { p in
                for index in 0..<(n - lag) { sum += p[index] * p[index + lag] }
            }
            out[lag] = Double(sum) / Double(n - lag)
        }
        return out
    }

    /// The best run of beats (Ellis 2007): each beat scores its onset plus the
    /// best earlier beat about one period back, the nearer to one period the
    /// better.
    static func beats(_ novelty: [Float], periods: [Double]) -> [Int] {
        let n = novelty.count
        guard n > 0 else { return [] }
        var score = [Float](repeating: 0, count: n)
        var back = [Int](repeating: -1, count: n)
        novelty.withUnsafeBufferPointer { onset in
            for t in 0..<n {
                let period = periods[t]
                let lo = max(0, t - Int((period * 2).rounded()))
                let hi = t - Int((period / 2).rounded())
                var best = -Float.infinity, bestAt = -1
                if hi >= lo {
                    for prior in lo...hi {
                        let gap = Float(Double(t - prior) / period)
                        let off = log(gap)
                        let value = score[prior] - tightness * off * off
                        if value > best { best = value; bestAt = prior }
                    }
                }
                if bestAt >= 0, best > 0 {
                    score[t] = onset[t] + best
                    back[t] = bestAt
                } else {
                    score[t] = onset[t]
                }
            }
        }
        // End on the best beat in the last period and a half.
        let tail = max(0, n - Int((periods[n - 1] * 1.5).rounded()))
        var end = tail
        for t in tail..<n where score[t] > score[end] { end = t }
        var out: [Int] = []
        var at = end
        while at >= 0 {
            out.append(at)
            at = back[at]
        }
        return out.reversed()
    }

    /// The beats inside the music: none in a silent lead in or tail.
    static func withinTheMusic(_ frames: [Int], loudness: [Float], periods: [Double]) -> [Int] {
        guard let loudest = loudness.max(), loudest > 0 else { return [] }
        let floor = loudest * 0.0056 // 45 dB under the loudest frame
        guard let first = loudness.firstIndex(where: { $0 > floor }),
              let last = loudness.lastIndex(where: { $0 > floor }) else { return [] }
        return frames.filter { frame in
            let slack = Int((periods[min(frame, periods.count - 1)] / 4).rounded())
            return frame >= first - slack && frame <= last
        }
    }

    /// How much drum a stretch needs, against the song's own drums, for its
    /// beats to be trusted as heard rather than carried.
    static let drummedShare = 0.3

    /// Which beats have drums around them: a kick or a snare at least
    /// `drummedShare` as strong as the song's usual, over two bars either
    /// side, so one quiet beat in a groove is not taken for a breakdown.
    static func drummed(_ frames: [Int], features: MusicFeatures) -> [Bool] {
        let count = frames.count
        guard count > 0, !features.lowOnset.isEmpty else { return [] }
        func peak(_ series: [Float], _ frame: Int) -> Double {
            var top: Float = 0
            let frame = min(series.count - 1, max(0, frame))
            for at in max(0, frame - 2)...min(series.count - 1, frame + 2) { top = max(top, series[at]) }
            return Double(top)
        }
        let hits = frames.map { peak(features.lowOnset, $0) + peak(features.highOnset, $0) }
        let reach = 4
        let local = hits.indices.map { index -> Double in
            let lo = max(0, index - reach), hi = min(count - 1, index + reach)
            return hits[lo...hi].reduce(0, +) / Double(hi - lo + 1)
        }
        let sorted = local.sorted()
        let typical = sorted[min(sorted.count - 1, sorted.count * 9 / 10)]
        guard typical > 1e-9 else { return [Bool](repeating: true, count: count) }
        return local.map { $0 / typical >= drummedShare }
    }

    /// The beats in stretches with no drums (a quiet intro, a breakdown of
    /// pads) laid on the grid of the drummed beats either side.
    ///
    /// With no kick or snare, the onsets are a melody's, often between the
    /// beats, and the beat follows them off the grid. A listener keeps
    /// tapping where the drums were, and so does this: between two drummed
    /// stretches the beats are spaced evenly, before the first and after
    /// the last they run on at the tempo.
    static func carriedThroughQuietParts(_ frames: [Int], features: MusicFeatures, periods: [Double]) -> [Int] {
        let count = frames.count
        guard count >= 8 else { return frames }
        let drummed = drummed(frames, features: features)
        guard drummed.contains(true), drummed.contains(false) else { return frames }
        var out: [Int] = []
        var index = 0
        let first = frames[0], last = frames[count - 1]
        while index < count {
            if drummed[index] { out.append(frames[index]); index += 1; continue }
            var end = index
            while end < count, !drummed[end] { end += 1 }
            let before = out.last, after = end < count ? frames[end] : nil
            switch (before, after) {
            case (let a?, let b?):
                let period = periods[min(periods.count - 1, (a + b) / 2)]
                let steps = max(1, Int((Double(b - a) / period).rounded()))
                for k in 1..<steps { out.append(a + Int((Double(b - a) * Double(k) / Double(steps)).rounded())) }
            case (nil, let b?):
                var at = Double(b)
                var carried: [Int] = []
                while true {
                    at -= periods[max(0, Int(at))]
                    guard Int(at.rounded()) >= first - 1, at >= 0 else { break }
                    carried.append(Int(at.rounded()))
                }
                out.append(contentsOf: carried.reversed())
            case (let a?, nil):
                var at = Double(a)
                while true {
                    at += periods[min(periods.count - 1, Int(at))]
                    guard Int(at.rounded()) <= last + 1, Int(at.rounded()) < periods.count else { break }
                    out.append(Int(at.rounded()))
                }
            case (nil, nil):
                out.append(contentsOf: frames[index..<end])
            }
            index = end
        }
        return out
    }

    /// How near a grid a beat must be to count as on it, a share of a beat.
    static let onGrid = 0.05
    /// How many of a stretch's beats must be on one grid for the stretch to
    /// be music played to a click.
    static let gridShare = 0.6

    /// The beats of music played to a click, put on its grid.
    ///
    /// Produced music keeps one tempo to the sample, so where most of a
    /// steady stretch's beats sit tightly on one grid, the grid is the beat
    /// everywhere in it: in a quiet intro and a breakdown of pads too, where
    /// the onsets are a melody's and pull a beat off its place. Played music
    /// that drifts fails the test and keeps the beats it was heard to have.
    /// Each stretch of one tempo is tried on its own.
    static func onTheGrid(_ beats: [Double], heard: [Bool] = [], musicStarts: Double? = nil) -> [Double] {
        guard beats.count >= 16 else { return beats }
        let heard = heard.count == beats.count ? heard : [Bool](repeating: true, count: beats.count)
        let gaps = zip(beats.dropFirst(), beats).map { $0 - $1 }
        // Stretches of one tempo: split where the gap steps by more than
        // four percent and stays there.
        var bounds = [0]
        var index = 8
        while index < gaps.count - 8 {
            let before = gaps[(index - 8)..<index].sorted()[4]
            let after = gaps[index..<(index + 8)].sorted()[4]
            if abs(after - before) / before > 0.04 {
                bounds.append(index + 1)
                index += 8
                continue
            }
            index += 1
        }
        bounds.append(beats.count)
        // Neighbouring stretches at the same tempo are one: a quiet intro
        // whose beats wobble is the same tempo as the drums after it.
        func medianGap(_ from: Int, _ to: Int) -> Double {
            let part = gaps[from..<max(from + 1, min(gaps.count, to - 1))].sorted()
            return part[part.count / 2]
        }
        var merged = [bounds[0]]
        for k in 1..<(bounds.count - 1) {
            let left = medianGap(merged[merged.count - 1], bounds[k]), right = medianGap(bounds[k], bounds[k + 1])
            if abs(left - right) / left > 0.02 { merged.append(bounds[k]) }
        }
        merged.append(beats.count)
        bounds = merged
        var out: [Double] = []
        for k in 0..<(bounds.count - 1) {
            let span = Array(beats[bounds[k]..<bounds[k + 1]])
            // The grid is fitted to the beats with drums under them, where
            // there are enough, and laid over the whole stretch.
            let sure = zip(span, heard[bounds[k]..<bounds[k + 1]]).filter(\.1).map(\.0)
            var laid = gridded(span, fittedTo: sure.count >= 16 ? sure : span) ?? span
            // The first stretch's grid reaches back to where the music
            // starts: a song that opens on its first beat has that beat.
            if k == 0, let musicStarts, laid.count >= 2, laid != span {
                let period = laid[1] - laid[0]
                while let first = laid.first, first - period >= musicStarts - period * 0.1 {
                    laid.insert(first - period, at: 0)
                }
            }
            out.append(contentsOf: laid)
        }
        return out
    }

    /// One stretch on its grid, or nil where it is not on one.
    static func gridded(_ span: [Double], fittedTo beats: [Double]) -> [Double]? {
        guard beats.count >= 16 else { return nil }
        let gaps = zip(beats.dropFirst(), beats).map { $0 - $1 }.sorted()
        var period = gaps[gaps.count / 2]
        guard period > 1 else { return nil }
        // The phase most beats share.
        let bins = 40
        var histogram = [Int](repeating: 0, count: bins)
        for beat in beats {
            let phase = beat.truncatingRemainder(dividingBy: period) / period
            histogram[min(bins - 1, Int(phase * Double(bins)))] += 1
        }
        var bestBin = 0, bestCount = -1
        for bin in 0..<bins {
            let count = histogram[bin] + histogram[(bin + 1) % bins] + histogram[(bin + bins - 1) % bins]
            if count > bestCount { bestCount = count; bestBin = bin }
        }
        var phase = (Double(bestBin) + 0.5) / Double(bins) * period
        // Fit the grid to the beats on it, twice, tighter each time.
        for tolerance in [0.15, 0.08, onGrid] {
            var n = 0.0, sk = 0.0, st = 0.0, skk = 0.0, skt = 0.0
            for beat in beats {
                let k = ((beat - phase) / period).rounded()
                let off = beat - (phase + k * period)
                guard abs(off) <= tolerance * period else { continue }
                n += 1; sk += k; st += beat; skk += k * k; skt += k * beat
            }
            let det = n * skk - sk * sk
            guard n >= 8, abs(det) > 1e-9 else { return nil }
            period = (n * skt - sk * st) / det
            phase = (st - period * sk) / n
        }
        let onIt = beats.filter { beat in
            let k = ((beat - phase) / period).rounded()
            return abs(beat - (phase + k * period)) <= onGrid * period
        }.count
        guard Double(onIt) >= Double(beats.count) * gridShare,
              let first = span.first, let last = span.last else { return nil }
        let firstK = Int(((first - phase) / period).rounded()), lastK = Int(((last - phase) / period).rounded())
        guard lastK >= firstK else { return nil }
        return (firstK...lastK).map { phase + Double($0) * period }
    }

    /// Each beat pulled onto the attack nearest it, to a fraction of a frame.
    static func refined(_ frames: [Int], novelty: [Float], periods: [Double]) -> [Double] {
        let n = novelty.count
        return frames.map { frame in
            let reach = max(1, Int((periods[frame] * 0.07).rounded()))
            var best = frame
            for at in max(0, frame - reach)...min(n - 1, frame + reach) where novelty[at] > novelty[best] {
                best = at
            }
            if novelty[best] < 0.5 { best = frame }
            guard best > 0, best + 1 < n else { return Double(best) }
            let a = Double(novelty[best - 1]), b = Double(novelty[best]), c = Double(novelty[best + 1])
            let d = a - 2 * b + c
            guard d < -1e-9 else { return Double(best) }
            return Double(best) + max(-0.5, min(0.5, 0.5 * (a - c) / d))
        }
    }

    /// The tempo the most beats are played at.
    static func mainBPM(_ tempos: [MusicAnalysis.TempoSpan], beatsMS: [Int]) -> Double? {
        guard !tempos.isEmpty else { return medianBPM(beatsMS) }
        let counts = tempos.indices.map { k -> Int in
            let end = k + 1 < tempos.count ? tempos[k + 1].startMS : Int.max
            return beatsMS.filter { $0 >= tempos[k].startMS && $0 < end }.count
        }
        let main = counts.indices.max { counts[$0] < counts[$1] } ?? 0
        return tempos[main].bpm
    }

    static func medianBPM(_ beatsMS: [Int]) -> Double? {
        let gaps = zip(beatsMS.dropFirst(), beatsMS).map { Double($0 - $1) }.filter { $0 > 0 }.sorted()
        guard !gaps.isEmpty else { return nil }
        let middle = gaps[gaps.count / 2]
        // The mean of the gaps near the median, for a tempo finer than a
        // millisecond's rounding.
        let near = gaps.filter { abs($0 - middle) / middle < 0.03 }
        let mean = near.reduce(0, +) / Double(max(1, near.count))
        return (60_000 / mean * 100).rounded() / 100
    }

    /// The tempo spans: a new span where the beat gap moves more than four
    /// percent and stays moved for eight beats.
    static func tempos(beatsMS: [Int]) -> [MusicAnalysis.TempoSpan] {
        let gaps = zip(beatsMS.dropFirst(), beatsMS).map { Double($0 - $1) }
        guard !gaps.isEmpty else { return [] }
        func smoothed(_ index: Int) -> Double {
            let lo = max(0, index - 3), hi = min(gaps.count, index + 4)
            let sorted = gaps[lo..<hi].sorted()
            return sorted[sorted.count / 2]
        }
        let local = gaps.indices.map(smoothed)
        var starts = [0]
        var index = 1
        let hold = 8
        while index < local.count {
            let current = spanGap(local, from: starts[starts.count - 1], to: index)
            if abs(local[index] - current) / current > 0.04 {
                let ahead = local[index..<min(local.count, index + hold)]
                if ahead.count >= min(hold, local.count - index), ahead.allSatisfy({ abs($0 - current) / current > 0.04 }) {
                    starts.append(index)
                    index += hold
                    continue
                }
            }
            index += 1
        }
        return starts.indices.map { k in
            let from = starts[k], to = k + 1 < starts.count ? starts[k + 1] : gaps.count
            // From first beat to last of the span: rounding each beat to a
            // millisecond cancels out over the span.
            let mean = Double(beatsMS[to] - beatsMS[from]) / Double(max(1, to - from))
            return MusicAnalysis.TempoSpan(startMS: beatsMS[from], bpm: (60_000 / mean * 100).rounded() / 100)
        }
    }

    private static func spanGap(_ local: [Double], from: Int, to: Int) -> Double {
        let sorted = local[from..<max(from + 1, to)].sorted()
        return sorted[sorted.count / 2]
    }
}

/// Where bars start.
enum MusicBars {

    /// Beats to the bar and the beats that start bars.
    ///
    /// A bar's first beat is where the harmony and timbre most often change,
    /// where the kick most often lands and where the snare usually does not.
    /// Each tempo span is placed on its own, since a change of tempo is
    /// usually a new part that starts on its own downbeat.
    static func downbeats(beatFrames: [Double], features: MusicFeatures, tempos: [MusicAnalysis.TempoSpan],
                          beatsMS: [Int]) -> (Int, [Int]) {
        let evidence = beatEvidence(beatFrames: beatFrames, features: features)
        let timbres = beatTimbres(beatFrames: beatFrames, features: features)
        let spanStarts = tempos.map { span in beatsMS.firstIndex { $0 >= span.startMS } ?? 0 }
        var bounds = spanStarts + [beatsMS.count]
        bounds = Array(Set(bounds)).sorted()
        // Three or four to the bar is decided over the whole song.
        func best(_ meter: Int, _ range: Range<Int>) -> (phase: Int, score: Double) {
            var top = (phase: 0, score: -Double.infinity)
            var scores: [Double] = []
            let values = Array(evidence[range])
            guard !values.isEmpty else { return (0, 0) }
            let mean = values.reduce(0, +) / Double(values.count)
            for phase in 0..<meter {
                var sum = 0.0, count = 0
                for index in stride(from: phase, to: values.count, by: meter) {
                    sum += values[index]
                    count += 1
                }
                let score = count > 0 ? sum / Double(count) - mean : -Double.infinity
                scores.append(score)
            }
            // A bar holds together: one chord, one set of parts. Read from
            // the wrong beat, every bar straddles two.
            let spread = (0..<meter).map { insideBars(timbres, range: range, meter: meter, phase: $0) }
            let typical = spread.reduce(0, +) / Double(meter)
            for phase in 0..<meter {
                let together = typical > 1e-9 ? (typical - spread[phase]) / typical : 0
                let score = scores[phase] + Self.togetherWeight * together
                if score > top.score { top = (phase, score) }
            }
            return top
        }
        let whole = 0..<beatsMS.count
        let four = best(4, whole).score, three = best(3, whole).score
        let meter = three > four * 1.25 ? 3 : 4
        var downbeats: [Int] = []
        for k in 0..<(bounds.count - 1) {
            let range = bounds[k]..<bounds[k + 1]
            let phase = best(meter, range).phase
            downbeats.append(contentsOf: stride(from: range.lowerBound + phase, to: range.upperBound, by: meter))
        }
        return (meter, downbeats)
    }

    static let togetherWeight = 1.0

    /// Each beat's mean timbre: twelve pitch classes and four bands.
    static func beatTimbres(beatFrames: [Double], features: MusicFeatures) -> [[Double]] {
        let n = features.count, width = MusicFeatures.timbreWidth
        return beatFrames.indices.map { beat in
            let lo = max(0, min(n - 1, Int(beatFrames[beat].rounded())))
            let hi = beat + 1 < beatFrames.count ? max(lo + 1, min(n, Int(beatFrames[beat + 1].rounded()))) : min(n, lo + 20)
            var row = [Double](repeating: 0, count: width)
            for frame in lo..<hi { for k in 0..<width { row[k] += Double(features.timbre[frame * width + k]) } }
            return row.map { $0 / Double(max(1, hi - lo)) }
        }
    }

    /// How far, on average, each beat sits from the mean of the bar it is
    /// in, with bars starting at `phase`.
    static func insideBars(_ timbres: [[Double]], range: Range<Int>, meter: Int, phase: Int) -> Double {
        guard let width = timbres.first?.count else { return 0 }
        var total = 0.0, count = 0
        var start = range.lowerBound + phase
        while start + meter <= range.upperBound {
            var mean = [Double](repeating: 0, count: width)
            for beat in start..<(start + meter) { for k in 0..<width { mean[k] += timbres[beat][k] / Double(meter) } }
            for beat in start..<(start + meter) {
                var d = 0.0
                for k in 0..<width { d += (timbres[beat][k] - mean[k]) * (timbres[beat][k] - mean[k]) }
                total += d.squareRoot()
                count += 1
            }
            start += meter
        }
        return count > 0 ? total / Double(count) : 0
    }

    /// How much each beat looks like the start of a bar.
    static func beatEvidence(beatFrames: [Double], features: MusicFeatures) -> [Double] {
        let n = features.count, width = MusicFeatures.timbreWidth
        let count = beatFrames.count
        guard count > 1 else { return [Double](repeating: 0, count: count) }
        // The mean timbre over each beat.
        var means = [[Double]](repeating: [Double](repeating: 0, count: width), count: count)
        for beat in 0..<count {
            let lo = max(0, min(n - 1, Int(beatFrames[beat].rounded())))
            let hi = beat + 1 < count ? max(lo + 1, min(n, Int(beatFrames[beat + 1].rounded()))) : min(n, lo + 20)
            for frame in lo..<hi {
                for k in 0..<width { means[beat][k] += Double(features.timbre[frame * width + k]) }
            }
            let frames = Double(max(1, hi - lo))
            for k in 0..<width { means[beat][k] /= frames }
        }
        func change(_ a: [Double], _ b: [Double]) -> Double {
            // Chroma by angle, bands by distance.
            var dot = 0.0, na = 0.0, nb = 0.0
            for k in 0..<12 { dot += a[k] * b[k]; na += a[k] * a[k]; nb += b[k] * b[k] }
            let chroma = na > 1e-12 && nb > 1e-12 ? 1 - dot / sqrt(na * nb) : 0
            var bands = 0.0
            for k in 12..<width { bands += abs(a[k] - b[k]) }
            return chroma + bands
        }
        func mean(_ range: Range<Int>) -> [Double] {
            var out = [Double](repeating: 0, count: width)
            for beat in range { for k in 0..<width { out[k] += means[beat][k] } }
            return out.map { $0 / Double(max(1, range.count)) }
        }
        func peak(_ series: [Float], _ frame: Double) -> Double {
            let at = min(series.count - 1, max(0, Int(frame.rounded())))
            var top: Float = 0
            for index in max(0, at - 2)...min(series.count - 1, at + 2) { top = max(top, series[index]) }
            return Double(top)
        }
        let lows = beatFrames.map { peak(features.lowOnset, $0) }
        let highs = beatFrames.map { peak(features.highOnset, $0) }
        let lowScale = max(1e-9, lows.max() ?? 1), highScale = max(1e-9, highs.max() ?? 1)
        var raw = [Double](repeating: 0, count: count)
        var changes = [Double](repeating: 0, count: count)
        for beat in 0..<count {
            var shift = 0.0
            if beat > 0 { shift += change(means[beat - 1], means[beat]) }
            if beat > 1, beat + 2 <= count { shift += change(mean((beat - 2)..<beat), mean(beat..<(beat + 2))) }
            changes[beat] = shift
        }
        let changeScale = max(1e-9, changes.max() ?? 1)
        for beat in 0..<count {
            raw[beat] = changes[beat] / changeScale + 0.5 * lows[beat] / lowScale - 0.35 * highs[beat] / highScale
        }
        return raw
    }
}

/// Where the song's parts change, and what each part is.
enum MusicSections {

    /// The shortest part, in bars.
    static let shortestBars = 4

    static func sections(_ analysis: MusicAnalysis, features: MusicFeatures) -> [MusicAnalysis.Section] {
        let bars = analysis.barsMS
        let count = bars.count
        guard count >= 2 else {
            return count == 1 ? [.init(kind: "groove", startBar: 0, endBar: 1)] : []
        }
        let vectors = barVectors(analysis, features: features)
        let novelty = boundaryStrength(vectors, energy: analysis.barEnergy)
        let starts = boundaries(novelty, count: count)
        var sections: [MusicAnalysis.Section] = []
        for (k, start) in starts.enumerated() {
            let end = k + 1 < starts.count ? starts[k + 1] : count
            sections.append(.init(kind: "groove", startBar: start, endBar: end))
        }
        return named(sections, analysis: analysis)
    }

    /// Each bar as one row: its mean timbre, loudness and busyness, every
    /// dimension scaled to the song.
    static func barVectors(_ analysis: MusicAnalysis, features: MusicFeatures) -> [[Double]] {
        let width = MusicFeatures.timbreWidth
        let fps = features.framesPerSecond
        let bars = analysis.barsMS
        func frame(_ ms: Int) -> Int {
            min(features.count, max(0, Int(((Double(ms) / 1000 - features.firstFrameSeconds) * fps).rounded())))
        }
        var rows: [[Double]] = bars.indices.map { index in
            let lo = frame(bars[index]), hi = max(lo + 1, frame(analysis.barEndMS(index)))
            var row = [Double](repeating: 0, count: width + 2)
            var used = 0
            for f in lo..<min(hi, features.count) {
                for k in 0..<width { row[k] += Double(features.timbre[f * width + k]) }
                row[width] += Double(features.onset[f])
                row[width + 1] += Double(features.loudness[f] * features.loudness[f])
                used += 1
            }
            guard used > 0 else { return row }
            for k in row.indices { row[k] /= Double(used) }
            row[width + 1] = 10 * log10(row[width + 1] + 1e-12) / 10
            return row
        }
        // Scale each dimension to the song, so none drowns the others.
        let dims = width + 2
        for k in 0..<dims {
            let values = rows.map { $0[k] }
            let mean = values.reduce(0, +) / Double(values.count)
            let spread = sqrt(values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count))
            for index in rows.indices { rows[index][k] = spread > 1e-9 ? (rows[index][k] - mean) / spread : 0 }
        }
        // Harmony counts as one voice among timbre, loudness and busyness.
        for index in rows.indices { for k in 0..<12 { rows[index][k] *= 0.4 } }
        return rows
    }

    /// How strongly a part changes at each bar: the difference between the
    /// bars just before it and just after it (a checkerboard over their
    /// likeness, after Foote 2000), and how far the energy steps.
    static func boundaryStrength(_ rows: [[Double]], energy: [Float]) -> [Double] {
        let count = rows.count
        let reach = 4
        func distance(_ a: [Double], _ b: [Double]) -> Double {
            var sum = 0.0
            for k in a.indices { sum += (a[k] - b[k]) * (a[k] - b[k]) }
            return sqrt(sum / Double(max(1, a.count)))
        }
        return (0..<count).map { bar in
            guard bar > 0 else { return 0 }
            let before = max(0, bar - reach)..<bar, after = bar..<min(count, bar + reach)
            var across = 0.0, within = 0.0, nAcross = 0.0, nWithin = 0.0
            for i in before {
                for j in after {
                    let w = 1.0 / Double(1 + (bar - 1 - i) + (j - bar))
                    across += w * distance(rows[i], rows[j]); nAcross += w
                }
            }
            for group in [before, after] {
                for i in group {
                    for j in group where j > i {
                        within += distance(rows[i], rows[j]); nWithin += 1
                    }
                }
            }
            let contrast = (nAcross > 0 ? across / nAcross : 0) - (nWithin > 0 ? within / nWithin : 0)
            let e0 = before.isEmpty ? 0 : before.map { Double(energy[$0]) }.reduce(0, +) / Double(before.count)
            let e1 = after.isEmpty ? 0 : after.map { Double(energy[$0]) }.reduce(0, +) / Double(after.count)
            return max(0, contrast) + 2 * abs(e1 - e0)
        }
    }

    /// The bars where parts start: the bars that change more than the two
    /// bars either side of them, strongest first, no two closer than
    /// `shortestBars`, and none weaker than a quarter of the song's biggest
    /// change. The first and last two bars are left out, where the window
    /// either side runs off the song.
    static func boundaries(_ strength: [Double], count: Int) -> [Int] {
        guard count > 4 else { return [0] }
        var usable = strength
        for bar in 0..<min(2, count) { usable[bar] = 0 }
        for bar in max(0, count - 2)..<count { usable[bar] = 0 }
        let top = usable.max() ?? 0
        let floor = max(0.25, 0.25 * top)
        var peaks: [Int] = []
        for bar in 2..<(count - 2) where usable[bar] >= floor {
            let lo = max(0, bar - 2), hi = min(count - 1, bar + 2)
            if (lo...hi).allSatisfy({ usable[$0] <= usable[bar] }) { peaks.append(bar) }
        }
        var chosen: [Int] = []
        for bar in peaks.sorted(by: { usable[$0] > usable[$1] }) where chosen.allSatisfy({ abs($0 - bar) >= shortestBars }) {
            chosen.append(bar)
        }
        return [0] + chosen.sorted()
    }

    /// Names by energy: a quieter first part is the intro and a quieter last
    /// part the outro, the loudest parts are drops, a part rising into a drop
    /// is its build, a quiet part between is a breakdown, the rest grooves.
    static func named(_ sections: [MusicAnalysis.Section], analysis: MusicAnalysis) -> [MusicAnalysis.Section] {
        guard sections.count > 1 else { return sections }
        let levels = sections.map { section -> Double in
            let energies = (section.startBar..<section.endBar).map { bar in
                Double(analysis.energy(fromMS: analysis.barsMS[bar], toMS: analysis.barEndMS(bar)))
            }
            return energies.reduce(0, +) / Double(max(1, energies.count))
        }
        let loudest = levels.max() ?? 1, quietest = levels.min() ?? 0
        let range = max(0.05, loudest - quietest)
        let relative = levels.map { ($0 - quietest) / range }
        var out = sections
        let last = out.count - 1
        for index in out.indices {
            let level = relative[index]
            if level >= 0.8 { out[index].kind = "drop" }
            else if level <= 0.3 { out[index].kind = "breakdown" }
            else { out[index].kind = "groove" }
        }
        for index in out.indices where out[index].kind != "drop" {
            if index + 1 <= last, out[index + 1].kind == "drop", out[index].kind == "groove",
               relative[index] < relative[index + 1] {
                out[index].kind = "build"
            }
        }
        if out[0].kind != "drop", relative[0] < relative[1] { out[0].kind = "intro" }
        if out[last].kind != "drop", relative[last] < relative[last - 1] { out[last].kind = "outro" }
        return out
    }
}
