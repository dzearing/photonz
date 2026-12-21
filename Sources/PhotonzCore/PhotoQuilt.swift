import Foundation

// MARK: - A photo laid as whole pieces, joined where it hides the join
//
// Task `materials-go-on-any-part-of-a-model-and-lie-on-i`. A photo of a
// surface covers more of a model than it shows, so it has to be laid again
// and again. Blending copies over each other smears every joint, vein and
// crystal they do not share. Here the plane is cut into cells, and each cell
// is covered by whole pieces of the photo, one pixel of it to one pixel laid;
// where two pieces meet, the line between them wanders along wherever they
// happen to agree (the cheapest path through the difference between them), so
// it follows a joint, a vein or a dark crystal's edge and is not seen
// (Efros and Freeman 2001).
//
// So that nothing repeats, cells come in sixteen kinds: each of a cell's four
// sides is one of two, and every cell with the same side meets there exactly
// (Wang tiles, Cohen and others 2003). Which side goes where is drawn at
// random from the cell's place, on the graphics chip, so a wall of any size
// carries no pattern of its own and costs one read of the photo a point.
//
// Round the middle of a face the photo lies whole, cut into the pieces past it
// the same way: a part no bigger than its photo shows no join and nothing
// twice, which no way of cutting it up could do.
//
// Only the arithmetic is here. The photo is stored once, and a cell is a small
// map saying which piece covers each two by two pixels.

/// Where a photo's pieces go in the sixteen kinds of cell, and in the four
/// round the middle that the whole photo lies over.
public struct PhotoQuilt: Hashable, Sendable {

    /// A cell's size in the photo's pixels, both even.
    public let cellWidth: Int
    public let cellHeight: Int
    /// For each kind of cell, which piece covers each two by two pixels, row
    /// by row: `mapWidth` by `mapHeight` numbers under `pieces`.
    public fileprivate(set) var maps: [[UInt8]]
    /// For each kind of cell, how far each of its pieces is moved.
    public fileprivate(set) var moves: [[Move]]

    /// The cell's pixel p shows the photo's pixel p + (`x`, `y`): of the photo
    /// as it is, or of the photo `turned` half round, which keeps its grain
    /// and its slant and makes a mark seen twice harder to know again.
    public struct Move: Hashable, Sendable {
        public var x: Int32
        public var y: Int32
        public var turned = false
    }
    /// Boards standing (`columns`) or lying (`rows`), their widths uneven:
    /// a board has to run on through every cell above (or beside) it, so an
    /// upright (or level) side is then the same all the way along.
    public var columnsRunOn = false
    public var rowsRunOn = false

    /// The photo's own size.
    public var photoWidth = 0
    public var photoHeight = 0

    /// The step its pieces are moved by, in its own pixels: a grid's, or 1.
    public var step = SIMD2<Double>(1, 1)

    /// How many pieces a cell can carry: one to a corner, one to a side, the
    /// one in the middle and the photo whole.
    public static let pieces = 10
    /// The kinds of cell its sides make.
    public static let kinds = 16
    /// Those and the four that meet in the middle of a face.
    public static let allKinds = 20

    public var mapWidth: Int { cellWidth / 2 }
    public var mapHeight: Int { cellHeight / 2 }

    /// The kind of cell whose left, right, top and bottom sides are these.
    public static func kind(left: Int, right: Int, top: Int, bottom: Int) -> Int {
        left | right << 1 | top << 2 | bottom << 3
    }

    /// The kind of the cell at `column`, `row`, `side` giving each side's draw.
    /// The four round the middle (-1 and 0 each way) are their own, and the
    /// sides they have are always the same.
    func kind(_ column: Int, _ row: Int, side: (_ upright: Bool, _ column: Int, _ row: Int) -> Int) -> Int {
        let r = columnsRunOn ? 0 : row, c = rowsRunOn ? 0 : column
        func drawn(_ upright: Bool, _ i: Int, _ j: Int) -> Int {
            let (over, along) = upright ? (i, j) : (j, i)
            if abs(over) <= 1, along == 0 || along == -1 { return over == 0 ? 1 : 0 }
            return side(upright, i, j)
        }
        if column == 0 || column == -1, row == 0 || row == -1 { return Self.kinds + column + 1 + 2 * (row + 1) }
        return Self.kind(left: drawn(true, column, r), right: drawn(true, column + 1, r),
                         top: drawn(false, c, row), bottom: drawn(false, c, row + 1))
    }

    /// The sixteen's kind a middle cell is cut from.
    static func under(_ middle: Int) -> Int {
        let x = (middle - kinds) & 1, y = (middle - kinds) >> 1
        return kind(left: x, right: 1 - x, top: y, bottom: 1 - y)
    }

    // How far the pieces reach, as shares of a cell: a corner's piece each way
    // from its corner, a side's piece along its side and to either side of it,
    // and how near the cell's edge the middle piece comes.
    static let cornerReach = 0.36, sideStart = 0.2, sideReach = 0.2, middleStart = 0.02

    // MARK: Making one

    /// Cuts `photo` (its look, any light already evened out) into cells.
    /// `grid` is the step it repeats at across and down as shares of it, 0
    /// for none: pieces then only move by whole steps, so joints stay in line.
    /// The same photo always gives the same cells. Nil for a picture too small
    /// to cut (under 16 pixels a side).
    public static func make(_ photo: PhotoPixels, grid: SIMD2<Float> = .zero) -> PhotoQuilt? {
        guard photo.isWhole, photo.width >= 16, photo.height >= 16 else { return nil }
        var cutter = Cutter(photo, grid: grid)
        if cutter.held.columns, let boards = cutter.boards() { return cutter.whole(boards) }
        if cutter.held.rows {
            var turned = Cutter(photo.turnedOver, grid: SIMD2(grid.y, grid.x))
            if let boards = turned.boards() { return turned.whole(boards).turnedOver }
        }
        return cutter.cut().map(cutter.whole)
    }

    /// With the four middle cells laid as the sixteen kinds they are cut from.
    fileprivate var unbroken: PhotoQuilt {
        var out = self
        for kind in Self.kinds..<Self.allKinds {
            out.maps.append(maps[Self.under(kind)])
            out.moves.append(moves[Self.under(kind)])
        }
        return out
    }

