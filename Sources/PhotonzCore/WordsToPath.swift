import CoreGraphics
import Foundation

// MARK: - Words written out as their letters' outlines
//
// Illustrator's Create Outlines and Photoshop's Convert to Shape: the
// headline stops being text and becomes one path, every letter a ring of it
// (and every hole), so a letter's stroke can be pulled about, a logo made of
// it, or the file opened where the font is not installed. The letters come
// from the renderer (`WordShapeBook`), laid out as the canvas draws them.
//
// Only words a path can go on looking like are offered it. A path wears one
// paint, so words in several colours, on a plate, along a curve, wearing a
// ramp of their own per line, or coming in a letter at a time keep "Turn Into
// Picture".

extension Layer {

    /// Whether these are words one path could go on looking like.
    var wordsTurnIntoPath: Bool {
        guard case .text(let words) = content, model == nil, WordShapeBook.shared.canRead,
              words.string.contains(where: { !$0.isWhitespace }) else { return false }
        guard words.platePaint == nil, words.onPath == nil, words.fillPaint == nil, words.reveal == nil,
              words.count == nil, words.highlight == nil, words.wordPaint == nil, words.activeWordHex == nil,
              words.drawnScale == nil else { return false }
        let one = words.colorHex
        guard (words.runs ?? []).allSatisfy({ ($0.colorHex ?? one).caseInsensitiveCompare(one) == .orderedSame })
        else { return false }
        // Keyed as type (its size, spacing, weight, width, lines) it would
        // stop moving.
        let typeOnly: Set<MotionProperty> = [.textSize, .tracking, .fontWeight, .fontStretch, .lineHeight, .gradientShift,
                                             .pathStart]
        return !(motions ?? []).contains { typeOnly.contains($0.property) }
    }

    /// The same layer with its words written out as one path in their
    /// colour, where they are drawn, or nil where there is nothing to turn.
    /// It keeps its id, slot, style, effects, block and turn, and goes on
    /// turning in space about the point it did.
    public func wordsTurnedIntoPath() -> Layer? {
        guard wordsTurnIntoPath, case .text(let words) = content,
              let shape = WordShapeBook.shared.shape(of: words, size: frame.size),
              var content = PathContent(shape.outline) else { return nil }
        let ink = Paint(hex: words.colorHex)
        content.paint = ink
        content.fill = ink
        content.fillRule = .evenOdd
        content.strokeWidth = 0
        content.strokePosition = .center
        // Letters are drawn with their baseline on a whole point, and in
        // whole points of their box: so are the outlines, or every edge of
        // them would land between two pixels and read a little soft.
        content = content.offsetBy(dx: 0, dy: shape.baseline.rounded(.down) - shape.baseline)
        let box = content.bounds.integral
        let pivot = spacePivot
        var turned = self
        turned.content = .path(content.offsetBy(dx: -box.minX, dy: -box.minY))
        turned.frame = PathEditSpace(layer: self).steadyFrame(contentBounds: box)
        // The box hugs the letters now, so its middle has moved: the point
        // it turns about has not.
        if turned.turn3D != nil, turned.isTurnedInSpace || turned.keysCarryItAbout {
            turned.turn3D?.hinge = nil
            let box = turned.turnPivotBox, now = turned.spacePivot
            if box.width > 0, box.height > 0, abs(now.x - pivot.x) > 1e-6 || abs(now.y - pivot.y) > 1e-6 {
                turned.turn3D?.hinge = CGPoint(x: (pivot.x - box.minX) / box.width, y: (pivot.y - box.minY) / box.height)
            }
        }
        return turned
    }
}
