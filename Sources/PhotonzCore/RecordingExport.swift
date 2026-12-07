import CoreGraphics
import Foundation

/// What the Export sheet is allowed to say about a recording before it writes
/// one, and what it must refuse to say.
///
/// The picture sheet answers "how big will this be" by encoding the picture
/// (`ExportSizer`), which costs a few hundred milliseconds and is therefore
/// worth doing while somebody watches. A recording has no equivalent: weighing
/// a GIF is writing the GIF, frame by frame, which for a minute of screen is
/// minutes of work. So this draws the line between the two answers that ARE
/// honest and the one that is not:
///
/// - An untouched recording saved as MP4 is copied verbatim, so its size is
///   already known to the byte.
/// - Any other MP4 is re-encoded, and the estimate is the smaller of two
///   numbers: the budget the export ASKS the encoder for, which is a number we
///   choose and so a ceiling we can trust (`VideoExportRecipe`), and what this
///   very recording already costs per second and per pixel, measured off the
///   file on disk. The line says "about", because an encoder spends less than
///   its budget on an easy picture and nobody should read it as a promise.
/// - A GIF or a HEIC is re-encoded into a different container entirely, and
///   nothing about the MP4 predicts it. There is no formula to find: eight
///   frames sampled across the recording and multiplied came out 100 to 400 per
///   cent over, because ImageIO spends a fraction as much on a frame that
///   follows a frame like it. So the app WRITES one, into a scratch file, while
///   the sheet is open, and hands the answer back through `Weighing`: the line
///   says how far along it is and then what the file weighs. That number is
///   exact rather than an estimate, because an animated export written twice is
///   byte for byte the same file (`AnimatedExportWeighTests`).
///
/// Everything here is pure: the sheet, the walk and the tests all read the same
/// sentences. The writing itself lives in the app layer, which is the only part
/// that knows how to make a frame.
public enum RecordingExport {

    /// What the app knows about the recording being exported, in the order the
    /// sheet needs it.
    public struct Source: Sendable, Hashable {
        /// Length of the file the export reads from, in seconds.
        public var sourceDuration: TimeInterval
        /// How much of it survives the trim and the cuts.
        public var keptDuration: TimeInterval
        /// The recording's own pixel size, oriented.
        public var sourceSize: CGSize
        /// The crop's pixel size, when there is a crop. Nil means the whole
        /// frame.
        public var cropSize: CGSize?
        /// What the file on disk weighs, in bytes. Zero when it could not be
        /// read, which is what takes the estimate away rather than zeroing it.
        public var fileBytes: Int
        /// Whether anything about the recording has been changed, which is what
        /// decides between a file copy and a re-encode.
        public var isEdited: Bool
        /// How fast the recording itself runs. What a preset caps rather than
        /// what it sets: nothing is ever sped up.
        public var sourceFPS: Double
        /// Whether the recording carries any sound, which is the difference
        /// between a budget for pictures and a budget for both.
        public var hasAudio: Bool
        /// Where the playhead is, in seconds. Only one answer uses it — the
        /// picture, which is a frame of a particular moment and says which.
        public var playheadTime: TimeInterval
        /// What one second of the footage an EDITED document is made of costs
        /// at `sourceSize`, measured off the recording files behind its clips
        /// (`footageBytesPerSecond(_:at:)`). Nil where there is no footage, or
        /// where `fileBytes` already answers because the document is one
        /// untouched recording.
        public var footageBytesPerSecond: Double?
        /// How many seconds of it have captions burned into the picture, which
        /// cost far more than the footage under them suggests. Zero when the
        /// captions leave as a file beside the film instead.
        public var captionedSeconds: TimeInterval
        /// Whether the edit is nothing but stretches of one recording laid
        /// back to back, so the top choice copies them rather than drawing
        /// every frame (`PhotonzDocument.copyablePieces`, `copiesPieces`).
        public var isCutOnly: Bool
        /// Whether the top choice may write the recording out again with its
        /// soft gradients smoothed rather than copy it byte for byte: what it
        /// does when a few of its frames say the Mac drew one in steps. The
        /// file is then about the copy's size, not exactly it.
        public var mayBeSmoothed: Bool