    /// The same with across and down swapped.
    fileprivate var turnedOver: PhotoQuilt {
        func swapped(_ kind: Int) -> Int {
            kind < Self.kinds ? kind >> 2 | (kind & 3) << 2 : Self.kinds + (kind - Self.kinds) >> 1 + 2 * ((kind - Self.kinds) & 1)
        }
        // Corner pieces 1 and 2 swap, the level sides' with the upright ones'.
        let piece: [UInt8] = [0, 2, 1, 3, 6, 7, 4, 5, 8, 9]
        var maps: [[UInt8]] = [], moves: [[Move]] = []
        for kind in 0..<Self.allKinds {
            let from = self.maps[swapped(kind)], went = self.moves[swapped(kind)]
            var map = [UInt8](repeating: 0, count: from.count)
            for y in 0..<mapWidth { for x in 0..<mapHeight { map[y * mapHeight + x] = piece[Int(from[x * mapWidth + y])] } }
            maps.append(map)
            moves.append((0..<Self.pieces).map { let m = went[Int(piece[$0])]; return Move(x: m.y, y: m.x, turned: m.turned) })
        }
        return PhotoQuilt(cellWidth: cellHeight, cellHeight: cellWidth, maps: maps, moves: moves, columnsRunOn: rowsRunOn,
                          rowsRunOn: columnsRunOn, photoWidth: photoHeight, photoHeight: photoWidth, step: SIMD2(step.y, step.x))
    }

    /// The photo's pixel a laid pixel shows, and whether of the photo turned
    /// round: `x`, `y` in pixels from the middle of the face, `side` giving
    /// the kind (0 or 1) of the upright side (`true`) left of a cell and of the
    /// level side above it.
    public func source(_ x: Int, _ y: Int, side: (_ upright: Bool, _ column: Int, _ row: Int) -> Int)
        -> (at: SIMD2<Int>, turned: Bool) {
        let i = Int((Double(x) / Double(cellWidth)).rounded(.down)), j = Int((Double(y) / Double(cellHeight)).rounded(.down))
        let px = x - i * cellWidth, py = y - j * cellHeight
        let k = kind(i, j, side: side)
        let move = moves[k][Int(maps[k][(py / 2) * mapWidth + px / 2])]
        let p = SIMD2(px + Int(move.x), py + Int(move.y))
        return (move.turned ? SIMD2(photoWidth - 1 - p.x, photoHeight - 1 - p.y) : p, move.turned)
    }
}

// MARK: - As the shader reads it

extension PhotoQuilt {
    // The maps are packed into bytes that survive as a picture's red,
    // green and blue: a piece's number takes four bits, so six kinds share a
    // map's worth of pixels, in four blocks side by side. Above them, row by
    // row, are the moves, ten to a kind, two pixels each: across (and
    // whether it is turned), then down, 16 bits with 32768 added.

    /// How many rows the moves take above the maps.
    public var moveRows: Int { (2 * Self.allKinds * Self.pieces + sheetWidth - 1) / sheetWidth }
    public var sheetWidth: Int { 4 * mapWidth }
    public var sheetHeight: Int { moveRows + mapHeight }

    /// Writes the pieces into a picture's bytes (four to a pixel, `width`
    /// across) with their left edge at `atX`, from the top.
    /// The first kind has no photo whole, so its tenth move is `step`, in
    /// eighths of a pixel.
    public func write(into bytes: inout [UInt8], width: Int, atX: Int) {
        for kind in 0..<Self.allKinds {
            for (n, move) in moves[kind].enumerated() {
                for (way, by) in [move.x, move.y].enumerated() {
                    let k = (kind * Self.pieces + n) * 2 + way
                    let i = ((k / sheetWidth) * width + atX + k % sheetWidth) * 4
                    let value = min(max(Int(by) + 32768, 0), 65535)
                    bytes[i] = UInt8(value >> 8)
                    bytes[i + 1] = UInt8(value & 255)
                    bytes[i + 2] = move.turned ? 255 : 0
                }
            }
            let block = kind / 6, slot = kind % 6
            for y in 0..<mapHeight {
                for x in 0..<mapWidth {
                    let i = ((moveRows + y) * width + atX + block * mapWidth + x) * 4 + slot / 2
                    let old = slot % 2 == 0 ? 0 : bytes[i] & 15
                    bytes[i] = old | maps[kind][y * mapWidth + x] << (slot % 2 == 0 ? 0 : 4)
                }
            }
        }
    }
}

// MARK: - The cutting

/// Works on one photo: finds a cell size, places the shared pieces and then
/// the sixteen middles, and cuts each in.
private struct Cutter {
    let w: Int, h: Int
    /// The row length of `look`: twice the photo's where it holds the photo
    /// turned half round right of the photo as it is.
    let pitch: Int
    /// Red, green and blue as the eye steps through them (the square root of
    /// the light), four to a pixel, the fourth empty.
    let look: [SIMD4<Float>]
    let step: SIMD2<Double>
    /// The cell lengths across and down the photo joins itself best at.
    let widths: [Int], heights: [Int]
    /// Whether the photo is boards or courses with no even step, which are
    /// laid by `boards` so a joint is never broken.
    let held: (columns: Bool, rows: Bool)
    var random = PhotoQuiltRandom(seed: 0x51_7C_C1_B7)

