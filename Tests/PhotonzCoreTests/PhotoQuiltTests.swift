import Foundation
import Testing
@testable import PhotonzCore

/// A photo laid over more than it covers is laid as whole pieces of it, joined
/// where they agree (`PhotoQuilt`): nothing is blended, joints stay in line,
/// and cells meet whichever way they fall
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Photo laid in pieces")
struct PhotoQuiltTests {

    /// Which of its two a side is, at random from its place, as the shader
    /// draws it.
    static func side(_ upright: Bool, _ i: Int, _ j: Int) -> Int {
        var h = UInt32(truncatingIfNeeded: i &* 73_856_093 ^ j &* 19_349_663 ^ (upright ? 83_492_791 : 12_345))
        h = (h ^ (h >> 13)) &* 0x5BD1_E995
        return Int((h ^ (h >> 15)) & 1)
    }

    /// Soft blobs a dozen pixels across: stone, plaster.
    static func blobs(_ w: Int, _ h: Int) -> PhotoPixels {
        func hash(_ x: Int, _ y: Int) -> Float {
            var h = UInt32(truncatingIfNeeded: x &* 73_856_093 ^ y &* 19_349_663)
            h = (h ^ (h >> 13)) &* 0x5BD1_E995
            return Float((h ^ (h >> 15)) % 1000) / 1000
        }
        func smooth(_ x: Float, _ y: Float) -> Float {
            let i = Int(x.rounded(.down)), j = Int(y.rounded(.down))
            let u = x - Float(i), v = y - Float(j)
            let a = u * u * (3 - 2 * u), b = v * v * (3 - 2 * v)
            return (hash(i, j) * (1 - a) + hash(i + 1, j) * a) * (1 - b) + (hash(i, j + 1) * (1 - a) + hash(i + 1, j + 1) * a) * b
        }
        var rgb: [Float] = []
        for y in 0..<h {
            for x in 0..<w {
                let v = 0.15 + 0.6 * smooth(Float(x) / 12, Float(y) / 12)
                rgb += [v, v * 0.9, v * 0.8]
            }
        }
        return PhotoPixels(width: w, height: h, rgb: rgb)
    }

    /// `photo` laid `times` over by its quilt.
    static func laid(_ photo: PhotoPixels, _ quilt: PhotoQuilt, times: Int) -> PhotoPixels {
        let w = photo.width * times, h = photo.height * times
        var out = PhotoPixels(width: w, height: h, rgb: [Float](repeating: 0, count: w * h * 3))
        for y in 0..<h {
            for x in 0..<w {
                let s = quilt.source(x, y, side: side)
                let c = photo.at(s.at.x, s.at.y), i = (y * w + x) * 3
                out.rgb[i] = c.x; out.rgb[i + 1] = c.y; out.rgb[i + 2] = c.z
            }
        }
        return out
    }

    /// Whether `b` is the photo's next pixel after `a`, `dx`, `dy` further on
    /// the laid surface, in the same piece.
    static func runsOn(_ a: (at: SIMD2<Int>, turned: Bool), _ b: (at: SIMD2<Int>, turned: Bool), _ dx: Int, _ dy: Int) -> Bool {
        let way = a.turned ? -1 : 1
        return a.turned == b.turned && b.at == SIMD2(a.at.x + way * dx, a.at.y + way * dy)
    }

    @Test func aPhotoLitFromOneSideIsNeverTurnedRound() throws {
        // Speckle has no top; blocks with a bright upper edge and a shadow
        // under them do, and turned round they would look lit from below.
        let even = try #require(PhotoQuilt.make(Self.blobs(160, 120)))
        #expect(even.moves.joined().contains { $0.turned })
        var lit = Self.blobs(160, 120)
        for y in 0..<120 {
            for x in 0..<160 {
                let edge = y % 23 < 2 ? Float(0.95) : y % 23 > 14 ? 0.05 + 0.1 * Float(22 - y % 23) / 8 : nil
                if let edge { for c in 0..<3 { lit.rgb[(y * 160 + x) * 3 + c] = edge } }
            }
        }
        #expect(!(try #require(PhotoQuilt.make(lit))).moves.joined().contains { $0.turned })
    }

