import CoreGraphics
import Foundation

// MARK: - A guide's card beside clay (UX-PATTERNS D14)
//
// In the modelling view a card is about a tool on the bar and the person's eye
// is on the clay, so the clay is what it keeps off: its outline as it is drawn,
// not the box round it, whose empty corners are where a card fits. Over its tool
// when there is room to spare, else in a corner, narrower in a small window.

/// What a view shows of the clay, a band at a time: how far left and right it
/// reaches in each, in the view's points.
public struct ClayOutline: Hashable, Sendable {
    public static let band = 8.0
    private var low: [Float]
    private var high: [Float]
    private let size: CGSize
    private var marks: [CGRect] = []

    public init(in size: CGSize) {
        self.size = size
        let n = max(Int((Double(size.height) / Self.band).rounded(.up)), 1)
        (low, high) = (Array(repeating: .infinity, count: n), Array(repeating: -.infinity, count: n))
    }

    /// Takes in all of `mesh` as `camera` sees it.
    public mutating func add(_ mesh: SculptMesh, from camera: ModelerCamera) {
        let points = mesh.positions.map { p -> SIMD2<Float> in
            guard let at = camera.project(Vec3(Double(p.x), Double(p.y), Double(p.z)), in: size) else { return SIMD2(.nan, .nan) }
            return SIMD2(Float(at.x), Float(at.y))
        }
        let step = Float(Self.band), last = Float(low.count - 1)
        for t in mesh.triangles {
            guard Int(max(t.x, t.y, t.z)) < points.count else { continue }
            let a = points[Int(t.x)], b = points[Int(t.y)], c = points[Int(t.z)]
            let from = min(a.x, b.x, c.x), to = max(a.x, b.x, c.x), top = min(a.y, b.y, c.y), foot = max(a.y, b.y, c.y)
            // Behind the eye, or past the view's edges.
            guard from.isFinite, to.isFinite, top.isFinite, foot.isFinite, foot >= 0, top <= Float(size.height) else { continue }
            for i in Int(max(top / step, 0))...Int(max(min(foot / step, last), 0)) {
                low[i] = min(low[i], from)
                high[i] = max(high[i], to)
            }
        }
    }

    /// Takes in something round on the clay: a handle `points` to its edge.
    public mutating func add(_ at: Vec3, points: Double, from camera: ModelerCamera) {
        guard let p = camera.project(at, in: size) else { return }
        marks.append(CGRect(x: p.x - points, y: p.y - points, width: points * 2, height: points * 2))
    }

    /// Takes in a brush's ring, `radius` metres.
    public mutating func add(ring at: Vec3, radius: Double, from camera: ModelerCamera) {
        add(at, points: radius / max(camera.metresPerPoint(at: at, height: Double(size.height)), 1e-9), from: camera)
    }

    /// Its bands, only what the view shows.
    public var rects: [CGRect] {
        let view = CGRect(origin: .zero, size: size)
        return low.indices.compactMap { i in
            guard low[i] <= high[i] else { return nil }
            let shown = CGRect(x: Double(low[i]), y: Double(i) * Self.band, width: Double(high[i] - low[i]), height: Self.band).intersection(view)
            return shown.isNull || shown.isEmpty ? nil : shown
        } + marks
    }
}

public enum TutorialClayCard {
    /// The card's widths, the first wherever it fits.
    public static let widths: [CGFloat] = [320, 240]
    /// How far off the clay it is put, and how near the clay may then come
    /// before it steps aside: a drag has room to grow into.
    public static let air: CGFloat = 24
    public static let near: CGFloat = 8
    /// Over its own tool only with this much: that is where jaws and necks go.
    static let airOverTool: CGFloat = 48
    /// More than this is no better.
    private static let plenty: CGFloat = 64
    /// Between it and the bar in a corner, where the bar says nothing.
    private static let foot: CGFloat = 16

    public struct Spot: Hashable, Sendable {
        public var placement: TutorialCalloutPlacement
        /// Which of the sizes offered.
        public var size: Int
        /// False when the clay left it nowhere and it covers the least it can.
        public var isClear: Bool
    }

    /// How far `card` is from the clay; 0 on it.
    public static func distance(_ card: CGRect, to clay: [CGRect]) -> CGFloat {
        clay.reduce(.infinity) { least, r in
            let dx = max(r.minX - card.maxX, card.minX - r.maxX, 0), dy = max(r.minY - card.maxY, card.minY - r.maxY, 0)
            return min(least, hypot(dx, dy))
        }
    }