        public init(sourceDuration: TimeInterval, keptDuration: TimeInterval,
                    sourceSize: CGSize, cropSize: CGSize? = nil,
                    fileBytes: Int, isEdited: Bool,
                    sourceFPS: Double = 30, hasAudio: Bool = false,
                    playheadTime: TimeInterval = 0,
                    footageBytesPerSecond: Double? = nil,
                    captionedSeconds: TimeInterval = 0,
                    isCutOnly: Bool = false,
                    mayBeSmoothed: Bool = false) {
            self.isCutOnly = isCutOnly
            self.mayBeSmoothed = mayBeSmoothed
            self.sourceDuration = sourceDuration
            self.keptDuration = keptDuration
            self.sourceSize = sourceSize
            self.cropSize = cropSize
            self.fileBytes = fileBytes
            self.isEdited = isEdited
            self.sourceFPS = sourceFPS
            self.hasAudio = hasAudio
            self.playheadTime = playheadTime
            self.footageBytesPerSecond = footageBytesPerSecond
            self.captionedSeconds = captionedSeconds
        }
    }

    /// One recording file an edited document plays pieces of: what it weighs,
    /// how long it runs and how big its picture is.
    public struct Footage: Sendable, Hashable {
        public var bytes: Int
        public var seconds: TimeInterval
        public var pixelSize: CGSize

        public init(bytes: Int, seconds: TimeInterval, pixelSize: CGSize) {
            self.bytes = bytes
            self.seconds = seconds
            self.pixelSize = pixelSize
        }
    }

    /// What a second of this footage costs at a picture this big, or nil when
    /// none of it could be measured.
    ///
    /// **Why the footage and not the budget.** The budget is a ceiling, and a
    /// screen recording comes nowhere near it: on 2026-09-24 a four second cut
    /// of the sample was estimated at 1.8 MB and 73 KB landed. The encoder
    /// writing the export spends about what the encoder that wrote the
    /// recording spent, per pixel and per second, because it is the same
    /// picture. So the cost is measured per pixel-second across every file,
    /// which lets a document mix recordings of different sizes, and scaled to
    /// the document's own picture.
    public static func footageBytesPerSecond(_ footage: [Footage], at size: CGSize) -> Double? {
        var bytes = 0.0
        var pixelSeconds = 0.0
        for file in footage where file.bytes > 0 && file.seconds > 0 {
            let pixels = Double(file.pixelSize.width * file.pixelSize.height)
            guard pixels > 0 else { continue }
            bytes += Double(file.bytes)
            pixelSeconds += pixels * file.seconds
        }
        let canvas = Double(size.width * size.height)
        guard bytes > 0, pixelSeconds > 0, canvas > 0 else { return nil }
        return bytes / pixelSeconds * canvas
    }

    /// What Export is being asked for on a document that has time.
    ///
    /// Three of the four answers are the whole thing, playing. The fourth is
    /// one frame of it, standing still, which is what somebody wants for a bug
    /// report, a slide or a thumbnail — and which the video sheet took away
    /// when it replaced the picture sheet for a recording. It is a fourth
    /// button on the same row rather than a second sheet, because the whole
    /// point of this sheet is that everything leaves through one.
    public enum Choice: Sendable, Hashable {
        /// The document as a file that plays.
        case video(RecordingFormat)
        /// The frame the playhead is on, as a picture.
        case still

        /// What the file is called at the end.
        public var fileExtension: String {
            switch self {
            case .video(let format): return format.fileExtension
            case .still: return "png"
            }
        }

        /// The video format this answer writes, where it is a video at all.
        public var format: RecordingFormat? {
            switch self {
            case .video(let format): return format
            case .still: return nil
            }
        }
    }

    /// How well the size of the file about to be written is known.
    public enum Weight: Sendable, Hashable {
        /// The file is copied, or it has already been written once to find
        /// out, so this is its size to the byte.
        case exact(Int)
        /// Worked out from what this very recording already costs. Close, and
        /// said as an estimate.
        case about(Int)
        /// Being written right now to find out, this far along: nought to one.
        case working(Double)
        /// Not knowable without writing the whole thing, and nobody is.
        case unknown
    }

