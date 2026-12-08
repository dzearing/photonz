import Foundation
import PhotonzCore
import Testing

/// Each thing `watch_video` measures, checked on a made case that has the
/// fault and one that does not.
@Suite("Watching a video: each measure finds its fault and passes a clean case")
struct VideoWatchTests {

    // MARK: Made frames

    static let width = 64, height = 36, frameMS = 33

    /// A light bar on grey, its left edge at `x`.
    static func bar(at x: Int, ground: UInt8 = 60) -> VideoWatch.Grey {
        var values = [UInt8](repeating: ground, count: width * height)
        for y in 8..<28 {
            for dx in 0..<6 where (0..<width).contains(x + dx) { values[y * width + x + dx] = 230 }
        }
        return VideoWatch.Grey(values: values, width: width, height: height)
    }

    static func flat(_ level: UInt8) -> VideoWatch.Grey {
        VideoWatch.Grey(values: [UInt8](repeating: level, count: width * height), width: width, height: height)
    }

    static func changes(_ frames: [VideoWatch.Grey]) -> [Double] {
        [0] + zip(frames, frames.dropFirst()).map { VideoWatch.change($0, $1) }
    }

    static func times(_ count: Int) -> [Int] { (0..<count).map { $0 * frameMS } }

    /// A bar sliding 1 px a frame.
    static func glide(_ count: Int = 24, held: Int? = nil, jump: Int? = nil) -> [VideoWatch.Grey] {
        var x = 2
        return (0..<count).map { i in
            if i == held { return bar(at: x) }
            if i > 0 { x += 1 }
            if i == jump { x += 14 }
            return bar(at: x)
        }
    }

    // MARK: Hitches

    @Test("A bar gliding evenly has no hitch")
    func smoothGlide() {
        let frames = Self.glide()
        #expect(VideoWatch.hitches(changes: Self.changes(frames), timesMS: Self.times(frames.count), meant: []).isEmpty)
    }

    @Test("A frame held while the bar glides is a held hitch at that frame")
    func heldFrame() {
        let frames = Self.glide(held: 10)
        let found = VideoWatch.hitches(changes: Self.changes(frames), timesMS: Self.times(frames.count), meant: [])
        #expect(found.map(\.kind) == [.held])
        #expect(found.first?.atMS == 10 * Self.frameMS)
    }

    @Test("A frame where the bar leaps ahead is a jump; inside a cut it is the edit's own")
    func jumpFrame() {
        let frames = Self.glide(jump: 12)
        let changes = Self.changes(frames), times = Self.times(frames.count)
        let found = VideoWatch.hitches(changes: changes, timesMS: times, meant: [])
        #expect(found.map(\.kind) == [.jump])
        #expect(found.first?.atMS == 12 * Self.frameMS)
        #expect(VideoWatch.hitches(changes: changes, timesMS: times, meant: [(12 * 33 - 40)...(12 * 33 + 40)]).isEmpty)
    }

    @Test("A still picture has no hitches, even with one frame that moves")
    func stillIsNotHitched() {
        var frames = [VideoWatch.Grey](repeating: Self.bar(at: 10), count: 20)
        frames[9] = Self.bar(at: 12)
        #expect(VideoWatch.hitches(changes: Self.changes(frames), timesMS: Self.times(20), meant: []).isEmpty)
    }

    // MARK: Blank and flashing frames

    @Test("A black frame between two pictures is blank, a white one too, and a clean run has none")
    func blankFrames() {
        var frames = Self.glide(20)
        let times = Self.times(20)
        #expect(VideoWatch.blanks(tones: frames.map(VideoWatch.tone), timesMS: times, frameMS: Self.frameMS, meant: []).isEmpty)
        frames[6] = Self.flat(0)
        frames[13] = Self.flat(255)
        let found = VideoWatch.blanks(tones: frames.map(VideoWatch.tone), timesMS: times, frameMS: Self.frameMS, meant: [])
        #expect(found.map(\.kind) == [.black, .white])
        #expect(found.first?.fromMS == 6 * Self.frameMS)
        #expect(found.first?.toMS == 7 * Self.frameMS)
    }

    @Test("Fading in from black and a dip to black inside a transition are not blank")
    func meantBlack() {
        var frames = Self.glide(20)
        frames[0] = Self.flat(0)
        frames[1] = Self.flat(0)
        frames[10] = Self.flat(0)
        let times = Self.times(20)
        let found = VideoWatch.blanks(tones: frames.map(VideoWatch.tone), timesMS: times, frameMS: Self.frameMS,
                                      meant: [300...360])
        #expect(found.isEmpty)
    }