    init(_ photo: PhotoPixels, grid: SIMD2<Float>) {
        w = photo.width
        h = photo.height
        var out = [SIMD4<Float>](repeating: .zero, count: w * h)
        photo.rgb.withUnsafeBufferPointer { rgb in
            out.withUnsafeMutableBufferPointer { o in
                for i in 0..<(o.count) {
                    o[i] = SIMD4(max(rgb[i * 3], 0), max(rgb[i * 3 + 1], 0), max(rgb[i * 3 + 2], 0), 0).squareRoot()
                }
            }
        }
        let columns = grid.x <= 0 ? Self.columns(out, w, h, across: true) : 0
        let rows = grid.y <= 0 ? Self.columns(out, w, h, across: false) : 0
        // Joints have to stay in phase and shadows on one side, so tiles and
        // a photo lit from one side are only ever laid the way they are.
        let turns = grid.x <= 0 && grid.y <= 0 && Self.litFromASide(out, w, h) < 0.25
        pitch = turns ? 2 * w : w
        if turns {
            var both = [SIMD4<Float>](repeating: .zero, count: 2 * w * h)
            for y in 0..<h {
                for x in 0..<w {
                    both[y * 2 * w + x] = out[y * w + x]
                    both[y * 2 * w + w + x] = out[(h - 1 - y) * w + w - 1 - x]
                }
            }
            look = both
        } else {
            look = out
        }
        held = (columns > 0.25 && columns >= rows, rows > 0.25 && rows > columns)
        // Boards are joined unseen, so theirs may be short, which leaves more
        // of them to choose from.
        widths = Self.alike(out, w, h, across: true, held.columns ? 0.42...0.58 : 0.6...0.78)
        heights = Self.alike(out, w, h, across: false, held.rows ? 0.42...0.58 : 0.6...0.78)
        step = SIMD2(Double(grid.x) * Double(w), Double(grid.y) * Double(h))
    }

    /// Pixels in the maps' own two by two steps from a cell's corner: from
    /// `x0`, `y0` up to `x1`, `y1`.
    struct Box { var x0: Int, y0: Int, x1: Int, y1: Int; var width: Int { x1 - x0 }; var height: Int { y1 - y0 } }

    /// The five shared pieces for one cell size and how well they join.
    struct Frame {
        var cw: Int, ch: Int
        var corner: SIMD2<Int>
        var across: [SIMD2<Int>]
        var down: [SIMD2<Int>]
        /// Where each side's piece takes over from its corners' (map steps).
        var acrossCuts: [(near: [Int], far: [Int])]
        var downCuts: [(near: [Int], far: [Int])]
        var cost: Float
    }

    mutating func cut() -> PhotoQuilt? {
        var best: Frame?
        for _ in 0..<30 {
            guard let frame = frame() else { continue }
            if frame.cost < (best?.cost ?? .infinity) { best = frame }
        }
        guard let best else { return nil }
        return fill(best)
    }

    // MARK: Sizes and places

    /// A cell's length for a photo `n` pixels long whose grid steps every
    /// `s`: about six tenths of it, a whole number of steps, and even.
    private mutating func length(_ n: Int, _ s: Double, _ alike: [Int]) -> Int {
        if s > 0 {
            let whole = max(1, (Double(n) * Double.random(in: 0.5...0.68, using: &random) / s).rounded(.down))
            return max(8, Int((min(whole * s, Double(n) * 0.9) / 2).rounded()) * 2)
        }
        return alike.randomElement(using: &random) ?? max(8, n / 4 * 2)
    }

    /// How plainly the photo is lit from one side: how lopsided the steps from
    /// pixel to pixel are, down it and across it, the larger. A brick's bright
    /// top edge and the shadow under it are two different steps; a vein's two
    /// edges are alike. Near 0 for even light.
    static func litFromASide(_ look: [SIMD4<Float>], _ w: Int, _ h: Int) -> Float {
        func skew(_ dx: Int, _ dy: Int) -> Float {
            var steps: [Float] = []
            steps.reserveCapacity((h / 3 + 1) * (w / 2 + 1))
            for y in stride(from: 0, to: h - dy, by: 3) {
                for x in stride(from: 0, to: w - dx, by: 2) {
                    steps.append((look[(y + dy) * w + x + dx] - look[y * w + x]).sum())
                }
            }
            // The furthest one in fifty counts for no more than the next: a
            // few glints on a metal say nothing about where the light is.
            let sizes = steps.map(abs).sorted()
            let most = sizes.isEmpty ? 0 : sizes[sizes.count * 98 / 100]
            var squares = 0.0, cubes = 0.0
            let n = Double(steps.count)
            for step in steps { let d = Double(min(max(step, -most), most)); squares += d * d; cubes += d * d * d }
            guard n > 0, squares > 1e-9 else { return 0 }
            return Float(abs(cubes / n) / pow(squares / n, 1.5))
        }
        return max(skew(2, 0), skew(0, 2))
    }

    /// How much of the photo's variety is from one column (or row) to the
    /// next rather than along it: near 1 for boards seen square on, near 0
    /// for a stone, a wall or a grain on a slant.
    static func columns(_ look: [SIMD4<Float>], _ w: Int, _ h: Int, across: Bool) -> Float {
        let n = across ? w : h, m = across ? h : w
        var whole = SIMD4<Float>.zero, squares: Float = 0, between: Float = 0
        for i in 0..<n {
            var sum = SIMD4<Float>.zero
            for j in 0..<m { let v = look[across ? j * w + i : i * w + j]; sum += v; squares += (v * v).sum() }
            let mean = sum / Float(m)
            whole += mean
            between += (mean * mean).sum()
        }
        whole /= Float(n)
        let base = (whole * whole).sum()
        return (between / Float(n) - base) / max(squares / Float(n * m) - base, 1e-7)
    }

    /// The cell lengths, of those that are `shares` of the photo, at
    /// which its columns (or rows) come nearest to lying on themselves, the
    /// best sixth: boards of odd widths then still meet at their joints.
    private static func alike(_ look: [SIMD4<Float>], _ w: Int, _ h: Int, across: Bool,
                              _ shares: ClosedRange<Double>) -> [Int] {
        let n = across ? w : h, m = across ? h : w
        var line = [SIMD4<Float>](repeating: .zero, count: n)
        for i in 0..<n {
            var sum = SIMD4<Float>.zero
            for j in stride(from: 0, to: m, by: 2) { sum += look[across ? j * w + i : i * w + j] }
            line[i] = sum / Float((m + 1) / 2)
        }
        var found: [(Int, Float)] = []
        for length in stride(from: max(8, Int(Double(n) * shares.lowerBound / 2) * 2),
                             through: max(8, Int(Double(n) * shares.upperBound / 2) * 2), by: 2) {
            var sum: Float = 0
            for i in 0..<(n - length) { let d = line[i] - line[i + length]; sum += (d * d).sum() }
            found.append((length, sum / Float(max(n - length, 1))))
        }
        found.sort { $0.1 < $1.1 }
        return found.prefix(max(1, found.count / 6)).map(\.0)
    }

