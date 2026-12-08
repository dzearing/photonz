import CoreGraphics
import Foundation

/// What an agent learns by watching a stretch of its own video (`watch_video`,
/// the an-agent-can-watch-its-own-video task, 2026-12-02).
///
/// An agent sees stills. A still cannot show a frame that holds while
/// everything around it flows, a layer that blinks out for one frame inside a
/// transition, a cut a tenth of a second off the beat, a line of type gone
/// before it can be read, or a silent gap in the sound. Each of those is
/// measured here, on numbers the app hands over: small grey frames, the
/// times of cuts and beats, pictures of a line of type alone, and the mix's
/// samples. Every measure is a plain function so a made case with the fault,
/// and one without, can check it (`VideoWatchTests`).
public enum VideoWatch {

    // MARK: - Frames

    /// One frame, small and grey, one value a pixel: what motion is read on.
    public struct Grey: Hashable, Sendable {
        public var values: [UInt8]
        public var width: Int
        public var height: Int
        public init(values: [UInt8], width: Int, height: Int) {
            self.values = values
            self.width = width
            self.height = height
        }
    }

    /// How much the picture changed from `a` to `b`: the mean difference of
    /// a pixel, in grey levels (0 to 255).
    public static func change(_ a: Grey, _ b: Grey) -> Double {
        let count = min(a.values.count, b.values.count)
        guard count > 0 else { return 0 }
        var total = 0
        for index in 0..<count { total += abs(Int(a.values[index]) - Int(b.values[index])) }
        return Double(total) / Double(count)
    }

    /// A frame's brightness and how much it varies across the picture.
    public struct Tone: Hashable, Sendable {
        /// The mean grey level.
        public var mean: Double
        /// How far a pixel is from the mean, typically.
        public var spread: Double
        public init(mean: Double, spread: Double) {
            self.mean = mean
            self.spread = spread
        }
    }

    public static func tone(_ frame: Grey) -> Tone {
        guard !frame.values.isEmpty else { return Tone(mean: 0, spread: 0) }
        let n = Double(frame.values.count)
        var sum = 0.0, squares = 0.0
        for value in frame.values {
            let v = Double(value)
            sum += v
            squares += v * v
        }
        let mean = sum / n
        return Tone(mean: mean, spread: max(0, squares / n - mean * mean).squareRoot())
    }

    // MARK: - Hitches