    @Test("A frame that lights up against both sides is a flash")
    func flash() {
        var frames = Self.glide(20)
        frames[8] = VideoWatch.Grey(values: frames[8].values.map { UInt8(min(255, Int($0) + 120)) },
                                    width: Self.width, height: Self.height)
        let found = VideoWatch.blanks(tones: frames.map(VideoWatch.tone), timesMS: Self.times(20), frameMS: Self.frameMS,
                                      meant: [])
        #expect(found.map(\.kind) == [.flash])
        #expect(found.first?.fromMS == 8 * Self.frameMS)
    }

    @Test("A flat frame of nothing but a backdrop and type is the edit's own beat; with nothing drawn, or a picture on screen, it is blank")
    func flatIsFault() {
        let box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let backdrop = Layer(name: "Backdrop", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#08090D", start: .zero, end: CGPoint(x: 200, y: 100),
            fillColorHex: "#08090D")), frame: box)
        #expect(!VideoWatch.flatIsFault(in: PhotonzDocument(canvasSize: box.size, layers: [backdrop])))
        #expect(VideoWatch.flatIsFault(in: PhotonzDocument(canvasSize: box.size, layers: [])))
        let picture = Layer(name: "Still", content: .image(ImageRef(pixelSize: box.size)), frame: box)
        #expect(VideoWatch.flatIsFault(in: PhotonzDocument(canvasSize: box.size, layers: [backdrop, picture])))
        var frames = Self.glide(20)
        frames[6] = Self.flat(0)
        let tones = frames.map(VideoWatch.tone), times = Self.times(20)
        let plain = [Bool](repeating: false, count: 20)
        // Not blank; still a dark flash against the frames either side.
        #expect(VideoWatch.blanks(tones: tones, timesMS: times, frameMS: Self.frameMS, meant: [], flatIsFault: plain)
            .map(\.kind) == [.flash])
        #expect(VideoWatch.blanks(tones: tones, timesMS: times, frameMS: Self.frameMS, meant: []).count == 1)
    }

    @Test("A line's entrance is the stretch from its in to when its letters have arrived, and keyed spacing is the design")
    func entranceAndSpacing() throws {
        var words = TextContent(string: "One two three", fontName: "SF Pro", fontSize: 60, colorHex: "#FFFFFF")
        words.reveal = TextReveal(style: .riseAndFade, unit: .word, lengthMS: 400)
        var layer = Layer(name: "Line", content: .text(words), frame: CGRect(x: 0, y: 0, width: 400, height: 80))
        layer.time = LayerTime(inMS: 1000, outMS: 3000)
        let doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 200), layers: [layer])
        let entrance = try #require(VideoWatch.entrance(of: layer.id, in: doc))
        #expect(entrance.lowerBound == 1000)
        #expect(entrance.upperBound > 1300 && entrance.upperBound < 3000)
        #expect(!VideoWatch.lettersMoveOnTheirOwn(layer))
        layer.motions = [LayerMotion(property: .tracking, from: .number(0), to: .number(200),
                                     timing: MotionTiming(startMS: 0, durationMS: 1000), curve: .linear, repeats: .once)]
        #expect(VideoWatch.lettersMoveOnTheirOwn(layer))
    }

    @Test("A step too small to see is not a hitch")
    func tinySteps() {
        // A typewriter's letters: tiny changes, with frames where nothing new comes.
        let changes: [Double] = [0, 0.08, 0, 0.09, 0, 0.3, 0, 0.08, 0.07, 0, 0.09, 0]
        #expect(VideoWatch.hitches(changes: changes, timesMS: Self.times(changes.count), meant: []).isEmpty)
        // A near-still screen recording where a dialog opens at once
        // (measured on a reel lab recording, 2026-12-02: 8.2 against 0.06).
        let dialog: [Double] = [0, 0.05, 0.07, 0.06, 0.05, 8.2, 0.06, 0.05, 0.07, 0.06]
        #expect(VideoWatch.hitches(changes: dialog, timesMS: Self.times(dialog.count), meant: []).isEmpty)
    }

    // MARK: Blink ratio

    /// A cross dissolve from a dark picture to a light one over `count`
    /// frames, with an optional frame where the incoming layer blinks out.
    static func dissolve(count: Int = 12, blinkAt: Int? = nil) -> [VideoWatch.Grey] {
        let from = bar(at: 4, ground: 40), to = bar(at: 40, ground: 200)
        var frames = [from, from, from, from]
        for i in 1...count {
            let t = Double(i) / Double(count)
            let mixed = zip(from.values, to.values).map { UInt8((Double($0) * (1 - t) + Double($1) * t).rounded()) }
            frames.append(i == blinkAt ? from : VideoWatch.Grey(values: mixed, width: width, height: height))
        }
        frames += [to, to, to, to]
        return frames
    }

    @Test("An even dissolve's blink ratio is under the bar; one with a frame blinking out is over it")
    func blinkRatio() throws {
        let even = Self.dissolve()
        let cut = 10 * Self.frameMS, length = 12 * Self.frameMS
        let clean = try #require(VideoWatch.blink(changes: Self.changes(even), timesMS: Self.times(even.count),
                                                  cutMS: cut, lengthMS: length))
        #expect(clean.ratio < 1.5)
        #expect(clean.passes)
        let blinking = Self.dissolve(blinkAt: 8)
        let bad = try #require(VideoWatch.blink(changes: Self.changes(blinking), timesMS: Self.times(blinking.count),
                                                cutMS: cut, lengthMS: length))
        #expect(bad.ratio > VideoWatch.blinkBar)
        #expect(!bad.passes)
        #expect(bad.peakAtMS == 12 * Self.frameMS || bad.peakAtMS == 13 * Self.frameMS)
    }

    /// A quick move the way a whip pan makes one: a bar that leaves its rest
    /// slowly, tears across the frame in a few big steps and lands soft.
    /// The whole frame is a soft texture that slides, as a shot does.
    static func whip() -> [VideoWatch.Grey] {
        let steps = [0, 0, 0, 1, 1, 1, 2, 4, 10, 16, 10, 4, 2, 1, 1, 1, 0, 0, 0]
        var at = 0
        return steps.map { step in
            at += step
            let values = (0..<(width * height)).map { index -> UInt8 in
                let x = Double(index % width + at)
                return UInt8((128 + 100 * sin(2 * Double.pi * x / 128)).rounded())
            }
            return VideoWatch.Grey(values: values, width: width, height: height)
        }
    }

    @Test("A quick move with energy is not a blink, though its fastest step is far over its median (watch_video agrees with the renderer)")
    func quickMoveIsNotABlink() throws {
        let frames = Self.whip()
        let cut = 9 * Self.frameMS, length = 8 * Self.frameMS
        // The old reading: the fastest step against the median, over the bar.
        let old = try #require(VideoWatch.blink(changes: Self.changes(frames), timesMS: Self.times(frames.count),
                                                cutMS: cut, lengthMS: length))
        #expect(old.ratio > VideoWatch.blinkBar)
        // Read from the frames: no frame leaves the path and comes back, and
        // no one step does what a hard cut would.
        let read = try #require(VideoWatch.blink(frames: frames, timesMS: Self.times(frames.count),
                                                 cutMS: cut, lengthMS: length))
        #expect(read.passes)
    }

    @Test("Read from the frames, a frame blinking out of a dissolve still fails, and an even one passes")
    func blinkFromFrames() throws {
        let cut = 10 * Self.frameMS, length = 12 * Self.frameMS
        let even = Self.dissolve()
        let clean = try #require(VideoWatch.blink(frames: even, timesMS: Self.times(even.count), cutMS: cut, lengthMS: length))
        #expect(clean.passes)
        let blinking = Self.dissolve(blinkAt: 8)
        let bad = try #require(VideoWatch.blink(frames: blinking, timesMS: Self.times(blinking.count),
                                                cutMS: cut, lengthMS: length))
        #expect(!bad.passes)
        #expect(bad.peakAtMS == 11 * Self.frameMS || bad.peakAtMS == 12 * Self.frameMS)
    }

    @Test("A transition that does all its changing in one frame reads as the hard cut it is")
    func oneFrameTransitionFails() throws {
        // A dissolve that sits on the outgoing picture and then jumps to the
        // incoming one: the 3D kinds' old 'covers at once' bug.
        let from = Self.bar(at: 4, ground: 40), to = Self.bar(at: 40, ground: 200)
        var frames = [VideoWatch.Grey](repeating: from, count: 4)
        for i in 1...12 {
            let t = i < 7 ? Double(i) * 0.01 : 0.94 + Double(i - 7) * 0.01
            frames.append(VideoWatch.Grey(values: zip(from.values, to.values).map {
                UInt8((Double($0) * (1 - t) + Double($1) * t).rounded()) }, width: Self.width, height: Self.height))
        }
        frames += [VideoWatch.Grey](repeating: to, count: 4)
        let read = try #require(VideoWatch.blink(frames: frames, timesMS: Self.times(frames.count),
                                                 cutMS: 10 * Self.frameMS, lengthMS: 12 * Self.frameMS))
        #expect(!read.passes)
        #expect(read.cutShare > 0.8)
        // A dip goes through its colour on purpose: that clause is not asked.
        let dip = try #require(VideoWatch.blink(frames: frames, timesMS: Self.times(frames.count),
                                                cutMS: 10 * Self.frameMS, lengthMS: 12 * Self.frameMS,
                                                throughColour: true))
        #expect(dip.passes)
    }

    @Test("A hard cut is one big change and always passes")
    func hardCut() throws {
        let frames = [VideoWatch.Grey](repeating: Self.bar(at: 4), count: 6) + [VideoWatch.Grey](repeating: Self.flat(220), count: 6)
        let read = try #require(VideoWatch.blink(changes: Self.changes(frames), timesMS: Self.times(12),
                                                 cutMS: 6 * Self.frameMS, lengthMS: 0))
        #expect(read.passes)
    }

    // MARK: On the beat

    @Test("A cut 20 ms after a beat is on it, one 120 ms after is not, and bars are told apart")
    func onTheBeat() {
        let beats = stride(from: 0, through: 4000, by: 500).map { $0 }
        let bars = stride(from: 0, through: 4000, by: 2000).map { $0 }
        let near = VideoWatch.onTheBeat(1020, beatsMS: beats, barsMS: bars)
        #expect(near.offBeatMS == 20)
        #expect(near.onBeat)
        #expect(!near.onBar)
        let late = VideoWatch.onTheBeat(2120, beatsMS: beats, barsMS: bars)
        #expect(late.offBeatMS == 120)
        #expect(!late.onBeat)
        #expect(late.offBarMS == 120)
        let early = VideoWatch.onTheBeat(1980, beatsMS: beats, barsMS: bars)
        #expect(early.offBeatMS == -20)
        #expect(early.onBar)
        #expect(VideoWatch.onTheBeat(100, beatsMS: [], barsMS: []).offBeatMS == nil)
    }

    // MARK: Time to read

    @Test("A line on screen long enough to read passes; the same line flashed for a third of a second does not")
    func timeToRead() {
        let id = UUID()
        let words = "Ship your best work"
        func shown(_ frames: Int) -> [(ms: Int, text: [(id: UUID, text: String)])] {
            (0..<80).map { i in (i * Self.frameMS, i >= 5 && i < 5 + frames ? [(id, words)] : []) }
        }
        let long = VideoWatch.lines(shown: shown(45), frameMS: Self.frameMS)
        #expect(long.count == 1)
        #expect(long.first?.words == 4)
        #expect(long.first?.longEnough == true)
        let short = VideoWatch.lines(shown: shown(10), frameMS: Self.frameMS)
        #expect(short.first?.longEnough == false)
        #expect(short.first?.inMS == 5 * Self.frameMS)
        #expect(short.first?.outMS == 15 * Self.frameMS)
        #expect(abs(VideoWatch.secondsToRead(words: 4) - 1.35) < 1e-9)
    }

    @Test("A line that goes and comes back is two lines")
    func lineTwice() {
        let id = UUID()
        let shown = (0..<30).map { i -> (ms: Int, text: [(id: UUID, text: String)]) in
            (i * 33, (i < 10 || i >= 20) ? [(id, "Go")] : [])
        }
        #expect(VideoWatch.lines(shown: shown, frameMS: 33).count == 2)
    }

    @Test("Only text drawn and visible through its groups is on screen")
    func textShown() {
        let words = TextContent(string: "Hello there", fontName: "SF Pro", fontSize: 40, colorHex: "#FFFFFF")
        let box = CGRect(x: 0, y: 0, width: 100, height: 40)
        let shown = Layer(name: "A", content: .text(words), frame: box)
        var hidden = Layer(name: "B", content: .text(words), frame: box)
        hidden.isVisible = false
        var faint = Layer(name: "C", content: .text(words), frame: box)
        faint.style.opacity = 0.1
        let doc = PhotonzDocument(canvasSize: CGSize(width: 200, height: 100), layers: [shown, hidden, faint])
        #expect(VideoWatch.textShown(in: doc).map(\.id) == [shown.id])
    }

    @Test("Words of a rebuilt picture come on with it; a title's own line, or a word keyed in later, comes on by itself")
    func arrivesWithItsPicture() throws {
        let words = TextContent(string: "Capture Shortcuts", fontName: "SF Pro", fontSize: 13, colorHex: "#FFFFFF")
        let box = CGRect(x: 20, y: 20, width: 140, height: 20)
        let word = Layer(name: "Word", content: .text(words), frame: box)
        var later = Layer(name: "Later", content: .text(words), frame: box.offsetBy(dx: 0, dy: 40))
        later.time = LayerTime(inMS: 2400, outMS: 4000)
        let plate = Layer(name: "Plate", content: .image(ImageRef(pixelSize: CGSize(width: 400, height: 300))),
                          frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        var set = Layer(name: "Pieces", content: .group(GroupContent(children: [plate, word, later])),
                        frame: CGRect(x: 100, y: 0, width: 0, height: 0))
        set.time = LayerTime(inMS: 1200, outMS: 4000)
        var headline = Layer(name: "Headline", content: .text(words), frame: box)
        headline.time = LayerTime(inMS: 1200, outMS: 4000)
        var titleLine = Layer(name: "Title line", content: .text(words), frame: box)
        var title = Layer(name: "Title", content: .group(GroupContent(children: [titleLine])),
                          frame: CGRect(x: 0, y: 400, width: 0, height: 0))
        title.time = LayerTime(inMS: 1200, outMS: 4000)
        titleLine = title.children[0]
        let doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600), layers: [set, headline, title])
        #expect(VideoWatch.arrivesWithItsPicture(word.id, in: doc, atMS: 1200, frameMS: 33))
        #expect(VideoWatch.arrivesWithItsPicture(word.id, in: doc, atMS: 1230, frameMS: 33))
        #expect(!VideoWatch.arrivesWithItsPicture(later.id, in: doc, atMS: 2400, frameMS: 33))
        #expect(!VideoWatch.arrivesWithItsPicture(headline.id, in: doc, atMS: 1200, frameMS: 33))
        #expect(!VideoWatch.arrivesWithItsPicture(titleLine.id, in: doc, atMS: 1200, frameMS: 33))
        // A word of the set that fades in on its own, a second in, is placed.
        #expect(!VideoWatch.arrivesWithItsPicture(word.id, in: doc, atMS: 2200, frameMS: 33))
    }

    @Test("A line that comes on with its picture is never off the beat; the same line placed by itself is")
    func withItsPictureIsNotOffTheBeat() {
        var m = AgentWatchTests.measured(faults: false)
        m.lines[0].inMS = 1120
        let placed = VideoWatchReport.make(m).report
        #expect(placed.problems.joined().contains("off the beat"))
        m.withTheirPicture = [m.lines[0].layer]
        let withSet = VideoWatchReport.make(m).report
        #expect(!withSet.problems.joined().contains("off the beat"), "\(withSet.problems.joined(separator: " | "))")
        #expect(withSet.text[0].onBeat == nil)
    }

    // MARK: Type against what is behind it

    /// A 40x20 frame of `ground`, with white type (a block of ink) in the
    /// middle, and the type's coverage.
    static func typeOn(_ ground: (Int, Int) -> UInt8) -> (frame: [UInt8], ink: [UInt8]) {
        let w = 40, h = 20
        var frame = [UInt8](repeating: 255, count: w * h * 4)
        var ink = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let letter = (12..<28).contains(x) && (6..<14).contains(y) && x % 4 != 0
                let v = letter ? 255 : ground(x, y)
                frame[(y * w + x) * 4] = v; frame[(y * w + x) * 4 + 1] = v; frame[(y * w + x) * 4 + 2] = v
                if letter { ink[y * w + x] = 255 }
            }
        }
        return (frame, ink)
    }

    @Test("White type on black passes; white type on a light ground fails; on a photograph with light patches the worst part fails")
    func typeContrast() throws {
        let dark = Self.typeOn { _, _ in 20 }
        let onDark = try #require(VideoWatch.typeContrast(frame: dark.frame, ink: dark.ink, width: 40, height: 20))
        #expect(onDark.passes)
        #expect(onDark.worst > 15)
        let light = Self.typeOn { _, _ in 235 }
        let onLight = try #require(VideoWatch.typeContrast(frame: light.frame, ink: light.ink, width: 40, height: 20))
        #expect(!onLight.passes)
        #expect(onLight.worst < 1.2)
        // A photograph: dark mostly, with a bright sky band through the top
        // of the type: typical is fine, the worst tenth is not.
        let photo = Self.typeOn { _, y in y < 9 ? 245 : 30 }
        let onPhoto = try #require(VideoWatch.typeContrast(frame: photo.frame, ink: photo.ink, width: 40, height: 20))
        #expect(onPhoto.typical > 3)
        #expect(!onPhoto.passes)
        #expect(VideoWatch.contrast(1, 0) == 21)
    }

    @Test("Where the ink is: its box, padded and kept on the picture; none for a blank picture")
    func inkBox() throws {
        var ink = [UInt8](repeating: 0, count: 40 * 20)
        for y in 6..<10 { for x in 12..<20 { ink[y * 40 + x] = 255 } }
        ink[2 * 40 + 3] = 40
        #expect(VideoWatch.inkBox(ink, width: 40, height: 20) == CGRect(x: 12, y: 6, width: 8, height: 4))
        #expect(VideoWatch.inkBox(ink, width: 40, height: 20, padding: 4) == CGRect(x: 8, y: 2, width: 16, height: 12))
        #expect(VideoWatch.inkBox(ink, width: 40, height: 20, padding: 30) == CGRect(x: 0, y: 0, width: 40, height: 20))
        #expect(VideoWatch.inkBox([UInt8](repeating: 0, count: 800), width: 40, height: 20) == nil)
    }

    @Test("Type is read where its letters are solid pixels: big type at the small size, small type larger, never past twice the export")
    func typeReadScale() {
        // A 1920 wide video, exported at 1920.
        #expect(VideoWatch.typeReadScale(fontSize: 120, canvasWidth: 1920, exportWidth: 1920) == 640.0 / 1920)
        #expect(VideoWatch.typeReadScale(fontSize: 40, canvasWidth: 1920, exportWidth: 1920) == 1)
        #expect(VideoWatch.typeReadScale(fontSize: 19, canvasWidth: 1920, exportWidth: 1920) == 2)
        #expect(VideoWatch.typeReadScale(fontSize: 11, canvasWidth: 1920, exportWidth: 1920) == 2)
        #expect(VideoWatch.typeReadScale(fontSize: 2, canvasWidth: 1920, exportWidth: 1920) == 2)
        // A 4K canvas exported at 1920 reads at the export's own scale and twice it.
        #expect(VideoWatch.typeReadScale(fontSize: 30, canvasWidth: 3840, exportWidth: 1920) == 1)
    }

    @Test("Black type on white passes, and a plate behind white type on white rescues it")
    func plate() throws {
        var black = Self.typeOn { _, _ in 250 }
        for i in 0..<(40 * 20) where black.ink[i] > 0 {
            black.frame[i * 4] = 10; black.frame[i * 4 + 1] = 10; black.frame[i * 4 + 2] = 10
        }
        #expect(try #require(VideoWatch.typeContrast(frame: black.frame, ink: black.ink, width: 40, height: 20)).passes)
        let plated = Self.typeOn { x, y in (8..<32).contains(x) && (2..<18).contains(y) ? 25 : 250 }
        #expect(try #require(VideoWatch.typeContrast(frame: plated.frame, ink: plated.ink, width: 40, height: 20)).passes)
    }

    // MARK: Sound

    static let rate = 8000.0

    /// Stereo sound from `level(t)` in seconds: a 440 Hz tone at that amplitude.
    static func sound(seconds: Double, rate: Double = rate, _ level: (Double) -> Double) -> VideoWatch.Sound {
        let frames = Int(seconds * rate)
        var samples = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            let t = Double(f) / rate
            let v = Float(level(t) * sin(2 * .pi * 440 * t))
            samples[f * 2] = v
            samples[f * 2 + 1] = v
        }
        return VideoWatch.Sound(samples: samples, channels: 2, rate: rate)
    }

    @Test("A gap of 0.7 s in the music is found where it is; steady music has none")
    func silences() {
        let steady = Self.sound(seconds: 4) { _ in 0.3 }
        #expect(VideoWatch.silences(steady).isEmpty)
        let gapped = Self.sound(seconds: 4) { t in (1.5..<2.2).contains(t) ? 0 : 0.3 }
        let found = VideoWatch.silences(gapped)
        #expect(found.count == 1)
        #expect(abs((found.first?.fromMS ?? 0) - 1500) <= 10)
        #expect(abs((found.first?.toMS ?? 0) - 2200) <= 10)
    }

    @Test("A mix pushed past full scale clips; one with headroom does not")
    func clipping() {
        let clean = Self.sound(seconds: 1) { _ in 0.8 }
        #expect(VideoWatch.clipping(clean).isEmpty)
        var hot = Self.sound(seconds: 1) { _ in 1.6 }
        hot.samples = hot.samples.map { max(-1, min(1, $0)) }
        #expect(!VideoWatch.clipping(hot).isEmpty)
        #expect(VideoWatch.peakDB(clean) < -1.5)
    }

    @Test("A 997 Hz tone at half scale in both channels reads -6 LUFS, and quieter tones read quieter by as much")
    func loudness() throws {
        let tone = { (amplitude: Double) -> VideoWatch.Sound in
            let rate = 48_000.0, frames = Int(rate * 3)
            var samples = [Float](repeating: 0, count: frames * 2)
            for f in 0..<frames {
                let v = Float(amplitude * sin(2 * .pi * 997 * Double(f) / rate))
                samples[f * 2] = v; samples[f * 2 + 1] = v
            }
            return VideoWatch.Sound(samples: samples, channels: 2, rate: rate)
        }
        let half = try #require(VideoWatch.loudness(tone(0.5)))
        #expect(abs(half - -6.02) < 0.15, "read \(half)")
        let quiet = try #require(VideoWatch.loudness(tone(0.05)))
        #expect(abs((half - quiet) - 20) < 0.1)
        #expect(VideoWatch.loudness(VideoWatch.Sound(samples: [Float](repeating: 0, count: 96_000), channels: 2,
                                                     rate: 48_000)) == nil)
    }

    @Test("Music that fades out ends right; music loud at the last frame is cut off; music that stops a second early stops early")
    func endings() {
        let fades = Self.sound(seconds: 4) { t in t < 3 ? 0.4 : max(0, 0.4 * (3.8 - t) / 0.8) }
        #expect(VideoWatch.ending(fades, editEndsMS: 4000).verdict == .ringsOut)
        let loud = Self.sound(seconds: 4) { _ in 0.4 }
        #expect(VideoWatch.ending(loud, editEndsMS: 4000).verdict == .cutOff)
        let early = Self.sound(seconds: 4) { t in t < 3 ? 0.4 : 0 }
        let read = VideoWatch.ending(early, editEndsMS: 4000)
        #expect(read.verdict == .stopsEarly)
        #expect(abs(read.soundEndsMS - 3000) <= 10)
        #expect(VideoWatch.ending(Self.sound(seconds: 2) { _ in 0 }, editEndsMS: 2000).verdict == .silent)
    }

    @Test("A boom on the reveal lands; the same boom half a second late does not, and the loudest moment is found")
    func revealHit() {
        func reel(boomAt: Double) -> VideoWatch.Sound {
            Self.sound(seconds: 6) { t in t >= boomAt ? (t < boomAt + 1 ? 0.9 : 0.3) : 0.05 + 0.02 * t }
        }
        let on = reel(boomAt: 3)
        let hits = VideoWatch.hits(on)
        #expect(abs((hits.first?.atMS ?? 0) - 3000) <= 20)
        let lands = VideoWatch.reveal(atMS: 3000, hits: hits, liftDB: VideoWatch.lift(on, atMS: 3000),
                                      loudestMS: VideoWatch.loudestMoment(on))
        #expect(lands.hitLands)
        #expect(lands.lifts)
        #expect(abs((lands.loudestMS ?? 0) - 3500) <= 400)
        let late = reel(boomAt: 3.5)
        let misses = VideoWatch.reveal(atMS: 3000, hits: VideoWatch.hits(late), liftDB: VideoWatch.lift(late, atMS: 3000),
                                       loudestMS: VideoWatch.loudestMoment(late))
        #expect(!misses.hitLands)
        // Nothing lifts where nothing happens: a steady bed.
        let steady = Self.sound(seconds: 6) { _ in 0.2 }
        let flat = VideoWatch.reveal(atMS: 3000, hits: VideoWatch.hits(steady), liftDB: VideoWatch.lift(steady, atMS: 3000),
                                     loudestMS: nil)
        #expect(!flat.lifts)
        #expect(abs((misses.hitOffMS ?? 0) - 500) <= 20)
    }

    // MARK: The pictures that matter

    @Test("The pictures go to each cut, each part, each problem and the busiest motion, never more than asked")
    func moments() {
        var frames = [VideoWatch.Grey](repeating: Self.bar(at: 4), count: 60)
        for i in 30..<34 { frames[i] = Self.bar(at: 4 + (i - 29) * 8) }
        for i in 34..<60 { frames[i] = Self.bar(at: 36) }
        let times = Self.times(60)
        let picked = VideoWatch.moments(cutsMS: [330, 1500], partsMS: [900], problemsMS: [(ms: 660, why: .hitch)],
                                        changes: Self.changes(frames), timesMS: times, meant: [], frameMS: Self.frameMS)
        #expect(picked.filter { $0.why == .busy }.map(\.ms) == (30..<34).map { $0 * Self.frameMS })
        #expect(picked.contains { $0.why == .cut && $0.ms == 330 + Self.frameMS })
        #expect(picked.contains { $0.why == .part && $0.ms == 900 })
        #expect(picked.contains { $0.why == .hitch && $0.ms == 660 })
        let many = VideoWatch.moments(cutsMS: Array(stride(from: 0, to: 1900, by: 40)), partsMS: [], problemsMS: [],
                                      changes: Self.changes(frames), timesMS: times, meant: [], frameMS: Self.frameMS,
                                      most: 12)
        #expect(many.count <= 12)
        #expect(many == many.sorted { $0.ms < $1.ms })
    }
}

