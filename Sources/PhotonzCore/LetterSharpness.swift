import CoreGraphics
import Foundation

/// How sharp a line of words is drawn, read off its pixels
/// (`words-meant-to-be-read-are-always-in-focus-lens`): along each row and
/// each column of the line's box, every rise from dark to light (or back)
/// that spans at least half the box's contrast is measured from 10 to 90
/// percent of its height, and the line's edge width is the middle of those.
/// Crisp type measures about a pixel at any size; a lens's blur, a glow or a
/// bloom widens it by about 2.6 times the blur's sigma. watch_video judges a
/// line against the same moment drawn flat (no lens, bloom or smear):
/// `Scripts/reel-sharpness.mjs` is the same measure off an export.
public enum LetterSharpness {

    /// How much wider than drawn flat a line's edges may be, in pixels at
    /// 1080, before it reads as soft. Measured 2026-12-13 on the Lamplighter
    /// pass 8 final: its sharp pane words read 0.1 to 0.2 px over flat at
    /// 720p, its soft ones 6 to 7 px over and its link 4 px over.
    public static let margin: Double = 1.5

    /// The edge width of what is drawn in `box` (pixels, top-left origin) of
    /// a grey picture `width` by `height`, top row first; nil where too few
    /// edges rise far enough to be read (no words there, or too faint).
    public static func edgeWidth(grey: [UInt8], width: Int, height: Int, box: CGRect) -> Double? {
        guard grey.count == width * height else { return nil }
        let x0 = max(0, Int(box.minX.rounded(.down))), y0 = max(0, Int(box.minY.rounded(.down)))
        let x1 = min(width, Int(box.maxX.rounded(.up))), y1 = min(height, Int(box.maxY.rounded(.up)))
        guard x1 - x0 >= 4, y1 - y0 >= 4 else { return nil }
        var all: [Int] = []
        all.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 { for x in x0..<x1 { all.append(Int(grey[y * width + x])) } }
        all.sort()
        let span = all[Int(Double(all.count) * 0.95)] - all[Int(Double(all.count) * 0.05)]
        guard span >= 24 else { return nil }
        var widths: [Double] = []
        func run(_ n: Int, _ value: (Int) -> Int) {
            var i = 0
            while i < n - 1 {
                let d = value(i + 1) - value(i)
                if abs(d) <= 2 { i += 1; continue }
                let sign = d > 0 ? 1 : -1
                var j = i + 1
                // A rise carries on through a flat step or a wobble of two levels.
                while j < n - 1, sign * (value(j + 1) - value(j)) >= -2 { j += 1 }
                var s = i, e = i
                for k in i...j {
                    if sign * value(k) < sign * value(s) { s = k }
                    if sign * value(k) > sign * value(e) { e = k }
                }
                let a = Double(value(s)), b = Double(value(e))
                if e > s, abs(b - a) >= Double(span) * 0.5 {
                    func cross(_ level: Double) -> Double? {
                        for k in s..<e {
                            let p = Double(value(k)), q = Double(value(k + 1))
                            if (p - level) * (q - level) <= 0, p != q { return Double(k) + (level - p) / (q - p) }
                        }
                        return nil
                    }
                    if let low = cross(a + 0.1 * (b - a)), let high = cross(a + 0.9 * (b - a)) {
                        widths.append(abs(high - low))
                    }
                }
                i = max(j, i + 1)
            }
        }
        for y in y0..<y1 { run(x1 - x0) { Int(grey[y * width + x0 + $0]) } }
        for x in x0..<x1 { run(y1 - y0) { Int(grey[(y0 + $0) * width + x]) } }
        guard widths.count >= 8 else { return nil }
        widths.sort()
        return widths[widths.count / 2]
    }

    /// The widest a line's edges may be in a frame `frameHeight` tall, drawn
    /// flat at `flat`.
    public static func allowed(flat: Double, frameHeight: Int) -> Double {
        flat + margin * Double(frameHeight) / 1080
    }
}