    /// A frame that steps instead of flowing.
    public struct Hitch: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable {
            /// The picture stood still for a frame while it was moving on
            /// both sides: a dropped or doubled frame, felt as a stutter.
            case held
            /// The picture moved far more in one frame than in the frames
            /// round it: a jump, felt as a hitch.
            case jump
        }
        public var atMS: Int
        public var kind: Kind
        /// The change into this frame, and the typical change round it, in
        /// grey levels.
        public var change: Double
        public var around: Double
    }

    /// Below this the picture is still, in mean grey levels a frame. Low,
    /// since a small thing gliding over a still picture (a pointer, a
    /// badge) moves only a few pixels of the whole: drawn frames of a still
    /// picture are exactly alike, so nothing but motion comes over it.
    public static let stillChange = 0.05
    /// A frame moving this many times what the frames round it move is a jump.
    public static let jumpRatio = 3.0
    /// A frame moving under this share of what the frames round it move,
    /// while both its neighbours move, is held.
    public static let heldShare = 0.2
    /// A jump moves at least this much, in mean grey levels, and either kind
    /// of step interrupts motion at least `leastMotion` big: steps under these
    /// are too small to see, and a near-still screen recording changing all
    /// at once (a dialog opening) is what it shows, not a stutter.
    public static let leastJump = 1.0
    public static let leastMotion = 0.1

    /// The frames of a stretch that step instead of flowing.
    ///
    /// - changes: `changes[i]` is the change from frame i-1 into frame i
    ///   (`changes[0]` is not read).
    /// - timesMS: frame i's moment.
    /// - meant: stretches where a step is the edit's own doing (a cut and its
    ///   transition, a layer coming on or going off), never a hitch.
    public static func hitches(changes: [Double], timesMS: [Int], meant: [ClosedRange<Int>]) -> [Hitch] {
        let n = min(changes.count, timesMS.count)
        guard n > 4 else { return [] }
        func isMeant(_ i: Int) -> Bool {
            meant.contains { $0.contains(timesMS[i]) || $0.contains(timesMS[max(0, i - 1)]) }
        }
        var found: [Hitch] = []
        for i in 1..<n where !isMeant(i) {
            let round = (max(1, i - 3)...min(n - 1, i + 3)).filter { $0 != i && !isMeant($0) }.map { changes[$0] }
            guard round.count >= 4 else { continue }
            let typical = median(round)
            guard typical >= leastMotion else { continue }
            let change = changes[i]
            if change > typical * jumpRatio, change >= leastJump {
                found.append(Hitch(atMS: timesMS[i], kind: .jump, change: change, around: typical))
            } else if change < typical * heldShare, i + 1 < n, !isMeant(i + 1),
                      changes[i - 1] >= typical * 0.5, changes[i + 1] >= typical * 0.5 {
                found.append(Hitch(atMS: timesMS[i], kind: .held, change: change, around: typical))
            }
        }
        return found
    }

    // MARK: - Blank and flashing frames

    public struct Blank: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable {
            /// A run of frames of one flat colour between frames that show
            /// something: black, white or a colour, nothing drawn on it.
            case black, white, flat
            /// A frame or two far brighter or darker than both sides.
            case flash
        }
        public var fromMS: Int
        /// One frame past the last.
        public var toMS: Int
        public var kind: Kind
    }

    /// A frame varying less than this across the whole picture is one flat colour.
    public static let flatSpread = 2.0
    /// A flash moves the brightness this far against both sides.
    public static let flashStep = 40.0

    /// Runs of flat frames between frames that show something, and frames
    /// that flash, outside `meant` (a dip to black is a transition's own).
    ///
    /// - flatIsFault: per frame, whether one flat colour there is a fault
    ///   (`flatIsFault(in:)`); every frame when left out.
    public static func blanks(tones: [Tone], timesMS: [Int], frameMS: Int, meant: [ClosedRange<Int>],
                              flatIsFault: [Bool]? = nil) -> [Blank] {
        let n = min(tones.count, timesMS.count)
        guard n > 2 else { return [] }
        func isMeant(_ i: Int) -> Bool { meant.contains { $0.contains(timesMS[i]) } }
        var found: [Blank] = []
        var i = 0
        while i < n {
            guard tones[i].spread < flatSpread else { i += 1; continue }
            var j = i
            while j + 1 < n, tones[j + 1].spread < flatSpread { j += 1 }
            // Between two frames that show something; a stretch that starts
            // or ends flat is a fade from or to nothing, a choice.
            if i > 0, j < n - 1, !(i...j).allSatisfy(isMeant), (i...j).contains(where: { flatIsFault?[$0] ?? true }) {
                let mean = (i...j).map { tones[$0].mean }.reduce(0, +) / Double(j - i + 1)
                let kind: Blank.Kind = mean < 16 ? .black : mean > 239 ? .white : .flat
                found.append(Blank(fromMS: timesMS[i], toMS: timesMS[j] + frameMS, kind: kind))
            }
            i = j + 1
        }
        // A flash: one frame, or two, off from both sides the same way while
        // the sides agree with each other.
        for width in 1...2 {
            for i in 1..<max(1, n - width) {
                let before = tones[i - 1].mean, after = tones[i + width].mean
                guard abs(before - after) < flashStep / 3, !isMeant(i) else { continue }
                let inside = (i..<(i + width)).map { tones[$0].mean }
                let up = inside.allSatisfy { $0 - max(before, after) > flashStep }
                let down = inside.allSatisfy { min(before, after) - $0 > flashStep }
                guard up || down else { continue }
                let from = timesMS[i], to = timesMS[i + width - 1] + frameMS
                if found.contains(where: { $0.fromMS < to && from < $0.toMS }) { continue }
                found.append(Blank(fromMS: from, toMS: to, kind: .flash))
            }
        }
        return found.sorted { $0.fromMS < $1.fromMS }
    }

    /// Whether one flat colour at this moment of the document
    /// (`drawn(atTimeMS:)`) is a fault: nothing is drawn at all, or a
    /// picture or recording is on screen and a picture is never one colour.
    /// A frame of nothing but a plain backdrop, shapes and type between two
    /// lines is the edit's own beat of empty space.
    public static func flatIsFault(in shown: PhotonzDocument) -> Bool {
        var drawsAnything = false, drawsPicture = false
        func walk(_ layers: [Layer], opacity: Double) {
            for layer in layers where layer.isVisible {
                let seen = opacity * layer.style.opacity
                guard seen > 0.02 else { continue }
                switch layer.content {
                case .sound: break
                case .image, .collage: drawsAnything = true; drawsPicture = true
                case .group: break
                default: drawsAnything = true
                }
                if !layer.children.isEmpty { walk(layer.children, opacity: seen) }
            }
        }
        walk(shown.layers, opacity: 1)
        return !drawsAnything || drawsPicture
    }

    // MARK: - Blinks inside a transition

    /// How evenly a cut's transition moves: its biggest frame change against
    /// the typical one. A layer that blinks out or in for a frame shows as
    /// one change far bigger than its neighbours.
    public struct Blink: Codable, Hashable, Sendable {
        public var cutMS: Int
        public var lengthMS: Int
        public var median: Double
        public var peak: Double
        public var peakAtMS: Int
        public var ratio: Double
        /// A hard cut always passes: its one big change IS the cut.
        public var passes: Bool
        /// Read from the frames (`blink(frames:...)`): the biggest step
        /// against what a hard cut between the settled shots would change.
        public var cutShare: Double = 0
        /// ...and whether a frame left the move and came back, rather than
        /// the move doing its changing all in one frame.
        public var outAndBack: Bool = false
    }

    /// The largest frame change inside a transition may be this many times its median.
    public static let blinkBar = 3.0
    /// Frames changing less than this are left out of a transition's median,
    /// so a held frame does not make every move look like a spike.
    public static let movingChange = 0.5

    /// The blink ratio of the transition at `cutMS` of `lengthMS` (0 for a
    /// hard cut), read over the transition and a tenth of a second either
    /// side, since a transition may sit before, across or after its cut.
    public static func blink(changes: [Double], timesMS: [Int], cutMS: Int, lengthMS: Int) -> Blink? {
        let reach = max(0, lengthMS) + 100
        let n = min(changes.count, timesMS.count)
        let inside = (1..<max(1, n)).filter { abs(timesMS[$0] - cutMS) <= reach }
        guard !inside.isEmpty else { return nil }
        let values = inside.map { changes[$0] }
        let moving = values.filter { $0 > movingChange }
        let middle = moving.isEmpty ? 0.01 : median(moving)
        let peak = values.max() ?? 0
        let peakIndex = inside[values.firstIndex(of: peak) ?? 0]
        let ratio = peak / max(middle, 0.01)
        return Blink(cutMS: cutMS, lengthMS: lengthMS, median: middle, peak: peak,
                     peakAtMS: timesMS[peakIndex],
                     ratio: ratio, passes: lengthMS == 0 || ratio <= blinkBar)
    }

    /// **A blink read from the frames themselves**, which is what
    /// `watch_video` asks. The median rule above calls every quick move a
    /// blink: a whip pan or a flash is MEANT to change fastest in its middle,
    /// and over a 0.4 s move with still shots either side its fastest step is
    /// always several times the median (the reel-cost eval, 2026-12-07: whip
    /// 5.3, zoom 4.1, flash 9.4, and an agent swapped kinds four times chasing
    /// it). So a transition blinks only where one of two things is seen:
    ///
    /// * **a frame leaves the move and comes back**: it is far from both its
    ///   neighbours (each step more than `blinkBar` times the median) while
    ///   those neighbours are close to each other (a layer drawn for one frame,
    ///   or missing for one);
    /// * **one frame does the whole change**: its step is at least
    ///   `oneFrameShare` of what a hard cut between the settled shots would
    ///   change (a picture that covers the other at once: the 3D kinds' old
    ///   bug; a sweep that crosses most of the frame in one step). Not asked
    ///   of a dip (`throughColour`), whose colour is meant to be more change
    ///   than the cut.
    ///
    /// The second is the renderer's own bar for the modern set
    /// (`ModernTransitionRenderTests`: biggest step under 0.8 of a hard
    /// cut's), so the tool an agent watches with and the tests agree.
    public static func blink(frames: [Grey], timesMS: [Int], cutMS: Int, lengthMS: Int,
                             throughColour: Bool = false) -> Blink? {
        let n = min(frames.count, timesMS.count)
        guard n > 2 else { return nil }
        let changes = [0] + (1..<n).map { change(frames[$0 - 1], frames[$0]) }
        guard var read = blink(changes: changes, timesMS: Array(timesMS.prefix(n)), cutMS: cutMS,
                               lengthMS: lengthMS) else { return nil }
        guard lengthMS > 0 else { return read }
        let reach = lengthMS + 100
        let inside = (1..<n).filter { abs(timesMS[$0] - cutMS) <= reach }
        guard let first = inside.first, let last = inside.last else { return read }
        let hardCut = change(frames[first - 1], frames[last])
        let bar = blinkBar * max(read.median, 0.01)
        var outAndBack: (index: Int, size: Double)?
        var oneFrame: (index: Int, size: Double)?
        for i in inside {
            let step = changes[i]
            // Out and back: frame i is far from both neighbours, which agree.
            if i + 1 < n {
                let near = min(step, changes[i + 1])
                if near > bar, change(frames[i - 1], frames[i + 1]) < 0.5 * near,
                   near > (outAndBack?.size ?? 0) {
                    outAndBack = (i, near)
                }
            }
            // All at once: most of the cut's change in one step.
            if !throughColour, hardCut > 0, step >= oneFrameShare * hardCut, step > bar,
               step > (oneFrame?.size ?? 0) {
                oneFrame = (i, step)
            }
        }
        read.cutShare = hardCut > 0 ? read.peak / hardCut : 0
        if let hit = outAndBack ?? oneFrame {
            read.passes = false
            read.peakAtMS = timesMS[hit.index]
            read.outAndBack = outAndBack != nil
        } else {
            read.passes = true
        }
        return read
    }

    /// The share of a hard cut's change one frame of a transition may make on
    /// its own (`blink(frames:...)`).
    public static let oneFrameShare = 0.8

    // MARK: - On the beat

    /// Where a moment falls against the music.
    public struct OnTheBeat: Codable, Hashable, Sendable {
        /// The moment minus the nearest beat, in milliseconds: positive is
        /// late. Nil with no beats.
        public var offBeatMS: Int?
        /// The moment minus the nearest bar line.
        public var offBarMS: Int?
        public var onBeat: Bool
        public var onBar: Bool
    }

    /// Within this of a beat counts as on it. A tenth of a second off reads
    /// as late to most people; under about two frames does not.
    public static let onBeatMS = 50

    public static func onTheBeat(_ ms: Int, beatsMS: [Int], barsMS: [Int]) -> OnTheBeat {
        func nearest(_ list: [Int]) -> Int? {
            list.min { abs($0 - ms) < abs($1 - ms) }.map { ms - $0 }
        }
        let beat = nearest(beatsMS), bar = nearest(barsMS)
        return OnTheBeat(offBeatMS: beat, offBarMS: bar,
                         onBeat: beat.map { abs($0) <= onBeatMS } ?? false,
                         onBar: bar.map { abs($0) <= onBeatMS } ?? false)
    }

    // MARK: - Time to read

    public static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.filter { $0.contains { $0.isLetter || $0.isNumber } }.count
    }

    /// How long a line has to be on screen to be read: a third of a second
    /// to find it and a quarter second a word, about 240 words a minute, the
    /// pace of a person reading a short line they have never seen.
    public static func secondsToRead(words: Int) -> Double {
        words <= 0 ? 0 : 0.35 + 0.25 * Double(words)
    }

    /// A line of type on screen.
    public struct Line: Codable, Hashable, Sendable {
        public var layer: String
        public var text: String
        public var inMS: Int
        public var outMS: Int
        public var words: Int
        public init(layer: String, text: String, inMS: Int, outMS: Int, words: Int) {
            self.layer = layer
            self.text = text
            self.inMS = inMS
            self.outMS = outMS
            self.words = words
        }
        public var seconds: Double { Double(outMS - inMS) / 1000 }
        public var secondsToRead: Double { VideoWatch.secondsToRead(words: words) }
        public var longEnough: Bool { seconds + 0.0005 >= secondsToRead }
    }

    /// The text layers drawn in a moment of the document (`drawn(atTimeMS:)`),
    /// each with its words, where it and every group round it is visible and
    /// at least a third opaque.
    public static func textShown(in shown: PhotonzDocument) -> [(id: UUID, text: String)] {
        var found: [(UUID, String)] = []
        func walk(_ layers: [Layer], opacity: Double) {
            for layer in layers where layer.isVisible {
                let seen = opacity * layer.style.opacity
                guard seen > 0.33 else { continue }
                if case .text(let words) = layer.content {
                    let text = words.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { found.append((layer.id, text)) }
                }
                if !layer.children.isEmpty { walk(layer.children, opacity: seen) }
            }
        }
        walk(shown.layers, opacity: 1)
        return found
    }

    /// When a line of type comes on and when its entrance has finished: the
    /// stretch its letters move on their own by design (a typewriter, a
    /// letter at a time), on the document's clock. Nil for a line with no
    /// time of its own or in a group round it.
    public static func entrance(of id: UUID, in document: PhotonzDocument) -> ClosedRange<Int>? {
        guard let timed = ([id] + document.ancestorIDs(of: id)).first(where: { document.layer(id: $0)?.time != nil }),
              let time = document.layer(id: timed)?.time else { return nil }
        return time.inMS...(time.inMS + max(0, document.titleArrivalMS(layerID: timed)))
    }

    /// Whether a line of type comes on at `inMS` only because the picture it
    /// is part of does: a word of a screenshot rebuilt as pieces, which has
    /// no time of its own and arrives, within a frame, with the group holding
    /// it and the picture in it. That arrival is the picture's, so it is
    /// never a line of type placed off the beat. A line with its own time, a
    /// title's line (its group holds no picture), or a word of the set that
    /// comes on later by its own key is placed, and is judged.
    public static func arrivesWithItsPicture(_ id: UUID, in document: PhotonzDocument, atMS inMS: Int,
                                             frameMS: Int) -> Bool {
        guard let line = document.layer(id: id), line.time == nil,
              let carrierID = document.ancestorIDs(of: id).first(where: { document.layer(id: $0)?.time != nil }),
              let carrier = document.layer(id: carrierID), let time = carrier.time,
              abs(inMS - time.inMS) <= frameMS else { return false }
        return carrier.selfAndDescendants.contains { piece in
            if case .image = piece.content { return true }
            return false
        }
    }

    /// Whether a line's letters are keyed to move against one another (its
    /// spacing, weight, width or line height), so their slipping is the
    /// design rather than jitter.
    public static func lettersMoveOnTheirOwn(_ layer: Layer) -> Bool {
        (layer.motions ?? []).contains { [.tracking, .fontWeight, .fontStretch, .lineHeight].contains($0.property) }
    }

    /// The lines of type over a stretch, from which were drawn at each
    /// frame: one line for each unbroken run a layer is on screen.
    public static func lines(shown: [(ms: Int, text: [(id: UUID, text: String)])], frameMS: Int) -> [Line] {
        var open: [UUID: Line] = [:]
        var done: [Line] = []
        for (ms, onScreen) in shown {
            let now = Set(onScreen.map(\.id))
            for (id, line) in open where !now.contains(id) {
                done.append(line)
                open[id] = nil
            }
            for (id, text) in onScreen {
                if var line = open[id] {
                    line.outMS = ms + frameMS
                    open[id] = line
                } else {
                    open[id] = Line(layer: id.uuidString, text: text, inMS: ms, outMS: ms + frameMS,
                                    words: wordCount(text))
                }
            }
        }
        done.append(contentsOf: open.values)
        return done.sorted { ($0.inMS, $0.layer) < ($1.inMS, $1.layer) }
    }

    // MARK: - Type against what is behind it

    /// The relative luminance of an sRGB colour, nought to one (WCAG).
    public static func luminance(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Double {
        func linear(_ c: UInt8) -> Double {
            let v = Double(c) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// The contrast ratio between two luminances, 1 to 21 (WCAG).
    public static func contrast(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public struct TypeContrast: Codable, Hashable, Sendable {
        /// The contrast the worst tenth of what is right round the letters
        /// gives: the part of the line a reader struggles with.
        public var worst: Double
        /// The contrast with the typical part of what is round the letters.
        public var typical: Double
        public var bar: Double
        public var passes: Bool { worst >= bar }
        public init(worst: Double, typical: Double, bar: Double) {
            self.worst = worst
            self.typical = typical
            self.bar = bar
        }
    }

    /// A moment of the document (`drawn(atTimeMS:)`) with one line of type
    /// left to draw and nothing round it (no plate, no highlight, no shadow,
    /// no light): what says where its letters are in the frame.
    ///
    /// The line stays IN PLACE, inside every group it sits in, and only what
    /// those groups draw of their own is taken away (a background, a shadow),
    /// so a group turned in space still carries it. A screenshot rebuilt as
    /// pieces and pulled apart is a set swung round with every word lifted off
    /// it; drawn on its own, a word lost the swing and landed where the frame
    /// has none of its letters, and every word read 1.0:1. Nil for a layer
    /// not in the document.
    public static func lettersAlone(_ id: UUID, in shown: PhotonzDocument) -> PhotonzDocument? {
        var found = false
        func keep(_ layers: [Layer]) -> [Layer] {
            layers.map { original in
                var layer = original
                if layer.id == id {
                    found = true
                    layer.isVisible = true
                    layer.style.shadows = []
                    if case .text(var words) = layer.content {
                        words.plateHex = nil
                        words.plateEndHex = nil
                        words.plateGradient = nil
                        words.highlight = nil
                        layer.content = .text(words)
                    }
                    return layer
                }
                let before = found
                if layer.isGroup { layer.children = keep(layer.children) }
                if found && !before, case .group(var group) = layer.content {
                    // Round the line: it carries it, and draws nothing itself.
                    group.background = nil
                    layer.content = .group(group)
                    layer.style.shadows = []
                } else {
                    layer.isVisible = false
                }
                return layer
            }
        }
        var alone = shown
        alone.layers = keep(shown.layers)
        alone.light = nil
        return found ? alone : nil
    }

    /// The tallest a capital needs to be, in pixels, for a line's letters to
    /// have solid pixels in them: read smaller, a stroke is thinner than a
    /// pixel, every letter pixel is partly ground, and light type on a dark
    /// panel read 3:1 where the file shows 5.5:1.
    public static let readCapPixels: CGFloat = 16

    /// The scale a line of type is read at: the small size the frames are
    /// watched at when its capitals are big enough there, else the export's
    /// own size, else twice it (no larger, so a line of tiny type is read
    /// as the file can show it, sharpened once).
    public static func typeReadScale(fontSize: CGFloat, canvasWidth: CGFloat, exportWidth: CGFloat) -> CGFloat {
        let width = max(1, canvasWidth)
        let export = exportWidth / width
        let ladder = [min(640 / width, export), export, export * 2]
        return ladder.first { fontSize * 0.7 * $0 >= readCapPixels } ?? export * 2
    }

    /// The box round the ink in a picture of one line drawn alone (one value
    /// a pixel, its coverage), `padding` pixels bigger on every side and
    /// kept on the picture, in pixels from the top left. Nil when nothing is
    /// drawn.
    public static func inkBox(_ ink: [UInt8], width: Int, height: Int, padding: Int = 0) -> CGRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where ink[y * width + x] >= 128 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        let left = max(0, minX - padding), top = max(0, minY - padding)
        let right = min(width, maxX + 1 + padding), bottom = min(height, maxY + 1 + padding)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Display type (a title, a headline) reads at 3 to 1; small type needs 4.5 (WCAG).
    public static let displayContrastBar = 3.0
    public static let smallContrastBar = 4.5

    /// How well a line of type stands off what is drawn round it.
    ///
    /// - frame: the whole frame, RGBA, as the file shows it.
    /// - ink: the line drawn alone at the same size, one value a pixel
    ///   (its coverage): where the letters are.
    /// - small: whether the type is small, which raises the bar.
    ///
    /// The letters' colour is read off the frame where the ink is solid; what
    /// is behind them is read off a ring a few pixels round the letters, so a
    /// shadow, a glow or a plate drawn behind the type counts, as it does for
    /// a reader.
    public static func typeContrast(frame: [UInt8], ink: [UInt8], width: Int, height: Int,
                                    small: Bool = false) -> TypeContrast? {
        let count = width * height
        guard count > 0, frame.count >= count * 4, ink.count >= count else { return nil }
        func lum(_ i: Int) -> Double { luminance(frame[i * 4], frame[i * 4 + 1], frame[i * 4 + 2]) }
        let solid = (ink.max() ?? 0) >= 230 ? 230 : max(1, Int(ink.max() ?? 0) * 9 / 10)
        var letters: [Double] = []
        var near = [Bool](repeating: false, count: count)
        let reach = 3
        for y in 0..<height {
            for x in 0..<width where ink[y * width + x] >= 128 {
                if Int(ink[y * width + x]) >= solid { letters.append(lum(y * width + x)) }
                for ny in max(0, y - reach)...min(height - 1, y + reach) {
                    for nx in max(0, x - reach)...min(width - 1, x + reach) { near[ny * width + nx] = true }
                }
            }
        }
        var ring: [Double] = []
        for i in 0..<count where near[i] && ink[i] == 0 { ring.append(lum(i)) }
        guard !letters.isEmpty, !ring.isEmpty else { return nil }
        let type = median(letters)
        let ratios = ring.map { contrast(type, $0) }.sorted()
        return TypeContrast(worst: ratios[ratios.count / 10], typical: ratios[ratios.count / 2],
                            bar: small ? smallContrastBar : displayContrastBar)
    }

    // MARK: - Sound

    /// The mix, as the file holds it.
    public struct Sound: Sendable {
        /// Interleaved, -1 to 1.
        public var samples: [Float]
        public var channels: Int
        public var rate: Double
        public init(samples: [Float], channels: Int, rate: Double) {
            self.samples = samples
            self.channels = max(1, channels)
            self.rate = rate
        }
        public var frameCount: Int { samples.count / channels }
        public var durationMS: Int { Int((Double(frameCount) / max(1, rate) * 1000).rounded()) }
    }

    /// A stretch of sound, in milliseconds.
    public struct Stretch: Codable, Hashable, Sendable {
        public var fromMS: Int
        public var toMS: Int
    }

    /// Quieter than this is silence, in dB against full scale.
    public static let silenceFloorDB = -50.0
    /// The shortest silence worth naming.
    public static let shortestSilenceMS = 250
    public static let windowMS = 10

    /// The loudness of each 10 ms of the mix, in dB against full scale, the
    /// loudest channel's.
    public static func levels(_ sound: Sound, windowMS: Int = windowMS) -> [Double] {
        let step = max(1, Int(sound.rate * Double(windowMS) / 1000))
        let frames = sound.frameCount
        guard frames > 0 else { return [] }
        var out: [Double] = []
        out.reserveCapacity(frames / step + 1)
        var start = 0
        while start < frames {
            let end = min(frames, start + step)
            var loudest = 0.0
            for channel in 0..<sound.channels {
                var squares = 0.0
                for f in start..<end {
                    let v = Double(sound.samples[f * sound.channels + channel])
                    squares += v * v
                }
                loudest = max(loudest, squares / Double(end - start))
            }
            out.append(loudest > 0 ? 10 * log10(loudest) : -200)
            start = end
        }
        return out
    }

    /// Stretches quieter than the floor for at least `shortestSilenceMS`.
    public static func silences(_ sound: Sound) -> [Stretch] {
        let levels = levels(sound)
        var found: [Stretch] = []
        var start: Int?
        for (index, level) in (levels + [0]).enumerated() {
            if level < silenceFloorDB {
                if start == nil { start = index }
            } else if let from = start {
                if (index - from) * windowMS >= shortestSilenceMS {
                    found.append(Stretch(fromMS: from * windowMS, toMS: min(index * windowMS, sound.durationMS)))
                }
                start = nil
            }
        }
        return found
    }

    /// Where the mix clips: each run of three or more samples in a row at
    /// full scale, by when it starts.
    public static func clipping(_ sound: Sound) -> [Int] {
        var found: [Int] = []
        for channel in 0..<sound.channels {
            var run = 0
            for f in 0..<sound.frameCount {
                if abs(sound.samples[f * sound.channels + channel]) >= 0.999 {
                    run += 1
                    if run == 3 { found.append(Int(Double(f - 2) / sound.rate * 1000)) }
                } else {
                    run = 0
                }
            }
        }
        // One clip heard in both channels is one clip.
        return found.sorted().reduce(into: [Int]()) { kept, ms in
            if let last = kept.last, ms - last < 20 { return }
            kept.append(ms)
        }
    }

    /// The loudest sample, in dB against full scale.
    public static func peakDB(_ sound: Sound) -> Double {
        let peak = sound.samples.reduce(Float(0)) { max($0, abs($1)) }
        return peak > 0 ? 20 * log10(Double(peak)) : -200
    }

    /// A biquad filter (the K weighting of ITU-R BS.1770 is two of them).
    struct Biquad {
        var b0, b1, b2, a1, a2: Double
    }

    /// The two filters of K weighting at a sample rate: a shelf that lifts
    /// what is above about 1.5 kHz by 4 dB, as an ear does, and a high pass
    /// that drops the rumble below about 38 Hz.
    static func kWeighting(rate: Double) -> [Biquad] {
        // The analogue filters of BS.1770 put through the bilinear transform
        // at this rate; at 48 kHz they are exactly the standard's own numbers.
        let gain = 3.999843853973347, shelfQ = 0.7071752369554196, shelfAt = 1681.974450955533
        let vh = pow(10, gain / 20), vb = pow(vh, 0.4996667741545416)
        var k = tan(Double.pi * shelfAt / rate)
        var a0 = 1 + k / shelfQ + k * k
        let shelf = Biquad(b0: (vh + vb * k / shelfQ + k * k) / a0, b1: 2 * (k * k - vh) / a0,
                           b2: (vh - vb * k / shelfQ + k * k) / a0,
                           a1: 2 * (k * k - 1) / a0, a2: (1 - k / shelfQ + k * k) / a0)
        let passQ = 0.5003270373238773, passAt = 38.13547087602444
        k = tan(Double.pi * passAt / rate)
        a0 = 1 + k / passQ + k * k
        let highPass = Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / passQ + k * k) / a0)
        return [shelf, highPass]
    }

    /// The power of each 400 ms block, 100 ms apart, K weighted and summed
    /// over the channels, and the blocks' starts in milliseconds.
    static func blockPowers(_ sound: Sound) -> [(ms: Int, power: Double)] {
        let frames = sound.frameCount
        guard frames > 0, sound.rate > 0 else { return [] }
        let block = Int(sound.rate * 0.4), hop = Int(sound.rate * 0.1)
        guard block > 0, hop > 0, frames >= block else { return [] }
        let filters = kWeighting(rate: sound.rate)
        // One running sum of the weighted squares, all channels together, so
        // each block is one subtraction and a long mix holds one array.
        var running = [Double](repeating: 0, count: frames + 1)
        for channel in 0..<sound.channels {
            var x1 = [Double](repeating: 0, count: filters.count), x2 = x1, y1 = x1, y2 = x1
            var total = 0.0
            for f in 0..<frames {
                var v = Double(sound.samples[f * sound.channels + channel])
                for (k, q) in filters.enumerated() {
                    let y = q.b0 * v + q.b1 * x1[k] + q.b2 * x2[k] - q.a1 * y1[k] - q.a2 * y2[k]
                    x2[k] = x1[k]; x1[k] = v; y2[k] = y1[k]; y1[k] = y
                    v = y
                }
                total += v * v
                running[f + 1] += total
            }
        }
        var out: [(Int, Double)] = []
        var start = 0
        while start + block <= frames {
            out.append((Int(Double(start) / sound.rate * 1000), (running[start + block] - running[start]) / Double(block)))
            start += hop
        }
        return out
    }

    static func lufs(_ power: Double) -> Double { power > 0 ? -0.691 + 10 * log10(power) : -200 }

    /// Integrated loudness, LUFS (ITU-R BS.1770-4): K weighted, gated at
    /// -70 LUFS and then at 10 LU under the loudness of what passed.
    public static func loudness(_ sound: Sound) -> Double? {
        let blocks = blockPowers(sound).map(\.power).filter { lufs($0) > -70 }
        guard !blocks.isEmpty else { return nil }
        let relative = lufs(blocks.reduce(0, +) / Double(blocks.count)) - 10
        let kept = blocks.filter { lufs($0) > relative }
        guard !kept.isEmpty else { return nil }
        return lufs(kept.reduce(0, +) / Double(kept.count))
    }

    /// Online video plays at about -14 LUFS (the level the big players turn
    /// everything to); within a couple of LU either way is right.
    public static let loudnessTarget = -14.0
    public static let loudnessSlack = 2.0

    /// The middle of the loudest 400 ms of the mix, in milliseconds.
    public static func loudestMoment(_ sound: Sound) -> Int? {
        blockPowers(sound).max { $0.power < $1.power }.map { $0.ms + 200 }
    }

    /// A hit: a moment the sound jumps up in level.
    public struct Hit: Codable, Hashable, Sendable {
        public var atMS: Int
        /// How far it jumps over the tenth of a second before it, in dB.
        public var jumpDB: Double
    }

    /// The moments the mix jumps up in level by at least `least` dB over the
    /// tenth of a second before, strongest first; a drum hit, a boom, the
    /// downbeat of a drop.
    public static func hits(_ sound: Sound, least: Double = 6) -> [Hit] {
        let levels = levels(sound)
        guard levels.count > 11 else { return [] }
        var strength = [Double](repeating: 0, count: levels.count)
        for k in 10..<levels.count where levels[k] > silenceFloorDB + 10 {
            let before = (k - 10..<k).map { pow(10, levels[$0] / 10) }.reduce(0, +) / 10
            strength[k] = levels[k] - (before > 0 ? 10 * log10(before) : -200)
        }
        var found: [Hit] = []
        for k in strength.indices where strength[k] >= least {
            let round = max(0, k - 5)...min(strength.count - 1, k + 5)
            guard round.allSatisfy({ strength[$0] <= strength[k] }),
                  !found.contains(where: { abs($0.atMS - k * windowMS) <= 50 }) else { continue }
            found.append(Hit(atMS: k * windowMS, jumpDB: min(strength[k], 120)))
        }
        return found.sorted { $0.jumpDB > $1.jumpDB }
    }

    /// How the sound ends against the edit.
    public struct Ending: Codable, Hashable, Sendable {
        public enum Verdict: String, Codable, Sendable {
            /// The sound dies away before the edit ends, or as it does.
            case ringsOut = "rings out"
            /// The sound is still loud at the edit's last frame: it is cut off.
            case cutOff = "cut off"
            /// The sound stops well before the picture does.
            case stopsEarly = "stops early"
            /// There is no sound.
            case silent
        }
        public var verdict: Verdict
        /// When the last sound is heard, in milliseconds of the stretch.
        public var soundEndsMS: Int
        public var editEndsMS: Int
        /// How loud the last tenth of a second is, against the mix's typical level, in dB.
        public var lastTenthDB: Double?
    }

    /// Sound that stops this long before the picture stops early.
    public static let earlyStopMS = 500
    /// The last tenth of a second within this many dB of the mix's typical
    /// level is still playing: cut off.
    public static let cutOffDB = 10.0

    public static func ending(_ sound: Sound, editEndsMS: Int) -> Ending {
        let levels = levels(sound)
        guard let last = levels.lastIndex(where: { $0 >= silenceFloorDB }) else {
            return Ending(verdict: .silent, soundEndsMS: 0, editEndsMS: editEndsMS, lastTenthDB: nil)
        }
        let ends = min((last + 1) * windowMS, editEndsMS)
        if editEndsMS - ends > earlyStopMS {
            return Ending(verdict: .stopsEarly, soundEndsMS: ends, editEndsMS: editEndsMS, lastTenthDB: nil)
        }
        let heard = levels.filter { $0 >= silenceFloorDB }
        let typical = median(heard)
        let editLast = min(levels.count, editEndsMS / windowMS)
        let tail = levels[max(0, editLast - 10)..<editLast]
        let tailPower = tail.map { pow(10, $0 / 10) }.reduce(0, +) / Double(max(1, tail.count))
        let lastTenth = (tailPower > 0 ? 10 * log10(tailPower) : -200) - typical
        return Ending(verdict: lastTenth > -cutOffDB ? .cutOff : .ringsOut, soundEndsMS: ends,
                      editEndsMS: editEndsMS, lastTenthDB: (lastTenth * 10).rounded() / 10)
    }

    /// Whether the sound hits on the reveal.
    public struct Reveal: Codable, Hashable, Sendable {
        public var atMS: Int
        /// The hit nearest the reveal, and how far off it is (positive: late).
        public var nearestHitMS: Int?
        public var hitOffMS: Int?
        /// How much louder the second after the reveal is than the two
        /// before it, in LU: the lift a reveal should have.
        public var liftDB: Double?
        /// The loudest moment, and how far off the reveal it is.
        public var loudestMS: Int?
        public var loudestOffMS: Int?
        public var hitLands: Bool
        public var lifts: Bool
    }

    /// A hit within this of the reveal lands on it.
    public static let revealHitMS = 80
    /// The second after a reveal is at least this much louder than the two before it.
    public static let revealLiftDB = 1.0

    /// How much louder the second after `atMS` is than the two seconds before
    /// it, in LU, or nil where either side has no sound.
    public static func lift(_ sound: Sound, atMS: Int) -> Double? {
        let blocks = blockPowers(sound)
        func loudness(_ range: Range<Int>) -> Double? {
            let inside = blocks.filter { range.contains($0.ms) }.map(\.power)
            guard !inside.isEmpty else { return nil }
            let mean = inside.reduce(0, +) / Double(inside.count)
            return mean > 0 ? lufs(mean) : nil
        }
        guard let after = loudness(atMS..<(atMS + 1000)), let before = loudness((atMS - 2000)..<atMS) else { return nil }
        return after - before
    }

    /// The reveal at `atMS` against the mix's hits, its lift and its loudest moment.
    public static func reveal(atMS: Int, hits: [Hit], liftDB: Double?, loudestMS: Int?) -> Reveal {
        let nearest = hits.min { abs($0.atMS - atMS) < abs($1.atMS - atMS) }
        let off = nearest.map { $0.atMS - atMS }
        return Reveal(atMS: atMS, nearestHitMS: nearest?.atMS, hitOffMS: off,
                      liftDB: liftDB.map { ($0 * 10).rounded() / 10 }, loudestMS: loudestMS,
                      loudestOffMS: loudestMS.map { $0 - atMS }, hitLands: off.map { abs($0) <= revealHitMS } ?? false,
                      lifts: (liftDB ?? 0) >= revealLiftDB)
    }

    // MARK: - The pictures that matter

    public struct Moment: Hashable, Sendable {
        public enum Why: String, Sendable { case cut, part, busy, hitch, blank, text }
        public var ms: Int
        public var why: Why
        public init(ms: Int, why: Why) {
            self.ms = ms
            self.why = why
        }
    }

    /// Where an agent's eyes should go: the frame just after each cut, the
    /// start of each part of the music, every problem found, and four frames
    /// in a row of the busiest motion; at most `most`, problems first, then
    /// cuts and parts spread evenly when there are too many, in time order.
    public static func moments(cutsMS: [Int], partsMS: [Int], problemsMS: [(ms: Int, why: Moment.Why)],
                               changes: [Double], timesMS: [Int], meant: [ClosedRange<Int>],
                               frameMS: Int, most: Int = 24) -> [Moment] {
        var picked: [Moment] = []
        func add(_ moment: Moment) {
            if !picked.contains(where: { abs($0.ms - moment.ms) < frameMS }) { picked.append(moment) }
        }
        for problem in problemsMS.prefix(most / 3) { add(Moment(ms: problem.ms, why: problem.why)) }
        // The busiest four frames in a row that the edit did not mean to step.
        let n = min(changes.count, timesMS.count)
        if n >= 5 {
            var best = -1.0, at = 1
            for i in 1...(n - 4) {
                let span = timesMS[i]...timesMS[i + 3]
                guard !meant.contains(where: { $0.overlaps(span) }) else { continue }
                let total = changes[i..<(i + 4)].reduce(0, +)
                if total > best { best = total; at = i }
            }
            if best > stillChange * 4 {
                for i in at..<(at + 4) { picked.append(Moment(ms: timesMS[i], why: .busy)) }
            }
        }
        var edits = cutsMS.map { Moment(ms: $0 + frameMS, why: .cut) } + partsMS.map { Moment(ms: $0, why: .part) }
        edits.sort { $0.ms < $1.ms }
        let room = max(0, most - picked.count)
        if edits.count > room, room > 0 {
            let step = Double(edits.count) / Double(room)
            edits = (0..<room).map { edits[Int(Double($0) * step)] }
        } else if room == 0 {
            edits = []
        }
        for edit in edits { add(edit) }
        let last = timesMS.last ?? 0
        return picked.filter { $0.ms <= last }.sorted { $0.ms < $1.ms }
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2]
            : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }
}
