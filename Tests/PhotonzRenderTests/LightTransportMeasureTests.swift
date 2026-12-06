import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The measured bar for real light (`real-light-a-scene-rendered-by-modelled-
/// light-wi`), read off finished pictures of a spotlight through dusty air
/// with three cards in its beam, a post's shadow on a floor, and a bevelled
/// slab under a bulb. Every place measured is worked out in 3D and projected
/// with the scene's own camera, so the numbers are about where the light
/// physically should be, not about where a picture happened to be bright.
///
/// The weak version these replace (the screen-space shafts) fails every one:
/// its rays come from off the frame whatever the light, the cards are no
/// brighter where a ray crosses them, and their drop shadows never move.
@Suite("Real light, measured", .serialized)
struct LightTransportMeasureTests {

    static let size = CGSize(width: 960, height: 540)
    static let quality = LightTransport.Quality(samples: 16, airSteps: 64, bounces: 2, samplesPerPass: 8)

    /// A finished picture, read as linear light.
    struct Shot {
        let width: Int, height: Int
        let linear: [Float]

        init(_ image: CGImage) {
            width = image.width
            height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            bytes.withUnsafeMutableBytes { raw in
                let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                ctx?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            func lin(_ v: UInt8) -> Float {
                let c = Float(v) / 255
                return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
            }
            var out = [Float](repeating: 0, count: width * height)
            for i in 0..<(width * height) {
                out[i] = 0.2126 * lin(bytes[i * 4]) + 0.7152 * lin(bytes[i * 4 + 1]) + 0.0722 * lin(bytes[i * 4 + 2])
            }
            linear = out
        }

        /// Mean linear luminance in a square of `radius` pixels round `p`.
        func mean(_ p: CGPoint, radius: Int = 3) -> Double {
            var total = 0.0, n = 0
            let cx = Int(p.x.rounded()), cy = Int(p.y.rounded())
            for y in (cy - radius)...(cy + radius) where y >= 0 && y < height {
                for x in (cx - radius)...(cx + radius) where x >= 0 && x < width {
                    total += Double(linear[y * width + x])
                    n += 1
                }
            }
            return n > 0 ? total / Double(n) : 0
        }

        func row(_ y: Int) -> [Double] { (0..<width).map { Double(linear[y * width + $0]) } }
    }

    /// One renderer for the suite, which runs one test at a time.
    nonisolated(unsafe) static let renderer = LightTransport()

    static func shot(_ scene: LitScene, quality: LightTransport.Quality = quality) throws -> Shot {
        let lt = try #require(renderer)
        let frame = try #require(lt.render(scene, size: size, quality: quality))
        return Shot(frame.image)
    }

    /// Where a point lands in the picture; it has to land inside it, so no
    /// measurement passes by reading nothing.
    static func onScreen(_ p: Vec3, _ camera: LitCamera = LitStudio.camera) throws -> CGPoint {
        let at = try #require(camera.project(p, in: size))
        try #require(at.x >= 4 && at.y >= 4 && at.x < size.width - 4 && at.y < size.height - 4,
                     "\(p) lands at \(at), outside the picture")
        return at
    }

    // MARK: (a) The haze is lit inside the beam

    @Test func theHazeInsideTheBeamIsAtLeastThreeTimesBrighterThanOutside() throws {
        let shot = try Self.shot(LitStudio.spotScene())
        // On the beam's axis before the cards, and the same distance from the
        // light but well outside the cone.
        let inBeam = LitStudio.spotPosition + LitStudio.beam * 1.6
        let outside = inBeam + LitStudio.across * 1.0
        let lit = shot.mean(try Self.onScreen(inBeam), radius: 4)
        let dark = shot.mean(try Self.onScreen(outside), radius: 4)
        let ratio = lit / max(dark, 1e-6)
        print(String(format: "[light] (a) haze in the beam %.4f, outside %.4f: %.1f times", lit, dark, ratio))
        #expect(ratio >= 3, "the haze in the beam is only \(ratio) times the haze outside it")
    }

