import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// No material visibly repeats: a photo is laid in randomly dealt pieces
/// with its colour, contrast and sharpness kept, and wood's boards each have
/// their own length and their own cut of the grain, on every face
/// (`materials-never-visibly-repeat-and-come-at-true`).
@Suite("Materials never visibly repeat", .serialized)
struct MaterialRepeatTests {

    /// A board photographed square on: grain lines down it and one dark knot
    /// with the grain swirling round it, the feature a repeat gives away.
    static func knottedBoard() throws -> String {
        try PhotoMaterialRenderTests.photoFile("knot", 256, 256) { x, y in
            let kx = 90.0, ky = 120.0
            let dx = Double(x) - kx, dy = (Double(y) - ky) / 2.6
            let r = (dx * dx + dy * dy).squareRoot()
            let swirl = 30 * exp(-r / 18)
            // No two lines alike or evenly apart, as in a real board.
            let at = Double(x) + swirl * (dx < 0 ? -1 : 1) + 3 * sin(Double(y) * 0.05)
            let line = 0.5 * sin(at * 0.55 + 2.2 * sin(at * 0.083)) + 0.35 * sin(at * 0.237 + 1) + 0.35 * sin(at * 0.131 + 4)
            // Pixel-fine pores, so smearing a pixel shows as lost sharpness.
            let pore = Double((x &* 7919 &+ y &* 104_729) % 23 - 11) * 1.5
            var v = 150 + 30 * line + 10 * sin(Double(x) * 0.13 + Double(y) * 0.01) + pore
            if r < 9 { v = 45 + r * 3 }
            let c = max(0, min(255, v))
            return (UInt8(c), UInt8(c * 0.68), UInt8(c * 0.42))
        }
    }

    /// The same picture as a straight repeat of the photo: what
    /// a photo material looked like before it was broken up.
    static func straightRepeat(_ photo: PreparedPhoto, pixels: Int, copies: Double) throws -> [Float] {
        let tile = try #require(photo.colours)
        let per = Double(pixels) / copies
        var out = [Float](repeating: 0, count: pixels * pixels)
        for y in 0..<pixels {
            for x in 0..<pixels {
                let c = tile.at(Int(Double(x) / per * Double(tile.width)), Int(Double(y) / per * Double(tile.width)))
                let s = SIMD3(Float(PhotoMaterialLibrary.srgbTable(c.x)), Float(PhotoMaterialLibrary.srgbTable(c.y)),
                              Float(PhotoMaterialLibrary.srgbTable(c.z))) / 255
                out[y * pixels + x] = 0.2126 * s.x + 0.7152 * s.y + 0.0722 * s.z
            }
        }
        return out
    }

    static func meanSpread(_ v: [Float]) -> (mean: Double, spread: Double) {
        let m = v.reduce(0) { $0 + Double($1) } / Double(v.count)
        let s = (v.reduce(0) { $0 + (Double($1) - m) * (Double($1) - m) } / Double(v.count)).squareRoot()
        return (m, s)
    }

    /// How much a picture changes pixel to pixel: its edge energy.
    static func edgeEnergy(_ v: [Float], width: Int, height: Int) -> Double {
        var sum = 0.0
        for y in 0..<(height - 1) {
            for x in 0..<(width - 1) {
                let a = v[y * width + x]
                sum += Double(abs(v[y * width + x + 1] - a) + abs(v[(y + 1) * width + x] - a))
            }
        }
        return sum / Double((width - 1) * (height - 1))
    }

    static let wall = CGSize(width: 4, height: 3)

    static func photo(_ path: String, size: Double, seed: Int = 0) -> MaterialPattern {
        MaterialPattern(kind: .photo, size: size, relief: 0, seed: seed, photo: path)
    }

    // MARK: A photo

