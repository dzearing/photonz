import AppKit
import Metal
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import simd
import Testing

/// How much a shallow mark stands out from the smooth clay beside it: nine
/// grooves a hundredth of the ball's width deep, turned through half a circle
/// (a groove turned half way is itself), photographed as the modelling view
/// draws them. Contrast is the distance in OKLab, times a hundred, between the
/// ball with the grooves and the same ball without.
@Suite("How well each clay shows a mark", .enabled(if: MTLCreateSystemDefaultDevice() != nil))
struct SculptClayContrastTests {

    static let side = 300, depth: Float = 0.01, sigma: Float = 0.01, half: Float = 0.055

    static let spots: [SIMD3<Float>] = [SIMD3(0, 0, 1)] + [(24, 45), (24, 135), (24, 225), (24, 315), (50, 0), (50, 90), (50, 180), (50, 270)].map { p, a in
        let p = Float(p) * .pi / 180, a = Float(a) * .pi / 180
        return SIMD3(sin(p) * cos(a), sin(p) * sin(a), cos(p))
    }

    /// Along and across a groove at `c` turned by `angle`.
    static func frame(_ c: SIMD3<Float>, _ angle: Float) -> (SIMD3<Float>, SIMD3<Float>) {
        let x = simd_normalize(simd_cross(SIMD3(0, 1, 0), c)), y = simd_cross(c, x)
        return (x * cos(angle) + y * sin(angle), y * cos(angle) - x * sin(angle))
    }

    /// A ball of even triangles, 82,000 of them.
    static let unit: (points: [SIMD3<Float>], triangles: [SIMD3<UInt32>]) = {
        let t = Float((1 + 5.0.squareRoot()) / 2)
        let corners: [SIMD3<Float>] = [SIMD3(-1, t, 0), SIMD3(1, t, 0), SIMD3(-1, -t, 0), SIMD3(1, -t, 0), SIMD3(0, -1, t), SIMD3(0, 1, t),
                                       SIMD3(0, -1, -t), SIMD3(0, 1, -t), SIMD3(t, 0, -1), SIMD3(t, 0, 1), SIMD3(-t, 0, -1), SIMD3(-t, 0, 1)]
        var p = corners.map { simd_normalize($0) }
        var f: [SIMD3<UInt32>] = [SIMD3(0, 11, 5), SIMD3(0, 5, 1), SIMD3(0, 1, 7), SIMD3(0, 7, 10), SIMD3(0, 10, 11), SIMD3(1, 5, 9), SIMD3(5, 11, 4),
                                  SIMD3(11, 10, 2), SIMD3(10, 7, 6), SIMD3(7, 1, 8), SIMD3(3, 9, 4), SIMD3(3, 4, 2), SIMD3(3, 2, 6), SIMD3(3, 6, 8),
                                  SIMD3(3, 8, 9), SIMD3(4, 9, 5), SIMD3(2, 4, 11), SIMD3(6, 2, 10), SIMD3(8, 6, 7), SIMD3(9, 8, 1)]
        for _ in 0..<6 {
            var mid: [UInt64: UInt32] = [:], out: [SIMD3<UInt32>] = []
            func middle(_ a: UInt32, _ b: UInt32) -> UInt32 {
                let k = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                if let v = mid[k] { return v }
                p.append(simd_normalize(p[Int(a)] + p[Int(b)]))
                mid[k] = UInt32(p.count - 1)
                return UInt32(p.count - 1)
            }
            for t in f {
                let a = middle(t.x, t.y), b = middle(t.y, t.z), c = middle(t.z, t.x)
                out += [SIMD3(t.x, a, c), SIMD3(t.y, b, a), SIMD3(t.z, c, b), SIMD3(a, b, c)]
            }
            f = out
        }
        return (p, f)
    }()

    /// The ball, a metre across, grooved at `angle` or smooth.
    static func mesh(_ angle: Float?) -> SculptMesh {
        let points = unit.points.map { u -> SIMD3<Float> in
            var r: Float = 0.5
            if let angle {
                for c in spots where simd_dot(u, c) > 0.9 {
                    let (t, s) = frame(c, angle), a = simd_dot(u, t) * 0.5, b = simd_dot(u, s) * 0.5
                    let end = max(0, abs(a) - half) / 0.01
                    r -= depth * exp(-b * b / (2 * sigma * sigma)) * exp(-end * end / 2)
                }
            }
            return u * r
        }
        return SculptMesh(positions: points, triangles: unit.triangles)
    }