/// `watch_video`'s call and the report it answers with.
@Suite("watch_video: the call and the report")
struct AgentWatchTests {

    static func args(_ json: String) throws -> AgentJSON { try AgentJSON.parse(Data(json.utf8)) }

    @Test("It takes a stretch, beats, bars and a reveal in seconds, and refuses a stretch too long or backwards")
    func call() throws {
        let request = try AgentTools.request(tool: "watch_video", arguments: Self.args(
            #"{"fromSeconds": 2, "toSeconds": 8, "beats": [2.5, 2, 3], "bars": [2], "revealSeconds": 6, "pictures": false}"#)).get()
        #expect(request == .watchVideo(document: nil, call: AgentWatchCall(
            fromMS: 2000, toMS: 8000, beatsMS: [2000, 2500, 3000], barsMS: [2000], revealMS: 6000, pictures: false)))
        #expect(try AgentTools.request(tool: "watch_video", arguments: nil).get() == .watchVideo(document: nil, call: AgentWatchCall()))
        #expect(AgentTools.request(tool: "watch_video", arguments: try Self.args(#"{"fromSeconds": 0, "toSeconds": 200}"#))
            .failure?.message.contains("120") == true)
        #expect(AgentTools.request(tool: "watch_video", arguments: try Self.args(#"{"fromSeconds": 5, "toSeconds": 2}"#))
            .failure != nil)
        #expect(AgentTools.request(tool: "watch_video", arguments: try Self.args(#"{"beats": ["one"]}"#)).failure != nil)
    }

    /// A made stretch: a bar gliding for 3 s with a held frame at 1 s, a cut
    /// at 2 s 120 ms off the beat, a line up for a quarter second, and a mix
    /// with a gap.
    static func measured(faults: Bool) -> VideoWatchReport.Measured {
        let frameMS = 33
        var frames = VideoWatchTests.glide(90, held: faults ? 30 : nil)
        frames = frames.map { $0 }
        let times = (0..<90).map { $0 * frameMS }
        let changes = VideoWatchTests.changes(frames)
        let id = UUID().uuidString
        let line = VideoWatch.Line(layer: id, text: "Ship it today", inMS: 1000, outMS: faults ? 1250 : 2800,
                                   words: 3)
        let sound = VideoWatchTests.sound(seconds: 3) { t in faults && (1.2..<1.9).contains(t) ? 0 : 0.2 * max(0, 1 - max(0, t - 2.4) / 0.4) }
        return VideoWatchReport.Measured(
            fromMS: 0, toMS: 2970, fps: 30, frameMS: frameMS, timesMS: times, changes: changes,
            tones: frames.map(VideoWatch.tone), meant: [], cuts: [.init(atMS: faults ? 2120 : 2000, transition: nil, lengthMS: 0)],
            beatsMS: [0, 500, 1000, 1500, 2000, 2500], barsMS: [0, 2000], beatSource: "supplied", bpm: nil,
            parts: [], lines: [line],
            contrast: [id: (VideoWatch.TypeContrast(worst: faults ? 1.2 : 9, typical: 12, bar: 3), 1500)],
            slip: faults ? [id: 0.4] : [id: 0.02], sound: sound,
            revealMS: nil, pictures: true)
    }

    @Test("A cut is pictured once its shot has settled: after its transition, after a line that comes on with it, at most 1.5 s in")
    func settled() {
        #expect(VideoWatchReport.settledMS(cutMS: 2000, transitionMS: 0, frameMS: 33, entrances: []) == 2033)
        #expect(VideoWatchReport.settledMS(cutMS: 2000, transitionMS: 500, frameMS: 33, entrances: []) == 2533)
        #expect(VideoWatchReport.settledMS(cutMS: 2000, transitionMS: 0, frameMS: 33, entrances: [2000...2800]) == 2833)
        #expect(VideoWatchReport.settledMS(cutMS: 2000, transitionMS: 0, frameMS: 33, entrances: [5000...5800]) == 2033)
        #expect(VideoWatchReport.settledMS(cutMS: 2000, transitionMS: 0, frameMS: 33, entrances: [2000...6000]) == 3500)
    }

    @Test("A clean stretch reports no problems; one with each fault names each, in seconds")
    func report() throws {
        let clean = VideoWatchReport.make(Self.measured(faults: false)).report
        #expect(clean.problems.isEmpty, "\(clean.problems)")
        let bad = VideoWatchReport.make(Self.measured(faults: true))
        let said = bad.report.problems.joined(separator: "\n")
        #expect(said.contains("held frame"))
        #expect(said.contains("0.99 s"))
        #expect(said.contains("off the beat"))
        #expect(said.contains("+0.12 s"))
        #expect(said.contains("\"Ship it today\" is on screen 0.25 s"))
        #expect(said.contains("jitter apart"))
        #expect(said.contains("Silent from 1.20 s"))
        #expect(bad.moments.contains { $0.why == .hitch })
        #expect(said.contains("hard to read"))
        #expect(bad.moments.contains { $0.why == .text && $0.ms == 1500 }, "the faint line gets a picture")
        let json = String(decoding: try bad.report.encoded(), as: UTF8.self)
        #expect(json.contains("\"problems\""))
    }
}