    /// A move from `low` to `high` that keeps the grid's phase.
    private mutating func place(_ low: Int, _ high: Int, _ s: Double, _ phase: Double) -> Int {
        guard high > low else { return low }
        guard s > 0 else { return Int.random(in: low...high, using: &random) }
        let first = Int(((Double(low) - phase) / s).rounded(.up)), last = Int(((Double(high) - phase) / s).rounded(.down))
        guard last >= first else { return Int.random(in: low...high, using: &random) }
        let m = (phase + Double(Int.random(in: first...last, using: &random)) * s).rounded()
        return min(max(Int(m), low), high)
    }

    /// How unlike two pieces are at one map step.
    @inline(__always)
    private func unlike(_ look: UnsafeBufferPointer<SIMD4<Float>>, _ a: Int, _ b: Int) -> Float {
        let d = look[a] - look[b]
        let s = (d * d).sum()
        // A plain break (a vein cut off) counts for far more than the same
        // sum of small ones spread along a grain.
        return s + 30 * s * s
    }

    /// A place in `look` as the piece's move: `inside` is a pixel across the
    /// cell that it covers.
    private func move(_ m: SIMD2<Int>, _ inside: Int) -> PhotoQuilt.Move {
        let turned = m.x + inside >= w
        return PhotoQuilt.Move(x: Int32(m.x - (turned ? w : 0)), y: Int32(m.y), turned: turned)
    }

    // MARK: The shared pieces

    private mutating func frame() -> Frame? {
        let cw = length(w, step.x, widths), ch = length(h, step.y, heights)
        let mw = cw / 2, mh = ch / 2
        let reachX = Int(Double(mw) * PhotoQuilt.cornerReach), reachY = Int(Double(mh) * PhotoQuilt.cornerReach)
        // A corner's piece, its corner at (corner.x, corner.y) in the photo.
        // Near enough to the photo's start that the pieces after it can run
        // on in the same columns and rows of the photo.
        // On a grid it is in step with the photo's middle, so the photo laid
        // whole sits squarely on the middle of a face.
        let corner = SIMD2(place(2 * reachX, max(2 * reachX, w - cw), step.x, Double(w / 2)),
                           place(2 * reachY, max(2 * reachY, h - ch), step.y, Double(h / 2)))
        var frame = Frame(cw: cw, ch: ch, corner: corner, across: [], down: [], acrossCuts: [], downCuts: [], cost: 0)
        for _ in 0..<2 {
            guard let a = side(frame, across: true, apart: frame.across.first), let d = side(frame, across: false, apart: frame.down.first)
            else { return nil }
            frame.across.append(a.move); frame.acrossCuts.append((a.near, a.far))
            frame.down.append(d.move); frame.downCuts.append((d.near, d.far))
            frame.cost += a.cost + d.cost
        }
        return frame
    }

    /// Finds the piece for a level side (`across`) or an upright one: the
    /// place in the photo that joins the corner's piece best at both ends.
    private mutating func side(_ f: Frame, across: Bool, apart: SIMD2<Int>?)
        -> (move: SIMD2<Int>, near: [Int], far: [Int], cost: Float)? {
        let mw = f.cw / 2, mh = f.ch / 2
        let long = across ? mw : mh, wide = across ? mh : mw
        let start = Int(Double(long) * PhotoQuilt.sideStart), reach = max(1, Int(Double(wide) * PhotoQuilt.sideReach))
        let lap = Int(Double(long) * PhotoQuilt.cornerReach) - start
        guard lap >= 1 else { return nil }
        // In the frame of the corner it starts from: it covers start to
        // long - start along, -reach to reach over.
        let lowAlong = -2 * start, highAlong = (across ? w : h) - 2 * (long - start) - 1
        let lowOver = 2 * reach, highOver = (across ? h : w) - 2 * reach - 1
        guard highAlong >= lowAlong, highOver >= lowOver else { return nil }
        let c = f.corner, pitch = self.pitch
        let sAlong = across ? step.x : step.y, sOver = across ? step.y : step.x
        let pAlong = Double(across ? c.x : c.y), pOver = Double(across ? c.y : c.x)
        // The photo's pixel at `a` along and `o` over from a place.
        func index(_ px: Int, _ py: Int, _ a: Int, _ o: Int) -> Int {
            across ? (py + 2 * o) * pitch + px + 2 * a : (py + 2 * a) * pitch + px + 2 * o
        }
        var tries: [(SIMD2<Int>, Float)] = []
        for n in 0..<240 {
            var along = place(lowAlong, highAlong, sAlong, pAlong), over = place(lowOver, highOver, sOver, pOver)
            // A grain, a plank or a course runs on only in the same column
            // (or row) of the photo, so a third are tried in each.
            if n % 3 == 1, (lowAlong...highAlong).contains(Int(pAlong)) { along = Int(pAlong) }
            if n % 3 == 2, (lowOver...highOver).contains(Int(pOver)) { over = Int(pOver) }
            var m = across ? SIMD2(along, over) : SIMD2(over, along)
            if pitch > w, n % 2 == 1 { m.x += w }
            if let apart, abs(m.x - apart.x) + abs(m.y - apart.y) < (w + h) / 16, sAlong == 0, sOver == 0 { continue }
            tries.append((m, 0))
        }
        // A small photo has only the one place: its two sides are then alike.
        if tries.isEmpty { return side(f, across: across, apart: nil) }
        let skip = max(1, min(lap, 2 * reach) / 10)
        look.withUnsafeBufferPointer { look in
            for t in tries.indices {
                let m = tries[t].0
                var sum: Float = 0
                for a in stride(from: 0, to: lap, by: skip) {
                    for o in stride(from: -reach, to: reach, by: skip) {
                        sum += unlike(look, index(m.x, m.y, start + a, o), index(c.x, c.y, start + a, o))
                        sum += unlike(look, index(m.x, m.y, long - 1 - start - a, o), index(c.x, c.y, -1 - start - a, o))
                    }
                }
                tries[t].1 = sum
            }
        }
        tries.sort { $0.1 < $1.1 }
        var best: (move: SIMD2<Int>, near: [Int], far: [Int], cost: Float)?
        for (m, _) in tries.prefix(5) {
            let (near, far): ((path: [Int], cost: Float), (path: [Int], cost: Float)) = look.withUnsafeBufferPointer { look in
                (path(2 * reach, lap) { o, a in unlike(look, index(m.x, m.y, start + a, o - reach), index(c.x, c.y, start + a, o - reach)) },
                 path(2 * reach, lap) { o, a in
                    unlike(look, index(m.x, m.y, long - 1 - start - a, o - reach), index(c.x, c.y, -1 - start - a, o - reach))
                })
            }
            let cost = (near.cost + far.cost) / Float(4 * reach)
            if cost < (best?.cost ?? .infinity) { best = (m, near.path, far.path, cost) }
        }
        return best
    }