    // MARK: (b) Each card leaves a dark gap in the beam behind it

    @Test func eachCardLeavesAGapInTheBeamAtLeastFortyPercentDarker() throws {
        let shot = try Self.shot(LitStudio.spotScene())
        let behind = 0.9
        // The cards' shadows spread as they go, as the cards' own spacing
        // does seen from the light.
        let spread = (LitStudio.cardDistance + behind) / LitStudio.cardDistance
        let light = LitStudio.spotPosition
        for k in 0..<3 {
            // Down the line from the light through the card's middle, and
            // down the line through the middle of the space beside it.
            let gap = light + (LitStudio.cardCentre(k) - light) * spread
            let side = k == 2 ? -1.0 : 1.0
            let between = LitStudio.cardCentre(k) + LitStudio.across * (side * LitStudio.cardSpacing / 2)
            let beside = light + (between - light) * spread
            let dark = shot.mean(try Self.onScreen(gap), radius: 2)
            let lit = shot.mean(try Self.onScreen(beside), radius: 2)
            let darker = 1 - dark / max(lit, 1e-6)
            print(String(format: "[light] (b) card %d: gap %.4f, lit haze beside it %.4f: %.0f%% darker",
                         k + 1, dark, lit, darker * 100))
            #expect(darker >= 0.4, "card \(k + 1)'s gap is only \(Int(darker * 100))% darker than the haze beside it")
        }
    }

    /// The gap is the card's silhouette seen from the light: a point just
    /// inside the card's shadow along its long side is dark, and a point the
    /// same distance outside its end is lit.
    @Test func theGapHasTheCardsShape() throws {
        let shot = try Self.shot(LitStudio.spotScene())
        let k = 1
        let card = LitStudio.cards()[k]
        let longSide = card.toWorld(Vec3(0, 1, 0)) - card.position
        let behind = 0.9
        let spread = (LitStudio.cardDistance + behind) / LitStudio.cardDistance
        let light = LitStudio.spotPosition
        let gap = light + (LitStudio.cardCentre(k) - light) * spread
        // Half the card's long side, grown by the spread, is where its
        // shadow ends along that side.
        let half = LitStudio.cardSize.y / 2 * spread
        let inside = gap + longSide * (half * 0.6)
        let past = light + (LitStudio.cardCentre(k) + LitStudio.across * (LitStudio.cardSpacing / 2) - light) * spread
        let a = shot.mean(try Self.onScreen(inside), radius: 2)
        let b = shot.mean(try Self.onScreen(past), radius: 2)
        print(String(format: "[light] (b) inside the shadow along the card %.4f, between shadows %.4f", a, b))
        #expect(a < b * 0.6)
    }

    // MARK: (c) A card face in the beam is lit by it

    @Test func aCardFaceInTheBeamIsAtLeastTwiceAsBrightAsOutsideIt() throws {
        // The same card face, with the spot aimed at it and aimed away.
        let lit = try Self.shot(LitStudio.spotScene())
        let away = try Self.shot(LitStudio.spotScene(light: LitStudio.spot(aim: LitStudio.spotPosition + Vec3(-1, -3, 1.5))))
        for k in 0..<3 {
            let face = LitStudio.cardCentre(k) + LitStudio.cardFront * (LitStudio.cardSize.z / 2)
            let p = try Self.onScreen(face)
            let on = lit.mean(p, radius: 2), off = away.mean(p, radius: 2)
            let ratio = on / max(off, 1e-6)
            print(String(format: "[light] (c) card %d face in the beam %.4f, out of it %.4f: %.1f times",
                         k + 1, on, off, ratio))
            #expect(ratio >= 2)
        }
    }

    // MARK: (d) A shadow moves by exactly what the geometry says

