import Foundation

// The music turned up all at once: a hit made with the fader rather than by
// the music.
//
// The user, 2026-12-04, on the Photonz reel take 1: "The music was good but
// there were places where i felt like the volume cranked up too abruptly."
// Measured on the reel (ffmpeg ebur128): momentary loudness -26 LUFS at
// 14.1 s, -14 at 14.9 s. The generated take under it was nearly flat at the
// reveal (3 LU); the jump was the edit's own level line, pulled 7 dB down for
// a second and slammed back 9.5 dB in 30 ms, because `watch_video` asked for a
// hit on the reveal and a level step reads as one. Real cues jump at their
// drops too (26 library sizzle cues, 2026-12-06: 4 to 40 LU in the second
// across the drop, median about 10), so the sound alone cannot tell the two
// apart. The level line can: a hit the music plays brings parts in, a hit
// the fader makes turns everything up at once.
//
// So a jump is a rise of the level line that every sounding part of one
// layer shares: the take's own line, or with stems every stem's together.
// A stem coming in from silence on its downbeat is the arrangement and is
// not counted, and neither is anything rising out of silence (a fade in, a
// stop before a hit). A duck coming back up after a voice rises
// `SpeechDuck.amountDB` over `SpeechDuck.rampMS`, slower than a jump.

extension VideoWatch {

    /// One place a layer's level line turns the whole sound up at once.
    public struct LevelJump: Codable, Hashable, Sendable {
        public var layerID: UUID
        /// When the rise completes, on the document's clock.
        public var atMS: Int
        /// How far it rises, in dB.
        public var riseDB: Double
        /// Over how long, in milliseconds.
        public var overMS: Int

        public init(layerID: UUID, atMS: Int, riseDB: Double, overMS: Int) {
            self.layerID = layerID
            self.atMS = atMS
            self.riseDB = riseDB
            self.overMS = overMS
        }
    }

    /// A rise of at least this many dB...
    public static let levelJumpDB = 6.0
    /// ...within this long is a jump. A duck's return rises 4.9 dB in its
    /// first 150 ms (a level line runs straight in gain, so most of a rise in
    /// dB comes early); a fader slam does all of it in a few tens.
    public static let levelJumpWithinMS = 150
    /// A part under this level is coming out of silence, not being turned up.
    public static let levelJumpFloorDB = -40.0
    /// How finely the level line is read.
    static let levelJumpStepMS = 10

    /// Every place inside `fromMS..<toMS` where a layer of `mix` is turned
    /// up by `levelJumpDB` or more within `levelJumpWithinMS`, in time order.
    public static func levelJumps(_ mix: [AudioMixSegment], fromMS: Int, toMS: Int) -> [LevelJump] {
        let step = levelJumpStepMS
        let within = levelJumpWithinMS / step
        var found: [LevelJump] = []
        // Layer by layer, part by part (a stem, or the take's own sound).
        var layers: [UUID: [UUID: [AudioMixSegment]]] = [:]
        for segment in mix where segment.endMS > fromMS - levelJumpWithinMS && segment.startMS < toMS {
            layers[segment.layerID, default: [:]][segment.sound.id, default: []].append(segment)
        }
        for (layerID, parts) in layers.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            let start = fromMS - levelJumpWithinMS
            let count = max(0, (toMS - start) / step + 1)
            guard count > within else { continue }
            // Each part's level in dB at every step; nil where it is not playing.
            let lines: [[Double?]] = parts.values.map { segments in
                (0..<count).map { i in
                    let ms = start + i * step
                    let playing = segments.filter { $0.contains(ms: ms) }
                    guard !playing.isEmpty else { return nil }
                    let gain = playing.map { $0.gain(atMS: ms) }.max() ?? 0
                    return gain > 0 ? 20 * log10(gain) : -200
                }
            }
            // The rise every part playing on both sides shares, at each step.
            var shared = [Double](repeating: 0, count: count)
            var span = [Int](repeating: 0, count: count)
            var which = [Int](repeating: 0, count: count)
            for i in within..<count {
                var rise: Double?
                var over = 0, part = 0
                for (k, line) in lines.enumerated() {
                    guard let now = line[i] else { continue }
                    var low = now, lowAt = i
                    var whole = true
                    for j in (i - within)..<i {
                        guard let v = line[j] else { whole = false; break }
                        if v <= low { low = v; lowAt = j }
                    }
                    // Where the rise really starts: back down the slope it
                    // climbed, however long before the window that was.
                    var trough = low, back = lowAt
                    while back > 0, let v = line[back - 1], v <= trough + 0.01 { trough = v; back -= 1 }
                    // A part that was not playing, or came out of silence, is
                    // arriving: it neither makes nor stops a jump.
                    let started = back > 0 && line[back - 1] == nil
                    guard whole, !started, trough > levelJumpFloorDB else { continue }
                    if rise == nil || now - low < rise ?? 0 { rise = now - low; over = (i - lowAt) * step; part = k }
                }
                shared[i] = rise ?? 0
                span[i] = over
                which[i] = part
            }
            // One jump per rise: the step where it peaks, the first such.
            var i = within
            while i < count {
                guard shared[i] >= levelJumpDB else { i += 1; continue }
                var top = i
                var j = i
                while j + 1 < count, shared[j + 1] >= levelJumpDB || j + 1 - i < within {
                    j += 1
                    if shared[j] > shared[top] + 0.05 { top = j }
                }
                // The rise completes where the level stops climbing.
                let lowAt = top - span[top] / step
                let line = lines[which[top]]
                var done = top
                while done > lowAt, let a = line[done], let b = line[done - 1], a - b < 0.01 {
                    done -= 1
                }
                let ms = start + done * step
                if ms >= fromMS, ms < toMS {
                    found.append(LevelJump(layerID: layerID, atMS: ms,
                                           riseDB: (shared[top] * 10).rounded() / 10,
                                           overMS: max(step, (done - lowAt) * step)))
                }
                i = j + 1
            }
        }
        return found.sorted { $0.atMS < $1.atMS }
    }
}
