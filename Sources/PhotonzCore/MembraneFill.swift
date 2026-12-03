import CoreGraphics
import Foundation

/// Fills a space from what is around it, smoothly: every unknown pixel ends up
/// a blend of the known pixels nearest it, with no edge of its own.
///
/// This is what goes under a box lifted off a page that is not one flat colour,
/// a map or a photo behind a web app's panels, where `PatchDecision` refuses
/// because the ring neither agrees nor ramps. It invents no detail: a road that
/// ran under a price pill does not come back, the colours either side of it are
/// carried across. It is a guess, and only Rebuild as Pieces makes it
/// (`LayerSeparator.separate(busyGround:)`), because a reel moves the pieces off
/// the plate and a blank pill left behind on the map is worse than a soft patch.
///
/// Push-pull: the known pixels are averaged down a pyramid until every cell has
/// something in it, then pulled back up, each unknown pixel taking the coarser
/// level's reading; a few passes of relaxation then smooth out the blocks.
/// Linear in the size of the space, so a 2x panel costs what a pill does times
/// its area.
public enum MembraneFill {

    /// How many smoothing passes follow the pull. Enough to take the pyramid's
    /// blockiness off a pill or a panel; the pull has already put every pixel
    /// within a few levels of where relaxation would end.
    public static let relaxPasses = 30