    /// The cheapest way through a band `long` steps long and `wide` across,
    /// one place a step, moving at most one across from step to step.
    private func path(_ long: Int, _ wide: Int, _ cost: (_ along: Int, _ across: Int) -> Float) -> (path: [Int], cost: Float) {
        var total = [Float](repeating: 0, count: long * wide)
        for a in 0..<wide { total[a] = cost(0, a) }
        for l in 1..<max(long, 1) {
            for a in 0..<wide {
                var from = total[(l - 1) * wide + a]
                // A step sideways is a little longer, so an even band is
                // crossed straight.
                if a > 0 { from = min(from, total[(l - 1) * wide + a - 1] + 1e-5) }
                if a < wide - 1 { from = min(from, total[(l - 1) * wide + a + 1] + 1e-5) }
                total[l * wide + a] = from + cost(l, a)
            }
        }
        var here = 0
        for a in 0..<wide where total[(long - 1) * wide + a] < total[(long - 1) * wide + here] { here = a }
        let whole = total[(long - 1) * wide + here]
        var out = [Int](repeating: 0, count: long)
        out[long - 1] = here
        for l in stride(from: long - 1, to: 0, by: -1) {
            var next = here
            for a in max(0, here - 1)...min(wide - 1, here + 1) where total[(l - 1) * wide + a] < total[(l - 1) * wide + next] { next = a }
            here = next
            out[l - 1] = here
        }
        return (out, whole)
    }

    // MARK: Boards

