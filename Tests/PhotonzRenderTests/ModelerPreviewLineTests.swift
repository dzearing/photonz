import AppKit
import CoreGraphics
@testable import PhotonzCore
@testable import PhotonzRender
import Testing

/// The line a tool is about to draw is easy to see whatever it lies on, read
/// off the picture at every step along it: a mean hides a bad stretch.
@Suite("Modelling view: the line about to be drawn reads on every surface")
@MainActor
struct ModelerPreviewLineTests {
    typealias Marks = ModelerMarkLayerTests
    typealias Eye = Marks.Eye

    static func light(_ c: SIMD3<Double>) -> Double {
        func one(_ v: Double) -> Double { let v = v / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * one(c.x) + 0.7152 * one(c.y) + 0.0722 * one(c.z)
    }

    static func contrast(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let (p, q) = (light(a) + 0.05, light(b) + 0.05)
        return max(p, q) / min(p, q)
    }

    /// Across the line from a to b at each of 50 steps: the best contrast
    /// with the surface, and how many pixels differ from it.
    static func read(_ marks: [ModelerMark], from a: Vec3, to b: Vec3, eye: Eye, on stage: Marks.Stage) throws -> [(contrast: Double, width: Double)] {
        stage.show([])
        let bare = try stage.seen(from: eye)
        stage.show(marks)
        let px = try stage.seen(from: eye)
        let p = try #require(eye.seen(a)), q = try #require(eye.seen(b))
        let long = hypot(q.x - p.x, q.y - p.y), n = CGPoint(x: -(q.y - p.y) / long, y: (q.x - p.x) / long)
        return (5..<45).compactMap { i in
            let t = Double(i) / 50, at = CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)
            guard at.x > 20, at.y > 20, at.x < 1580, at.y < 1180 else { return nil }
            var best = 1.0, hits = 0.0
            for k in stride(from: -12.0, through: 12, by: 0.25) {
                let x = Int((at.x + n.x * k).rounded(.down)), y = Int((at.y + n.y * k).rounded(.down))
                let seen = contrast(px.at(x, y), bare.at(x, y))
                best = max(best, seen)
                let apart = px.at(x, y) - bare.at(x, y)
                if max(abs(apart.x), abs(apart.y), abs(apart.z)) > 24 { hits += 0.25 }
            }
            return (best, hits)
        }
    }

    /// The faces of the report and round it, and every grey between.
    static let surfaces: [(String, NSColor)] = [
        ("picked face", NSColor(srgbRed: 0.486, green: 0.592, blue: 0.78, alpha: 1)),
        ("picked face turned from the light", NSColor(srgbRed: 0.27, green: 0.38, blue: 0.6, alpha: 1)),
        ("red", NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)),
        ("green", NSColor(srgbRed: 0.13, green: 0.66, blue: 0.24, alpha: 1)),
    ] + stride(from: 0.0, through: 1, by: 0.1).map { ("grey \($0)", NSColor(srgbRed: $0, green: $0, blue: $0, alpha: 1)) }

    static let a = Vec3(-0.6, 0, 1.5), b = Vec3(0.6, 0.8, 1.5)

    @Test("At least 3 to 1 at its worst, on any surface")
    func contrast() throws {
        for (name, colour) in Self.surfaces {
            guard let stage = Marks.Stage(colour: colour) else { return }
            let worst = try #require(Self.read(ModelerMark.preview([[Self.a, Self.b]]), from: Self.a, to: Self.b, eye: Eye(), on: stage).map(\.contrast).min())
            #expect(worst >= 3, "\(name): \(worst) to 1")
        }
        // The one pixel red it was fails where the user saw it.
        guard let stage = Marks.Stage(colour: Self.surfaces[0].1) else { return }
        let was = try #require(Self.read([.line([Self.a, Self.b], .redline, opacity: 1, width: 0.5, round: false)],
                                         from: Self.a, to: Self.b, eye: Eye(), on: stage).map(\.contrast).min())
        #expect(was < 1.6, "\(was)")
    }

    @Test("As wide on the screen near, far and in parallel, and several times an edge")
    func width() throws {
        guard let stage = Marks.Stage(ground: 0.5) else { return }
        let want = (ModelerMark.previewWidth + 2 * ModelerMark.previewEdging) * Marks.scale
        #expect(want >= 8)
        for eye in [Eye(), Eye(distance: 3.5), Eye(distance: 14), Eye(distance: 40), Eye(parallel: true)] {
            let widths = try Self.read(ModelerMark.preview([[Self.a, Self.b]]), from: Self.a, to: Self.b, eye: eye, on: stage).map(\.width)
            #expect(widths.count > 20 && widths.allSatisfy { abs($0 - want) < 1.8 }, "\(eye): \(widths.min() ?? 0) to \(widths.max() ?? 0)")
        }
    }

    @Test("A path's point is a square, a handle's a square on its corner")
    func tiles() throws {
        guard let stage = Marks.Stage() else { return }
        let eye = Eye(yaw: 0, pitch: 0, target: .zero)
        for diamond in [false, true] {
            stage.show([.tile(.zero, half: 5, diamond: diamond, fill: .white, rim: .init(.redline, width: 2))])
            let px = try stage.seen(from: eye)
            #expect(Marks.isWhite(px.at(800, 600)))
            // Ten pixels to a side, four more of rim.
            #expect(Marks.isRed(px.at(diamond ? 816 : 812, 600)))
            #expect(Marks.isWhite(px.at(808, 608)) == !diamond)
            // Its soft edge counts as lit on a slant.
            #expect(abs(px.middle(Marks.isLit).count - 28 * 28) < (diamond ? 70 : 40), "\(px.middle(Marks.isLit).count)")
        }
    }
}
