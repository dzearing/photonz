import CoreGraphics
import Foundation

/// The boxes on a page that is not one flat colour: the price pills on a map,
/// the panels of a web app laid over a photograph.
///
/// `BoxSweep` finds a thing by what it sits ON: one flat page, and whatever
/// interrupts it. A map or a photo has no such page, so on those it found
/// nothing at all, and Rebuild lifted the words off every pill and panel and
/// left the pills and panels behind on the plate (the Airbnb map, the Squoosh
/// compare view, 2026-12-03). This pass asks the opposite question: which flat
/// patches of colour are SHAPED like a thing, whatever is around them.
///
/// A patch is a thing when it is
/// - one paint: nearly every pixel within `flatSpread` of its mean colour,
/// - shaped like a box: it and what sits inside it fill `minFill` of its
///   bounding box, so a pill or a card passes and a lake or a field does not,
/// - mostly its own paint: `minOwnShare` of that is the patch itself, so a
///   frame round a photograph is not a card full of photograph,
/// - whole: the capture's edge cuts it on one side at most, and then only a
///   near rectangle (`minDockedFill`), which is what a panel docked to a window's edge is.
///
/// Rows stacked edge to edge into one block (a panel's header, its rows, its
/// footer) come out as ONE box, the panel, with the seams between them: a
/// panel lifts whole and its rows ride on it.
///
/// Only Rebuild as Pieces asks this (`LayerSeparator.separate(busyGround:)`):
/// what goes under a box lifted off a busy page is a guess (`MembraneFill`),
/// and plain Separate keeps its rule of leaving alone what it cannot read.
public enum BusyGroundBoxes {

    /// One box: where it is, and which of the pixels in that rectangle are its.
    public struct Box: Equatable, Sendable {
        /// Its bounds, in image pixels, top-left origin.
        public let rect: CGRect
        /// 1 for the box's own pixels (its paint, what sits on it and the seams
        /// of a panel), row-major, the size of `rect`.
        public let mask: [UInt8]

        public init(rect: CGRect, mask: [UInt8]) {
            self.rect = rect
            self.mask = mask
        }

        /// Whether the pixel, in image coordinates, is the box's.
        public func contains(_ x: Int, _ y: Int) -> Bool {
            let lx = x - Int(rect.minX), ly = y - Int(rect.minY)
            let rw = Int(rect.width)
            guard lx >= 0, ly >= 0, lx < rw, ly < Int(rect.height) else { return false }
            return mask[ly * rw + lx] == 1
        }
    }

    /// How far, per channel out of 255, a pixel of one patch may sit from the
    /// patch's mean colour and still be its paint. A flat panel saved as a JPEG
    /// drifts a few levels; a photo's sky or a map's shaded hill drifts tens.
    public static let flatSpread = 6

    /// How much of its bounds a patch the capture's edge cuts must fill: a
    /// panel docked to the window's edge is a rectangle, give or take a round
    /// button laid over one corner (Squoosh's Compress panel, 0.93).
    public static let minDockedFill = 0.9

    /// How much of a patch must be within `flatSpread` of its mean for it to
    /// be one paint. Three quarters, because a small dark pill chains into its
    /// own darker outline all the way round (Squoosh's size readout, 0.80).
    public static let minPaintShare = 0.75

    /// How much of its bounding box a patch and what sits inside it must fill.
    /// A pill is 0.79 of its box once its antialiased rim is taken off; a lake
    /// is half that.
    public static let minFill = 0.75

    /// How much of the space a patch encloses must be the patch's own paint.
    public static let minOwnShare = 0.5

    /// How much of a run of words a box must hold to carry it: the rest is the
    /// margin round its letters, hanging over the box's soft edge.
    public static let minRunShare = 0.75

    /// How much of the picture one box may cover. Past this it is the page.
    public static let maxAreaFraction = 0.5