    /// Cells for boards standing side by side, their widths uneven. Each cell
    /// shows whole boards from top to bottom in the photo's own columns, one of
    /// four stretches of them, and meets its neighbour along one straight
    /// line, where the two stretches are most alike (at a joint, if there is
    /// one). Up and down, pieces of the same columns are joined along the
    /// cheapest way across, which the grain hides.
    mutating func boards() -> PhotoQuilt? {
        // Every column's average, which is what a straight line up it meets.
        var line = [SIMD4<Float>](repeating: .zero, count: pitch)
        for y in 0..<h { for x in 0..<pitch { line[x] += look[y * pitch + x] } }
        for x in 0..<pitch { line[x] /= Float(h) }
        func apart(_ a: Int, _ b: Int) -> Float {
            guard a > 0, b > 0, a < pitch - 2, b < pitch - 2 else { return .infinity }
            var sum: Float = 0
            for k in -1...2 { let d = line[a + k] - line[b + k]; sum += (d * d).sum() }
            return sum
        }
        struct Stretch { var move: Int, left: Int, right: Int, cost: Float }
        // Which two seams a cell of each type (left | right << 1) has.
        func joined(_ move: Int, _ cw: Int, _ reach: Int, _ from: Int, _ to: Int) -> Stretch? {
            var left = (1, Float.infinity), right = (1, Float.infinity)
            for k in 1..<reach {
                let l = apart(from + 2 * k - 1, move + 2 * k - 1), r = apart(to - 2 * k - 1, move + cw - 2 * k - 1)
                if l < left.1 { left = (k, l) }
                if r < right.1 { right = (k, r) }
            }
            guard left.1 < .infinity, right.1 < .infinity else { return nil }
            return Stretch(move: move, left: left.0, right: right.0, cost: left.1 + right.1)
        }
        var best: (cw: Int, seams: [Int], stretches: [Stretch], cost: Float)?
        for _ in 0..<60 {
            // Two cells side by side show the photo's boards from one side to
            // the other, so round the middle of a face they lie as they are
            // in the photo; the seam between those two is the photo itself.
            let cw = Int(Double(w) * Double.random(in: 0.43...0.485, using: &random) / 2) * 2
            let mw = cw / 2, reach = max(2, mw / 10)
            let spare = w - 2 * cw
            guard cw >= 8, spare > 2, w - 4 * reach > 2 else { continue }
            let first = Int.random(in: 1..<spare, using: &random), shared = first + cw
            let outer = Int.random(in: (2 * reach)..<(w - 2 * reach), using: &random)
            guard let a = joined(first, cw, reach, outer, shared), let b = joined(shared, cw, reach, shared, outer) else { continue }
            var four = [a, b, a, b]
            // The other two, as far from what is shown as they come.
            var cost = a.cost + b.cost
            var shown = [a.move, b.move]
            for (type, seam) in [(0, outer), (3, shared)] {
                var all: [Stretch] = []
                for move in (stride(from: 0, to: pitch, by: w).flatMap { from in stride(from: from, through: from + w - cw, by: max(1, (w - cw) / 96)) }) {
                    if let s = joined(move, cw, reach, seam, seam) { all.append(s) }
                }
                all.sort { $0.cost < $1.cost }
                for space in [cw * 2 / 5, cw / 4, cw / 8, 0] {
                    guard let s = all.first(where: { s in !shown.contains { abs($0 - s.move) < space } }) else { continue }
                    four[type] = s
                    shown.append(s.move)
                    cost += s.cost
                    break
                }
            }
            if cost < (best?.cost ?? .infinity) { best = (cw, [outer, shared], four, cost) }
        }
        guard let best else { return nil }
        let cw = best.cw, mw = cw / 2, strip = max(2, mw / 10)
        let ch = heights.randomElement(using: &random) ?? max(8, h / 4 * 2), mh = ch / 2
        let reach = max(2, Int(Double(mh) * PhotoQuilt.sideReach))
        // Where a level side's pieces are in the photo: room for them above
        // and below it.
        func level() -> Int { Int.random(in: min(2 * reach, h / 2)...max(min(2 * reach, h / 2), h - 2 * reach - 1), using: &random) }
        let corner = level()
        let above = (0..<4).map { _ in [level(), level()] }
        var used: [Int] = []
        /// A piece between two level sides, in the photo's columns from `x`:
        /// how far down it is moved, and its cut at each column to either.
        func between(_ x: Int, _ wide: Int, _ top: Int, _ bottom: Int) -> (move: Int, top: [Int], bottom: [Int]) {
            let low = -2, high = max(low, h - ch + 1)
            var tries: [(Int, Float)] = (0..<200).map { _ in (Int.random(in: low...high, using: &random), 0) }
            let pitch = self.pitch, skip = max(1, min(wide, reach) / 10)
            func at(_ px: Int, _ py: Int) -> Int { min(max(py, 0), h - 1) * pitch + min(max(px, 0), pitch - 1) }
            return look.withUnsafeBufferPointer { look in
                for t in tries.indices {
                    let m = tries[t].0
                    var sum: Float = 1e-3
                    for a in stride(from: 0, to: wide, by: skip) {
                        for d in stride(from: 1, to: reach, by: skip) {
                            sum += unlike(look, at(x + 2 * a, top + 2 * d), at(x + 2 * a, m + 2 * d))
                            sum += unlike(look, at(x + 2 * a, bottom - 2 * d), at(x + 2 * a, m + ch - 2 * d))
                        }
                    }
                    let near = Float(high - low) / 4
                    let crowd = used.map { max(0, 1 - Float(abs($0 - m)) / max(near, 1)) }.max() ?? 0
                    tries[t].1 = sum * (1 + 0.8 * crowd)
                }
                tries.sort { $0.1 < $1.1 }
                var found = (move: tries[0].0, top: [Int](), bottom: [Int]()), least = Float.infinity
                for (m, _) in tries.prefix(12) {
                    let a = path(wide, reach - 1) { l, d in unlike(look, at(x + 2 * l, top + 2 * (d + 1)), at(x + 2 * l, m + 2 * (d + 1))) }
                    let b = path(wide, reach - 1) { l, d in unlike(look, at(x + 2 * l, bottom - 2 * (d + 1)), at(x + 2 * l, m + ch - 2 * (d + 1))) }
                    if a.cost + b.cost < least { least = a.cost + b.cost; found = (m, a.path, b.path) }
                }
                return found
            }
        }
        let seams = best.seams.map { between($0 - 2 * strip, 2 * strip, corner, corner) }
        var maps: [[UInt8]] = [], moves: [[PhotoQuilt.Move]] = []
        for kind in 0..<PhotoQuilt.kinds {
            let left = kind & 1, right = kind >> 1 & 1, top = kind >> 2 & 1, bottom = kind >> 3 & 1
            let type = kind & 3, s = best.stretches[type]
            let middle = between(s.move, mw, above[type][top], above[type][bottom])
            used.append(middle.move)
            var map = [UInt8](repeating: 8, count: mw * mh)
            for x in 0..<mw {
                let nearSeam = x < s.left, farSeam = x >= mw - s.right
                let piece: (move: Int, top: [Int], bottom: [Int]), column: Int, names: (UInt8, UInt8, UInt8)
                if nearSeam { piece = seams[left]; column = x + strip; names = (0, 6, 2) }
                else if farSeam { piece = seams[right]; column = x - mw + strip; names = (1, 7, 3) }
                else { piece = middle; column = x; names = (4, 8, 5) }
                for y in 0..<mh {
                    map[y * mw + x] = y <= piece.top[column] ? names.0 : mh - 1 - y <= piece.bottom[column] ? names.2 : names.1
                }
            }
            maps.append(map)
            let l = best.seams[left], r = best.seams[right] - cw
            var went = [SIMD2(l, corner), SIMD2(r, corner), SIMD2(l, corner - ch), SIMD2(r, corner - ch),
                        SIMD2(s.move, above[type][top]), SIMD2(s.move, above[type][bottom] - ch),
                        SIMD2(l, seams[left].move), SIMD2(r, seams[right].move), SIMD2(s.move, middle.move)]
                .enumerated().map { move($1, [0, cw, 0, cw, cw / 2, cw / 2, 0, cw, cw / 2][$0]) }
            went.append(PhotoQuilt.Move(x: 8, y: 8))
            moves.append(went)
        }
        return PhotoQuilt(cellWidth: cw, cellHeight: ch, maps: maps, moves: moves, columnsRunOn: true, photoWidth: w, photoHeight: h)
    }

    // MARK: The photo whole

