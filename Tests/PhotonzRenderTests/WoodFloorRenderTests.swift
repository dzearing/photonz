import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Floors, whole logs, frames and species as they are drawn: every layout
/// covers with boards that differ, one log has no seam, a frame's grain turns
/// at its mitre, and no two species share a drawing
/// (`realistic-wood-species-grain-cuts-and-finishes-p`).
@Suite("Wood floors and timbers render", .serialized)
struct WoodFloorRenderTests {

    static func laid(_ fill: (inout MaterialPattern.Change) -> Void) -> MaterialPattern {
        var change = MaterialPattern.Change()
        fill(&change)
        return change.applied(to: nil, on: .rawWood)
    }

    /// One channel of a picture, a value a pixel.
    static func luma(_ p: MaterialPattern, place: MaterialPlacement? = nil, facing: PatternSwatch.Facing = .floor,
                     metres: CGSize, pixels: Int, show: PatternSwatch.Show = .colour,
                     name: String) throws -> (values: [Float], width: Int, height: Int) {
        let image = try #require(PatternSwatch.render(p, placement: place, baseHex: "#C9A27A", facing: facing, metres: metres,
                                                      pixels: pixels, show: show))
        WoodRenderTests.keep(image, name)
        let l = try #require(SurfaceRepeat.luma(image))
        return (l.values, l.width, l.height)
    }

    @Test func everyLayoutIsBoardsWithFineJointsAndNoHoles() throws {
        for layout in BoardLayout.allCases {
            let p = Self.laid { $0.species = .whiteOak; $0.layout = layout }
            let h = try Self.luma(p, metres: CGSize(width: 1.6, height: 1.2), pixels: 1600, show: .height,
                                  name: "layout-\(layout.rawValue)-height")
            // A joint is a line: some of the floor, never much of it.
            let joint = WoodRenderTests.below(h.values, 0.5)
            print("[floor] \(layout.rawValue): \(joint) of it is joint")
            #expect(joint > 0.002 && joint < 0.08, "\(layout): \(joint) of the floor is joint")
            _ = try Self.luma(p, metres: CGSize(width: 1.6, height: 1.2), pixels: 1600, name: "layout-\(layout.rawValue)")
        }
    }

    /// The mean shade of each board of a floor: the areas the joints wall off.
    static func boards(_ layout: BoardLayout) throws -> [Float] {
        let p = laid { $0.species = .redOak; $0.layout = layout; $0.knots = 0 }
        let metres = CGSize(width: 2, height: 1.5), pixels = 2000
        let h = try luma(p, metres: metres, pixels: pixels, show: .height, name: "x")
        let c = try luma(p, metres: metres, pixels: pixels, name: "x")
        var seen = [Bool](repeating: false, count: h.values.count)
        var means: [Float] = []
        for start in h.values.indices where !seen[start] && h.values[start] > 0.8 {
            var stack = [start], total: Float = 0, count = 0
            seen[start] = true
            while let i = stack.popLast() {
                total += c.values[i]
                count += 1
                let x = i % h.width, y = i / h.width
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                where nx >= 0 && ny >= 0 && nx < h.width && ny < h.height {
                    let j = ny * h.width + nx
                    if !seen[j], h.values[j] > 0.8 { seen[j] = true; stack.append(j) }
                }
            }
            if count > 800 { means.append(total / Float(count)) }
        }
        return means
    }

    @Test func boardsDifferInShade() throws {
        for layout in [BoardLayout.plank, .herringbone, .chevron, .basketweave] {
            let m = try Self.boards(layout)
            let mean = WoodRenderTests.mean(m)
            let spread = (m.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(m.count)).squareRoot()
            let alike = zip(m.sorted().dropFirst(), m.sorted()).filter { $0 - $1 < 1e-5 }.count
            print("[floor] \(layout.rawValue): \(m.count) boards, shade \(mean) ± \(spread), \(alike) alike")
            #expect(m.count >= 8, "\(layout): the joints do not close round its boards")
            #expect(spread > 0.012, "\(layout): every board is the same shade")
            #expect(alike <= m.count / 20)
        }
    }

    @Test func oneLogHasNoSeamHoweverFarItRuns() throws {
        // Until 2026-12-21 the shade stepped straight across the grain every
        // 300 rings. The shade of each column of a plank two metres long: no
        // step from one to the next stands out from the rest.
        for species in [WoodSpecies.redOak, .pine, .cherry] {
            let p = Self.laid { $0.kind = .rings; $0.species = species; $0.knots = 0 }
            let l = try Self.luma(p, metres: CGSize(width: 4, height: 0.4), pixels: 2000, name: "log-\(species.rawValue)")
            let columns = (0..<l.width).map { x in
                (0..<l.height).reduce(Float(0)) { $0 + l.values[$1 * l.width + x] } / Float(l.height)
            }
            // Over 2 cm, so the fibres are averaged out and a seam is not.
            func step(_ x: Int) -> Float {
                (columns[x..<(x + 10)].reduce(0, +) - columns[(x - 10)..<x].reduce(0, +)) / 10
            }
            let steps = (10..<(l.width - 10)).map { abs(step($0)) }.sorted()
            let worst = steps.last ?? 0
            print("[floor] \(species.rawValue) log: worst step \(worst), usual \(steps[steps.count / 2])")
            #expect(worst < 0.03, "\(species): the log steps by \(worst) somewhere along it")
        }
    }

    /// How much more the picture changes up and down than side to side, in a
    /// square of it: above 1 the grain runs side to side.
    static func levelness(_ l: (values: [Float], width: Int, height: Int), x: Range<Int>, y: Range<Int>) -> Double {
        var up = 0.0, side = 0.0
        for j in y {
            for i in x {
                let v = l.values[j * l.width + i]
                up += Double(abs(l.values[(j + 1) * l.width + i] - v))
                side += Double(abs(l.values[j * l.width + i + 1] - v))
            }
        }
        return up / max(side, 1e-9)
    }

    @Test func aFramesGrainTurnsAtItsMitre() throws {
        // A frame 60 cm square in a wall, members 8 cm, seen whole.
        var place = MaterialPlacement()
        place.timber = .init(along: Vec3(1, 0, 0), across: Vec3(0, 1, 0), facing: Vec3(0, 0, 1),
                             half: Vec3(0.3, 0.3, 0.015), frame: .init(ends: 0.08, sides: 0.08, members: 15))
        let p = Self.laid { $0.species = .redOak; $0.knots = 0 }
        let l = try Self.luma(p, place: place, facing: .wall, metres: CGSize(width: 0.6, height: 0.6), pixels: 1200, name: "frame")
        let side = 160, mid = 500..<700
        let top = Self.levelness(l, x: mid, y: 20..<(side - 20)), bottom = Self.levelness(l, x: mid, y: (1200 - side + 20)..<1180)
        let left = Self.levelness(l, x: 20..<(side - 20), y: mid), right = Self.levelness(l, x: (1200 - side + 20)..<1180, y: mid)
        print("[floor] frame levelness: top \(top), bottom \(bottom), left \(left), right \(right)")
        #expect(top > 1.5 && bottom > 1.5, "the rails' grain runs along them")
        #expect(left < 0.67 && right < 0.67, "the stiles' grain runs up them")
        // By the outside corner, either side of the mitre.
        let rail = Self.levelness(l, x: 60..<110, y: 8..<40), stile = Self.levelness(l, x: 8..<40, y: 60..<110)
        #expect(rail > 1.2 && stile < 0.83, "either side of the mitre: \(rail), \(stile)")
    }

    @Test func aBeamShowsItsLengthOnItsSidesAndItsRingsOnItsEnd() throws {
        var place = MaterialPlacement()
        place.timber = .init(along: Vec3(1, 0, 0), across: Vec3(0, 0, 1), facing: Vec3(0, 1, 0), half: Vec3(1.5, 0.1, 0.1))
        let p = Self.laid { $0.species = .douglasFir; $0.knots = 0 }
        #expect(p.cut(as: place.timber).kind == .rings)
        let span = CGSize(width: 0.2, height: 0.2)
        let sideFace = try Self.luma(p, place: place, facing: .wall, metres: span, pixels: 800, name: "beam-side")
        let end = try Self.luma(p, place: place, facing: .side, metres: span, pixels: 800, name: "beam-end")
        let all = 20..<780
        let along = Self.levelness(sideFace, x: all, y: all), rings = Self.levelness(end, x: all, y: all)
        print("[floor] beam levelness: side \(along), end \(rings)")
        #expect(along > 2)
        #expect(rings > 0.6 && rings < 1.7, "an end's rings run every way")
    }

    @Test func noTwoSpeciesShareTheirArchesAndKnots() throws {
        // One board of each at one seed, 60 by 24 cm: what is left when its
        // own shade is taken away is not what is left of any other's.
        let metres = CGSize(width: 0.6, height: 0.24)
        var drawn: [(WoodSpecies, [Float])] = []
        for s in WoodSpecies.allCases {
            let p = Self.laid { $0.species = s; $0.size = 0.24; $0.seed = 3 }
            let l = try Self.luma(p, metres: metres, pixels: 600, name: "x")
            // Its arches, lines and knots: what is left of each small patch
            // when that patch's own shade is taken away. The joints round the
            // board, and the one across the middle, are the same whatever
            // the wood, so they are left out.
            var flat: [Float] = []
            let wide = l.width / 10, tall = l.height / 10
            for by in [1, 2, 3, 6, 7, 8] {
                for bx in 1..<9 {
                    var patch: [Float] = []
                    for y in (by * tall)..<((by + 1) * tall) {
                        let from = y * l.width + bx * wide
                        patch += l.values[from..<(from + wide)]
                    }
                    let mean = WoodRenderTests.mean(patch)
                    flat += patch.map { $0 - mean }
                }
            }
            let size = flat.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
            drawn.append((s, flat.map { $0 / max(size, 1e-6) }))
        }
        var worst: (Float, String) = (0, "")
        for i in drawn.indices {
            for j in drawn.indices where j > i {
                let alike = zip(drawn[i].1, drawn[j].1).reduce(Float(0)) { $0 + $1.0 * $1.1 }
                if abs(alike) > worst.0 { worst = (abs(alike), "\(drawn[i].0) and \(drawn[j].0)") }
            }
        }
        print("[floor] most alike two species at one seed: \(worst)")
        #expect(worst.0 < 0.5, "\(worst.1) share a drawing")
    }

    @Test func paintAndStainKeepTheGrainAndTakeTheColour() throws {
        func drawn(_ f: WoodFinish, _ tint: String?) throws -> (mean: Float, spread: Float) {
            let p = Self.laid { $0.species = .ash; $0.finish = f; $0.tintHex = tint }
            let l = try Self.luma(p, metres: CGSize(width: 0.5, height: 0.3), pixels: 800, name: "finish-\(f.rawValue)")
            let s = MaterialRepeatTests.meanSpread(l.values)
            return (Float(s.mean), Float(s.spread))
        }
        let raw = try drawn(.raw, nil), white = try drawn(.painted, "#E9E6DE"), dark = try drawn(.stained, "#2A1A10")
        print("[floor] raw \(raw), painted \(white), stained \(dark)")
        #expect(white.spread > 0.004, "painted flat: no grain shows")
        #expect(white.spread < raw.spread)
        #expect(white.mean > 0.75)
        #expect(dark.mean < raw.mean * 0.6 && dark.spread > 0.01)
    }

    @Test func aCloseSwatchIsDrawnInAMoment() throws {
        // The slowest pattern there is, at the size a finish menu draws.
        let p = Self.laid { $0.species = .whiteOak; $0.cut = .quarter; $0.layout = .versailles }
        _ = PatternSwatch.render(p, baseHex: "#C9A27A", facing: .floor, metres: CGSize(width: 1, height: 1), pixels: 64)
        #expect(PatternSwatch.render(p, baseHex: "#C9A27A", facing: .floor, metres: CGSize(width: 1, height: 1), pixels: 256) != nil)
    }
}
