import CoreGraphics
import Foundation

/// How much room a piece of text needs — the one fact a box around words cannot
/// work out for itself here, because real wrapping is CoreText's answer and
/// `PhotonzCore` is pure.
///
/// The app installs the real thing once at launch (`TextMeasurement.use`, wired
/// to `TextRasterizer.naturalSize`). Everything else — every test, every tool
/// run without the app — gets an estimate that breaks on whole words at about
/// the right width. It is never what the app draws with; it is close enough
/// that "these words now need another line" is answered the same way.
public enum TextMeasurement {

    /// The size a box must be for `text` to lay out without clipping when it
    /// wraps at `maxWidth`. Pass `.greatestFiniteMagnitude` for "keep it on one
    /// line", which is the natural size of the words.
    public typealias Measure = @Sendable (_ text: TextContent, _ maxWidth: CGFloat) -> CGSize

    /// Installs the real measurement. Called once, from the app, before any
    /// document is opened.
    public static func use(_ measure: @escaping Measure) {
        installed.store(measure)
    }

    /// The size `text` needs, wrapped at `maxWidth`.
    ///
    /// Words that stay on one line have nothing to wrap at, so the room is
    /// ignored and the answer is always the one-line size. Asking here rather
    /// than at every call site is what keeps the estimate and the real
    /// measurement from disagreeing about it.
    public static func size(of text: TextContent,
                            wrappingAt maxWidth: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        let room = text.staysOnOneLine == true ? CGFloat.greatestFiniteMagnitude : maxWidth
        return (installed.measure ?? estimated)(text, room)
    }

    /// The narrowest the WORDS in a text box go. Below this a caption is a
    /// sliver of a column many lines tall rather than something you can read,
    /// so the canvas drag stops here — and so, through `LayerGeometryEditing`,
    /// does the width you type into the W field. It is stated on the words
    /// because that is the number both of those surfaces show: a floor of 80
    /// that left 76 on screen would make the field's own "will not go below
    /// 80" a lie.
    public static let minimumContentWidth: CGFloat = 80

    /// The narrowest a text box is STORED at: the words' floor plus the room
    /// the renderer draws them in. Everything that floors a frame rather than
    /// a reading uses this (the renderer's `TextRasterizer.minimumTextWidth`
    /// is this), so the two ways of setting a width cannot disagree.
    public static let minimumWidth: CGFloat = minimumContentWidth + slack

    /// The slack a measured box carries around its glyphs, so rounding and
    /// antialiased edges never clip at the boundary. Matches the renderer's
    /// `frameInset` on each side.
    public static let slack: CGFloat = 4

    /// The narrowest a box can be and still break these words BETWEEN them:
    /// the width of the widest single word in it.
    ///
    /// Narrower than this there is nothing left to break, so the letters come
    /// apart in the middle of a word — "But" over "ton" — which is never what
    /// a ceiling on a button meant. A container narrows a label to its room or
    /// to this, whichever is wider, so a word too long for the room overhangs
    /// it exactly as it did before any of this wrapped anything.
    ///
    /// The widest word is measured rather than guessed from letter counts,
    /// because a proportional face makes "WWW" wider than "illili". Only the
    /// longest handful are measured: this is a floor, not a layout number, and
    /// a wall of text is not a label that hugs its words in the first place.
    public static func widestWord(in text: TextContent) -> CGFloat {
        let words = Set(text.string.split(whereSeparator: { $0 == " " || $0 == "\n" })
            .map(String.init))
        // Longest first, and ties broken by the words themselves, so the
        // handful that gets measured is the same handful every run.
        let longest = words.sorted {
            $0.count == $1.count ? $0 < $1 : $0.count > $1.count
        }.prefix(wordsMeasuredForAFloor)
        return longest.reduce(CGFloat(0)) { widest, word in
            var one = text
            one.string = word
            return Swift.max(widest, size(of: one).width)
        }
    }

    /// How many words a floor costs at most. Twelve covers every label anybody
    /// puts in a button, a chip or a title.
    private static let wordsMeasuredForAFloor = 12