    /// Where the card goes in `view`, the 3D picture under its header, all in
    /// one space from the top left. `sizes` are the card's at each width;
    /// `taken` is what stands in the view (the bar, its words, the cube, an
    /// open popover); `was` is where it stands now, kept while it is clear so
    /// it does not hop from step to step. There is always an answer: a step
    /// with no card has nothing to say what to do.
    public static func place(by anchor: CGRect, side: TutorialSide, sizes: [CGSize], view: CGRect, bar: CGRect?,
                             clay: [CGRect], taken: [CGRect], was: CGRect? = nil) -> Spot {
        let room = view.insetBy(dx: TutorialCalloutLayout.edge, dy: TutorialCalloutLayout.edge)
        let isBar = side == .above
        // A step about the whole view has its card in it.
        let isSurface = anchor.width >= view.width * 0.9 && anchor.height >= view.height * 0.9
        let control = isSurface ? CGRect.null : anchor
        var least: (spot: Spot, covered: CGFloat)?

        func spot(_ rect: CGRect, _ i: Int, beside: TutorialSide? = nil) -> Spot {
            // A beak only where it really points at the tool.
            var beak: CGFloat?
            let inset = TutorialCalloutLayout.beakInset
            if beside == .above, (rect.minX + inset...rect.maxX - inset).contains(anchor.midX) { beak = anchor.midX - rect.minX }
            if beside == .leading, (rect.minY + inset...rect.maxY - inset).contains(anchor.midY) { beak = anchor.midY - rect.minY }
            return Spot(placement: .init(frame: rect, side: beside ?? .above, beakOffset: beak), size: i, isClear: true)
        }

        for (i, size) in sizes.enumerated() where size.width <= room.width && size.height <= room.height {
            func isFree(_ r: CGRect) -> Bool { room.insetBy(dx: -0.5, dy: -0.5).contains(r) && !taken.contains { $0.intersects(r) } }
            func held(_ x: CGFloat, _ y: CGFloat) -> CGRect {
                CGRect(x: min(max(x, room.minX), room.maxX - size.width), y: min(max(y, room.minY), room.maxY - size.height),
                       width: size.width, height: size.height)
            }
            // By the control itself, its beak on it.
            let gap = isBar ? TutorialCalloutLayout.gap + 32 : TutorialCalloutLayout.gap
            let home = isBar ? held(anchor.midX - size.width / 2, anchor.minY - gap - size.height)
                : held(anchor.minX - gap - size.width, anchor.midY - size.height / 2)
            if !isSurface, isFree(home), !home.intersects(control), distance(home, to: clay) >= (isBar ? airOverTool : air) {
                return spot(home, i, beside: isBar ? .above : .leading)
            }
            if let was, was.size == size, isFree(was), distance(was, to: clay) >= air { return spot(was, i) }
            let low = min(bar.map { $0.minY - foot } ?? room.maxY, room.maxY) - size.height
            let corners = [held(room.minX, low), held(room.maxX - size.width, low), held(room.minX, room.minY), held(room.maxX - size.width, room.minY)]
            let free = corners.filter { isFree($0) && !$0.intersects(control) }
            var best: (rect: CGRect, far: CGFloat)?
            for r in free {
                let far = min(distance(r, to: clay), plenty)
                if far > (best?.far ?? -1) { best = (r, far) }
            }
            if let best, best.far >= air { return spot(best.rect, i) }
            for r in free {
                let covered = clay.reduce(CGFloat.zero) { sum, c in
                    let over = c.intersection(r)
                    return over.isNull ? sum : sum + over.width * over.height
                }
                if covered < (least?.covered ?? .infinity) {
                    var s = spot(r, i)
                    s.isClear = covered == 0
                    least = (s, covered)
                }
            }
        }
        if let least { return least.spot }
        // Nowhere free of the bar and the rest: over them, off the clay if it can be.
        let size = sizes.last ?? .zero
        let left = CGRect(origin: CGPoint(x: room.minX, y: room.minY), size: size)
        let right = left.offsetBy(dx: max(room.width - size.width, 0), dy: 0)
        var last = spot(distance(right, to: clay) > distance(left, to: clay) ? right : left, max(sizes.count - 1, 0))
        last.isClear = false
        return last
    }
}