    /// A scratch copy of an animated picture being written so the sheet can say
    /// what the real one will weigh.
    ///
    /// The only honest answer for a GIF or a HEIC, since there is no formula
    /// that survives contact with a real recording, and a usable one because an
    /// animated export is reproducible: the scratch file and the file Export
    /// writes are byte for byte the same, so the number is exact rather than an
    /// estimate, and the scratch file can simply be moved into place.
    ///
    /// It carries the format and the preset it was written at, so an answer
    /// cannot outlive the choice it belongs to: press Small after reading the
    /// High number and the High number goes away rather than sitting under the
    /// wrong word.
    public struct Weighing: Sendable, Hashable {
        /// The format this was written as.
        public var format: RecordingFormat
        /// The preset it was written at.
        public var quality: VideoExportQuality
        /// The size it was written at, where the sheet has a Size row.
        public var size: VideoExportSize?
        /// The codec an MP4 was written in.
        public var codec: VideoCodec
        /// How far through writing it is, nought to one.
        public var fraction: Double
        /// What it weighed, once it finished. Nil while it is still running.
        public var bytes: Int?

        public init(format: RecordingFormat, quality: VideoExportQuality,
                    size: VideoExportSize? = nil, codec: VideoCodec = .h264,
                    fraction: Double, bytes: Int? = nil) {
            self.format = format
            self.quality = quality
            self.size = size
            self.codec = codec
            self.fraction = fraction
            self.bytes = bytes
        }

        /// Whether this is the answer to the choice showing on the sheet.
        public func answers(format: RecordingFormat, quality: VideoExportQuality,
                            size: VideoExportSize? = nil, codec: VideoCodec = .h264) -> Bool {
            self.format == format && self.quality == quality && self.size == size
                && (format != .mp4 || self.codec == codec)
        }
    }

    /// The formats a recording can leave the app as, in the order they sit on
    /// the sheet: the one nearly everybody wants first.
    public static let formats: [RecordingFormat] = [.mp4, .gif, .heic]

    /// The name on the segmented row. Short, so three of them and their label
    /// fit the sheet's width without the word beside them breaking.
    public static func shortName(_ format: RecordingFormat) -> String {
        format.rawValue.uppercased()
    }

    /// Whether this format has a size/rate preset worth choosing.
    ///
    /// All three do. GIF and HEIC always did: the preset decides how big the
    /// frames are and how many of them there are. MP4 joined them the day the
    /// export stopped asking AVFoundation for "highest quality" and started
    /// asking for a number of bits per second, because from then on the choice
    /// changes both the picture and, predictably, the weight
    /// (`VideoExportRecipe`).
    public static func offersQuality(_ format: RecordingFormat) -> Bool { true }

    /// What this format at this choice asks the encoder for.
    public static func recipe(format: RecordingFormat, quality: VideoExportQuality,
                              source: Source, size: VideoExportSize? = nil) -> VideoExportRecipe {
        quality.recipe(format: format,
                       sourceSize: source.cropSize ?? source.sourceSize,
                       sourceFPS: source.sourceFPS, size: size)
    }

    /// Whether the export is a file copy rather than a re-encode.
    ///
    /// An untouched recording going out as MP4 at the top choice, which is what
    /// keeps that case instant and byte-identical. The two choices below it are
    /// asking for a SMALLER file than the recording, and there is no way to
    /// make one without encoding it, so they are always a re-encode even when
    /// nothing has been edited. That is the point of them: the commonest reason
    /// to export a recording nobody has touched is that the one on disk is too
    /// big to send.
    ///
    /// A Size row that shrinks the picture is the same kind of ask: a copy is
    /// only ever the whole picture. So is 10-bit HEVC: the recording on disk
    /// is H.264 or 8 bits deep, and a copy of it is never the file asked for.
    public static func copiesVerbatim(format: RecordingFormat, quality: VideoExportQuality,
                                      source: Source, size: VideoExportSize? = nil,
                                      codec: VideoCodec = .h264) -> Bool {
        format == .mp4 && quality == .high && codec == .h264 && !source.isEdited
            && !(size?.changes(source.cropSize ?? source.sourceSize) ?? false)
    }