    /// The ball's direction under each pixel, nil beside it.
    static func seen(from far: Float) -> [SIMD3<Float>?] {
        let k = tan(Float(30) * .pi / 360)
        return (0..<side * side).map { i in
            let x = (Float(i % side) + 0.5) / Float(side) * 2 - 1, y = 1 - (Float(i / side) + 0.5) / Float(side) * 2
            let d = simd_normalize(SIMD3(x, y, -1 / k)), o = SIMD3<Float>(0, 0, far)
            let b = simd_dot(o, d), q = b * b - (simd_dot(o, o) - 0.25)
            return q > 0 ? simd_normalize(o + d * (-b - q.squareRoot())) : nil
        }
    }

    /// Which groove's bottom each pixel is in, -1 for none.
    static func footprint(_ angle: Float) -> [Int] {
        seen(from: 2.2).map { u in
            guard let u else { return -1 }
            return spots.indices.first { i in
                let (t, s) = frame(spots[i], angle)
                return simd_dot(u, spots[i]) > 0.9 && abs(simd_dot(u, t) * 0.5) < half * 0.85 && abs(simd_dot(u, s) * 0.5) < 1.5 * sigma
            } ?? -1
        }
    }

    static func look(_ clay: SculptClay?, dark: Bool = true) -> ModelerViewport.Look {
        var look = ModelerViewport.Look(display: .shaded, colourHex: ModeledSolid.defaultColor, dark: dark)
        look.clay = clay?.look
        return look
    }

    /// The modelling view's own lights round a sculpt, its eye `far` off.
    static func photograph(_ drawing: ModelerSculptDrawing, _ look: ModelerViewport.Look, far: Float = 2.2, change: SculptClay? = nil) throws -> [SIMD3<Float>] {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let scene = SCNScene()
        scene.background.contents = NSColor(white: look.dark ? 0.13 : 0.93, alpha: 1)
        for (type, intensity, angles) in [(SCNLight.LightType.ambient, 420.0, SCNVector3Zero), (.directional, 750, SCNVector3(-0.9, 0.55, 0)),
                                          (.directional, 220, SCNVector3(-0.3, -2.4, 0))] {
            let n = SCNNode()
            n.light = SCNLight()
            n.light?.type = type
            n.light?.intensity = CGFloat(intensity)
            n.eulerAngles = angles
            scene.rootNode.addChildNode(n)
        }
        let made = drawing.nodes(look: look)
        if let faces = made.faces { scene.rootNode.addChildNode(faces) }
        if let change { drawing.changeClay(to: change.look) }
        let eye = SCNNode()
        eye.camera = SCNCamera()
        eye.camera?.zNear = 0.01
        eye.camera?.fieldOfView = 30
        eye.simdPosition = SIMD3(0, 0, far)
        scene.rootNode.addChildNode(eye)
        return try pixels(scene, eye)
    }

    /// `scene` as `eye` sees it, in linear light.
    static func pixels(_ scene: SCNScene, _ eye: SCNNode) throws -> [SIMD3<Float>] {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = eye
        let picture = renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
        let image = try #require(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                             space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let table = (0..<256).map { i -> Float in
            let v = Float(i) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return (0..<side * side).map { i -> SIMD3<Float> in
            let r = table[Int(bytes[i * 4])], g = table[Int(bytes[i * 4 + 1])], b = table[Int(bytes[i * 4 + 2])]
            return SIMD3<Float>(r, g, b)
        }
    }

    static func lab(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let l = cbrt(simd_dot(c, SIMD3(0.4122214708, 0.5363325363, 0.0514459929)))
        let m = cbrt(simd_dot(c, SIMD3(0.2119034982, 0.6806995451, 0.1073969566)))
        let s = cbrt(simd_dot(c, SIMD3(0.0883024619, 0.2817188376, 0.6299787005)))
        let lms = SIMD3<Float>(l, m, s)
        let light: Float = simd_dot(lms, SIMD3(0.2104542553, 0.7936177850, -0.0040720468))
        let a: Float = simd_dot(lms, SIMD3(1.9779984951, -2.4285922050, 0.4505937099))
        let b: Float = simd_dot(lms, SIMD3(0.0259040371, 0.7827717662, -0.8086757660))
        return SIMD3<Float>(light, a, b) * 100
    }

    static func drawing(_ mesh: SculptMesh) throws -> ModelerSculptDrawing {
        let device = try #require(MTLCreateSystemDefaultDevice())
        return try #require(ModelerSculptDrawing(id: 1, mesh: mesh, device: device))
    }