    /// `quilt` with the photo lying whole round the middle of a face, over the
    /// four cells that meet there: it covers all but a narrow band at its
    /// edge, where it is cut into the pieces past it along the cheapest way.
    /// Boards run on past it in the same columns, so only their ends are cut.
    func whole(_ quilt: PhotoQuilt) -> PhotoQuilt {
        let cw = quilt.cellWidth, ch = quilt.cellHeight, mw = cw / 2, mh = ch / 2
        let boards = quilt.columnsRunOn
        // The photo's middle is on the face's, but for boards, whose cells
        // are already stretches of it side by side.
        let at = SIMD2(boards ? Int(quilt.moves[PhotoQuilt.under(PhotoQuilt.kinds + 1)][8].x) : w / 2, h / 2)
        // Its reach in map steps from the middle: inside the photo, and short
        // of the four cells' outer edges.
        func reach(_ n: Int, _ at: Int, _ m: Int) -> (Int, Int) { (max(-(m - 1), -(at / 2)), min(m - 1, (n - at) / 2)) }
        let (x0, x1) = reach(w, at.x, mw), (y0, y1) = reach(h, at.y, mh)
        let across = x1 - x0, down = y1 - y0
        guard across > 6, down > 6 else { return quilt.unbroken }
        let bandX = max(2, across / 24), bandY = max(2, down / 24)
        let unders = (0..<4).map { PhotoQuilt.under(PhotoQuilt.kinds + $0) }
        /// The cell's number, and the place in its map, of a map step from the
        /// middle.
        func place(_ x: Int, _ y: Int) -> (Int, Int) {
            ((x >= 0 ? 1 : 0) + (y >= 0 ? 2 : 0), (y >= 0 ? y : y + mh) * mw + (x >= 0 ? x : x + mw))
        }
        var maps = unders.map { quilt.maps[$0] }
        look.withUnsafeBufferPointer { look in
            func cost(_ x: Int, _ y: Int) -> Float {
                let (cell, i) = place(x, y), kind = unders[cell]
                let move = quilt.moves[kind][Int(quilt.maps[kind][i])]
                let px = 2 * (x >= 0 ? x : x + mw) + Int(move.x) + (move.turned ? w : 0)
                let py = 2 * (y >= 0 ? y : y + mh) + Int(move.y)
                return unlike(look, py * pitch + px, (at.y + 2 * y) * pitch + at.x + 2 * x)
            }
            let top = path(across, bandY) { l, d in cost(x0 + l, y0 + d) }.path
            let bottom = path(across, bandY) { l, d in cost(x0 + l, y1 - 1 - d) }.path
            var left = [Int](repeating: 0, count: down), right = left
            if !boards {
                left = path(down, bandX) { l, d in cost(x0 + d, y0 + l) }.path
                right = path(down, bandX) { l, d in cost(x1 - 1 - d, y0 + l) }.path
            }
            for y in y0..<y1 {
                for x in x0..<x1 where y - y0 >= top[x - x0] && y1 - 1 - y >= bottom[x - x0]
                    && x - x0 >= left[y - y0] && x1 - 1 - x >= right[y - y0] {
                    let (cell, i) = place(x, y)
                    // Boards end where the outer seam's own begin.
                    if boards {
                        let there = maps[cell][i]
                        if cell & 1 == 0 ? [0, 2, 6].contains(there) : [1, 3, 7].contains(there) { continue }
                    }
                    maps[cell][i] = 9
                }
            }
        }
        var out = quilt.unbroken
        for cell in 0..<4 {
            out.maps[PhotoQuilt.kinds + cell] = maps[cell]
            out.moves[PhotoQuilt.kinds + cell][9] = PhotoQuilt.Move(x: Int32(at.x - (cell & 1 == 0 ? cw : 0)),
                                                                    y: Int32(at.y - (cell >> 1 == 0 ? ch : 0)))
        }
        return out
    }

    // MARK: The sixteen middles

    private mutating func fill(_ f: Frame) -> PhotoQuilt? {
        let mw = f.cw / 2, mh = f.ch / 2
        let sx = Int(Double(mw) * PhotoQuilt.sideStart), sy = Int(Double(mh) * PhotoQuilt.sideStart)
        let rx = max(1, Int(Double(mw) * PhotoQuilt.sideReach)), ry = max(1, Int(Double(mh) * PhotoQuilt.sideReach))
        let cx = Int(Double(mw) * PhotoQuilt.cornerReach), cy = Int(Double(mh) * PhotoQuilt.cornerReach)
        let inX = max(1, Int(Double(mw) * PhotoQuilt.middleStart)), inY = max(1, Int(Double(mh) * PhotoQuilt.middleStart))
        // Pieces 0 to 3 the corners (left top, right top, left bottom, right
        // bottom), 4 top, 5 bottom, 6 left, 7 right, 8 the middle.
        let none: UInt8 = 255
        var maps: [[UInt8]] = [], allMoves: [[PhotoQuilt.Move]] = []
        var middles: [SIMD2<Int>] = []
        for kind in 0..<PhotoQuilt.kinds {
            let left = kind & 1, right = kind >> 1 & 1, top = kind >> 2 & 1, bottom = kind >> 3 & 1
            var moves = [SIMD2<Int>](repeating: .zero, count: PhotoQuilt.pieces)
            for k in 0..<4 { moves[k] = f.corner &- SIMD2(k & 1 == 1 ? f.cw : 0, k >> 1 == 1 ? f.ch : 0) }
            moves[4] = f.across[top]
            moves[5] = f.across[bottom] &- SIMD2(0, f.ch)
            moves[6] = f.down[left]
            moves[7] = f.down[right] &- SIMD2(f.cw, 0)
            var map = [UInt8](repeating: none, count: mw * mh)
            for y in 0..<mh {
                for x in 0..<mw {
                    let nearX = x < cx, farX = x >= mw - cx, nearY = y < cy, farY = y >= mh - cy
                    if (nearX || farX) && (nearY || farY) { map[y * mw + x] = (farX ? 1 : 0) | (farY ? 2 : 0) }
                }
            }
            // A level side's piece: past the cut from the near corner and
            // before the cut to the far one.
            for x in sx..<(mw - sx) {
                for d in 0..<ry {
                    for far in [false, true] {
                        let cuts = f.acrossCuts[far ? bottom : top]
                        let o = far ? ry - 1 - d : ry + d
                        guard x - sx >= cuts.near[o], mw - 1 - sx - x >= cuts.far[o] else { continue }
                        map[(far ? mh - 1 - d : d) * mw + x] = far ? 5 : 4
                    }
                }
            }
            for y in sy..<(mh - sy) {
                for d in 0..<rx {
                    for far in [false, true] {
                        let cuts = f.downCuts[far ? right : left]
                        let o = far ? rx - 1 - d : rx + d
                        guard y - sy >= cuts.near[o], mh - 1 - sy - y >= cuts.far[o] else { continue }
                        map[y * mw + (far ? mw - 1 - d : d)] = far ? 7 : 6
                    }
                }
            }
            guard let middle = middle(map, moves, mw, mh, inset: SIMD2(inX, inY), reach: SIMD2(rx, ry), used: middles) else { return nil }
            middles.append(middle.move)
            moves[8] = middle.move
            moves[9] = SIMD2(Int((step.x > 0 ? step.x : 1) * 8), Int((step.y > 0 ? step.y : 1) * 8))
            for y in 0..<mh {
                for x in 0..<mw where x >= inX && x < mw - inX && y >= inY && y < mh - inY {
                    if y - inY >= middle.top[x - inX], mh - 1 - inY - y >= middle.bottom[x - inX],
                       x - inX >= middle.left[y - inY], mw - 1 - inX - x >= middle.right[y - inY] {
                        map[y * mw + x] = 8
                    }
                }
            }
            // Every place is covered; one that is not takes the middle's.
            for i in map.indices where map[i] == none { map[i] = 8 }
            maps.append(map)
            allMoves.append(moves.indices.map { k in
                // A place well inside the piece, to say which way up it is.
                let inside = [0, f.cw, 0, f.cw, f.cw / 2, f.cw / 2, 0, f.cw, f.cw / 2, 0][k]
                if k == 9 { return PhotoQuilt.Move(x: Int32(moves[k].x), y: Int32(moves[k].y)) }
                return move(moves[k], inside)
            })
        }
        return PhotoQuilt(cellWidth: f.cw, cellHeight: f.ch, maps: maps, moves: allMoves, photoWidth: w, photoHeight: h,
                          step: SIMD2(step.x > 0 ? step.x : 1, step.y > 0 ? step.y : 1))
    }