    /// Whether an edit that is nothing but cuts goes out by copying the
    /// stretches it keeps rather than being drawn frame by frame
    /// (`CutCopy.swift`).
    ///
    /// The same choice that copies an untouched recording: MP4 at the top
    /// preset, the whole picture. A smaller file or a smaller picture has to be
    /// encoded, which is what asking for one means.
    public static func copiesPieces(format: RecordingFormat, quality: VideoExportQuality,
                                    source: Source, size: VideoExportSize? = nil,
                                    codec: VideoCodec = .h264) -> Bool {
        format == .mp4 && quality == .high && codec == .h264 && source.isEdited && source.isCutOnly
            && !(size?.changes(source.cropSize ?? source.sourceSize) ?? false)
    }

    /// Whether the file is copied out of what the recording holds, whole or in
    /// pieces, rather than encoded at the choice's budget.
    static func copiesAsRecorded(format: RecordingFormat, quality: VideoExportQuality,
                                 source: Source, size: VideoExportSize?,
                                 codec: VideoCodec = .h264) -> Bool {
        copiesVerbatim(format: format, quality: quality, source: source, size: size, codec: codec)
            || copiesPieces(format: format, quality: quality, source: source, size: size, codec: codec)
    }

    /// The pixel size the written file will really have.
    public static func outputSize(format: RecordingFormat, quality: VideoExportQuality,
                                  source: Source, size: VideoExportSize? = nil,
                                  codec: VideoCodec = .h264) -> CGSize {
        let base = source.cropSize ?? source.sourceSize
        guard base.width > 0, base.height > 0 else { return base }
        // An untouched recording going out as MP4 is copied, so its picture is
        // whatever it already was, whichever choice the row is showing.
        if copiesAsRecorded(format: format, quality: quality, source: source, size: size, codec: codec) {
            return base
        }
        return recipe(format: format, quality: quality, source: source, size: size).size
    }

    /// How well the size is known, and the best honest number where one exists.
    ///
    /// Two numbers meet here and the SMALLER of them wins, because an encoder
    /// writes the smaller of what the picture costs and what it is allowed:
    ///
    /// - **What we allow.** The export asks for a number of bits per second
    ///   (`VideoExportRecipe`), so that number times the length is the most the
    ///   file can weigh. This is the number that exists even for a document
    ///   assembled out of nothing, where there is no source file to measure.
    /// - **What the picture costs.** Measured off this very recording: the
    ///   share of its seconds that survive and the share of its pixels. A still
    ///   screen costs a fraction of any budget, and asking for more never pads
    ///   the file, so this is what an easy recording really comes out at.
    /// - **What stretches of it weighed**, once the sheet has written some at
    ///   this choice, which beats both: a page of text scrolling past costs the
    ///   encoder more than any budget, and only writing some of it shows that.
    /// - weighing: a scratch copy of an animated picture being written, or
    ///   finished, which is the only thing that can answer for a GIF or a HEIC.
    public static func weight(format: RecordingFormat, quality: VideoExportQuality,
                              source: Source, weighing: Weighing? = nil,
                              size: VideoExportSize? = nil,
                              codec: VideoCodec = .h264) -> Weight {
        // A different container, written frame by frame. The MP4's weight says
        // nothing about it, so the answer is whatever the scratch copy has got
        // to, and nothing at all when none is being written.
        guard format == .mp4 else {
            guard let weighing, weighing.answers(format: format, quality: quality, size: size) else {
                return .unknown
            }
            guard let bytes = weighing.bytes else {
                return .working(min(max(weighing.fraction, 0), 1))
            }
            // Nothing landed: the writing failed, and a GIF does not weigh
            // nothing. Say what is said when there is no answer.
            return bytes > 0 ? .exact(bytes) : .unknown
        }
        if copiesVerbatim(format: format, quality: quality, source: source, size: size, codec: codec) {
            guard source.fileBytes > 0 else { return .unknown }
            // Smoothed, the user's recording came out a quarter of the copy
            // (32 MB against 121, measured 2026-11-16), so the copy's size
            // is said as about: a smoothed file is written at a quality, and
            // nothing short of writing it says what that weighs.
            return source.mayBeSmoothed ? .about(source.fileBytes) : .exact(source.fileBytes)
        }
        // Copied in pieces: what the recording already costs for the seconds
        // kept, and the very file once the sheet has written it to find out.
        if copiesPieces(format: format, quality: quality, source: source, size: size, codec: codec) {
            if let weighing, weighing.answers(format: format, quality: quality, size: size, codec: codec),
               let bytes = weighing.bytes, bytes > 0 {
                return .exact(bytes)
            }
            if let measured = measuredCost(format: format, quality: quality, source: source,
                                           size: size, codec: codec), measured > 0 {
                return .about(measured)
            }
        }
        // Stretches of it written at this very choice, where the sheet has
        // written them: what the encoder really spends on this picture, which
        // on a busy one is well over what it was asked for
        // (`VideoExportSample`).
        if let weighing, weighing.answers(format: format, quality: quality, size: size, codec: codec),
           let bytes = weighing.bytes, bytes > 0 {
            return .about(bytes)
        }
        let budget = recipe(format: format, quality: quality, source: source, size: size)
            .expectedBytes(seconds: source.keptDuration, hasAudio: source.hasAudio)
        let estimate: Int
        if let measured = measuredCost(format: format, quality: quality, source: source,
                                       size: size, codec: codec) {
            estimate = budget > 0 ? min(budget, measured) : measured
        } else {
            estimate = budget
        }
        guard estimate > 0 else { return .unknown }
        return .about(estimate)
    }

