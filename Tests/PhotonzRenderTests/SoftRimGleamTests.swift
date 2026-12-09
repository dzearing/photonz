import CoreGraphics
import Foundation
import PhotonzCore
import Testing
@testable import PhotonzRender

/// A soft rim light gleams on a screen's glass as a broad streak, not a hot
/// dot (`a-real-light-can-be-soft-like-a-studio-soft-box`).
///
/// The near-black laptop of "The room follows the screen" (pass 5), a dark
/// app on its screen, under the reel's key (a spot from 150 degrees, 34 up,
/// softness 0.15) and its rim (from 24 degrees, 72 up, strength 0.25), on a
/// 1280 by 720 frame. A rim as small as the key's softness made it mirrored
/// on the glass as a blown-out white disc (the reel's export: 57 by 56 px,
/// 2,450 px, over the timeline at 13 s). At its softest the rim is a soft
/// box: what the glass mirrors is a broad dim streak, still plainly a gleam.
@Suite("A soft rim gleams on a screen as a streak, not a dot", .serialized)
struct SoftRimGleamTests {
    static let canvas = CGSize(width: 1280, height: 720)
    static let frame = CGRect(x: 333, y: 144, width: 614, height: 432)

    static func picture(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
        ModelRenderTests.solid(64, 40, red: red, green: green, blue: blue)
    }

