import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Each species is its own wood and each cut shows what that cut shows: plain
/// sawn arches, quarter sawn oak's ray flecks, rift's straight lines, end
/// grain's rings, pine's knots, bamboo's nodes
/// (`realistic-wood-species-grain-cuts-and-finishes-p`).
@Suite("Wood species render", .serialized)
struct WoodRenderTests {

    static func boards(_ species: WoodSpecies, cut: WoodCut = .plain, figure: WoodFigure = .none,
                       knots: Double? = nil, seed: Int = 3) -> MaterialPattern {
        var change = MaterialPattern.Change()
        change.species = species
        change.cut = cut
        change.figure = figure
        change.knots = knots
        change.seed = seed
        return change.applied(to: nil, on: .rawWood)
    }

    /// A sample board's worth of floor, 60 by 45 cm, a pixel a third of a
    /// millimetre.
    static let sample = CGSize(width: 0.6, height: 0.45)

    static func render(_ p: MaterialPattern, metres: CGSize = sample, pixels: Int = 1200,
                       name: String? = nil) throws -> (values: [Float], width: Int, height: Int) {
        let image = try #require(PatternSwatch.render(p, baseHex: "#C9A27A", facing: .floor, metres: metres,
                                                       pixels: pixels))
        if let name { keep(image, name) }
        let l = try #require(SurfaceRepeat.luma(image))
        return (l.values, l.width, l.height)
    }

    /// Writes `image` as `<name>.png` into `PHOTONZ_WOOD_SHOTS` when it is set.
    static func keep(_ image: CGImage, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_WOOD_SHOTS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, image, nil)
        CGImageDestinationFinalize(d)
    }

    static func luma(_ hex: String) -> Float {
        let c = LitMaterial(colorHex: hex).rgb
        let y: Double = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
        return Float(y)
    }

    static func mean(_ v: [Float]) -> Float { v.reduce(0, +) / Float(max(v.count, 1)) }

    /// The share of pixels with luma above `t`.
    static func above(_ v: [Float], _ t: Float) -> Double { Double(v.filter { $0 > t }.count) / Double(max(v.count, 1)) }
    static func below(_ v: [Float], _ t: Float) -> Double { Double(v.filter { $0 < t }.count) / Double(max(v.count, 1)) }

    @Test func everySpeciesDrawsAndEachLooksItsOwn() throws {
        var means: [WoodSpecies: Float] = [:]
        for s in WoodSpecies.allCases {
            let l = try Self.render(Self.boards(s), pixels: 600, name: "species-\(s.rawValue)")
            means[s] = Self.mean(l.values)
            // Grain, not a flat colour.
            #expect(MaterialRepeatTests.meanSpread(l.values).spread > 0.015, "\(s) is flat")
        }
        print("[wood] mean luma: \(means.sorted { $0.value < $1.value }.map { "\($0.key.rawValue) \($0.value)" })")
        #expect((means[.walnut] ?? 1) < (means[.maple] ?? 0) * 0.6, "walnut against maple")
        #expect((means[.mahogany] ?? 1) < (means[.birch] ?? 0) * 0.7)
    }

    @Test func plainSawnArchesWhereQuarterSawnRunsStraight() throws {
        // Blurred to 4 mm, which takes the fibres out and leaves the grain: how
        // much it changes across the boards beside along them. A quarter sawn
        // board's lines run on; a plain sawn one's arches turn away.
        func straight(_ cut: WoodCut) throws -> Double {
            var total = 0.0
            for seed in 0..<3 {
                let l = try Self.render(Self.boards(.redOak, cut: cut, knots: 0, seed: seed),
                                        metres: CGSize(width: 0.6, height: 0.6), pixels: 600,
                                        name: seed == 0 ? "cut-\(cut.rawValue)-red-oak" : nil)
                let n = 150
                var small = [Float](repeating: 0, count: n * n)
                for y in 0..<600 { for x in 0..<600 { small[y / 4 * n + x / 4] += l.values[y * 600 + x] / 16 } }
                total += WoodFloorRenderTests.levelness((small, n, n), x: 1..<(n - 1), y: 1..<(n - 1))
            }
            return total / 3
        }
        let plain = try straight(.plain), quarter = try straight(.quarter)
        print("[wood] change across the grain beside along it: plain \(plain), quarter \(quarter)")
        #expect(quarter > plain * 1.15)
    }

    /// The share of a white oak board's pixels that its rays make paler:
    /// drawn with the species' rays, then with them off.
    /// `lift` is how far the face stands out from the part's middle, and
    /// `timber` the plank it is, if it is one.
    static func fleckShare(_ cut: WoodCut, lift: Double = 0, timber: MaterialPlacement.Timber? = nil) throws -> Double {
        let p = Self.boards(.whiteOak, cut: cut, knots: 0)
        var place = MaterialPlacement()
        place.timber = timber
        let with = MaterialPatternShader.entries(p, placement: place)
        var without = with
        without[6].z = 0
        func draw(_ e: [SIMD4<Float>], _ name: String?) throws -> [Float] {
            let image = try #require(PatternSwatch.render(entries: e, baseHex: "#C9A27A", facing: .floor,
                                                           metres: Self.sample, pixels: 1200, lift: lift))
            if let name { Self.keep(image, name) }
            return try #require(SurfaceRepeat.luma(image)).values
        }
        let a = try draw(with, "flecks-\(cut.rawValue)-\(lift)-\(timber == nil ? "boards" : "plank")"), b = try draw(without, nil)
        let n = WoodSpecies.whiteOak.numbers
        let step = (Self.luma(n.lightHex) - Self.luma(n.darkHex)) * 0.15
        return Double(zip(a, b).filter { $0 - $1 > step }.count) / Double(a.count)
    }

    @Test func quarterSawnOakShowsRayFlecksAndRiftDoesNot() throws {
        let quarter = try Self.fleckShare(.quarter), rift = try Self.fleckShare(.rift)
        let plain = try Self.fleckShare(.plain)
        print("[wood] share made paler by rays, white oak: quarter \(quarter), rift \(rift), plain \(plain)")
        #expect(quarter > 0.04, "quarter sawn white oak shows few flecks")
        #expect(quarter > rift * 3)
        #expect(quarter > plain * 3)
    }

    /// The same on a real part, whose face stands out from its middle: a
    /// floor 2 cm thick, one 4 cm, and a single plank.
    @Test(arguments: [0.004, 0.01, 0.02])
    func theFlecksAreOnAPartsFaceHoweverThickItIs(lift: Double) throws {
        let plank = MaterialPlacement.Timber(along: Vec3(1, 0, 0), across: Vec3(0, 0, 1), facing: Vec3(0, 1, 0),
                                             half: Vec3(0.5, lift, 0.15))
        for timber in [nil, plank] {
            let quarter = try Self.fleckShare(.quarter, lift: lift, timber: timber)
            let rift = try Self.fleckShare(.rift, lift: lift, timber: timber)
            print("[wood] rays \(lift) m out, \(timber == nil ? "boards" : "plank"): quarter \(quarter), rift \(rift)")
            #expect(quarter > 0.03, "\(lift) \(timber == nil ? "boards" : "plank")")
            #expect(quarter > rift * 3, "\(lift) \(timber == nil ? "boards" : "plank")")
        }
    }

    @Test func knotsAreDarkEyesAClearGradeHasNone() throws {
        let n = WoodSpecies.pine.numbers
        // Darker than the darkest late wood.
        let knotLine = Self.luma(n.darkHex) * 0.85
        func darkShare(_ knots: Double) throws -> Double {
            var total = 0.0
            for seed in 0..<3 {
                let l = try Self.render(Self.boards(.pine, knots: knots, seed: seed),
                                        metres: CGSize(width: 2, height: 1.2), pixels: 1000,
                                        name: seed == 0 ? "knots-\(knots)-pine" : nil)
                total += Self.below(l.values, knotLine)
            }
            return total / 3
        }
        let knotty = try darkShare(1), clear = try darkShare(0)
        print("[wood] knot share, pine: knotty \(knotty), clear \(clear)")
        #expect(knotty > 0.000_05)
        #expect(knotty > clear * 4)
    }

    @Test func endGrainShowsRingsEveryWay() throws {
        // A plain board's grain runs one way; an end grain block's rings
        // curve, so it is about as like itself across as along.
        func ratio(_ cut: WoodCut) throws -> Double {
            let l = try Self.render(Self.boards(.whiteOak, cut: cut, knots: 0),
                                    metres: CGSize(width: 0.4, height: 0.4), pixels: 800,
                                    name: "end-\(cut.rawValue)-white-oak")
            let c = try #require(SurfaceRepeat.correlation(l.values, width: l.width, height: l.height))
            return Double(c.at(20, 0) - c.at(0, 20))
        }
        let plain = try ratio(.plain), end = try ratio(.end)
        print("[wood] along minus across at 1 cm: plain \(plain), end \(end)")
        #expect(plain > end + 0.2)
    }

    @Test func bambooHasNodesAcrossItsStrips() throws {
        // A node is a dark band across a strip: down a strip's middle the
        // darkest stretch stands well below the strip's own run.
        let l = try Self.render(Self.boards(.bamboo), metres: CGSize(width: 1.2, height: 0.3), pixels: 1200,
                                name: "bamboo")
        let n = WoodSpecies.bamboo.numbers
        let line = Self.luma(n.darkHex) + (Self.luma(n.lightHex) - Self.luma(n.darkHex)) * 0.4
        #expect(Self.below(l.values, line) > 0.003, "no dark nodes")
    }

    @Test func figuresDrawAndDifferFromPlain() throws {
        let plain = try Self.render(Self.boards(.maple, cut: .quarter, knots: 0), pixels: 600, name: "figure-none-maple")
        for f in [WoodFigure.curly, .burl] {
            let l = try Self.render(Self.boards(.maple, cut: .quarter, figure: f, knots: 0), pixels: 600,
                                    name: "figure-\(f.rawValue)-maple")
            let diff = zip(l.values, plain.values).map { abs($0 - $1) }.reduce(0, +) / Float(l.values.count)
            #expect(diff > 0.01, "\(f) looks like plain maple: \(diff)")
        }
    }

    @Test func boardsWithASpeciesStillShowNoRepeat() throws {
        for s in [WoodSpecies.whiteOak, .pine, .walnut] {
            let image = try #require(PatternSwatch.render(Self.boards(s), baseHex: "#C9A27A", facing: .floor,
                                                           metres: CGSize(width: 4, height: 3), pixels: 1600))
            Self.keep(image, "floor-\(s.rawValue)")
            let found = try #require(SurfaceRepeat.strongest(image))
            print("[wood] repeat \(s): \(found)")
            #expect(found.score < 0.3, "\(s): \(found)")
        }
    }

    @Test func ringsOfASpeciesDrawOnAWholePart() throws {
        var change = MaterialPattern.Change()
        change.kind = .rings
        change.species = .douglasFir
        let p = change.applied(to: nil, on: .rawWood)
        let l = try Self.render(p, metres: CGSize(width: 0.6, height: 0.3), pixels: 900, name: "rings-douglas-fir")
        #expect(MaterialRepeatTests.meanSpread(l.values).spread > 0.03)
    }

    @Test func theSpeciesEntriesPackItsPaleWoodExactly() {
        let p = Self.boards(.cherry)
        let e = MaterialPatternShader.entries(p, placement: nil)
        #expect(e.count == MaterialPatternShader.stride)
        let packed = Int(e[7].w)
        #expect(packed - 1 == Int(WoodSpecies.cherry.numbers.lightHex.dropFirst(), radix: 16))
        #expect(e[6].x > 0, "grain spacing")
        // No species: the last entry is empty, as before.
        let plain = MaterialPatternShader.entries(MaterialPattern(kind: .stripes, on: .rawWood), placement: nil)
        #expect(plain[7] == .zero)
    }
}