    @Test func aPhotoOnAWallShowsNoRepeat() throws {
        let path = try Self.knottedBoard()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let prepared = try #require(PhotoMaterialLibrary.shared.prepared(path))
        // Today's straight repeat, as a measure that can fail: 0.6 m copies.
        let before = try #require(SurfaceRepeat.strongest(try Self.straightRepeat(prepared, pixels: 480, copies: 4 / 0.6),
                                                          width: 480, height: 480, broad: 12))
        let image = try #require(PatternSwatch.render(Self.photo(path, size: 0.6), baseHex: "#FFFFFF",
                                                       metres: Self.wall, pixels: 480))
        let after = try #require(SurfaceRepeat.strongest(image))
        print("[repeat] knotted board photo, 0.6 m copies on a 4 x 3 m wall: straight \(before), laid now \(after)")
        #expect(before.score > 0.3, "the measure must catch a straight repeat: \(before)")
        #expect(after.score < 0.3, "the laid photo repeats: \(after)")
    }

    @Test func aPhotoKeepsItsColourContrastAndSharpness() throws {
        let path = try Self.knottedBoard()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let prepared = try #require(PhotoMaterialLibrary.shared.prepared(path))
        // One pixel of the picture to one of the photo's: 256 px a copy.
        let size = 0.5, px = 1024
        let straight = try Self.straightRepeat(prepared, pixels: px, copies: Double(px) / 256)
        let image = try #require(PatternSwatch.render(Self.photo(path, size: size), baseHex: "#FFFFFF",
                                                       metres: CGSize(width: size * 4, height: size * 4), pixels: px))
        let laid = try #require(SurfaceRepeat.luma(image))
        let a = Self.meanSpread(straight), b = Self.meanSpread(laid.values)
        let ea = Self.edgeEnergy(straight, width: px, height: px)
        let eb = Self.edgeEnergy(laid.values, width: px, height: px)
        print("[repeat] photo mean \(a.mean) -> \(b.mean), spread \(a.spread) -> \(b.spread), edges \(ea) -> \(eb)")
        #expect(abs(b.mean - a.mean) / a.mean < 0.03)
        // Its pieces are the photo itself, but not every part of it shows as
        // often as every other, so the spread is near and not exact.
        #expect(abs(b.spread - a.spread) / a.spread < 0.12, "spread \(a.spread) -> \(b.spread)")
        #expect(abs(eb - ea) / ea < 0.1, "edge energy \(ea) -> \(eb)")
    }

    @Test func varyLaysTheSamePhotoAnotherWay() throws {
        let path = try Self.knottedBoard()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let first = try #require(PatternSwatch.render(Self.photo(path, size: 0.6), baseHex: "#FFFFFF",
                                                      metres: Self.wall, pixels: 320))
        let second = try #require(PatternSwatch.render(Self.photo(path, size: 0.6).varied, baseHex: "#FFFFFF",
                                                       metres: Self.wall, pixels: 320))
        let one = try #require(SurfaceRepeat.luma(first))
        let two = try #require(SurfaceRepeat.luma(second))
        let moved = zip(one.values, two.values).map { Double(abs($0 - $1)) }.reduce(0, +) / Double(one.values.count)
        let a = Self.meanSpread(one.values), b = Self.meanSpread(two.values)
        #expect(moved > 0.03, "Vary changed the picture by \(moved)")
        #expect(abs(a.mean - b.mean) / a.mean < 0.03)
    }

    @Test func aPhotoOfTilesKeepsItsJointsInLine() throws {
        // Light tiles with dark joints every half of the photo: broken up,
        // it still moves only by whole tiles, so every joint runs straight
        // across the wall.
        let path = try PhotoMaterialRenderTests.tiles()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let prepared = try #require(PhotoMaterialLibrary().prepared(path))
        #expect(prepared.grid == SIMD2(0.5, 0.5), "grid \(prepared.grid)")
        let px = 500
        let image = try #require(PatternSwatch.render(Self.photo(path, size: 0.2), baseHex: "#FFFFFF",
                                                       metres: CGSize(width: 1, height: 1), pixels: px))
        let l = try #require(SurfaceRepeat.luma(image))
        var columns = [Double](repeating: 0, count: px)
        for y in 0..<px { for x in 0..<px { columns[x] += Double(l.values[y * px + x]) / Double(px) } }
        let middle = columns.sorted()[px / 2]
        // A joint every 10 cm, about 5 px wide, dark all the way down.
        let dark = columns.filter { $0 < middle * 0.5 }.count
        #expect(dark >= 30, "\(dark) columns are dark all the way down")
        // And no photo without a grid is held to one.
        let board = try Self.knottedBoard()
        defer { try? FileManager.default.removeItem(atPath: board) }
        #expect(PhotoMaterialLibrary().prepared(board)?.grid == .zero)
    }

    @Test func aPhotoOfPlanksKeepsItsRowsStraight() throws {
        // Eight rows of planks with thin joints, their ends anywhere, under
        // grain that is most of the picture: the rows are a grid down it and
        // nothing across it.
        let path = try PhotoMaterialRenderTests.photoFile("planks", 320, 320) { x, y in
            let row = y / 40
            let end = (row * 97) % 320
            let joint = y % 40 < 2 || abs(x - end) < 2
            // Each plank its own grain lines running along it, unrelated to
            // the next, and a little fine speckle.
            let phase = Double((row &* 7919) % 101)
            let lines = sin(Double(y) * (0.7 + 0.15 * Double(row % 3)) + Double(x) * 0.004 + phase)
            var h = UInt32(truncatingIfNeeded: x &* 73_856_093 ^ y &* 19_349_663)
            h = (h ^ (h >> 13)) &* 0x5BD1_E995
            let speckle = Double((h ^ (h >> 15)) % 17) - 8
            let grain = 140 + 22 * lines + speckle
            let v = joint ? 60 : grain
            return (UInt8(v), UInt8(v * 0.75), UInt8(v * 0.5))
        }
        defer { try? FileManager.default.removeItem(atPath: path) }
        let prepared = try #require(PhotoMaterialLibrary().prepared(path))
        #expect(prepared.grid == SIMD2(0, 0.125), "grid \(prepared.grid)")
        // Laid on a floor its joints line up row after row, and nothing
        // inside the rows comes round again.
        let image = try #require(PatternSwatch.render(Self.photo(path, size: 1), baseHex: "#FFFFFF",
                                                       metres: Self.wall, pixels: 960))
        let found = try #require(SurfaceRepeat.strongest(image))
        #expect(found.standout < 0.15, "\(found)")
    }

    // MARK: Wood

    static let boards = MaterialPattern(kind: .stripes, on: .rawWood)
    static let woodHex = NaturalMaterial.rawWood.defaultColorHex

    @Test func woodBoardsShowNoRepeat() throws {
        let image = try #require(PatternSwatch.render(Self.boards, baseHex: Self.woodHex, facing: .floor,
                                                       metres: Self.wall, pixels: 1920))
        MaterialPatternRenderTests.keep(image)
        let found = try #require(SurfaceRepeat.strongest(image))
        print("[repeat] wood boards on a 4 x 3 m floor: \(found)")
        #expect(found.score < 0.3, "\(found)")
    }

    @Test func noKindMadeByCodeRepeats() throws {
        for (kind, material) in [(MaterialPattern.Kind.noise, NaturalMaterial.ceramic), (.cells, .ceramic),
                                 (.rings, .rawWood), (.stripes, .ceramic), (.noise, .rawWood)] {
            let p = MaterialPattern(kind: kind, on: material)
            // A wall big enough for a dozen or more features each way; grain
            // a few millimetres apart on a panel it can be seen on.
            let wide = kind == .rings ? 0.6 : max(4, p.size * p.stretch * 12)
            let image = try #require(PatternSwatch.render(p, baseHex: material.defaultColorHex,
                                                           metres: CGSize(width: wide, height: wide * 0.75),
                                                           pixels: 960))
            let found = try #require(SurfaceRepeat.strongest(image))
            print("[repeat] \(kind) on \(material), \(wide) m wide: \(found)")
            #expect(found.score < 0.3, "\(kind) on \(material): \(found)")
        }
    }

    @Test func everyFaceOfAPartCarriesTheBoards() throws {
        // The front and the side of a part wearing boards laid on it whole
        // (level, along x) show boards and grain as much as its top does, not
        // one flat shade (the front was one shade before).
        var spreads: [Double] = []
        for facing in [PatternSwatch.Facing.floor, .wall, .side] {
            let image = try #require(PatternSwatch.render(Self.boards, baseHex: Self.woodHex, facing: facing,
                                                           metres: CGSize(width: 1, height: 1), pixels: 400))
            MaterialPatternRenderTests.keep(image)
            let l = try #require(SurfaceRepeat.luma(image))
            spreads.append(Self.meanSpread(l.values).spread)
        }
        print("[repeat] spread on the top, front and side: \(spreads)")
        #expect(spreads[0] > 0.01)
        #expect(spreads[1] > spreads[0] * 0.5, "front \(spreads[1]) against top \(spreads[0])")
        #expect(spreads[2] > spreads[0] * 0.5, "side \(spreads[2]) against top \(spreads[0])")
    }

    /// Where the joints cross a line through the middle of a band of boards
    /// on a floor, metres from its left end.
    static func jointsAlongABand(_ pattern: MaterialPattern, band: Int, metres: Double) throws -> [Double] {
        let px = Int(metres * 500)
        let image = try #require(PatternSwatch.render(pattern, baseHex: "#FFFFFF", facing: .floor,
                                                       metres: CGSize(width: metres, height: pattern.size * 4),
                                                       pixels: px, show: .height))
        let l = try #require(SurfaceRepeat.luma(image))
        // Bands run along x; band k's middle is (k + 0.5) sizes away. Away is
        // up the picture, from its middle.
        let y = Int(Double(l.height) / 2 - (Double(band) + 0.5) * pattern.size * 500)
        var joints: [Double] = []
        var inJoint = false
        for x in 0..<l.width {
            let low = l.values[y * l.width + x] < 0.5
            if low && !inJoint { joints.append(Double(x) / 500) }
            inJoint = low
        }
        return joints
    }

    @Test func boardsComeInStaggeredRandomLengths() throws {
        var lengths: [Double] = []
        var starts: [[Double]] = []
        for band in -2...1 {
            let joints = try Self.jointsAlongABand(Self.boards, band: band, metres: 12)
            starts.append(joints)
            lengths += zip(joints.dropFirst(), joints).map { $0 - $1 }
        }
        let shortest = lengths.min() ?? 0, longest = lengths.max() ?? 0
        let mean = lengths.reduce(0, +) / Double(max(lengths.count, 1))
        print("[repeat] board lengths: \(lengths.count) boards, \(shortest) to \(longest) m, mean \(mean)")
        #expect(lengths.count >= 12)
        #expect(shortest >= 0.85 && longest <= 2.5, "lengths \(shortest) to \(longest)")
        #expect(longest - shortest > 0.5, "boards are all one length")
        // Staggered as a floor fitter does it: no end within 15 cm of an end
        // in the row beside it (a tenth of the 1.65 m mean length is 16.5).
        for (a, b) in zip(starts, starts.dropFirst()) {
            for j in a { #expect(!b.contains { abs($0 - j) < 0.15 }, "ends \(j) m line up with the next row's \(b)") }
        }
    }

    @Test func eachBoardIsItsOwnCutOfTheGrain() throws {
        // Grain runs along each board: a line through it is like itself a
        // few centimetres along, unlike itself a few millimetres across; and
        // the board beside it is a different cut.
        let image = try #require(PatternSwatch.render(Self.boards, baseHex: Self.woodHex, facing: .floor,
                                                       metres: CGSize(width: 1, height: 1), pixels: 1000))
        let l = try #require(SurfaceRepeat.luma(image))
        let c = try #require(SurfaceRepeat.correlation(l.values, width: l.width, height: l.height))
        let along = c.at(30, 0), across = c.at(0, 6)
        #expect(along > across + 0.15, "along 3 cm \(along), across 6 mm \(across)")
        // Two neighbouring boards, read down the same stretch of their middles.
        func row(_ metresAway: Double) -> [Float] {
            let y = Int(500 - metresAway * 1000)
            return Array(l.values[(y * l.width + 100)..<(y * l.width + 900)])
        }
        func pearson(_ a: [Float], _ b: [Float]) -> Double {
            let ma = Self.meanSpread(a), mb = Self.meanSpread(b)
            let cov = zip(a, b).map { (Double($0) - ma.mean) * (Double($1) - mb.mean) }.reduce(0, +) / Double(a.count)
            return cov / max(ma.spread * mb.spread, 1e-9)
        }
        let size = Self.boards.size
        for k in 0..<3 {
            let r = pearson(row((Double(k) + 0.5) * size), row((Double(k) + 1.5) * size))
            #expect(abs(r) < 0.5, "boards \(k) and \(k + 1) share a figure: \(r)")
        }
    }

    // MARK: The measure itself

    @Test func theMeasureFindsAPlainRepeatAndNotALongGrainLine() {
        let w = 200, h = 200
        // Spots every 40 px: a repeat.
        var spots = [Float](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w where x % 40 < 6 && y % 40 < 6 { spots[y * w + x] = 1 } }
        let found = SurfaceRepeat.strongest(spots, width: w, height: h)
        #expect((found?.score ?? 0) > 0.6)
        // Lines along x, each its own random brightness: long, not repeating.
        // Seeded, so the run is the same every time: an unseeded draw scored
        // 0.323 once on CI (run 50131588239) and turned main red.
        var rng = RepeatTestRandom(seed: 7)
        var lines = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let v = Float.random(in: 0...1, using: &rng)
            for x in 0..<w { lines[y * w + x] = v }
        }
        #expect((SurfaceRepeat.strongest(lines, width: w, height: h)?.score ?? 1) < 0.3)
        // The spots stand far out of the row they sit on.
        #expect((found?.standout ?? 0) > 0.5, "\(String(describing: found))")
    }

    @Test func evenRowsOfJointsAreLinesNotARepeat() {
        // Planks a row apart with straight joints between and nothing alike
        // inside them: every row step matches all the way along, and no one
        // place matches better than the rest of its row.
        let w = 240, h = 240
        var rng = SystemRandomNumberGenerator()
        var rows = [Float](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            rows[y * w + x] = y % 30 < 3 ? 0 : 0.5 + Float.random(in: -0.2...0.2, using: &rng)
        } }
        let found = SurfaceRepeat.strongest(rows, width: w, height: h)
        #expect((found?.score ?? 0) > 0.3, "the joints line up: \(String(describing: found))")
        #expect((found?.standout ?? 1) < 0.1, "\(String(describing: found))")
    }
}

/// A seeded random source (SplitMix64), the same sequence every run.
private struct RepeatTestRandom: RandomNumberGenerator {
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