    @Test("A shallow mark stands out twice as well in the standard clay as in plain grey, and better in every clay, whichever way it runs")
    func contrast() throws {
        let angles: [Float] = [0, 30, 60, 90, 120, 150].map { $0 * .pi / 180 }
        let smooth = try Self.drawing(Self.mesh(nil))
        let grooved = try angles.map { try Self.drawing(Self.mesh($0)) }, prints = angles.map(Self.footprint)
        func measured(_ clay: SculptClay?) throws -> (mean: Float, worstAngle: Float, worstPlace: Float) {
            let plain = try Self.photograph(smooth, Self.look(clay)).map(Self.lab)
            var byAngle: [Float] = [], all: [Float] = []
            for (k, one) in grooved.enumerated() {
                let seen = try Self.photograph(one, Self.look(clay)).map(Self.lab)
                var sum = [Float](repeating: 0, count: Self.spots.count), n = sum
                for (i, s) in prints[k].enumerated() where s >= 0 {
                    sum[s] += simd_length(seen[i] - plain[i])
                    n[s] += 1
                }
                let each = zip(sum, n).map { $0 / max($1, 1) }
                byAngle.append(each.reduce(0, +) / Float(each.count))
                all += each
            }
            return (all.reduce(0, +) / Float(all.count), try #require(byAngle.min()), try #require(all.min()))
        }
        let before = try measured(nil)
        for clay in SculptClay.allCases {
            let now = try measured(clay)
            let words = "\(clay): \(now), plain: \(before)"
            #expect(now.mean > 1.4 * before.mean, "\(words)")
            #expect(now.worstAngle > 3 * before.worstAngle, "\(words)")
            #expect(now.worstPlace > 3 * before.worstPlace && now.worstPlace > 1.5, "\(words)")
            if clay == .standard {
                #expect(now.mean > 2 * before.mean, "\(words)")
                // Turned to its worst it still shows better than plain grey does on average.
                #expect(now.worstAngle > before.mean, "\(words)")
            }
        }
    }

    @Test("The view draws a ball as the clay's own ball, near and far, with nothing round its outline", arguments: SculptClay.allCases)
    func ball(_ clay: SculptClay) throws {
        let one = try Self.drawing(Self.mesh(nil))
        for far in [Float(1.95), 6] {
            let picture = try Self.photograph(one, Self.look(clay), far: far), under = Self.seen(from: far)
            var worst: Float = 0, sum: Float = 0, n: Float = 0
            for y in 2..<Self.side - 2 {
                for x in 2..<Self.side - 2 {
                    let i = y * Self.side + x
                    // Whole pixels of it: its very edge is mixed with the ground.
                    guard let u = under[i], [i - 1, i + 1, i - Self.side, i + Self.side].allSatisfy({ under[$0] != nil }) else { continue }
                    let eye = simd_normalize(SIMD3(0, 0, far) - u * 0.5), right = simd_normalize(simd_cross(SIMD3(0, 1, 0), eye)), up = simd_cross(eye, right)
                    let wanted = clay.look.colour(SIMD3(simd_dot(u, right), simd_dot(u, up), simd_dot(u, eye)), bend: 2)
                    let off = simd_length(Self.lab(picture[i]) - Self.lab(simd_clamp(wanted, .zero, SIMD3(repeating: 1))))
                    worst = max(worst, off)
                    sum += off
                    n += 1
                }
            }
            #expect(n > 500)
            #expect(sum / n < 0.8, "\(clay) from \(far): \(sum / n) off on average")
            #expect(worst < 6, "\(clay) from \(far): \(worst) off at worst")
        }
    }

    @Test("A groove stands out as well near as far")
    func zoom() throws {
        let one = try Self.drawing(Self.mesh(0)), smooth = try Self.drawing(Self.mesh(nil)), print = Self.footprint(0)
        let middle = print.indices.filter { print[$0] == 0 && abs($0 % Self.side - Self.side / 2) < 6 }
        for clay in SculptClay.allCases {
            let far = try [Float(2.2), 1.2].map { far in
                let cut = try Self.photograph(one, Self.look(clay), far: far), plain = try Self.photograph(smooth, Self.look(clay), far: far)
                return middle.reduce(Float(0)) { $0 + simd_length(Self.lab(cut[$1]) - Self.lab(plain[$1])) } / Float(middle.count)
            }
            #expect(far[0] > 3 && far[1] > 0.5 * far[0], "\(clay): \(far)")
        }
    }

    @Test("Changed on what is drawn already, a clay looks as it does drawn afresh, and nothing is made again")
    func change() throws {
        let one = try Self.drawing(Self.mesh(0.4))
        let straight = try Self.photograph(one, Self.look(.dusk)), changed = try Self.photograph(one, Self.look(.umber), change: .dusk)
        let apart = zip(straight, changed).map { simd_length($0 - $1) }.max() ?? 1
        #expect(apart < 0.01)
    }

    @Test("Masked clay, painted regions and a light window keep their looks in every clay", arguments: SculptClay.allCases)
    func worn(_ clay: SculptClay) throws {
        var masked = Self.mesh(nil)
        masked.mask = masked.positions.map { $0.x > 0 ? 255 : 0 }
        var painted = Self.mesh(nil)
        painted.region = painted.positions.map { $0.x > 0 ? 1 : 2 }
        let left = Self.side / 2 * Self.side + Self.side / 2 - 30, right = left + 60
        let bare = try Self.photograph(Self.drawing(Self.mesh(nil)), Self.look(clay)).map(Self.lab)
        let mask = try Self.photograph(Self.drawing(masked), Self.look(clay)).map(Self.lab)
        #expect(simd_length(mask[left] - bare[left]) < 0.5)
        #expect(bare[right].x - mask[right].x > 12, "a mask is \(bare[right].x - mask[right].x) darker in \(clay)")
        let drawing = try Self.drawing(painted)
        drawing.tintsRegions = true
        drawing.show(painted, again: true)
        let tinted = try Self.photograph(drawing, Self.look(clay)).map(Self.lab)
        #expect(simd_length(tinted[left] - tinted[right]) > 12, "two regions look alike in \(clay)")
        let light = try Self.photograph(Self.drawing(Self.mesh(nil)), Self.look(clay, dark: false)).map(Self.lab)
        #expect(simd_length(light[left] - bare[left]) < 0.5)
    }

    @Test("The line two sides meet on stands out in every clay, wherever it runs, and the faint one too")
    func middleLine() throws {
        let one = try Self.drawing(Self.mesh(nil)), under = Self.seen(from: 2.2)
        for clay in SculptClay.allCases {
            for (faint, least) in [(false, Float(20)), (true, 8)] {
                one.middleIsFaint = faint
                var worst = Float.infinity, place = ""
                for x in stride(from: -0.4, through: 0.4, by: 0.1) {
                    one.middle = SculptMiddle(x: x)
                    let lined = try Self.photograph(one, Self.look(clay)).map(Self.lab)
                    for y in 0..<Self.side {
                        // Where the line crosses this row of the ball, well inside it.
                        let row = (y * Self.side..<(y + 1) * Self.side)
                        guard let at = row.min(by: { a, b in
                            abs((under[a]?.x ?? 9) * 0.5 - Float(x)) < abs((under[b]?.x ?? 9) * 0.5 - Float(x))
                        }), let u = under[at], abs(u.x * 0.5 - Float(x)) < 0.01, u.z > 0.35 else { continue }
                        // The line against its own edge and the clay beside it.
                        let near = lined[at - 5...at + 5]
                        let most = near.map { a in near.map { simd_length(a - $0) }.max() ?? 0 }.max() ?? 0
                        if most < worst { (worst, place) = (most, "x \(x), row \(y)") }
                    }
                }
                print("middle line", clay, faint ? "faint" : "strong", worst, place)
                #expect(worst > least && worst < .infinity, "\(clay), \(faint ? "faint" : "strong"): \(worst) at \(place)")
            }
        }
    }

    @Test("A skeleton's balls are in the clay picked, and in the next one at once", arguments: SculptClay.allCases)
    func skeletonBalls(_ clay: SculptClay) throws {
        let next = SculptClay.allCases[(SculptClay.allCases.firstIndex(of: clay)! + 1) % SculptClay.allCases.count]
        let ink = ModelerSculptDrawing.ballInk(clay.look)
        func shot() throws -> [SIMD3<Float>] {
            let scene = SCNScene(), ball = SCNNode(geometry: SCNSphere(radius: 0.5)), eye = SCNNode()
            (ball.geometry as? SCNSphere)?.segmentCount = 96
            ball.geometry?.materials = [ink]
            eye.camera = SCNCamera()
            eye.camera?.zNear = 0.01
            eye.camera?.fieldOfView = 30
            eye.simdPosition = SIMD3(0, 0, 2.2)
            scene.rootNode.addChildNode(ball)
            scene.rootNode.addChildNode(eye)
            return try Self.pixels(scene, eye)
        }
        let under = Self.seen(from: 2.2)
        for worn in [clay, next] {
            ModelerViewport.changeClay(to: worn.look, on: ink)
            let picture = try shot()
            var sum: Float = 0, n: Float = 0
            for (i, u) in under.enumerated() {
                guard let u, u.z > 0.4 else { continue }
                let eye = simd_normalize(SIMD3(0, 0, 2.2) - u * 0.5), right = simd_normalize(simd_cross(SIMD3(0, 1, 0), eye)), up = simd_cross(eye, right)
                let wanted = worn.look.colour(SIMD3(simd_dot(u, right), simd_dot(u, up), simd_dot(u, eye)))
                sum += simd_length(Self.lab(picture[i]) - Self.lab(simd_clamp(wanted, .zero, SIMD3(repeating: 1))))
                n += 1
            }
            #expect(n > 500 && sum / n < 1.5, "\(worn): \(sum / n) off on average")
        }
    }
}