extension VideoWatch {

    /// A line of words drawn softer than the same moment drawn flat.
    public struct SoftWords: Codable, Hashable, Sendable {
        public var text: String
        public var atMS: Int
        /// Its letters' edge width, in pixels of a frame `frameHeight` tall,
        /// as drawn and as drawn flat.
        public var edge: Double
        public var flat: Double
        public var frameHeight: Int
        public init(text: String, atMS: Int, edge: Double, flat: Double, frameHeight: Int) {
            self.text = text
            self.atMS = atMS
            self.edge = edge
            self.flat = flat
            self.frameHeight = frameHeight
        }
        public var allowed: Double { LetterSharpness.allowed(flat: flat, frameHeight: frameHeight) }
    }

    /// The lines of words softer than they are drawn flat, one per line (its
    /// softest reading), from readings of the same lines in `frame` and
    /// `flat`, each a grey picture `width` by `height`.
    public static func softWords(lines: [(text: String, box: CGRect)], frame: [UInt8], flat: [UInt8],
                                 width: Int, height: Int, atMS: Int) -> [SoftWords] {
        lines.compactMap { line in
            guard line.text.trimmingCharacters(in: .whitespaces).count >= 3 else { return nil }
            let pad = max(2, line.box.height * 0.2)
            let box = line.box.insetBy(dx: -pad, dy: -pad)
            guard let drawn = LetterSharpness.edgeWidth(grey: flat, width: width, height: height, box: box)
            else { return nil }
            // Blurred until no letter has an edge left to measure is the
            // softest of all, not nothing to say: read as an edge as wide as
            // the line is tall.
            let seen = LetterSharpness.edgeWidth(grey: frame, width: width, height: height, box: box)
                ?? Double(line.box.height)
            guard seen > LetterSharpness.allowed(flat: drawn, frameHeight: height) else { return nil }
            return SoftWords(text: line.text, atMS: atMS, edge: (seen * 100).rounded() / 100,
                             flat: (drawn * 100).rounded() / 100, frameHeight: height)
        }
    }
}

extension PhotonzDocument {

    /// Whether anything about the camera can soften what it draws: an open
    /// lens, the canvas's own depth of field, a smear, bloom or halation.
    public var cameraSoftens: Bool {
        guard let camera else { return false }
        if camera.lens?.aperture != nil || (camera.focus?.amount ?? 0) > 0 { return true }
        if camera.bloom > 0 || camera.halation > 0 { return true }
        // The shutter is open 180 degrees unless somebody shut it; it smears only a camera that moves.
        if camera.moves, (camera.shutterAngle ?? 180) > 0 { return true }
        let softening: Set<MotionProperty> = [.cameraAperture, .cameraFocus, .cameraBlur, .cameraBloom, .cameraHalation]
        return (camera.motions ?? []).contains { softening.contains($0.property) }
    }

    /// This document drawn flat: the camera with no lens blur, depth of
    /// field, bloom, halation or smear, and the words marked not to be read
    /// taken out, so what is left is every line meant to be read as crisp as
    /// it can be drawn. What watch_video judges a frame's words against.
    public func drawnFlatForReading() -> PhotonzDocument {
        var flat = self
        if var camera = flat.camera {
            let softening: Set<MotionProperty> = [.cameraAperture, .cameraFocus, .cameraBlur, .cameraBloom,
                                                  .cameraHalation, .cameraFocusDistance]
            camera.motions = camera.motions?.filter { !softening.contains($0.property) }
            if camera.motions?.isEmpty == true { camera.motions = nil }
            camera.lens?.aperture = nil
            camera.lens?.follow = nil
            camera.focus = nil
            camera.bloom = 0
            camera.halation = 0
            camera.shutterAngle = 0
            flat.camera = camera
        }
        for layer in flattenedLayers where layer.meantToBeRead == false {
            flat.updateLayer(id: layer.id) { $0.isVisible = false }
        }
        return flat
    }
}