    /// About how big a piece of text is, without CoreText: whole-word wrapping
    /// against an average glyph width. Only used where the real thing has not
    /// been installed.
    public static func estimated(_ text: TextContent, _ maxWidth: CGFloat) -> CGSize {
        var perGlyph: CGFloat = text.weight == .regular ? 0.52 : 0.55
        // A weight past the named ones and a width dial (`KineticType.swift`)
        // only where set, so every estimate from before either is unchanged:
        // black is about a tenth wider than regular, and a face drawn at 60
        // percent of its width is about two thirds as wide.
        if let value = text.weightValue { perGlyph = 0.52 + 0.06 * CGFloat((value - 400) / 500) }
        if let stretch = text.stretch { perGlyph *= CGFloat(0.15 + 0.85 * stretch / 100) }
        // A line spacing tighter than the face's own still leaves room for the
        // letters that reach past it, top and bottom (`TextRasterizer`).
        let natural = text.fontSize * 1.22
        let lineHeight = (text.lineHeight.map { text.fontSize * $0 } ?? natural).rounded()
        let overhang = max(0, natural - lineHeight).rounded()
        let tracking = text.trackingPoints
        func width(_ s: Substring) -> CGFloat { CGFloat(s.count) * (text.fontSize * perGlyph + tracking) }
        guard !text.string.isEmpty else {
            return CGSize(width: (text.fontSize / 2).rounded() + slack, height: lineHeight + overhang + slack)
        }
        let room = maxWidth.isFinite ? max(maxWidth - slack, 1) : .greatestFiniteMagnitude
        var lines: [Substring] = []
        for paragraph in text.string.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = paragraph[paragraph.startIndex..<paragraph.startIndex]
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: false) {
                let candidate = line.isEmpty ? word : paragraph[line.startIndex..<word.endIndex]
                if !line.isEmpty, width(candidate) > room {
                    lines.append(line)
                    line = word
                } else {
                    line = candidate
                }
            }
            lines.append(line)
        }
        let widest = lines.map(width).max() ?? 0
        return CGSize(width: min(ceil(widest), room) + slack,
                      height: lineHeight * CGFloat(lines.count) + overhang + slack)
    }

    /// The installed measurement, behind a lock. A closure is not `Hashable`
    /// and there is exactly one of these for the whole process, so the box is
    /// the smallest safe thing under Swift 6 strict concurrency — every read
    /// and write is serialized, and the stored value is itself `Sendable`.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Measure?

        var measure: Measure? {
            lock.lock(); defer { lock.unlock() }
            return value
        }

        func store(_ measure: @escaping Measure) {
            lock.lock(); defer { lock.unlock() }
            value = measure
        }
    }

    private static let installed = Box()
}

extension Layer {

    /// The room this layer's stored box carries beyond the box a person can
    /// SEE. Nothing for every kind of layer but text, where it is the slack a
    /// measurement leaves for antialiased glyph edges, sitting entirely on the
    /// far edges because the words are drawn flush to the near corner.
    public var boxSlack: CGSize {
        text == nil ? .zero : CGSize(width: TextMeasurement.slack, height: TextMeasurement.slack)
    }

    /// `box` as it LOOKS: this layer's slack taken off its far edges.
    ///
    /// Everything a person reads a box off goes through here — the selection
    /// outline and its handles, the W and H fields, the magnets a drag lines
    /// itself up with, the band you sweep round something. Leave the slack in
    /// and a label's outline floats clear of its own last letter, its width
    /// reads four points more than the words are, and it lines up by an edge
    /// nobody can see.
    public func withoutSlack(_ box: CGRect) -> CGRect {
        // A Size measurement is seen, picked and resized by the area it
        // measures; its calipers stand off outside that (`MeasureSizeGroup`).
        if let inset = MeasureSizeGroup.boxInsets(of: self) {
            let standard = box.standardized
            return CGRect(x: standard.minX + inset.left, y: standard.minY + inset.top,
                          width: max(0, standard.width - inset.left - inset.right),
                          height: max(0, standard.height - inset.top - inset.bottom))
        }
        let slack = boxSlack
        guard slack != .zero else { return box }
        let standard = box.standardized
        return CGRect(x: standard.minX, y: standard.minY,
                      width: max(0, standard.width - slack.width),
                      height: max(0, standard.height - slack.height))
    }

    /// The other direction: a box as it looks, turned back into the box to
    /// STORE. What the canvas and the fields hand back has to gain the slack
    /// again or the words would lose the room they are drawn in and re-wrap.
    public func withSlack(_ box: CGRect) -> CGRect {
        if let inset = MeasureSizeGroup.boxInsets(of: self) {
            let standard = box.standardized
            return CGRect(x: standard.minX - inset.left, y: standard.minY - inset.top,
                          width: standard.width + inset.left + inset.right,
                          height: standard.height + inset.top + inset.bottom)
        }
        let slack = boxSlack
        guard slack != .zero else { return box }
        let standard = box.standardized
        return CGRect(x: standard.minX, y: standard.minY,
                      width: standard.width + slack.width,
                      height: standard.height + slack.height)
    }

    /// The box this layer's CONTENT fills, which is its own box for everything
    /// but text.
    ///
    /// A container closing around its contents has to close around the WORDS:
    /// leave the slack in and a centred label sits two points left of the
    /// middle of the button it is in, which is exactly the kind of wrongness
    /// nobody can name but everyone can see.
    public var contentBounds: CGRect { withoutSlack(localBounds) }