    /// The boxes on `field`. `minElement` is the smallest side worth offering,
    /// in image pixels. `avoiding` are rects already lifted, which nothing here
    /// may touch; `keepingWhole` are runs of words, which a box may carry but
    /// never cut through.
    public static func find(in field: PixelField, minElement: Double,
                            avoiding taken: [CGRect] = [],
                            keepingWhole runs: [CGRect] = []) -> [Box] {
        guard !field.isEmpty else { return [] }
        let w = field.width, h = field.height
        let px = field.samples
        let minSide = max(2, Int(minElement.rounded()))
        let regions = BoxSweep.labelRegions(px, w, h)

        // How big every patch is, then the bounds and the colour spread of the
        // ones big enough to matter. A region's id is one of its own pixel
        // indices, so the first count is a plain array.
        var area = [Int32](repeating: 0, count: w * h)
        for r in regions { area[Int(r)] += 1 }
        let minArea = Int32(minSide * minSide)
        struct Patch {
            var root: Int32
            var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
            var sum: (Int, Int, Int) = (0, 0, 0)
            var area = 0
        }
        var dense: [Int32: Int] = [:]
        var patches: [Patch] = []
        // Neighbouring pixels are nearly always one patch, so the last one is
        // remembered rather than looked up again.
        var lastRoot: Int32 = -1, lastSlot = 0
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let root = regions[i]
                guard area[Int(root)] >= minArea else { continue }
                let slot: Int
                if root == lastRoot {
                    slot = lastSlot
                } else if let known = dense[root] {
                    slot = known
                } else {
                    slot = patches.count
                    dense[root] = slot
                    patches.append(Patch(root: root))
                }
                lastRoot = root
                lastSlot = slot
                let s = i * 4
                patches[slot].x0 = min(patches[slot].x0, x)
                patches[slot].x1 = max(patches[slot].x1, x)
                patches[slot].y0 = min(patches[slot].y0, y)
                patches[slot].y1 = max(patches[slot].y1, y)
                patches[slot].sum.0 += Int(px[s])
                patches[slot].sum.1 += Int(px[s + 1])
                patches[slot].sum.2 += Int(px[s + 2])
                patches[slot].area += 1
            }
        }

        struct Candidate { var rect: CGRect; var mask: [UInt8]; var inside: Int }
        var candidates: [Candidate] = []
        let maxArea = maxAreaFraction * Double(w * h)
        var flat: [Patch] = []
        for patch in patches {
            let bw = patch.x1 - patch.x0 + 1, bh = patch.y1 - patch.y0 + 1
            guard bw >= minSide, bh >= minSide, Double(bw * bh) <= maxArea else { continue }
            // One paint: nearly all of it close to its own mean. Not every
            // pixel, because a patch's colour chains a little way out into its
            // own antialiased edge, where white is already blending into the
            // map (the price pills read 246 to 255 that way).
            let mean = (patch.sum.0 / patch.area, patch.sum.1 / patch.area, patch.sum.2 / patch.area)
            var onPaint = 0
            for y in patch.y0...patch.y1 {
                for x in patch.x0...patch.x1 where regions[y * w + x] == patch.root {
                    let s = (y * w + x) * 4
                    if abs(Int(px[s]) - mean.0) <= flatSpread, abs(Int(px[s + 1]) - mean.1) <= flatSpread,
                       abs(Int(px[s + 2]) - mean.2) <= flatSpread { onPaint += 1 }
                }
            }
            guard Double(onPaint) >= minPaintShare * Double(patch.area) else { continue }
            flat.append(patch)
        }
        // A flat patch sitting INSIDE another counts as that one's own when
        // asking whether it is mostly paint: a panel whose body is mostly a
        // dropdown is still a panel (Squoosh's Compress panel, 0.41 its own
        // colour), where a frame round a photograph is not a card.
        let flatRoots = Set(flat.map(\.root))
        for patch in flat {
            let bw = patch.x1 - patch.x0 + 1, bh = patch.y1 - patch.y0 + 1
            let sides = (patch.x0 == 0 ? 1 : 0) + (patch.y0 == 0 ? 1 : 0)
                + (patch.x1 == w - 1 ? 1 : 0) + (patch.y1 == h - 1 ? 1 : 0)
            guard sides <= 1 else { continue }

            // What the patch encloses: everything in its bounds that cannot
            // reach the edge of those bounds without crossing the patch.
            var mask = [UInt8](repeating: 1, count: bw * bh)
            var stack: [Int] = []
            func seed(_ lx: Int, _ ly: Int) {
                let l = ly * bw + lx
                guard mask[l] == 1, regions[(patch.y0 + ly) * w + patch.x0 + lx] != patch.root else { return }
                mask[l] = 0
                stack.append(l)
            }
            for lx in 0..<bw { seed(lx, 0); seed(lx, bh - 1) }
            for ly in 0..<bh { seed(0, ly); seed(bw - 1, ly) }
            while let l = stack.popLast() {
                let lx = l % bw, ly = l / bw
                if lx > 0 { seed(lx - 1, ly) }
                if lx < bw - 1 { seed(lx + 1, ly) }
                if ly > 0 { seed(lx, ly - 1) }
                if ly < bh - 1 { seed(lx, ly + 1) }
            }
            let inside = mask.reduce(0) { $0 + Int($1) }
            let fill = Double(inside) / Double(bw * bh)
            guard fill >= (sides == 1 ? minDockedFill : minFill) else { continue }
            var own = 0
            for ly in 0..<bh {
                for lx in 0..<bw where mask[ly * bw + lx] == 1
                    && flatRoots.contains(regions[(patch.y0 + ly) * w + patch.x0 + lx]) { own += 1 }
            }
            guard Double(own) >= minOwnShare * Double(inside) else { continue }
            candidates.append(Candidate(rect: CGRect(x: patch.x0, y: patch.y0, width: bw, height: bh),
                                        mask: mask, inside: inside))
        }

        // Biggest first; a patch inside another (the dropdown on a panel, the
        // knob in a switch) rides with it rather than coming out on its own.
        candidates.sort { $0.inside > $1.inside }
        // A run is CUT when the box takes some of it and leaves a real share of
        // it out. A run's rect is its letters plus a margin stepped out round
        // them, and on a pill that margin reaches over the pill's soft edge:
        // that is not a word cut in two.
        let graze = CGFloat(max(2, minSide / 5))
        func cuts(_ rect: CGRect) -> Bool {
            runs.contains { run in
                let shared = run.intersection(rect)
                guard !shared.isNull, shared.width > 0, shared.height > 0 else { return false }
                // Grazing: the box's edge dips into the run's margin by a
                // pixel or two (an icon above a price pill, read as a line).
                // No letter is cut by that.
                if min(shared.width, shared.height) <= graze { return false }
                return Double(shared.width * shared.height) < minRunShare * Double(run.width * run.height)
            }
        }
        // Two paints that interlock into one shape (a pill whose left half is
        // an arrow pointing into its right half) are one thing when together
        // they fill their joint bounds.
        func merged(_ a: Candidate, _ b: Candidate) -> Candidate? {
            let union = a.rect.union(b.rect)
            let ux = Int(union.minX), uy = Int(union.minY), uw = Int(union.width), uh = Int(union.height)
            var mask = [UInt8](repeating: 0, count: uw * uh)
            for part in [a, b] {
                let rx = Int(part.rect.minX), ry = Int(part.rect.minY), rw = Int(part.rect.width)
                for ly in 0..<Int(part.rect.height) {
                    for lx in 0..<rw where part.mask[ly * rw + lx] == 1 {
                        mask[(ry - uy + ly) * uw + rx - ux + lx] = 1
                    }
                }
            }
            let inside = mask.reduce(0) { $0 + Int($1) }
            guard Double(inside) >= minFill * Double(uw * uh) else { return nil }
            return Candidate(rect: union, mask: mask, inside: inside)
        }
        var kept: [Candidate] = []
        for candidate in candidates {
            let rect = candidate.rect
            guard !taken.contains(where: { $0.intersects(rect) }) else { continue }
            let touching = kept.indices.filter { kept[$0].rect.intersects(rect) }
            if let k = touching.first {
                // Inside another one (the dropdown on a panel): it rides with
                // it. Interlocking with exactly one: they may be one thing.
                guard touching.count == 1, !kept[k].rect.contains(rect),
                      let both = merged(kept[k], candidate),
                      !taken.contains(where: { $0.intersects(both.rect) }),
                      !kept.indices.contains(where: { $0 != k && kept[$0].rect.intersects(both.rect) }),
                      !cuts(both.rect)
                else { continue }
                kept[k] = both
                continue
            }
            guard !cuts(rect) else { continue }
            kept.append(candidate)
        }

        // Rows stacked edge to edge become one panel.
        let seam = max(2, minSide / 5)
        let slack = CGFloat(max(2, minSide / 5))
        var parent = Array(kept.indices)
        func find(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        var gaps: [(Int, Int, CGRect)] = []
        for i in kept.indices {
            for j in kept.indices where j > i {
                let a = kept[i].rect, b = kept[j].rect
                var gap: CGRect?
                if abs(a.minX - b.minX) <= slack, abs(a.maxX - b.maxX) <= slack {
                    let (top, bottom) = a.minY < b.minY ? (a, b) : (b, a)
                    let space = bottom.minY - top.maxY
                    if space >= 0, space <= CGFloat(seam) {
                        gap = CGRect(x: max(a.minX, b.minX), y: top.maxY,
                                     width: min(a.maxX, b.maxX) - max(a.minX, b.minX), height: space)
                    }
                } else if abs(a.minY - b.minY) <= slack, abs(a.maxY - b.maxY) <= slack {
                    let (left, right) = a.minX < b.minX ? (a, b) : (b, a)
                    let space = right.minX - left.maxX
                    if space >= 0, space <= CGFloat(seam) {
                        gap = CGRect(x: left.maxX, y: max(a.minY, b.minY),
                                     width: space, height: min(a.maxY, b.maxY) - max(a.minY, b.minY))
                    }
                }
                guard let gap else { continue }
                gaps.append((i, j, gap))
                parent[find(i)] = find(j)
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in kept.indices { groups[find(i), default: []].append(i) }

        var boxes: [Box] = []
        for members in groups.values {
            if members.count == 1 {
                let only = kept[members[0]]
                boxes.append(Box(rect: only.rect, mask: only.mask))
                continue
            }
            let union = members.map { kept[$0].rect }.reduce(CGRect.null) { $0.union($1) }
            let ux = Int(union.minX), uy = Int(union.minY)
            let uw = Int(union.width), uh = Int(union.height)
            var mask = [UInt8](repeating: 0, count: uw * uh)
            func mark(_ rect: CGRect, _ source: [UInt8]?) {
                let rx = Int(rect.minX), ry = Int(rect.minY), rw = Int(rect.width), rh = Int(rect.height)
                for ly in 0..<rh {
                    for lx in 0..<rw where source == nil || source?[ly * rw + lx] == 1 {
                        mask[(ry - uy + ly) * uw + rx - ux + lx] = 1
                    }
                }
            }
            for m in members { mark(kept[m].rect, kept[m].mask) }
            let set = Set(members)
            for (i, j, gap) in gaps where set.contains(i) && set.contains(j) && !gap.isEmpty {
                mark(gap, nil)
            }
            let covered = mask.reduce(0) { $0 + Int($1) }
            if Double(covered) >= minFill * Double(uw * uh),
               !cuts(union) {
                boxes.append(Box(rect: union, mask: mask))
            } else {
                // Not a panel after all (an L of rows): each stays its own box.
                for m in members { boxes.append(Box(rect: kept[m].rect, mask: kept[m].mask)) }
            }
        }
        return boxes.sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
    }
}