    /// What this recording already costs for the seconds and the pixels that
    /// survive, or nil when the file on disk could not be measured.
    ///
    /// An edited document has no one file to measure, so it is measured off
    /// the footage it is made of, a second at a time, for as long as it runs.
    private static func measuredCost(format: RecordingFormat, quality: VideoExportQuality,
                                     source: Source, size: VideoExportSize?,
                                     codec: VideoCodec = .h264) -> Int? {
        let pixels = pixelShare(format: format, quality: quality, source: source, size: size,
                                codec: codec)
        let footage: Double
        if source.fileBytes > 0, source.sourceDuration > 0 {
            let seconds = min(max(0, source.keptDuration) / source.sourceDuration, 1)
            footage = Double(source.fileBytes) * seconds * pixels
        } else if let rate = source.footageBytesPerSecond, rate > 0 {
            footage = rate * max(0, source.keptDuration) * pixels
        } else {
            return nil
        }
        return Int((footage + captionCost(format: format, quality: quality, source: source,
                                          size: size)).rounded())
    }

    /// Bits a burned-in caption costs per pixel of the written picture per
    /// second it is on screen.
    ///
    /// Measured, not derived: five minutes of the sample at Retina size,
    /// written at 1080p, came out at 227 kbps with no captions and 404 kbps
    /// with them (2026-09-24, export-a-video-at-1080p-walk), because the lit
    /// word moves three times a second and every move is new picture. That is
    /// 177 kbps over 1728 × 1080 pixels.
    static let captionBitsPerPixelSecond = 0.095

    /// What the captions burned into the picture add, in bytes.
    private static func captionCost(format: RecordingFormat, quality: VideoExportQuality,
                                    source: Source, size: VideoExportSize?) -> Double {
        let seconds = min(max(0, source.captionedSeconds), max(0, source.keptDuration))
        guard seconds > 0 else { return 0 }
        let out = outputSize(format: format, quality: quality, source: source, size: size)
        return Double(out.width * out.height) * captionBitsPerPixelSecond * seconds / 8
    }

    /// What share of the recording's COST the written file's pixels carry,
    /// never more than all of it. The crop takes some out, and a preset that
    /// shrinks the picture takes more.
    ///
    /// **Not the share of the pixels, a power of it.** Halving every side
    /// quarters the pixels and does not quarter the file: a smaller picture is
    /// harder to compress per pixel, because the detail that is left is
    /// sharper relative to it. Three quarters is the exponent the measurements
    /// bear out. On the eight second sample at Small, straight pixel counting
    /// promised 83 KB against 108 KB landing, a third light; with the power it
    /// promises 95 KB, and the line says "about" for the rest.
    private static func pixelShare(format: RecordingFormat, quality: VideoExportQuality,
                                   source: Source, size: VideoExportSize?,
                                   codec: VideoCodec = .h264) -> Double {
        let whole = source.sourceSize.width * source.sourceSize.height
        guard whole > 0 else { return 1 }
        let out = outputSize(format: format, quality: quality, source: source, size: size,
                             codec: codec)
        let kept = out.width * out.height
        guard kept > 0 else { return 1 }
        return min(pow(Double(kept / whole), 0.75), 1)
    }