    /// Whether this text box is taller than the words in it, so that where the
    /// words sit DOWN it is a question with an answer. False for everything
    /// that is not text, and for every text box that hugs what it says.
    public var hasRoomDownTheBox: Bool {
        guard case .text(let content) = self.content else { return false }
        let box = frame.standardized
        return box.height > TextMeasurement.size(of: content, wrappingAt: box.width).height + 0.5
    }

    /// The box a text layer takes when one of its handles is dragged to
    /// `proposed`, in the space a person SEES — the box the outline hugs, the
    /// one the drag itself is in.
    ///
    /// The handles do two different jobs on a text box, and which one depends
    /// on the edge you grabbed:
    ///
    /// - **Across it** (the sides, and the corners) they set the WRAP WIDTH,
    ///   and the words decide how tall the box comes out. That is what a text
    ///   handle has always done.
    /// - **Down it** (the top and bottom edges) they give the box ROOM. The
    ///   words never re-wrap, the box simply gets taller than they are, and
    ///   Down then shares that room out. Dragged back up past the words the
    ///   box hugs them again, so the room can always be handed back.
    ///
    /// Either way the box never goes narrower than a caption can be read at,
    /// nor shorter than the words need.
    ///
    /// `givingRoom` is off where there is nowhere to spend the room: the Down
    /// row is part of the placement experiment, so without it the top and
    /// bottom edges do what they always did, which is let the words decide.
    public func textResized(from start: CGRect, to proposed: CGRect,
                            handle: ResizeHandle, givingRoom: Bool = true) -> CGRect {
        guard case .text(let content) = self.content else { return proposed }
        let start = start.standardized
        let proposed = proposed.standardized
        let slack = boxSlack
        // The words as a person sees them: measured in the box the renderer
        // draws them in, with that room taken off again for the answer, so the
        // outline keeps hugging the letters through the whole drag.
        func seenWordsHeight(at width: CGFloat) -> CGFloat {
            max(0, TextMeasurement.size(of: content, wrappingAt: width + slack.width).height
                    - slack.height)
        }
        // Room already given by hand is a floor on both kinds of drag: dragging
        // a side to re-wrap must not quietly collapse a box somebody made tall.
        let room = max(0, (heightChosenByHand ?? 0) - slack.height)
        if givingRoom, handle == .top || handle == .bottom {
            let height = max(proposed.height, seenWordsHeight(at: start.width))
            let y = handle.movesMinY ? proposed.maxY - height : proposed.minY
            return CGRect(x: start.minX, y: y, width: start.width, height: height)
        }
        let width = max(proposed.width, TextMeasurement.minimumContentWidth)
        let height = max(seenWordsHeight(at: width), room)
        let x = handle.movesMinX ? proposed.maxX - width : proposed.minX
        return CGRect(x: x, y: start.minY, width: width, height: height)
    }

    /// Whether this box is as wide as its words want to be.
    ///
    /// A box nobody has narrowed hugs its words: re-wording it should stay on
    /// one line and simply be as wide as the new words. A box somebody HAS
    /// dragged narrower is a paragraph: re-wording it keeps that wrap width and
    /// only grows downward. Telling them apart is the difference between a
    /// button label that reads "Save changes" and one that reads "Save" over
    /// "changes".
    var textHugsItsWords: Bool {
        guard case .text(let content) = self.content else { return false }
        // A box the CONTAINER narrowed is still a box nobody chose a width
        // for: the flow works that width out again every pass, so re-wording
        // one goes back to the words and gets wrapped afresh.
        if wrappedByItsContainer == true { return true }
        return frame.standardized.width + 0.5 >= TextMeasurement.size(of: content).width
    }

    /// Whether the container around this layer may decide how wide it is: it is
    /// text, and its width is not a width somebody chose. A paragraph dragged
    /// narrower by hand is not — that width is an answer, and a box that only
    /// happens to sit inside something narrow must not lose it.
    var wrapsToItsContainer: Bool {
        guard case .text(let content) = self.content else { return false }
        guard content.staysOnOneLine != true else { return false }
        return textHugsItsWords
    }

    /// Whether the container around this layer is allowed to hand it less room
    /// across than it is asking for.
    ///
    /// Words are, unless they were told to stay on one line. A BOX is too, as
    /// long as it is the size of what is inside it: a card holding a title and
    /// a subtitle passes the room straight on to them and comes back the size
    /// of the lines that came out. That includes a box with no layout at all,
    /// which is what grouping makes and so what most boxes are. A box somebody
    /// gave a width to is not, and neither is a screen, because both of those
    /// are sizes somebody chose. A picture and a shape are not: there is
    /// nothing inside them to re-flow, so squashing one would only make it lie
    /// about its size.
    var narrowsToItsContainer: Bool {
        if text != nil { return !textStaysOnOneLine }
        guard let group, !group.isFrame else { return false }
        return group.layout?.usedWidth == nil
    }