    /// The middle piece of one kind of cell: the place in the photo that joins
    /// the pieces round it best, away from the ones other kinds already show,
    /// and its four cuts.
    private mutating func middle(_ map: [UInt8], _ moves: [SIMD2<Int>], _ mw: Int, _ mh: Int, inset: SIMD2<Int>,
                                 reach: SIMD2<Int>, used: [SIMD2<Int>])
        -> (move: SIMD2<Int>, top: [Int], bottom: [Int], left: [Int], right: [Int])? {
        let low = SIMD2(-2 * inset.x, -2 * inset.y)
        let high = SIMD2(w - 2 * (mw - inset.x) - 1, h - 2 * (mh - inset.y) - 1)
        guard high.x >= low.x, high.y >= low.y else { return nil }
        let pitch = self.pitch
        let across = mw - 2 * inset.x, down = mh - 2 * inset.y
        let bandX = max(1, reach.x - inset.x), bandY = max(1, reach.y - inset.y)
        // What is there already, as the photo's pixel at each map step.
        var there = [Int32](repeating: -1, count: mw * mh)
        for y in 0..<mh {
            for x in 0..<mw where map[y * mw + x] != 255 {
                let m = moves[Int(map[y * mw + x])]
                there[y * mw + x] = Int32((m.y + 2 * y) * pitch + m.x + 2 * x)
            }
        }
        let phase = SIMD2(Double(moves[0].x), Double(moves[0].y))
        var tries: [(SIMD2<Int>, Float)] = (0..<600).map { n in
            var m = SIMD2(place(low.x, high.x, step.x, phase.x), place(low.y, high.y, step.y, phase.y))
            if n % 3 == 1, (low.x...high.x).contains(moves[0].x) { m.x = moves[0].x }
            if n % 3 == 2, (low.y...high.y).contains(moves[0].y) { m.y = moves[0].y }
            if pitch > w, n % 2 == 1 { m.x += w }
            return (m, 0)
        }
        let skip = max(1, min(bandX, bandY) / 5)
        // Near a place another kind already shows costs up to as much again.
        let near = Float(min(high.x - low.x, high.y - low.y)) / 3
        look.withUnsafeBufferPointer { look in
            there.withUnsafeBufferPointer { there in
                for t in tries.indices {
                    let m = tries[t].0
                    var sum: Float = 0
                    func add(_ x: Int, _ y: Int) {
                        let a = there[y * mw + x]
                        if a >= 0 { sum += unlike(look, Int(a), (m.y + 2 * y) * pitch + m.x + 2 * x) }
                    }
                    for x in stride(from: inset.x, to: mw - inset.x, by: skip) {
                        for d in stride(from: 0, to: bandY, by: skip) { add(x, inset.y + d); add(x, mh - 1 - inset.y - d) }
                    }
                    for y in stride(from: inset.y, to: mh - inset.y, by: skip) {
                        for d in stride(from: 0, to: bandX, by: skip) { add(inset.x + d, y); add(mw - 1 - inset.x - d, y) }
                    }
                    var crowd: Float = 0
                    if near > 1 {
                        for u in used {
                            let d = m &- u
                            crowd = max(crowd, 1 - Float((Double(d.x * d.x + d.y * d.y)).squareRoot()) / near)
                        }
                    }
                    tries[t].1 = sum * (1 + 0.8 * crowd)
                }
            }
        }
        tries.sort { $0.1 < $1.1 }
        var best: (move: SIMD2<Int>, top: [Int], bottom: [Int], left: [Int], right: [Int])?
        var least = Float.infinity
        for (m, _) in tries.prefix(16) {
            look.withUnsafeBufferPointer { look in
                there.withUnsafeBufferPointer { there in
                    // Where nothing is there yet the middle has to cover, so
                    // the way through may not go inside it.
                    func cost(_ x: Int, _ y: Int) -> Float {
                        let a = there[y * mw + x]
                        return a < 0 ? 1e6 : unlike(look, Int(a), (m.y + 2 * y) * pitch + m.x + 2 * x)
                    }
                    let top = path(across, bandY) { l, d in cost(inset.x + l, inset.y + d) }
                    let bottom = path(across, bandY) { l, d in cost(inset.x + l, mh - 1 - inset.y - d) }
                    let left = path(down, bandX) { l, d in cost(inset.x + d, inset.y + l) }
                    let right = path(down, bandX) { l, d in cost(mw - 1 - inset.x - d, inset.y + l) }
                    var total = top.cost + bottom.cost + left.cost + right.cost
                    if near > 1, let close = used.map({ u -> Float in
                        let d = m &- u
                        return 1 - Float((Double(d.x * d.x + d.y * d.y)).squareRoot()) / near
                    }).max(), close > 0 { total *= 1 + 0.8 * close }
                    if total < least {
                        least = total
                        best = (m, top.path, bottom.path, left.path, right.path)
                    }
                }
            }
        }
        return best
    }
}

/// A seeded random source (SplitMix64), so a photo is always cut the same way.
private struct PhotoQuiltRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