    /// The one line under the format: what the file is, and what it costs.
    ///
    /// The same shape as the picture sheet's line, so the eye looking for the
    /// size finds it in the same place and reads it in the same words.
    public static func sizeLine(format: RecordingFormat, quality: VideoExportQuality,
                                source: Source, weighing: Weighing? = nil,
                                size: VideoExportSize? = nil,
                                codec: VideoCodec = .h264) -> String {
        let name = format.displayName
        switch weight(format: format, quality: quality, source: source, weighing: weighing,
                      size: size, codec: codec) {
        case .exact(let bytes):
            return "\(name) · \(ExportQuality.fileSize(bytes: bytes))"
        case .about(let bytes):
            return "\(name) · about \(ExportQuality.fileSize(bytes: bytes))"
        case .working(let fraction):
            // The percentage is the whole of the comfort here: a GIF of a long
            // recording takes a while to write, and a line that only said
            // "working it out" would be indistinguishable from one that had
            // stopped.
            return "\(name) · working out the size… \(Int((fraction * 100).rounded()))%"
        case .unknown:
            return "\(name) · size not known until it is written"
        }
    }

    /// The line where the picture sheet writes its pixel size: how big the
    /// file's picture is, how fast it runs where that is chosen, and how much
    /// of the recording is in it.
    public static func shapeLine(format: RecordingFormat, quality: VideoExportQuality,
                                 source: Source, size chosen: VideoExportSize? = nil,
                                 codec: VideoCodec = .h264) -> String {
        var parts: [String] = []
        let size = outputSize(format: format, quality: quality, source: source, size: chosen,
                              codec: codec)
        if size.width >= 1, size.height >= 1 {
            parts.append("\(Int(size.width.rounded())) × \(Int(size.height.rounded())) px")
        }
        // The frame rate, wherever the choice is about to change it. An
        // untouched recording copied as it is has nothing to say here: its
        // frame rate is whatever it was recorded at and no choice touched it.
        if format.isAnimatedImage {
            parts.append("\(Int(quality.targetFPS.rounded())) fps")
        } else if !copiesAsRecorded(format: format, quality: quality, source: source, size: chosen,
                                    codec: codec),
                  size.width >= 1, size.height >= 1 {
            let fps = recipe(format: format, quality: quality, source: source, size: chosen).fps
            parts.append("\(Int(fps.rounded())) fps")
        }
        parts.append(lengthPhrase(source))
        return parts.joined(separator: " · ")
    }

    /// The one sentence under the Quality row saying who the chosen preset is
    /// for. Three words on a segmented row say which is bigger and which is
    /// smaller; this says which one you want.
    public static func purposeLine(format: RecordingFormat,
                                   quality: VideoExportQuality) -> String {
        quality.purpose(for: format)
    }

    /// How long the written file runs, and what it was cut from when those are
    /// different, so the trim is legible on the sheet about to write it.
    private static func lengthPhrase(_ source: Source) -> String {
        let kept = RecordingClock.elapsedString(source.keptDuration)
        let whole = RecordingClock.elapsedString(source.sourceDuration)
        return kept == whole ? kept : "\(kept) of \(whole)"
    }

    /// What the save box opens on: the recording's own name, wearing the
    /// extension of the format that was actually chosen.
    public static func suggestedFileName(recording: String,
                                         format: RecordingFormat) -> String {
        suggestedFileName(recording: recording, choice: .video(format))
    }

    // MARK: - The picture on the same sheet

    /// Everything Export can write from a document that has time, in the order
    /// the buttons sit: the video's three formats as they were, then the one
    /// frame. The recording comes first because that is what the sheet is
    /// mostly for.
    public static let choices: [Choice] = formats.map(Choice.video) + [.still]