    /// Fills the pixels of `rect` whose `unknown` entry is 1 (row-major, the
    /// size of `rect`) from the known pixels around them. `samples` is
    /// premultiplied RGBA, row-major, top-left origin. False, and nothing
    /// changed, when there is nothing known to fill from.
    @discardableResult
    public static func fill(_ samples: inout [UInt8], width w: Int, height h: Int,
                            within rect: CGRect, unknown: [UInt8]) -> Bool {
        let rx0 = Int(rect.minX), ry0 = Int(rect.minY)
        let rw = Int(rect.width), rh = Int(rect.height)
        guard w > 0, h > 0, rw > 0, rh > 0, unknown.count == rw * rh,
              samples.count == w * h * 4 else { return false }
        // A margin of known pixels round the space, so its edges are read from
        // the picture rather than from the pyramid.
        let margin = 2
        let cx0 = max(0, rx0 - margin), cy0 = max(0, ry0 - margin)
        let cx1 = min(w, rx0 + rw + margin), cy1 = min(h, ry0 + rh + margin)
        let cw = cx1 - cx0, ch = cy1 - cy0
        guard cw > 0, ch > 0 else { return false }

        func isUnknown(_ x: Int, _ y: Int) -> Bool {
            let lx = x - rx0, ly = y - ry0
            guard lx >= 0, ly >= 0, lx < rw, ly < rh else { return false }
            return unknown[ly * rw + lx] == 1
        }

        var color = [Float](repeating: 0, count: cw * ch * 4)
        var weight = [Float](repeating: 0, count: cw * ch)
        var holes: [Int] = []
        for y in 0..<ch {
            for x in 0..<cw {
                let local = y * cw + x
                if isUnknown(cx0 + x, cy0 + y) {
                    holes.append(local)
                    continue
                }
                let i = ((cy0 + y) * w + cx0 + x) * 4
                for c in 0..<4 { color[local * 4 + c] = Float(samples[i + c]) }
                weight[local] = 1
            }
        }
        guard !holes.isEmpty else { return true }
        guard holes.count < cw * ch else { return false }

        // Push: average what is known down to a single cell.
        struct Level { var w: Int; var h: Int; var color: [Float]; var weight: [Float] }
        var levels = [Level(w: cw, h: ch, color: color, weight: weight)]
        while let top = levels.last, top.w > 1 || top.h > 1 {
            let nw = (top.w + 1) / 2, nh = (top.h + 1) / 2
            var nc = [Float](repeating: 0, count: nw * nh * 4)
            var nwt = [Float](repeating: 0, count: nw * nh)
            for y in 0..<nh {
                for x in 0..<nw {
                    var sum: (Float, Float, Float, Float) = (0, 0, 0, 0)
                    var ws: Float = 0
                    for dy in 0...1 {
                        let sy = 2 * y + dy
                        guard sy < top.h else { continue }
                        for dx in 0...1 {
                            let sx = 2 * x + dx
                            guard sx < top.w else { continue }
                            let s = sy * top.w + sx
                            let wt = top.weight[s]
                            guard wt > 0 else { continue }
                            sum.0 += top.color[s * 4] * wt
                            sum.1 += top.color[s * 4 + 1] * wt
                            sum.2 += top.color[s * 4 + 2] * wt
                            sum.3 += top.color[s * 4 + 3] * wt
                            ws += wt
                        }
                    }
                    let d = y * nw + x
                    if ws > 0 {
                        nc[d * 4] = sum.0 / ws
                        nc[d * 4 + 1] = sum.1 / ws
                        nc[d * 4 + 2] = sum.2 / ws
                        nc[d * 4 + 3] = sum.3 / ws
                    }
                    nwt[d] = min(1, ws)
                }
            }
            levels.append(Level(w: nw, h: nh, color: nc, weight: nwt))
        }

        // Pull: each level's gaps take the coarser level's reading, sampled
        // between its cells so the blocks do not show as steps.
        for l in stride(from: levels.count - 2, through: 0, by: -1) {
            let coarse = levels[l + 1]
            var fine = levels[l]
            for y in 0..<fine.h {
                for x in 0..<fine.w {
                    let d = y * fine.w + x
                    let wt = fine.weight[d]
                    guard wt < 1 else { continue }
                    let fx = max(0, min(Float(coarse.w - 1), (Float(x) + 0.5) / 2 - 0.5))
                    let fy = max(0, min(Float(coarse.h - 1), (Float(y) + 0.5) / 2 - 0.5))
                    let x0 = Int(fx), y0 = Int(fy)
                    let x1 = min(coarse.w - 1, x0 + 1), y1 = min(coarse.h - 1, y0 + 1)
                    let tx = fx - Float(x0), ty = fy - Float(y0)
                    for c in 0..<4 {
                        let a = coarse.color[(y0 * coarse.w + x0) * 4 + c]
                        let b = coarse.color[(y0 * coarse.w + x1) * 4 + c]
                        let e = coarse.color[(y1 * coarse.w + x0) * 4 + c]
                        let f = coarse.color[(y1 * coarse.w + x1) * 4 + c]
                        let up = (a * (1 - tx) + b * tx) * (1 - ty) + (e * (1 - tx) + f * tx) * ty
                        fine.color[d * 4 + c] = fine.color[d * 4 + c] * wt + up * (1 - wt)
                    }
                    fine.weight[d] = 1
                }
            }
            levels[l] = fine
        }
        color = levels[0].color

        // Relax: every unknown pixel becomes the mean of its neighbours, a few
        // times over, which is what a membrane stretched across the space does.
        for _ in 0..<relaxPasses {
            for local in holes {
                let x = local % cw, y = local / cw
                var sum: (Float, Float, Float, Float) = (0, 0, 0, 0)
                var n: Float = 0
                // Four plain checks rather than a loop over a literal array:
                // this runs for every pixel of a panel thirty times over.
                func add(_ s: Int) {
                    sum.0 += color[s]; sum.1 += color[s + 1]
                    sum.2 += color[s + 2]; sum.3 += color[s + 3]
                    n += 1
                }
                if x > 0 { add((local - 1) * 4) }
                if x < cw - 1 { add((local + 1) * 4) }
                if y > 0 { add((local - cw) * 4) }
                if y < ch - 1 { add((local + cw) * 4) }
                guard n > 0 else { continue }
                color[local * 4] = sum.0 / n
                color[local * 4 + 1] = sum.1 / n
                color[local * 4 + 2] = sum.2 / n
                color[local * 4 + 3] = sum.3 / n
            }
        }

        for local in holes {
            let x = local % cw, y = local / cw
            let i = ((cy0 + y) * w + cx0 + x) * 4
            let alpha = UInt8(max(0, min(255, color[local * 4 + 3].rounded())))
            samples[i + 3] = alpha
            // Premultiplied: a colour channel never exceeds its alpha.
            for c in 0..<3 {
                samples[i + c] = min(alpha, UInt8(max(0, min(255, color[local * 4 + c].rounded()))))
            }
        }
        return true
    }
}