    @Test func everyPlaceShowsAPixelInsideThePhoto() throws {
        for (w, h) in [(64, 48), (160, 96), (48, 200), (16, 16), (300, 40)] {
            let photo = Self.blobs(w, h)
            let q = try #require(PhotoQuilt.make(photo))
            #expect(q.maps.count == 20 && q.moves.count == 20)
            #expect(q.cellWidth % 2 == 0 && q.cellHeight % 2 == 0)
            for y in stride(from: -2 * h, to: 2 * h, by: 1) {
                for x in stride(from: -2 * w, to: 2 * w, by: 1) {
                    let s = q.source(x, y, side: Self.side).at
                    guard s.x >= 0, s.y >= 0, s.x < w, s.y < h else {
                        Issue.record("\(w) by \(h): place \(x), \(y) shows \(s)")
                        return
                    }
                }
            }
        }
    }

    @Test func cellsMeetWhicheverWayTheyFall() throws {
        // Two cells with the same side show the same photo either side of it:
        // where they meet, the pixel past the edge is the one the piece had
        // next, so no cell's edge is a line.
        let photo = Self.blobs(160, 120)
        let q = try #require(PhotoQuilt.make(photo))
        var kept = 0, all = 0
        for j in -3..<3 {
            for i in -3..<3 {
                for y in 0..<q.cellHeight {
                    let a = q.source(i * q.cellWidth - 1, j * q.cellHeight + y, side: Self.side)
                    let b = q.source(i * q.cellWidth, j * q.cellHeight + y, side: Self.side)
                    all += 1
                    if Self.runsOn(a, b, 1, 0) { kept += 1 }
                }
                for x in 0..<q.cellWidth {
                    let a = q.source(i * q.cellWidth + x, j * q.cellHeight - 1, side: Self.side)
                    let b = q.source(i * q.cellWidth + x, j * q.cellHeight, side: Self.side)
                    all += 1
                    if Self.runsOn(a, b, 0, 1) { kept += 1 }
                }
            }
        }
        #expect(Double(kept) / Double(all) > 0.95, "\(kept) of \(all) edge pixels run on")
    }

