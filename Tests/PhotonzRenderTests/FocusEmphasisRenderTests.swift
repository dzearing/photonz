import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Focus as a way to point (a-real-camera-lens-focal-length-in-millimetres-a):
/// five cards stand at five depths under a real light, seen through a 135 mm
/// pushed in close. After Focus on This on the middle one, its outline is at
/// least three times as crisp as any other card's. Before, with the lens a
/// pinhole (the weak version, everything sharp), the five are alike.
@Suite("Focus on this: the chosen piece is the sharp one", .serialized)
struct FocusEmphasisRenderTests {

    static let canvas = CGSize(width: 1920, height: 1080)
    static let depths: [Double] = [0, 180, 360, 540, 720]
    /// Where each card's middle lands on screen, from the frame's middle.
    static let across: [Double] = [-600, -300, 0, 300, 600]

    /// The scene: a dark set, five pale cards, a 135 mm four metres from the
    /// wall, lit by a real sun.
    static func document() -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: canvas)
        var camera = SceneCamera.default.applying(.number(135), for: .cameraFocalLength)
        let unit = LitStage.metresPerPoint(canvas)
        let eye = camera.canvasDistance(canvas: canvas) / unit
        camera.depth = eye - 4.0 / unit
        doc.camera = camera
        doc.layers = [RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: "#1C1A18", name: "Set")]
        for (i, z) in depths.enumerated() {
            // Unlit, a point at depth z is seen eye / (eye - push - z) times
            // its distance from the middle; place each card to land evenly.
            let k = eye / (eye - camera.depth - z)
            let side = 36.0
            let x = 960 + across[i] / k - side / 2, y = 540 - side / 2
            var card = RealLightDocumentTests.rect(CGRect(x: x, y: y, width: side, height: side), fill: "#E8E2D8",
                                                   name: "Card \(i)")
            card.turn3D = LayerTurn3D(depth: z)
            doc.layers.append(card)
        }
        doc.turnLight(on: true)
        doc.setLightKind(.sun)
        doc.light?.dust = 0
        doc.light?.haze = 0
        return doc
    }

    /// Each card's crispness: the mean gradient over its outline, the
    /// outline found on the pinhole picture (everything sharp), the gradient
    /// read on `picture`.
    static func crispness(_ picture: CGImage, outlinesFrom pinhole: CGImage) -> [Double] {
        let a = LightTransportMeasureTests.Shot(pinhole), b = LightTransportMeasureTests.Shot(picture)
        let w = a.width, h = a.height
        let peak = a.linear.max() ?? 1
        let inside = a.linear.map { $0 > peak * 0.3 }
        // Cards in order across: columns grouped by gaps.
        var columns = [Bool](repeating: false, count: w)
        for x in 0..<w { for y in 0..<h where inside[y * w + x] { columns[x] = true; break } }
        var bands: [ClosedRange<Int>] = []
        var start: Int?
        for x in 0..<w {
            if columns[x], start == nil { start = x }
            if !columns[x], let s = start { bands.append(s...(x - 1)); start = nil }
        }
        if let s = start { bands.append(s...(w - 1)) }
        func gradient(_ x: Int, _ y: Int) -> Double {
            guard x > 0, y > 0, x < w - 1, y < h - 1 else { return 0 }
            let gx = Double(b.linear[y * w + x + 1] - b.linear[y * w + x - 1])
            let gy = Double(b.linear[(y + 1) * w + x] - b.linear[(y - 1) * w + x])
            return (gx * gx + gy * gy).squareRoot() / 2
        }
        return bands.map { band in
            var sum = 0.0, count = 0
            for y in 1..<(h - 1) {
                for x in band where x > 0 && x < w - 1 {
                    let i = y * w + x
                    guard inside[i] else { continue }
                    let edge = !inside[i - 1] || !inside[i + 1] || !inside[i - w] || !inside[i + w]
                    guard edge else { continue }
                    // The edge and a pixel either side of it.
                    for dy in -1...1 { for dx in -1...1 { sum += gradient(x + dx, y + dy); count += 1 } }
                }
            }
            return sum / Double(max(count, 1))
        }
    }

    @Test("After Focus on This the chosen card's edges are at least 3 times as crisp as every other card's")
    func chosenIsCrisp() throws {
        let pinholeDoc = Self.document()
        var focused = pinholeDoc
        let chosen = focused.layers[3].id
        let opened = focused.focusLens(on: chosen, atMS: 0)
        let n = try #require(opened)
        let renderer = DocumentRenderer(forStills: true)
        let pinhole = try #require(renderer.render(pinholeDoc, store: ImageStore()))
        let picture = try #require(DocumentRenderer(forStills: true).render(focused, store: ImageStore()))
        if let dir = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] {
            _ = dir
            LightTransportDumpTests.write(pinhole, "focus-emphasis-pinhole.png")
            LightTransportDumpTests.write(picture, "focus-emphasis-focused.png")
        }
        let before = Self.crispness(pinhole, outlinesFrom: pinhole)
        let after = Self.crispness(picture, outlinesFrom: pinhole)
        print("[lens] Focus on This opened to f/\(String(format: "%.1f", n))")
        print("[lens] crispness before: \(before.map { String(format: "%.4f", $0) })")
        print("[lens] crispness after:  \(after.map { String(format: "%.4f", $0) })")
        #expect(before.count == 5 && after.count == 5, "five cards, apart on screen")
        guard after.count == 5, before.count == 5 else { return }
        let others = after.enumerated().filter { $0.offset != 2 }.map(\.element)
        let ratio = after[2] / (others.max() ?? 1)
        print("[lens] the chosen card against the crispest other: \(String(format: "%.2f", ratio)) times")
        #expect(ratio >= 3, "the chosen card is \(ratio) times as crisp as the crispest other")
        // The weak version, a pinhole: no card stands out.
        let beforeOthers = before.enumerated().filter { $0.offset != 2 }.map(\.element)
        #expect(before[2] / (beforeOthers.max() ?? 1) < 1.5)
    }
}
