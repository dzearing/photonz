import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Frosted glass is glossy glass you see a soft blur through
/// (`a-solid-can-glow-from-within-in-a-colour-frosted`, the user on
/// 2026-12-12: "glossy but blurred or semi transparent glass, so that the
/// background more diffused", and "the frosted glass shouldn't be textured,
/// just translucent"). A pane stands in front of a white block whose edge
/// runs behind the glass: through the pane the edge is a soft ramp, the
/// face is smooth (no grain), it lets through a dimmed share of the light,
/// and what the face mirrors stays sharp. Measured at 720p.
/// `PHOTONZ_SOLID_DUMP=<folder>` writes the pictures.
@Suite("Frosted glass is glossy and blurs what is behind it", .serialized)
struct FrostedGlassLookTests {

    static let canvas = SolidPrimitiveRenderTests.canvas
    /// (Stood forward, it lands at about 400 to 880 across, 430 to 690 down.)
    static let pane = CGRect(x: 400, y: 300, width: 480, height: 260)
    /// A white block further back, its right edge (x 640) behind the
    /// middle of the pane.
    static let block = CGRect(x: 250, y: 200, width: 390, height: 460)
    /// A bright post in front of the pane, to the right, that its face mirrors.
    static let post = CGRect(x: 900, y: 380, width: 40, height: 330)

    static func scene(_ material: NaturalMaterial?, post withPost: Bool = false,
                      store: ImageStore) throws -> PhotonzDocument {
        var pieces: [Layer] = []
        let white = SolidPrimitive(kind: .box, colorHex: "#8C8C8C", depth: 0.2, roundness: 0,
                                   height: Double(block.height / block.width))
        pieces.append(try SolidPrimitiveRenderTests.layer(white, frame: block, material: .paper, store: store,
                                                         name: "Block"))
        if let material {
            let glass = SolidPrimitive(kind: .box, colorHex: "#E8EEF2", depth: 0.05, roundness: 0.1,
                                       height: Double(pane.height / pane.width))
            var made = try SolidPrimitiveRenderTests.layer(glass, frame: pane, material: material, store: store,
                                                           name: "Pane")
            made.turn3D = LayerTurn3D(rotationY: withPost ? 15 : 0, depth: 150)
            pieces.append(made)
        }
        if withPost {
            let lit = SolidPrimitive(kind: .box, colorHex: "#FFFFFF", depth: 0.2, roundness: 0,
                                     height: Double(post.height / post.width))
            var made = try SolidPrimitiveRenderTests.layer(lit, frame: post, material: .paper, store: store,
                                                           name: "Post")
            made.turn3D = LayerTurn3D(depth: 500)
            pieces.append(made)
        }
        var document = SolidPrimitiveRenderTests.studio(pieces, set: "#101012", floor: "#151517", environment: .studio)
        document.setFloor { $0.gloss = 0 }
        return document
    }

    /// Every pixel's sRGB luma in 8 bit levels, row by row.
    static func levels(_ image: CGImage) -> [[Double]] {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (0..<h).map { y in
            (0..<w).map { x in
                let i = (y * w + x) * 4
                return 0.2126 * Double(bytes[i]) + 0.7152 * Double(bytes[i + 1]) + 0.0722 * Double(bytes[i + 2])
            }
        }
    }

    /// The mean level along x over rows `rows`, from `x0` to `x1`.
    static func profile(_ l: [[Double]], rows: ClosedRange<Int>, from x0: Int, to x1: Int) -> [Double] {
        (x0...x1).map { x in rows.reduce(0.0) { $0 + l[$1][x] } / Double(rows.count) }
    }

    /// How many pixels a step in `p` takes to climb from 10 to 90 per cent
    /// of the way between its ends.
    static func rise(_ p: [Double]) -> Double {
        let n = max(p.count / 10, 3)
        let lo = p.prefix(n).reduce(0, +) / Double(n), hi = p.suffix(n).reduce(0, +) / Double(n)
        let a = lo + 0.1 * (hi - lo), b = lo + 0.9 * (hi - lo)
        let up = hi > lo
        func crossing(_ v: Double) -> Double {
            for i in 1..<p.count where up ? (p[i - 1] < v && p[i] >= v) : (p[i - 1] > v && p[i] <= v) {
                let t = (v - p[i - 1]) / (p[i] - p[i - 1])
                return Double(i - 1) + t
            }
            return 0
        }
        return abs(crossing(b) - crossing(a))
    }