    /// What the file is called in the one line under the row. A picture says
    /// what it is beside "MP4 Video" and "Animated GIF", in the same shape.
    public static func displayName(_ choice: Choice) -> String {
        switch choice {
        case .video(let format): return format.displayName
        case .still: return "PNG picture"
        }
    }

    /// The name on the segmented row.
    public static func shortName(_ choice: Choice) -> String {
        switch choice {
        case .video(let format): return shortName(format)
        case .still: return "PNG"
        }
    }

    /// Whether this answer has a size preset worth choosing.
    ///
    /// Every video does: the preset decides how big the picture is and how
    /// many frames a second there are. One frame has neither question in it —
    /// it leaves at the size the document is — so the row goes away rather
    /// than standing there meaning nothing, exactly as the scale row does for
    /// an SVG on the picture sheet.
    public static func offersQuality(_ choice: Choice) -> Bool {
        switch choice {
        case .video(let format): return offersQuality(format)
        case .still: return false
        }
    }

    /// The pixel size the written file will really have.
    public static func outputSize(choice: Choice, quality: VideoExportQuality,
                                  source: Source, size: VideoExportSize? = nil) -> CGSize {
        switch choice {
        case .video(let format):
            return outputSize(format: format, quality: quality, source: source, size: size)
        case .still:
            // Nothing is scaled: the frame is the document, at the size the
            // document is, which is what a still is wanted for.
            return source.cropSize ?? source.sourceSize
        }
    }

    /// How big the file's picture is, and how much of the recording is in it.
    /// For one frame, that last part is the moment it was taken at.
    public static func shapeLine(choice: Choice, quality: VideoExportQuality,
                                 source: Source, size chosen: VideoExportSize? = nil,
                                 codec: VideoCodec = .h264) -> String {
        guard case .still = choice else {
            return shapeLine(format: choice.format ?? .mp4, quality: quality, source: source,
                             size: chosen, codec: codec)
        }
        var parts: [String] = []
        let size = outputSize(choice: choice, quality: quality, source: source)
        if size.width >= 1, size.height >= 1 {
            parts.append("\(Int(size.width.rounded())) × \(Int(size.height.rounded())) px")
        }
        parts.append("the frame at \(RecordingClock.elapsedString(source.playheadTime))")
        return parts.joined(separator: " · ")
    }

    /// What the file is, and what it costs.
    ///
    /// `stillBytes` is the picture already weighed — one frame is a render and
    /// an encode, so unlike a GIF it really can be weighed while somebody
    /// watches, and the bytes that were weighed are the bytes that get saved.
    /// Nil is the moment before that lands, and says what everything else that
    /// cannot be weighed says.
    public static func sizeLine(choice: Choice, quality: VideoExportQuality,
                                source: Source, stillBytes: Int? = nil,
                                weighing: Weighing? = nil,
                                size: VideoExportSize? = nil,
                                codec: VideoCodec = .h264) -> String {
        guard case .still = choice else {
            return sizeLine(format: choice.format ?? .mp4, quality: quality, source: source,
                            weighing: weighing, size: size, codec: codec)
        }
        let name = displayName(choice)
        guard let stillBytes, stillBytes > 0 else {
            return "\(name) · size not known until it is written"
        }
        return "\(name) · \(ExportQuality.fileSize(bytes: stillBytes))"
    }

    /// The one sentence saying who this answer is for.
    ///
    /// A video says which preset you want. A picture says what a picture even
    /// means here, because PNG sitting beside three video formats otherwise
    /// reads as though it might turn the whole recording into pictures.
    public static func purposeLine(choice: Choice, quality: VideoExportQuality) -> String {
        switch choice {
        case .video(let format): return purposeLine(format: format, quality: quality)
        case .still: return "The one frame the playhead is on, with everything drawn over it."
        }
    }

    /// What the save box opens on: the document's own name, wearing the
    /// extension of the answer that was actually chosen.
    public static func suggestedFileName(recording: String, choice: Choice) -> String {
        let base = URL(fileURLWithPath: recording).deletingPathExtension().lastPathComponent
        let name = base.isEmpty ? "Recording" : base
        return "\(name).\(choice.fileExtension)"
    }
}
