import CoreGraphics
import Foundation

// MARK: - The shapes words make
//
// The model holds words, not letters: which outline "clicks." makes in SF Pro
// is the renderer's to say (CoreText). Two things in the pure model need it:
// a solid word stood on a floor has to know where its baseline is
// (`LaidSolid`), or it hangs over the floor by the space kept under its
// letters, and Turn Into Path has to write the letters out as points
// (`Layer.wordsTurnedIntoPath`). So the renderer lends a reader, and what it
// reads is kept.

/// The letters of a text layer as one outline.
public struct WordShape: @unchecked Sendable {
    /// The letters merged into one silhouette, holes as rings of their own,
    /// in the layer's own points with the origin top left. Hollow letters are
    /// the line round them.
    public var outline: CGPath
    /// How far down the box the last line's baseline is, in points.
    public var baseline: CGFloat
    public var fontSize: CGFloat

    public init(outline: CGPath, baseline: CGFloat, fontSize: CGFloat) {
        self.outline = outline
        self.baseline = baseline
        self.fontSize = fontSize
    }

    /// How far under the baseline a round letter is drawn before it counts
    /// as hanging below it, as a share of the type size. An o or an s dips a
    /// hundredth or so past the baseline so it LOOKS level with an l; a comma
    /// or a y reaches a tenth or more.
    static let overshoot: CGFloat = 0.03

    /// How far down the box the words stand: their baseline, or the foot of
    /// what hangs well below it (a y, a comma), so a floor never cuts a
    /// letter off.
    public var foot: CGFloat {
        let low = outline.boundingBoxOfPath.maxY
        return low.isFinite && low - baseline > fontSize * Self.overshoot ? low : baseline
    }
}

/// The shapes words make, read by the renderer and kept.
public final class WordShapeBook: @unchecked Sendable {
    public static let shared = WordShapeBook()

    private struct Key: Hashable {
        var text: TextContent
        var size: CGSize
    }

    private let lock = NSLock()
    private var reader: (@Sendable (TextContent, CGSize) -> WordShape?)?
    private var kept: [Key: WordShape] = [:]
    private var order: [Key] = []
    static let capacity = 256

    /// Lends the book its reader. The renderer does this once.
    public func read(with reader: @escaping @Sendable (TextContent, CGSize) -> WordShape?) {
        lock.withLock { self.reader = reader }
    }

    /// Whether there is a renderer here to read letters at all.
    public var canRead: Bool { lock.withLock { reader != nil } }

    /// The shape `text` makes set in a box of `size`, nil for words with no
    /// ink or where nothing can read them.
    public func shape(of text: TextContent, size: CGSize) -> WordShape? {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let key = Key(text: text, size: size)
        let (hit, reader) = lock.withLock { (kept[key], self.reader) }
        if let hit { return hit }
        guard let made = reader?(text, size) else { return nil }
        lock.withLock {
            if kept.updateValue(made, forKey: key) == nil { order.append(key) }
            while order.count > Self.capacity { kept[order.removeFirst()] = nil }
        }
        return made
    }
}