    /// The standard deviation of what a 5 by 5 average leaves in `box`:
    /// the grain, without the slow shading across a face.
    static func grain(_ l: [[Double]], in box: CGRect) -> Double {
        var diffs: [Double] = []
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) {
                var s = 0.0
                for dy in -2...2 { for dx in -2...2 { s += l[y + dy][x + dx] } }
                diffs.append(l[y][x] - s / 25)
            }
        }
        let mean = diffs.reduce(0, +) / Double(diffs.count)
        return sqrt(diffs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(diffs.count))
    }

    static func meanLinear(_ l: [[Double]], in box: CGRect) -> Double {
        func lin(_ v: Double) -> Double { let c = v / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        var s = 0.0, n = 0.0
        for y in Int(box.minY)..<Int(box.maxY) { for x in Int(box.minX)..<Int(box.maxX) { s += lin(l[y][x]); n += 1 } }
        return s / n
    }

    /// The rows the block's edge is read along behind the pane, and above it.
    static let through = 450...510
    static let above = 200...300

    @Test(.filmFrameLight) func whatIsBehindAFrostedPaneIsASoftBlur() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        RealLightMemo.shared.letGo()
        let frosted = try #require(renderer.render(try Self.scene(.frostedGlass, store: store), store: store))
        SolidPrimitiveRenderTests.write(frosted, "frosted-look")
        RealLightMemo.shared.letGo()
        let clear = try #require(renderer.render(try Self.scene(.clearGlass, store: store), store: store))
        SolidPrimitiveRenderTests.write(clear, "frosted-look-clear")
        let f = Self.levels(frosted), c = Self.levels(clear)
        let direct = Self.rise(Self.profile(f, rows: Self.above, from: 560, to: 720))
        let throughClear = Self.rise(Self.profile(c, rows: Self.through, from: 540, to: 740))
        let throughFrost = Self.rise(Self.profile(f, rows: Self.through, from: 540, to: 740))
        print(String(format: "[frost] block edge 10-90%%: seen straight %.1f px, through clear %.1f px, through frosted %.1f px",
                     direct, throughClear, throughFrost))
        #expect(direct < 4, "the edge seen straight is sharp")
        #expect(throughFrost >= 20, "through frosted glass the edge is blurred to at least 20 px")
    }

    @Test func aFrostedPaneIsSmoothAndLetsThroughADimmedView() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        RealLightMemo.shared.letGo()
        let frosted = try #require(renderer.render(try Self.scene(.frostedGlass, store: store), store: store))
        RealLightMemo.shared.letGo()
        let bare = try #require(renderer.render(try Self.scene(nil, store: store), store: store))
        SolidPrimitiveRenderTests.write(bare, "frosted-look-bare")
        let f = Self.levels(frosted), b = Self.levels(bare)
        // The block's face through the pane, clear of its edge and the pane's.
        let face = CGRect(x: 440, y: 450, width: 140, height: 60)
        let grainBlock = Self.grain(f, in: face)
        // And the dark set through it, right of the edge.
        let dark = CGRect(x: 720, y: 450, width: 130, height: 60)
        let grainDark = Self.grain(f, in: dark)
        let share = Self.meanLinear(f, in: face) / Self.meanLinear(b, in: face)
        print(String(format: "[frost] grain on the face: over the block %.2f levels, over the dark %.2f; lets through %.0f%%",
                     grainBlock, grainDark, share * 100))
        #expect(grainBlock < 2, "no grain on the face over the block")
        #expect(grainDark < 2, "no grain on the face over the dark")
        #expect(share >= 0.4 && share <= 0.7, "a dimmed view through, not clear and not opaque")
    }

    @Test func whatTheFaceMirrorsStaysSharp() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        RealLightMemo.shared.letGo()
        let frosted = try #require(renderer.render(try Self.scene(.frostedGlass, post: true, store: store), store: store))
        SolidPrimitiveRenderTests.write(frosted, "frosted-look-mirror")
        RealLightMemo.shared.letGo()
        let clear = try #require(renderer.render(try Self.scene(.clearGlass, post: true, store: store), store: store))
        SolidPrimitiveRenderTests.write(clear, "frosted-look-mirror-clear")
        // The pane, swung toward the post, mirrors the post's edge as a thin
        // bright upright line near x 617, rows 465 to 510, on clear glass
        // and frosted alike; through frosted glass nothing that thin is left.
        let f = Self.levels(frosted), c = Self.levels(clear)
        let onFrost = Self.line(Self.profile(f, rows: 470...505, from: 600, to: 635))
        let onClear = Self.line(Self.profile(c, rows: 470...505, from: 600, to: 635))
        print(String(format: "[frost] the mirrored edge: on frosted %.1f levels over the face, %.1f px wide; on clear %.1f levels, %.1f px",
                     onFrost.height, onFrost.width, onClear.height, onClear.width))
        #expect(onFrost.height >= 6, "the frosted face mirrors the post's edge")
        #expect(onFrost.width < 3, "and the mirrored edge is sharp, under 3 px")
    }

    /// A pane standing on the floor, lit from behind and low: light thrown
    /// through the glass lands on the floor under the slab, just behind its
    /// face. It was drawn on the face's lowest pixels as sparkles (the user
    /// on the glass pane test, 2026-12-12: "what are the weird artifacts at
    /// the bottom of the pane"), since only its depth was checked.
    @Test func aPaneOnTheFloorHasNoSparklesAtItsFoot() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let glass = SolidPrimitive(kind: .box, colorHex: "#E8EEF2", depth: 0.2, roundness: 0,
                                   height: Double(Self.pane.height / Self.pane.width))
        var made = try SolidPrimitiveRenderTests.layer(glass, frame: Self.pane, material: .frostedGlass, store: store,
                                                       name: "Pane")
        made.turn3D = LayerTurn3D(depth: 150)
        var document = SolidPrimitiveRenderTests.studio([made], set: "#101012", floor: "#3A3A3C", environment: nil)
        document.setLightKind(.omni)
        document.light?.softness = 0.12
        document.setFloor { $0.gloss = 0 }
        RealLightMemo.shared.letGo()
        let image = try #require(renderer.render(document, store: store))
        SolidPrimitiveRenderTests.write(image, "frosted-foot")
        let l = Self.levels(image)
        let sparkle = Self.grain(l, in: Self.footBand)
        print(String(format: "[frost] grain on the pane's face just above its foot: %.2f levels", sparkle))
        #expect(sparkle < 2, "the face is smooth down to the floor, no sparkles at its foot")
    }
    /// The face's lowest rows, just above the floor line at row 560: 8 to
    /// 11 levels of sparkle before the fix, 0.2 on the face above.
    static let footBand = CGRect(x: 420, y: 544, width: 440, height: 12)

    /// The brightest line in profile `p`: how far it stands over the
    /// profile's middling level, and its width at half that height.
    static func line(_ p: [Double]) -> (height: Double, width: Double) {
        let base = p.sorted()[p.count / 2]
        guard let top = p.indices.max(by: { p[$0] < p[$1] }) else { return (0, 0) }
        let height = p[top] - base, half = base + height / 2
        var lo = Double(top), hi = Double(top)
        var i = top
        while i > 0, p[i - 1] > half { i -= 1 }
        if i > 0 { lo = Double(i - 1) + (half - p[i - 1]) / (p[i] - p[i - 1]) } else { lo = 0 }
        i = top
        while i < p.count - 1, p[i + 1] > half { i += 1 }
        if i < p.count - 1 { hi = Double(i) + (p[i] - half) / (p[i] - p[i + 1]) } else { hi = Double(p.count - 1) }
        return (height, hi - lo)
    }
}