    @Test func theShadowMovesByThePredictedAmountWhenTheLightMoves() throws {
        let start = -1.5
        let camera = LitStudio.shadowScene(lightX: start).camera
        let lightAt = Vec3(start, 3.0, 1.2)
        // 10 per cent of the frame's width at the light's distance.
        let depth = camera.depth(of: lightAt)
        let frameWidth = 2 * depth * tan(camera.fieldOfView * .pi / 360) * Double(Self.size.width / Self.size.height)
        let moved = start + frameWidth * 0.1
        let q = LightTransport.Quality(samples: 32, airSteps: 1, bounces: 1, samplesPerPass: 8)
        let before = try Self.shot(LitStudio.shadowScene(lightX: start), quality: q)
        let after = try Self.shot(LitStudio.shadowScene(lightX: moved), quality: q)

        // The post's axis throws a line on the floor from its foot to the
        // shadow of its top: the middle of the shadow strip.
        let floor = LitPlane(point: .zero, normal: Vec3(0, 1, 0))
        let foot = Vec3(0, 0, 0), top = Vec3(0, 1.6, 0)
        func predicted(_ lx: Double) throws -> (CGPoint, CGPoint) {
            let light = LitLight.omni(at: Vec3(lx, 3.0, 1.2))
            let tip = try #require(light.shadow(of: top, on: floor))
            return (try Self.onScreen(foot, camera), try Self.onScreen(tip, camera))
        }
        let (f0, t0) = try predicted(start)
        let (f1, t1) = try predicted(moved)
        // A row halfway down both strips.
        let rowY = (f0.y + t0.y) / 2 * 0.5 + (f1.y + t1.y) / 2 * 0.5
        func xOnLine(_ a: CGPoint, _ b: CGPoint) -> Double {
            Double(a.x + (b.x - a.x) * (rowY - a.y) / (b.y - a.y))
        }
        let predictedShift = xOnLine(f1, t1) - xOnLine(f0, t0)

        /// The middle of the darkest dip near `x` along the row: halfway
        /// between where it crosses half way from the lit floor beside it to
        /// its own darkest.
        func dip(_ shot: Shot, near x: Double) -> Double {
            let row = shot.row(Int(rowY.rounded()))
            let lo = max(Int(x) - 60, 1), hi = min(Int(x) + 60, row.count - 2)
            guard let bottom = (lo...hi).min(by: { row[$0] < row[$1] }) else { return x }
            let floorLevel = (row[max(lo - 40, 0)] + row[min(hi + 40, row.count - 1)]) / 2
            let half = (floorLevel + row[bottom]) / 2
            var l = bottom, r = bottom
            while l > lo - 40, row[l] < half { l -= 1 }
            while r < hi + 40, row[r] < half { r += 1 }
            // Sub-pixel crossings.
            let lx = Double(l) + (half - row[l]) / (row[l + 1] - row[l])
            let rx = Double(r - 1) + (half - row[r - 1]) / (row[r] - row[r - 1])
            return (lx + rx) / 2
        }
        let m0 = dip(before, near: xOnLine(f0, t0))
        let m1 = dip(after, near: xOnLine(f1, t1))
        let measured = m1 - m0
        let error = abs(measured - predictedShift) / abs(predictedShift)
        print(String(format: "[light] (d) light moved %.2f m (10%% of the frame); shadow moved %.1f px, predicted %.1f px: off by %.1f%%",
                     moved - start, measured, predictedShift, error * 100))
        #expect(abs(predictedShift) > 20)
        #expect(error <= 0.02)
    }

    // MARK: (e) A bevel's highlight travels along it as the light moves

