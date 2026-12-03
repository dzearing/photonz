import CoreGraphics
import Foundation
import PhotonzCore

/// What a captured window's own structure (`ScreenStructure`) adds to taking
/// its picture apart: the lines of words it reported, found in the ink, and
/// the cards it reported, looked for where it said they were.
///
/// Everything here is checked against the pixels. A frame the window gave is
/// only a place to look: a card comes out only where the picture has one flat
/// colour inside an edge and another outside it, and a line only where there
/// is ink. Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
extension LayerSeparator {

    /// The ink inside one of the window's labels: the box round every ink
    /// pixel within its frame (a pixel's grace on each side, two above and
    /// below for accents and descenders). Nil when there is too little ink to
    /// be words.
    static func inkBox(in frame: CGRect, ink: InkMask, bounds: CGRect) -> CGRect? {
        let look = frame.insetBy(dx: -1, dy: -2).integral.intersection(bounds)
        guard !look.isNull, look.width >= 2, look.height >= 2 else { return nil }
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min, count = 0
        for y in Int(look.minY)..<Int(look.maxY) {
            for x in Int(look.minX)..<Int(look.maxX) where ink.isInk(x, y) {
                count += 1
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard count >= 6 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// A card found where the window said a group was.
    struct StructureCard {
        let rect: CGRect
        let body: Piece.Body
        let page: PatchFill
    }

    /// How close a pixel must be to a card's colour, or the page's, to be
    /// counted as it: a level and a half, so a card three levels off its page
    /// is still two different colours.
    static let cardTolerance = 1.5 / 255

    /// Looks for a card at `frame`, in `pixels` as they stand (every run and
    /// box already lifted and its space filled). Nil when the picture does not
    /// show one there: the colour well inside the frame and the colour well
    /// outside it must each be one colour, different from each other, and the
    /// edge between them must be found within a few pixels of the frame on
    /// every side.
    static func card(at frame: CGRect, in pixels: [UInt8], width w: Int, height h: Int) -> StructureCard? {
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let f = frame.integral
        guard f.minX >= 4, f.minY >= 4, f.maxX <= CGFloat(w - 4), f.maxY <= CGFloat(h - 4),
              f.width >= 24, f.height >= 24 else { return nil }
        // Corners are left out of every band: a rounded corner is neither.
        let corner = min(48, min(f.width, f.height) / 4)
        func band(_ rect: CGRect, from: Int, to: Int) -> [RGBA] {
            var out: [RGBA] = []
            let x0 = Int(rect.minX), x1 = Int(rect.maxX) - 1, y0 = Int(rect.minY), y1 = Int(rect.maxY) - 1
            let c = Int(corner)
            for d in from...to {
                for x in (x0 + c)...(x1 - c) {
                    for y in [y0 + d, y1 - d] where y >= 0 && y < h && x >= 0 && x < w {
                        out.append(color(pixels, w, x, y))
                    }
                }
                for y in (y0 + c)...(y1 - c) {
                    for x in [x0 + d, x1 - d] where y >= 0 && y < h && x >= 0 && x < w {
                        out.append(color(pixels, w, x, y))
                    }
                }
            }
            return out
        }
        // Well inside and well outside, where a frame a few pixels off the
        // drawn edge either way still reads card and page.
        guard let inside = dominant(band(f, from: 8, to: 11)),
              let outside = dominant(band(f, from: -11, to: -8)),
              apart(inside, outside) >= cardTolerance else { return nil }
        func isCard(_ x: Int, _ y: Int) -> Bool {
            let c = color(pixels, w, x, y)
            return apart(c, inside) < apart(c, outside)
        }
        // Each edge where the colour turns from page to card, read along the
        // middle of that side.
        func edge(_ along: ClosedRange<Int>, from start: Int, step: Int, horizontal: Bool) -> Int? {
            var found: [Int] = []
            for a in along {
                for k in 0...20 {
                    let p = start + k * step
                    let (x, y) = horizontal ? (p, a) : (a, p)
                    guard x >= 0, y >= 0, x < w, y < h else { break }
                    if isCard(x, y) { found.append(p); break }
                }
            }
            guard found.count * 2 >= along.count else { return nil }
            return found.sorted()[found.count / 2]
        }
        let rows = Int(f.minY + corner)...Int(f.maxY - corner - 1)
        let cols = Int(f.minX + corner)...Int(f.maxX - corner - 1)
        guard let left = edge(rows, from: Int(f.minX) - 10, step: 1, horizontal: true),
              let right = edge(rows, from: Int(f.maxX) + 9, step: -1, horizontal: true),
              let top = edge(cols, from: Int(f.minY) - 10, step: 1, horizontal: false),
              let bottom = edge(cols, from: Int(f.maxY) + 9, step: -1, horizontal: false),
              right > left + 20, bottom > top + 20 else { return nil }
        let rect = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        guard rect.intersection(bounds) == rect else { return nil }

        // Just outside the edge must be page, all the way round.
        let ring = band(rect, from: -3, to: -1)
        let pageShare = Double(ring.filter { apart($0, outside) <= cardTolerance * 2 }.count)
            / Double(max(ring.count, 1))
        guard pageShare >= 0.9 else { return nil }
        let page: PatchFill = .solid(outside)

        // How round the corners are: along each corner's diagonal to the first
        // card pixel. A circle of radius r meets its diagonal r(1 - 1/sqrt 2)
        // in from the corner.
        let short = min(rect.width, rect.height)
        let corners = [(Int(rect.minX), Int(rect.minY), 1, 1), (Int(rect.maxX) - 1, Int(rect.minY), -1, 1),
                       (Int(rect.minX), Int(rect.maxY) - 1, 1, -1), (Int(rect.maxX) - 1, Int(rect.maxY) - 1, -1, -1)]
        let diagonal: [Int] = corners.compactMap { x0, y0, dx, dy in
            for k in 0..<Int(short / 2) where isCard(x0 + k * dx, y0 + k * dy) { return k }
            return nil
        }.sorted()
        guard diagonal.count == 4 else { return nil }
        let radius = min(CGFloat(diagonal[1] + diagonal[2]) / 2 / (1 - 1 / CGFloat(2).squareRoot()), short / 2)

        // A card with nothing left on it is a real rounded rectangle; one with
        // pictures still on it comes out as pixels, inside its own corners.
        let x0 = Int(rect.minX), y0 = Int(rect.minY), bw = Int(rect.width), bh = Int(rect.height)
        func coverage(_ x: Int, _ y: Int) -> Double {
            let px = Double(x) + 0.5, py = Double(y) + 0.5
            let r = Double(radius)
            let cx = min(max(px, Double(x0) + r), Double(x0 + bw) - r)
            let cy = min(max(py, Double(y0) + r), Double(y0 + bh) - r)
            let distance = ((px - cx) * (px - cx) + (py - cy) * (py - cy)).squareRoot()
            return min(max(r - distance + 0.5, 0), 1)
        }
        var flat = 0, inner = 0
        for y in (y0 + 2)..<(y0 + bh - 2) {
            for x in (x0 + 2)..<(x0 + bw - 2) where coverage(x, y) >= 1 {
                inner += 1
                if apart(color(pixels, w, x, y), inside) <= cardTolerance * 2 { flat += 1 }
            }
        }
        guard inner > 0 else { return nil }
        if Double(flat) >= 0.995 * Double(inner) {
            return StructureCard(rect: rect, body: .shape(BoxSweep.Shape(fill: inside, radii: CornerRadii(radius))),
                                 page: page)
        }
        var out = [UInt8](repeating: 0, count: bw * bh * 4)
        for y in 0..<bh {
            for x in 0..<bw {
                let alpha = coverage(x0 + x, y0 + y)
                guard alpha > 0 else { continue }
                let i = ((y0 + y) * w + x0 + x) * 4, o = (y * bw + x) * 4
                for c in 0..<4 { out[o + c] = UInt8((Double(pixels[i + c]) * alpha).rounded()) }
            }
        }
        guard let image = makeImage(out, width: bw, height: bh) else { return nil }
        return StructureCard(rect: rect, body: .picture(image), page: page)
    }

    /// The colour most of these samples are, to the level, when most of them
    /// (three in five) are one colour. Nil when there is no such colour.
    static func dominant(_ samples: [RGBA]) -> RGBA? {
        guard samples.count >= 24 else { return nil }
        var counts: [Int: Int] = [:]
        func key(_ c: RGBA) -> Int {
            Int((c.r * 255).rounded()) << 16 | Int((c.g * 255).rounded()) << 8 | Int((c.b * 255).rounded())
        }
        for sample in samples where sample.a > 0.99 { counts[key(sample), default: 0] += 1 }
        guard let (top, _) = counts.max(by: { $0.value < $1.value }) else { return nil }
        let target = RGBA(r: Double(top >> 16 & 255) / 255, g: Double(top >> 8 & 255) / 255,
                          b: Double(top & 255) / 255)
        let near = samples.filter { apart($0, target) <= cardTolerance }
        guard Double(near.count) >= 0.6 * Double(samples.count) else { return nil }
        let n = Double(near.count)
        return RGBA(r: near.map(\.r).reduce(0, +) / n, g: near.map(\.g).reduce(0, +) / n,
                    b: near.map(\.b).reduce(0, +) / n)
    }
}
