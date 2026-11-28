import CoreGraphics

/// Where the corner toasts sit, how big they are, and how long they stay.
///
/// Pure numbers and one layout rule, so the app's toast panels and the tests
/// read the same values. The user, 2026-11-23, asked for them "a bit smaller,
/// a little closer to the corner of the screen, and ... fade out in half the
/// time": everything here is about three quarters of what it was, the visible
/// edge sits 10 points from the corner instead of 24, and a toast is gone 5
/// seconds after it appears instead of 10.
public enum ToastCorner {

    // MARK: - Place

    /// The clear area around every toast's glass, inside its own panel, that
    /// the shadow and the hover controls draw in. Never shrunk to get closer
    /// to the corner: that would cut the shadow off.
    public static let shadowRoom: CGFloat = 8

    /// From the toast's visible edge to the right of the screen and to the
    /// bottom of the usable screen (above the Dock when it is there).
    public static let cornerGap: CGFloat = 10

    /// From the panel's edge to the screen's: the gap less the shadow room.
    public static let margin: CGFloat = max(0, cornerGap - shadowRoom)

    /// Between one panel and the next as they stack upward. With the shadow
    /// room above and below, the glass of two toasts is `spacing + 2 *
    /// shadowRoom` apart (20 points; it was 26).
    public static let spacing: CGFloat = 4

    /// Where each panel goes, newest (index 0) in the corner and the rest
    /// stacked upward, every right edge lined up. `visibleFrame` is the
    /// screen's usable frame in AppKit's bottom-left coordinates.
    public static func slots(for sizes: [CGSize], in visibleFrame: CGRect) -> [CGPoint] {
        var y = visibleFrame.minY + margin
        return sizes.map { size in
            let origin = CGPoint(x: visibleFrame.maxX - margin - size.width, y: y)
            y += size.height + spacing
            return origin
        }
    }

    // MARK: - Size

    /// The box a capture toast gives its picture (was 128 by 80).
    public static let capturePicture = CGSize(width: 96, height: 60)
    /// Padding round a capture toast's picture and caption (was 8).
    public static let capturePadding: CGFloat = 6
    /// The capture toast's glass corner (was 12) and its picture's (was 7).
    public static let captureCorner: CGFloat = 9
    public static let capturePictureCorner: CGFloat = 5

    /// The note toast's text column (was 244) and padding (was 12).
    public static let noteWidth: CGFloat = 184
    public static let notePadding: CGFloat = 9
    /// The progress toast's width (was 216); it shares the note's padding.
    public static let progressWidth: CGFloat = 162
    /// Note and progress toasts' glass corner (was 16).
    public static let noteCorner: CGFloat = 12
    /// The round glyph beside a note's words (was 34, its symbol 15).
    public static let noteIcon: CGFloat = 26
    public static let noteSymbol: CGFloat = 12
    /// Between the glyph and the words (was 10).
    public static let noteSpacing: CGFloat = 8

    // MARK: - Time

    /// Seconds a toast stays at full opacity (was 7).
    public static let holdSeconds: Double = 3.5
    /// Seconds it then takes to fade away (was 3).
    public static let fadeSeconds: Double = 1.5

    /// A note that offers a button is asking for something, not just telling,
    /// so it holds four times as long as a plain one.
    public static func holdSeconds(offeringAButton: Bool, hold: Double) -> Double {
        offeringAButton ? hold * 4 : hold
    }
}