    /// Where along the slab's top front bevel the bulb's highlight should be:
    /// the point where the light and the eye make equal angles with the edge.
    static func predictedGleam(bulbX: Double) -> Double {
        let scene = LitStudio.bevelScene(bulbX: bulbX)
        let light = scene.lights[0].position, eye = scene.camera.position
        let edge = bevelPoint(0)
        func f(_ x: Double) -> Double {
            let p = Vec3(x, edge.y, edge.z)
            return (light - p).normalized.x + (eye - p).normalized.x
        }
        var lo = -1.1, hi = 1.1
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            if f(lo) * f(mid) <= 0 { hi = mid } else { lo = mid }
        }
        return (lo + hi) / 2
    }

    /// A point on the slab's top front bevel: `angle` 0 is where the round
    /// meets the front face, 90 where it meets the top.
    static func bevelPoint(_ x: Double, angle: Double = 45) -> Vec3 {
        guard case let .box(size, bevel) = LitStudio.slab.shape else { return .zero }
        let r = bevel, a = angle * .pi / 180
        let local = Vec3(x, size.y / 2 - r + r * sin(a), size.z / 2 - r + r * cos(a))
        return LitStudio.slab.toWorld(local)
    }

    @Test func aBevelsHighlightTravelsAlongItAsTheLightMoves() throws {
        var found: [(bulb: Double, gleam: Double, predicted: Double, peak: Double, face: Double)] = []
        for bulbX in [-0.8, 0.0, 0.8] {
            // The lens is left out: a flare's ghost landing on the bevel is the
            // camera's, not the surface's.
            var scene = LitStudio.bevelScene(bulbX: bulbX, dust: 0)
            scene.lens = LitLens(bloom: 0, flare: 0)
            let shot = try Self.shot(scene)
            // How bright the bevel's straight run is along its length, at the
            // brightest place round its curve (the ends, where it turns the
            // corner, are left out). A rough metal's gleam is a streak, so
            // where it sits is the middle of what is within a fifth of its
            // peak, not one brightest pixel.
            var along: [(x: Double, lum: Double)] = []
            for i in 0...200 {
                let x = -1.0 + 2.0 * Double(i) / 200
                var most = 0.0
                for angle in stride(from: 10.0, through: 80, by: 10) {
                    most = max(most, shot.mean(try Self.onScreen(Self.bevelPoint(x, angle: angle), scene.camera), radius: 1))
                }
                along.append((x, most))
            }
            let peak = along.map(\.lum).max() ?? 0
            let streak = along.filter { $0.lum >= peak * 0.8 }
            let weight = streak.reduce(0) { $0 + $1.lum }
            let best = (x: streak.reduce(0) { $0 + $1.x * $1.lum } / max(weight, 1e-9), lum: peak)
            let facePoint = LitStudio.slab.toWorld(Vec3(best.x, 0, 0.2))
            let face = shot.mean(try Self.onScreen(facePoint, scene.camera), radius: 2)
            found.append((bulbX, best.x, Self.predictedGleam(bulbX: bulbX), best.lum, face))
            print(String(format: "[light] (e) bulb at x %.1f: the bevel gleams at x %.2f (predicted %.2f), %.3f against the face's %.3f",
                         bulbX, best.x, Self.predictedGleam(bulbX: bulbX), best.lum, face))
        }
        for f in found {
            #expect(abs(f.gleam - f.predicted) <= 0.12, "the gleam sat at \(f.gleam), not \(f.predicted)")
            #expect(f.peak >= f.face * 1.5, "the bevel's gleam is not brighter than the face under it")
        }
        #expect(found[0].gleam < found[1].gleam && found[1].gleam < found[2].gleam)
    }

    // MARK: (f) A glossy floor reflects the beam

    @Test func aGlossyFloorReflectsTheLitCardsAndTheBeam() throws {
        let glossy = try Self.shot(LitStudio.spotScene(floor: LitStudio.floorDark))
        let matte = try Self.shot(LitStudio.spotScene(floor: LitStudio.floorMatte))
        func mirror(_ p: Vec3) -> Vec3 { Vec3(p.x, -p.y, p.z) }
        for k in 0..<3 {
            let face = LitStudio.cardCentre(k) + LitStudio.cardFront * (LitStudio.cardSize.z / 2)
            let p = try Self.onScreen(mirror(face))
            let g = glossy.mean(p, radius: 2), m = matte.mean(p, radius: 2)
            print(String(format: "[light] (f) card %d's reflection: glossy floor %.4f, matte %.4f: %.1f times",
                         k + 1, g, m, g / max(m, 1e-6)))
            #expect(g >= m * 1.5)
        }
        let beam = LitStudio.spotPosition + LitStudio.beam * 2.2
        let p = try Self.onScreen(mirror(beam))
        let g = glossy.mean(p, radius: 3), m = matte.mean(p, radius: 3)
        print(String(format: "[light] (f) the beam's reflection: glossy floor %.4f, matte %.4f: %.1f times",
                     g, m, g / max(m, 1e-6)))
        #expect(g >= m * 1.5)
    }

    // MARK: Dust and the lens

    @Test func motesShowOnlyInTheBeam() throws {
        let dusty = try Self.shot(LitStudio.spotScene(dust: 1))
        let clean = try Self.shot(LitStudio.spotScene(dust: 0))
        // Bright specks the dust added, inside the beam's screen region and
        // outside it.
        var inBeam = 0, outBeam = 0
        let camera = LitStudio.camera
        for y in stride(from: 0, to: dusty.height, by: 1) {
            for x in stride(from: 0, to: dusty.width, by: 1) {
                let i = y * dusty.width + x
                guard dusty.linear[i] - clean.linear[i] > 0.05 else { continue }
                let ray = camera.ray(through: CGPoint(x: x, y: y), in: Self.size)
                // Nearest approach of this pixel's ray to the beam's axis.
                let o = camera.position, d = ray, a = LitStudio.spotPosition, b = LitStudio.beam
                let w = o - a
                let bb = d.dot(b), dd = w.dot(d), ee = w.dot(b)
                let denom = 1 - bb * bb
                let s = denom > 1e-9 ? (bb * ee - dd) / denom : 0
                let t = denom > 1e-9 ? (ee - bb * dd) / denom : 0
                let gap = ((o + d * s) - (a + b * t)).length
                let radius = max(t, 0) * tan(15 * Double.pi / 180) + 0.15
                if gap <= radius && t > 0 { inBeam += 1 } else { outBeam += 1 }
            }
        }
        print("[light] dust: \(inBeam) bright mote pixels in the beam, \(outBeam) outside it")
        #expect(inBeam > 40)
        #expect(Double(outBeam) <= Double(inBeam) * 0.1)
    }

    @Test func aFlareAppearsOnlyWhenTheLightIsInView() throws {
        // A bulb in view, and the same bulb hidden behind a wall.
        var seen = LitStudio.wordScene(bulbX: -0.8)
        seen.air.dust = 0
        var hidden = seen
        hidden.solids.append(.box(size: Vec3(1.2, 1.2, 0.05), at: Vec3(-0.8, 1.55, 1.5), name: "Screen"))
        var noFlare = seen
        noFlare.lens.flare = 0
        let a = try Self.shot(seen), b = try Self.shot(hidden), c = try Self.shot(noFlare)
        // The flare's ghosts fall on the line from the light through the
        // middle of the frame, past the middle.
        let light = try Self.onScreen(Vec3(-0.8, 1.55, 1.0), seen.camera)
        let centre = CGPoint(x: Self.size.width / 2, y: Self.size.height / 2)
        var withFlare = 0.0, withoutFlare = 0.0, hiddenFlare = 0.0, hiddenPlain = 0.0
        var noHidden = hidden
        noHidden.lens.flare = 0
        let d = try Self.shot(noHidden)
        for t in stride(from: 1.15, through: 1.65, by: 0.05) {
            let p = CGPoint(x: light.x + (centre.x - light.x) * t, y: light.y + (centre.y - light.y) * t)
            withFlare += a.mean(p, radius: 2)
            withoutFlare += c.mean(p, radius: 2)
            hiddenFlare += b.mean(p, radius: 2)
            hiddenPlain += d.mean(p, radius: 2)
        }
        let added = withFlare - withoutFlare, addedHidden = hiddenFlare - hiddenPlain
        print(String(format: "[light] flare: %.4f added with the bulb in view, %.4f with it hidden", added, addedHidden))
        #expect(added > 0.01)
        #expect(addedHidden < added * 0.1)
    }
}