    @Test func theCutsAreNoStrongerThanThePhotosOwnDetail() throws {
        // Against a straight repeat of the same photo, whose edges are lines.
        let photo = Self.blobs(160, 120)
        let q = try #require(PhotoQuilt.make(photo))
        func step(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { let d = a - b; return (d * d).sum().squareRoot() }
        var inside: [Float] = [], cuts: [Float] = [], straight: [Float] = []
        for y in 0..<360 {
            for x in 0..<480 {
                let a = q.source(x, y, side: Self.side), b = q.source(x + 1, y, side: Self.side)
                let s = step(photo.at(a.at.x, a.at.y), photo.at(b.at.x, b.at.y))
                if Self.runsOn(a, b, 1, 0) { inside.append(s) } else { cuts.append(s) }
            }
        }
        for y in 0..<120 { straight.append(step(photo.at(159, y), photo.at(0, y))) }
        func mean(_ v: [Float]) -> Float { v.reduce(0, +) / Float(max(v.count, 1)) }
        #expect(!cuts.isEmpty)
        #expect(mean(cuts) < mean(straight) * 0.4, "cuts \(mean(cuts)), a straight repeat \(mean(straight)), inside \(mean(inside))")
        #expect(cuts.count * 20 < inside.count, "\(cuts.count) cut steps among \(inside.count)")
    }

    @Test func laidItKeepsThePhotosColourAndSpread() throws {
        let photo = Self.blobs(160, 120)
        let laid = Self.laid(photo, try #require(PhotoQuilt.make(photo)), times: 3)
        let a = TileablePhoto.mean(photo), b = TileablePhoto.mean(laid)
        for i in 0..<3 { #expect(abs(a[i] - b[i]) < 0.03, "\(a) \(b)") }
        #expect(abs(TileablePhoto.spread(laid) / TileablePhoto.spread(photo) - 1) < 0.1)
    }

    @Test func aTiledFloorsJointsStayInLine() throws {
        let photo = PhotoMaterialTests.tiles(128, 128, pitch: 32)
        let q = try #require(PhotoQuilt.make(photo, grid: SIMD2(0.25, 0.25)))
        let laid = Self.laid(photo, q, times: 3)
        // A row through the middle of the tiles is dark only at the joints,
        // and the same columns are dark in every row of tiles.
        var dark = [Int](repeating: 0, count: laid.width)
        for y in 0..<laid.height { for x in 0..<laid.width where laid.at(x, y).x < 0.3 { dark[x] += 1 } }
        let whole = dark.filter { $0 > laid.height * 9 / 10 }.count
        #expect(whole >= laid.width / 32, "\(whole) columns dark all the way down")
        let stray = dark.filter { $0 > laid.height / 5 && $0 < laid.height * 8 / 10 }.count
        #expect(stray <= laid.width / 32, "\(stray) columns dark part of the way")
    }

    @Test func boardsOfOddWidthsAreNeverBrokenAcross() throws {
        // Boards 31, 45, 38, 27 and 51 wide, each its own shade, with a joint
        // between: seen anywhere up the wall, a column stays in its board.
        let widths = [31, 45, 38, 27, 51], shades: [Float] = [0.5, 0.35, 0.6, 0.42, 0.3]
        let w = widths.reduce(0, +), h = 128
        let grain = Self.blobs(w, h)
        var photo = PhotoPixels(width: w, height: h, rgb: [Float](repeating: 0, count: w * h * 3))
        for y in 0..<h {
            var x = 0
            for (n, wide) in widths.enumerated() {
                for k in 0..<wide {
                    let v = k < 2 ? 0.03 : shades[n] + 0.1 * (grain.at(x, y).x - 0.4)
                    let i = (y * w + x) * 3
                    photo.rgb[i] = v; photo.rgb[i + 1] = v * 0.7; photo.rgb[i + 2] = v * 0.4
                    x += 1
                }
            }
        }
        let laid = Self.laid(photo, try #require(PhotoQuilt.make(photo)), times: 3)
        var dark = [Int](repeating: 0, count: laid.width)
        for y in 0..<laid.height { for x in 0..<laid.width where laid.at(x, y).x < 0.1 { dark[x] += 1 } }
        let stray = dark.filter { $0 > laid.height / 20 && $0 < laid.height * 9 / 10 }.count
        #expect(stray <= 6, "\(stray) columns are joint for part of the way")
        #expect(dark.filter { $0 >= laid.height * 9 / 10 }.count >= 20)
        // Lying down they are laid the same way turned.
        let q = try #require(PhotoQuilt.make(photo.turnedOver)), upright = try #require(PhotoQuilt.make(photo))
        #expect(upright.columnsRunOn && !upright.rowsRunOn && q.rowsRunOn && !q.columnsRunOn)
        let level = Self.laid(photo.turnedOver, q, times: 3).turnedOver
        dark = [Int](repeating: 0, count: level.width)
        for y in 0..<level.height { for x in 0..<level.width where level.at(x, y).x < 0.1 { dark[x] += 1 } }
        #expect(dark.filter { $0 > level.height / 20 && $0 < level.height * 9 / 10 }.count <= 6)
        // And a part no bigger than the photo shows its boards whole.
        #expect(Self.whole(photo, upright, share: 0.72) == 1)
        #expect(Self.whole(photo.turnedOver, q, share: 0.72) == 1)
    }

    /// How much of the middle of the laid surface, `share` of the photo across
    /// and down, is one piece of the photo as it is.
    static func whole(_ photo: PhotoPixels, _ q: PhotoQuilt, share: Double) -> Double {
        let x1 = Int(Double(photo.width) * share / 2), y1 = Int(Double(photo.height) * share / 2)
        let middle = q.source(0, 0, side: side).at
        var kept = 0, all = 0
        for y in -y1..<y1 {
            for x in -x1..<x1 {
                all += 1
                let s = q.source(x, y, side: side)
                if !s.turned, s.at == middle &+ SIMD2(x, y) { kept += 1 }
            }
        }
        return Double(kept) / Double(max(all, 1))
    }

    @Test func aPartNoBiggerThanThePhotoShowsItWhole() throws {
        // Round the middle of a face the photo lies unbroken, nine tenths of
        // it across and down, so a part that size shows no join and nothing
        // twice; the pieces begin past it.
        let photo = Self.blobs(160, 120)
        let q = try #require(PhotoQuilt.make(photo))
        #expect(Self.whole(photo, q, share: 0.88) == 1)
        #expect(abs(q.source(0, 0, side: Self.side).at.x - 80) <= 1 && abs(q.source(0, 0, side: Self.side).at.y - 60) <= 1)
        // Past it there is more than the photo: no hole and no straight edge.
        #expect(Self.whole(photo, q, share: 1.3) < 0.75)
        var cuts: [Int] = []
        for y in -40..<40 { if let x = (0..<120).first(where: { !Self.runsOn(q.source($0, y, side: Self.side), q.source($0 + 1, y, side: Self.side), 1, 0) }) { cuts.append(x) } }
        #expect(cuts.count == 80 && Set(cuts).count >= 3, "its edge wanders: \(Set(cuts))")
        // Tiles too, their joints still in step with the pieces round them.
        let tiles = PhotoMaterialTests.tiles(128, 128, pitch: 32), laid = try #require(PhotoQuilt.make(tiles, grid: SIMD2(0.25, 0.25)))
        #expect(Self.whole(tiles, laid, share: 0.7) == 1)
        #expect(laid.source(0, 0, side: Self.side).at == SIMD2(64, 64), "square on the middle of the face")
    }

    @Test func theSamePhotoIsAlwaysCutTheSameWay() throws {
        let photo = Self.blobs(96, 80)
        #expect(PhotoQuilt.make(photo) == PhotoQuilt.make(photo))
        #expect(PhotoQuilt.make(PhotoPixels(width: 8, height: 8, rgb: [Float](repeating: 0.5, count: 192))) == nil)
        #expect(PhotoQuilt.make(PhotoPixels(width: 40, height: 40, rgb: [0.1])) == nil)
    }

    @Test func thePiecesReadBackFromAPicturesBytes() throws {
        let q = try #require(PhotoQuilt.make(Self.blobs(120, 90)))
        let width = q.sheetWidth + 7
        var bytes = [UInt8](repeating: 255, count: width * q.sheetHeight * 4)
        q.write(into: &bytes, width: width, atX: 7)
        #expect(stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 }, "a clear pixel would lose its colours")
        for kind in 0..<20 {
            for n in 0..<10 {
                for (way, by) in [q.moves[kind][n].x, q.moves[kind][n].y].enumerated() {
                    let k = (kind * 10 + n) * 2 + way, i = ((k / q.sheetWidth) * width + 7 + k % q.sheetWidth) * 4
                    #expect(Int(bytes[i]) * 256 + Int(bytes[i + 1]) - 32768 == Int(by))
                    #expect((bytes[i + 2] == 255) == q.moves[kind][n].turned)
                }
            }
            for y in stride(from: 0, to: q.mapHeight, by: 3) {
                for x in 0..<q.mapWidth {
                    let i = ((q.moveRows + y) * width + 7 + (kind / 6) * q.mapWidth + x) * 4 + kind % 6 / 2
                    let piece = kind % 6 % 2 == 0 ? bytes[i] & 15 : bytes[i] >> 4
                    #expect(piece == q.maps[kind][y * q.mapWidth + x])
                }
            }
        }
    }
}