    static func document(rim: Double??, picture: CGImage, lit: Bool = true, store: ImageStore) -> PhotonzDocument {
        var layer = Layer(name: "Laptop", content: .image(store.register(picture)), frame: frame)
        layer.device = DeviceFrame(kind: .macBookPro, finish: .dark, fit: .fill)
        layer.turn3D = LayerTurn3D(rotationX: DeviceFrame.standardTip, rotationY: -6, depth: 140)
        let wall = RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: "#08090B", name: "Wall")
        var doc = PhotonzDocument(canvasSize: canvas, layers: [wall, layer])
        guard lit else { return doc }
        doc.turnLight(on: true)
        doc.setLightKind(.spot)
        doc.light?.angle = 150
        doc.light?.altitude = 34
        doc.light?.softness = 0.15
        doc.light?.strength = 0.9
        doc.light?.haze = 0
        doc.light?.dust = 0
        doc.setLightCone(22)
        if let rim {
            doc.setRimLight {
                $0.angle = 24; $0.altitude = 72; $0.strength = 0.25; $0.colorHex = "#BFD4FF"; $0.softness = rim
            }
        }
        return doc
    }

    static func shot(_ doc: PhotonzDocument, _ store: ImageStore, _ name: String) throws -> SceneLightRenderTests.Pixels {
        let image = try #require(DocumentRenderer(forStills: true).render(doc, store: store))
        DeviceFrameRenderTests.keep(image, "soft-rim-\(name)")
        return SceneLightRenderTests.Pixels(image)
    }

    /// The screen's pixels: where a pure green picture shows, unlit.
    static func screen(_ store: ImageStore) throws -> Set<Int> {
        let px = try shot(document(rim: nil, picture: picture(red: 0, green: 1, blue: 0), lit: false, store: store),
                          store, "mask")
        var inside = Set<Int>()
        for y in 0..<px.height {
            for x in 0..<px.width {
                let i = (y * px.width + x) * 4
                if px.data[i + 1] > 150, px.data[i] < 90, px.data[i + 2] < 90 { inside.insert(y * px.width + x) }
            }
        }
        return inside
    }

    /// The largest 4-connected run of blown-out white (every channel 245 or
    /// more) on the screen, in pixels.
    static func largestBlob(_ px: SceneLightRenderTests.Pixels, on screen: Set<Int>) -> Int {
        var clipped = Set<Int>()
        for i in screen {
            let o = i * 4
            if min(px.data[o], px.data[o + 1], px.data[o + 2]) >= 245 { clipped.insert(i) }
        }
        var seen = Set<Int>(), best = 0
        for start in clipped where !seen.contains(start) {
            var stack = [start], count = 0
            seen.insert(start)
            while let i = stack.popLast() {
                count += 1
                for n in [i - 1, i + 1, i - px.width, i + px.width] where clipped.contains(n) && !seen.contains(n) {
                    seen.insert(n)
                    stack.append(n)
                }
            }
            best = max(best, count)
        }
        return best
    }

    /// How bright each 9 by 9 block of the screen is, by its mean grey.
    static func blocks(_ px: SceneLightRenderTests.Pixels, on screen: Set<Int>) -> [Int: Double] {
        var sum: [Int: Double] = [:], count: [Int: Int] = [:]
        for i in screen {
            let x = i % px.width, y = i / px.width
            let key = (y / 9) * 10_000 + x / 9
            let o = i * 4
            sum[key, default: 0] += (Double(px.data[o]) + Double(px.data[o + 1]) + Double(px.data[o + 2])) / 3
            count[key, default: 0] += 1
        }
        return sum.compactMapValues { $0 }.reduce(into: [:]) { out, entry in
            if let n = count[entry.key], n >= 60 { out[entry.key] = entry.value / Double(n) }
        }
    }

    /// How grainy the gleam's soft edge is: the mean jump in grey from each
    /// pixel to the next across the band of glass the rim lifts by 15 to
    /// 100 levels. A smooth ramp moves a level or two; speckle tens.
    static func grain(_ lit: SceneLightRenderTests.Pixels, over bare: SceneLightRenderTests.Pixels,
                      on screen: Set<Int>) -> (jump: Double, pixels: Int) {
        func grey(_ px: SceneLightRenderTests.Pixels, _ i: Int) -> Double {
            (Double(px.data[i * 4]) + Double(px.data[i * 4 + 1]) + Double(px.data[i * 4 + 2])) / 3
        }
        var sum = 0.0, n = 0
        for i in screen where screen.contains(i + 1) {
            let lift = grey(lit, i) - grey(bare, i)
            guard lift > 15, lift < 100 else { continue }
            sum += abs(grey(lit, i + 1) - grey(lit, i))
            n += 1
        }
        return (n > 0 ? sum / Double(n) : 0, n)
    }

    @Test func aSoftRimGleamsAsABroadStreakWithNoBlownOutDot() throws {
        let store = ImageStore()
        let screen = try Self.screen(store)
        try #require(screen.count > 20_000, "the screen was not found (\(screen.count) px)")
        let app = Self.picture(red: 0.1, green: 0.105, blue: 0.12)
        let unrimmed = try Self.shot(Self.document(rim: nil, picture: app, store: store), store, "none")
        let hard = try Self.shot(Self.document(rim: .some(nil), picture: app, store: store), store, "following")
        let soft = try Self.shot(Self.document(rim: .some(1), picture: app, store: store), store, "softest")
        let hardBlob = Self.largestBlob(hard, on: screen), softBlob = Self.largestBlob(soft, on: screen)
        // The gleam: the brightest block of glass the rim lifts, against the
        // same block with no rim.
        let bare = Self.blocks(unrimmed, on: screen), lifted = Self.blocks(soft, on: screen)
        var gleam = 0.0, under = 1.0
        for (key, value) in lifted where value - (bare[key] ?? 0) > gleam - under {
            gleam = value
            under = bare[key] ?? 0
        }
        let medianGlass = bare.values.sorted()[bare.count / 2]
        print(String(format: "[soft rim] screen %d px; largest blown-out blob: rim following the key %d px, rim at its softest %d px; softest gleam %.1f against the glass's %.1f (%.2fx), the screen's middle %.1f",
                     screen.count, hardBlob, softBlob, gleam, under, gleam / max(under, 1), medianGlass))
        let grain = Self.grain(soft, over: unrimmed, on: screen)
        print(String(format: "[soft rim] the gleam's edge: %d px, a mean jump of %.2f grey levels from pixel to pixel",
                     grain.pixels, grain.jump))
        // Its edge is a smooth ramp: unsmoothed it was speckle, 4.8 levels
        // a pixel (2026-12-09).
        #expect(grain.pixels > 2_000, "no edge to the gleam")
        #expect(grain.jump < 2, "the gleam's edge is grainy")
        // The hard rim's dot was mirrored by the painted card a lit device
        // used to be, a flat face square to the eye; the device's own leaning
        // lid mirrors it out of view (2026-12-09,
        // `the-laptop-photonz-draws-looks-like-a-real-alumi`), so it is
        // printed above and no longer asked for.
        #expect(softBlob <= 400, "the softest rim still blows out \(softBlob) px of the screen")
        #expect(gleam >= under * 1.5, "the softest rim does not visibly gleam on the glass")
    }
}
