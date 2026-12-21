import CoreGraphics
import CoreText
import Foundation
import PhotonzCore

/// Reads the outline and the baseline of words with CoreText for the pure
/// model (`WordShapeBook`), laid out exactly as the canvas draws them.
public enum WordShapeReader {
    /// Lends the model this reader, once however often it is asked: every
    /// `DocumentRenderer` asks as it is made, so a model that can be drawn
    /// can be asked for its letters.
    public static func lend() { _ = lent }

    private static let lent: Void = WordShapeBook.shared.read { text, size in read(text, size: size) }

    static func read(_ text: TextContent, size: CGSize) -> WordShape? {
        guard text.onPath == nil, let letters = TextRasterizer.outlinePath(text, size: size),
              let baseline = TextRasterizer.lastBaseline(text, size: size) else { return nil }
        let outline = text.hollowPoints > 0 ? TextRasterizer.hollowed(letters, text).normalized(using: .winding)
            : letters.normalized(using: .winding)
        guard !outline.isEmpty else { return nil }
        return WordShape(outline: outline, baseline: baseline, fontSize: text.fontSize)
    }
}

extension TextRasterizer {
    /// How far down a box of `size` the last line of `text` with letters on
    /// it has its baseline, in points, laid out as `outlinePath` lays it out.
    static func lastBaseline(_ text: TextContent, size: CGSize) -> CGFloat? {
        guard size.width > 0, size.height > 0, text.fontSize > 0 else { return nil }
        let text = truncating(text, toFit: size.width)
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(attributedString(text)), CFRange(location: 0, length: 0),
            CGPath(rect: laidOutBox(text, in: CGRect(origin: .zero, size: size)), transform: nil), nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        for (line, origin) in zip(lines, origins).reversed() {
            let width = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
            if width > 0 { return size.height - origin.y }
        }
        return nil
    }
}