    /// Whether anything in here is words a container wrapped, at any depth. It
    /// is how a group knows a ceiling it passed down actually bit, so a
    /// ceiling that changed nothing costs nothing.
    var holdsWrappedWords: Bool {
        wrappedByItsContainer == true || children.contains(where: \.holdsWrappedWords)
    }

    /// Whether these are words that stay on one line whatever the container
    /// around them decides. A container hands one a width and nothing else:
    /// the box is one line tall before and after.
    var textStaysOnOneLine: Bool {
        guard case .text(let content) = self.content else { return false }
        return content.staysOnOneLine == true
    }

    /// This text box narrowed to the room its container has for it, with the
    /// words re-wrapped and the box as tall as they now need.
    ///
    /// `room` is room a person can SEE, the same as everything else the flow
    /// hands about, so the slack a measured box carries is added back here.
    /// Words that already fit change nothing at all: the same layer comes
    /// straight back, unmarked, so a label inside a roomy container is byte for
    /// byte the layer it was before any of this existed.
    func textWrapped(inRoom room: CGFloat) -> Layer {
        guard case .text(let content) = self.content else { return self }
        // Never narrower than a single word needs. Below that the words break
        // in the middle of themselves, which is worse than the overhang this
        // set out to fix.
        let widestWord = TextMeasurement.widestWord(in: content)
        let allowed = max(max(1, room + boxSlack.width), widestWord)
        guard TextMeasurement.size(of: content).width > allowed else { return self }
        let box = frame.standardized
        // Room somebody gave the box is theirs, so a container narrowing it
        // re-wraps the words inside the room rather than taking it away.
        let wrapped = TextMeasurement.size(of: content, wrappingAt: allowed)
        let height = max(wrapped.height, heightChosenByHand ?? 0)
        // The box is the LINES that came out, not the room they were allowed:
        // words given 68 that break at 63 are a 63 wide label, so the outline
        // stops at the last letter and W is the width of the words every time
        // (decision "When words are wrapped to fit the box around them...",
        // answered "Fit the words"). Breaking at the widest line cannot change
        // where the lines break — every one of them already fits it, and the
        // word that would not fit the wider room does not fit this either.
        // The floor is the widest single word, because a word too long for
        // the room overhangs at its own width rather than being cut off.
        let width = min(allowed, max(wrapped.width, widestWord))
        var out = self
        out.frame = CGRect(x: box.minX, y: box.minY, width: width, height: height)
        out.wrappedByItsContainer = true
        return out
    }

    /// The same box back at the width its WORDS want, undoing whatever a
    /// container decided last time. Every flow pass starts here, so the room a
    /// label is allowed is worked out from the words rather than from the
    /// answer the last pass gave — otherwise a wrapped label measures as if it
    /// fitted, the ceiling stops biting, and the two answers take turns for
    /// ever.
    var textUnwrapped: Layer {
        guard wrappedByItsContainer == true,
              case .text(let content) = self.content else { return self }
        let box = frame.standardized
        var size = TextMeasurement.size(of: content)
        size.height = max(size.height, heightChosenByHand ?? 0)
        var out = self
        out.frame = CGRect(origin: box.origin, size: size)
        out.wrappedByItsContainer = nil
        return out
    }

    /// This text box re-fitted to the words in it.
    ///
    /// A hugging box takes the natural size of the words; a wrapped one keeps
    /// its width and takes the height the wrap now needs. Either way the box
    /// grows from its top edge, and across the width it grows about whichever
    /// edge `anchor` pins, so a centred label stays centred and a title that
    /// starts at the left still starts there.
    func textRefitted(hugging: Bool, anchor: HorizontalPlacement) -> Layer {
        // Words on a curve live in the curve's box, whatever they say.
        guard case .text(let content) = self.content, content.onPath == nil else { return self }
        let box = frame.standardized
        var size = hugging ? TextMeasurement.size(of: content)
                           : TextMeasurement.size(of: content, wrappingAt: box.width)
        // Room somebody gave the box outlives every re-fit: re-wording a tall
        // box keeps it tall, and the words go on sitting where Down says.
        size.height = max(size.height, heightChosenByHand ?? 0)
        let width = hugging ? size.width : box.width
        guard width != box.width || size.height != box.height else { return self }
        let x: CGFloat
        switch anchor {
        case .center: x = (box.midX - width / 2).rounded()
        case .right: x = box.maxX - width
        case .scale, .left, .stretch: x = box.minX
        }
        var out = self
        out.frame = CGRect(x: x, y: box.minY, width: width, height: size.height)
        return out
    }
}
