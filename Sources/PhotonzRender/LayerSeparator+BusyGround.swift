import CoreGraphics
import Foundation
import PhotonzCore

/// Rebuild on a page that is a map or a photo: the pills and panels sitting on
/// it come out too, not only their words.
///
/// The page sweep (`BoxSweep`) finds a thing by the flat page it sits on, and a
/// map has none, so on the Airbnb map (2026-12-03) Rebuild lifted four price
/// words and left their white pills on the plate, and on the Squoosh compare
/// view it lifted nineteen words and not one panel. `BusyGroundBoxes` finds the
/// flat patches shaped like things; this cuts each one out with its antialiased
/// rim and fills the plate under it, and a margin round it where its shadow
/// fell, with the page carried smoothly across (`MembraneFill`).
///
/// That fill is a guess, which plain Separate never makes ("ignore what you
/// cannot read", `docs/design/separate-into-layers.md`). Rebuild makes it
/// because a reel moves the pieces: a blank pill left behind on the map is the
/// piece's copy on the plate, and that reads worse than a soft patch of map.
extension LayerSeparator {

    /// Lifts the boxes on a busy page out of `pixels`, filling behind them.
    /// Returns the pieces, bottom-most first, and the rects it painted.
    static func liftBusyGroundBoxes(from pixels: inout [UInt8], width w: Int, height h: Int,
                                    gap: Double, minElement: Double,
                                    avoiding taken: [CGRect], keepingWhole runs: [CGRect],
                                    room: Int) -> (pieces: [Piece], painted: [CGRect], crowded: Int) {
        guard room > 0 else { return ([], [], 0) }
        let found = BusyGroundBoxes.find(in: PixelField(width: w, height: h, samples: pixels),
                                         minElement: minElement, avoiding: taken, keepingWhole: runs)
        guard !found.isEmpty else { return ([], [], 0) }
        let choice = SeparateBudget.choose(found.map(\.rect), limit: room)
        let chosen = choice.kept.sorted().map { found[$0] }
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)

        // How far round a box the plate is filled as well: its antialiased rim
        // and the soft shadow a pill or a panel usually sits on. Half the gap a
        // person reads as space, so on a 2x capture twice what it is at 1x.
        let margin = max(2, Int((gap / 2).rounded()))

        // Every box's zone first, all in one mask, so no fill ever reads a
        // neighbouring box as the page it should carry across.
        var zone = [UInt8](repeating: 0, count: w * h)
        var outers: [CGRect] = []
        for box in chosen {
            let outer = box.rect.insetBy(dx: CGFloat(-margin - 1), dy: CGFloat(-margin - 1))
                .integral.intersection(bounds)
            outers.append(outer)
            let ox = Int(outer.minX), oy = Int(outer.minY), ow = Int(outer.width), oh = Int(outer.height)
            // Grow the box's own pixels by `margin`, a row pass then a column
            // pass of running counts.
            var core = [Int32](repeating: 0, count: ow * oh)
            for ly in 0..<oh {
                for lx in 0..<ow where box.contains(ox + lx, oy + ly) { core[ly * ow + lx] = 1 }
            }
            var across = [UInt8](repeating: 0, count: ow * oh)
            for ly in 0..<oh {
                var prefix = [Int32](repeating: 0, count: ow + 1)
                for lx in 0..<ow { prefix[lx + 1] = prefix[lx] + core[ly * ow + lx] }
                for lx in 0..<ow {
                    let a = max(0, lx - margin), b = min(ow, lx + margin + 1)
                    if prefix[b] - prefix[a] > 0 { across[ly * ow + lx] = 1 }
                }
            }
            for lx in 0..<ow {
                var prefix = [Int32](repeating: 0, count: oh + 1)
                for ly in 0..<oh { prefix[ly + 1] = prefix[ly] + Int32(across[ly * ow + lx]) }
                for ly in 0..<oh {
                    let a = max(0, ly - margin), b = min(oh, ly + margin + 1)
                    if prefix[b] - prefix[a] > 0 { zone[(oy + ly) * w + ox + lx] = 1 }
                }
            }
        }

        // Fill every zone from the page around it.
        let original = pixels
        for outer in outers {
            let ox = Int(outer.minX), oy = Int(outer.minY), ow = Int(outer.width), oh = Int(outer.height)
            var unknown = [UInt8](repeating: 0, count: ow * oh)
            for ly in 0..<oh {
                for lx in 0..<ow { unknown[ly * ow + lx] = zone[(oy + ly) * w + ox + lx] }
            }
            MembraneFill.fill(&pixels, width: w, height: h, within: outer, unknown: unknown)
        }

        // Then cut each box out of the ORIGINAL pixels: its own pixels whole,
        // and the one-pixel rim round it as much of the box's paint as the
        // pixel holds over the page that is now behind it.
        var pieces: [Piece] = []
        for box in chosen {
            let rect = box.rect.insetBy(dx: -1, dy: -1).integral.intersection(bounds)
            let rx = Int(rect.minX), ry = Int(rect.minY), rw = Int(rect.width), rh = Int(rect.height)
            var out = [UInt8](repeating: 0, count: rw * rh * 4)
            for ly in 0..<rh {
                for lx in 0..<rw {
                    let x = rx + lx, y = ry + ly
                    let index = ly * rw + lx
                    if box.contains(x, y) {
                        let s = (y * w + x) * 4
                        for c in 0..<4 { out[index * 4 + c] = original[s + c] }
                        continue
                    }
                    let inner = [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                        .first { box.contains($0.0, $0.1) }
                    guard let (cx, cy) = inner else { continue }
                    let paint = color(original, w, cx, cy)
                    let seen = color(original, w, x, y)
                    let under = color(pixels, w, x, y)
                    let along = (paint.r - under.r) * (paint.r - under.r)
                        + (paint.g - under.g) * (paint.g - under.g)
                        + (paint.b - under.b) * (paint.b - under.b)
                    guard along > 1e-4 else { continue }
                    let reach = ((seen.r - under.r) * (paint.r - under.r)
                        + (seen.g - under.g) * (paint.g - under.g)
                        + (seen.b - under.b) * (paint.b - under.b)) / along
                    let alpha = min(max(reach, 0), 1)
                    guard alpha > 0.004 else { continue }
                    let o = index * 4
                    out[o] = UInt8((paint.r * alpha * 255).rounded())
                    out[o + 1] = UInt8((paint.g * alpha * 255).rounded())
                    out[o + 2] = UInt8((paint.b * alpha * 255).rounded())
                    out[o + 3] = UInt8((alpha * 255).rounded())
                }
            }
            guard let image = makeImage(out, width: rw, height: rh) else { continue }
            pieces.append(Piece(rect: rect, kind: .box, body: .picture(image)))
        }
        return (pieces, outers, choice.crowdedOut)
    }
}
