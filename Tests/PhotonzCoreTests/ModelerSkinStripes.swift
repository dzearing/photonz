import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PhotonzCore

/// Surfaces drawn as a polished body under a row of strip lights, the way a
/// car body is checked: a stripe that runs across a seam unbroken is a seam
/// with matching bends, one with a kink in it is tangent only, and one that
/// jumps is a crease.
enum SkinStripes {

    struct View {
        /// Degrees round and above, looking at the middle of the surfaces.
        var yaw = 35.0, pitch = 32.0
        var width = 1600, height = 1000
        /// Curves drawn over it, hidden parts faint.
        var lines: [[Vec3]] = []
        var stripes = true
        /// Lights per half turn, and how the row of them is turned.
        var count = 9.0, turn = 0.0
    }

    static func picture(_ meshes: [ModelerSkinMesh], _ view: View = View()) -> CGImage? {
        let (w, h, ss) = (view.width, view.height, 2)
        let (W, H) = (w * ss, h * ss)
        let all = meshes.flatMap(\.positions) + view.lines.flatMap { $0 }
        guard let f = all.first else { return nil }
        let a = view.yaw * .pi / 180, b = view.pitch * .pi / 180
        let back = Vec3(sin(a) * cos(b), sin(b), cos(a) * cos(b))
        let right = Vec3(cos(a), 0, -sin(a)), up = back.cross(right)
        func flat(_ p: Vec3) -> (Double, Double, Double) { (p.dot(right), p.dot(up), p.dot(back)) }
        var lo = (flat(f).0, flat(f).1), hi = lo
        for p in all {
            let q = flat(p)
            lo = (min(lo.0, q.0), min(lo.1, q.1)); hi = (max(hi.0, q.0), max(hi.1, q.1))
        }
        let scale = 0.86 * min(Double(W) / (hi.0 - lo.0), Double(H) / (hi.1 - lo.1))
        let mid = ((lo.0 + hi.0) / 2, (lo.1 + hi.1) / 2)
        func px(_ p: Vec3) -> (Double, Double, Double) {
            let q = flat(p)
            return (Double(W) / 2 + (q.0 - mid.0) * scale, Double(H) / 2 - (q.1 - mid.1) * scale, q.2)
        }
        var depth = [Double](repeating: -.infinity, count: W * H)
        var shade = [(Float, Float, Float)](repeating: (0.93, 0.935, 0.945), count: W * H)
        let lamp = (right * cos(view.turn * .pi / 180) + back * sin(view.turn * .pi / 180)).normalized
        let key = (up * 0.8 + right * -0.35 + back * 0.6).normalized
        for m in meshes {
            let at = m.positions.map(px)
            for t in m.triangles {
                let (p, q, r) = (at[t.0], at[t.1], at[t.2])
                let area = (q.0 - p.0) * (r.1 - p.1) - (q.1 - p.1) * (r.0 - p.0)
                guard abs(area) > 1e-9 else { continue }
                let x0 = max(0, Int(min(p.0, q.0, r.0))), x1 = min(W - 1, Int(max(p.0, q.0, r.0)) + 1)
                let y0 = max(0, Int(min(p.1, q.1, r.1))), y1 = min(H - 1, Int(max(p.1, q.1, r.1)) + 1)
                guard x0 <= x1, y0 <= y1 else { continue }
                for y in y0...y1 {
                    for x in x0...x1 {
                        let (cx, cy) = (Double(x) + 0.5, Double(y) + 0.5)
                        let u = ((q.0 - cx) * (r.1 - cy) - (q.1 - cy) * (r.0 - cx)) / area
                        let v = ((r.0 - cx) * (p.1 - cy) - (r.1 - cy) * (p.0 - cx)) / area
                        let s = 1 - u - v
                        guard u >= -1e-6, v >= -1e-6, s >= -1e-6 else { continue }
                        let z = u * p.2 + v * q.2 + s * r.2
                        guard z > depth[y * W + x] else { continue }
                        depth[y * W + x] = z
                        var n = (m.normals[t.0] * u + m.normals[t.1] * v + m.normals[t.2] * s).normalized
                        if n.dot(back) < 0 { n = n * -1 }
                        let lit = 0.35 + 0.65 * max(0, n.dot(key))
                        guard view.stripes else {
                            shade[y * W + x] = (Float(0.28 + 0.5 * lit), Float(0.36 + 0.5 * lit), Float(0.48 + 0.45 * lit))
                            continue
                        }
                        // Where the eye's ray goes off the surface, measured
                        // round the lights, which run square to `lamp`.
                        let out = n * (2 * n.dot(back)) - back
                        let angle = asin(max(-1, min(1, out.dot(lamp))))
                        let wave = sin(angle * 2 * view.count)
                        let band = Float(max(0, min(1, wave * 6 + 0.5)))
                        let tone = 0.10 + 0.86 * band
                        shade[y * W + x] = (tone * Float(0.9 + 0.1 * lit), tone * Float(0.92 + 0.08 * lit), tone)
                    }
                }
            }
        }
        for line in view.lines {
            for (p, q) in zip(line, line.dropFirst()) {
                let (a, b) = (px(p), px(q))
                let n = max(1, Int(hypot(b.0 - a.0, b.1 - a.1) * 2))
                for k in 0...n {
                    let t = Double(k) / Double(n)
                    let (x, y, z) = (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
                    for dy in -3...3 { for dx in -3...3 where dx * dx + dy * dy <= 10 {
                        let (X, Y) = (Int(x) + dx, Int(y) + dy)
                        guard X >= 0, Y >= 0, X < W, Y < H, depth[Y * W + X] < z + 0.01 else { continue }
                        shade[Y * W + X] = (0.92, 0.22, 0.2)
                    } }
                }
            }
        }
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            var c: (Float, Float, Float) = (0, 0, 0)
            for j in 0..<ss { for i in 0..<ss { let s = shade[(y * ss + j) * W + x * ss + i]; c = (c.0 + s.0, c.1 + s.1, c.2 + s.2) } }
            let k = Float(255) / Float(ss * ss)
            bytes[(y * w + x) * 4] = UInt8(min(255, c.0 * k)); bytes[(y * w + x) * 4 + 1] = UInt8(min(255, c.1 * k)); bytes[(y * w + x) * 4 + 2] = UInt8(min(255, c.2 * k))
        } }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    static func save(_ image: CGImage, _ url: URL) {
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, nil)
        CGImageDestinationFinalize(out)
    }
}

/// The audit's pictures: `PHOTONZ_STRIPES=<folder> Scripts/test.sh --filter
/// ModelerSkinStripesTests` writes them; a plain run only checks the numbers
/// beside them.
@Suite("Surfaces under strip lights")
struct ModelerSkinStripesTests {

    private func show(_ name: String, _ b: ModelerBody, _ view: SkinStripes.View) {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_STRIPES"] else { return }
        guard let image = SkinStripes.picture(b.skinMeshes(detail: .standard).map(\.1), view) else { return }
        SkinStripes.save(image, URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    private func lines(_ b: ModelerBody) -> [[Vec3]] { (b.paths ?? [:]).keys.sorted().map { b.pathPoints($0) } }

    @Test func theTestSet() throws {
        var (f, fc) = try SkinKit.body(SkinKit.fender)
        try f.addSkin(.init(kind: .edges, curves: fc))
        show("fender", f, .init(yaw: 20, pitch: 18, lines: lines(f)))
        var (b, bc) = try SkinKit.body(SkinKit.bonnet)
        try b.addSkin(.init(kind: .loft, curves: bc))
        show("bonnet", b, .init(yaw: 25, pitch: 42, lines: lines(b)))
        var (r, rc) = try SkinKit.body(SkinKit.roof)
        try r.addSkin(.init(kind: .network, curves: rc))
        show("roof", r, .init(yaw: 25, pitch: 42, lines: lines(r)))
        #expect(f.skins?.count == 1 && b.skins?.count == 1 && r.skins?.count == 1)
    }

    /// A crowned panel and the one beside it, meeting three ways along one
    /// curve. The panel above is flatter in its middle than at its ends, so
    /// left to itself the one below leaves a crease there.
    /// `lift` draws the lower panel's side curves steeper where they leave.
    private func pair(_ meeting: ModelerSkin.Meeting, lift: Double = 0) throws -> ModelerBody {
        let C = SkinKit.curve
        let paths = [
            C(Vec3(0, 0.7, 0), Vec3(0.4, 0.78, 0.02), Vec3(0.8, 0.8, 0.02), Vec3(1.2, 0.74, 0)),
            C(Vec3(0, 0.86, -0.7), Vec3(0.4, 0.96, -0.7), Vec3(0.8, 0.98, -0.7), Vec3(1.2, 0.9, -0.7)),
            C(Vec3(0, 0.7, 0), Vec3(0, 0.79, -0.18), Vec3(0, 0.86, -0.45), Vec3(0, 0.86, -0.7)),
            C(Vec3(0.6, 0.7725, 0.015), Vec3(0.6, 0.84, -0.18), Vec3(0.6, 0.935, -0.45), Vec3(0.6, 0.9475, -0.7)),
            C(Vec3(1.2, 0.74, 0), Vec3(1.2, 0.83, -0.18), Vec3(1.2, 0.9, -0.45), Vec3(1.2, 0.9, -0.7)),
            C(Vec3(0, 0.25, 0.42), Vec3(0.4, 0.28, 0.5), Vec3(0.8, 0.3, 0.5), Vec3(1.2, 0.28, 0.42)),
            C(Vec3(0, 0.7, 0), Vec3(0, 0.62 - lift, 0.16), Vec3(0, 0.45, 0.36), Vec3(0, 0.25, 0.42)),
            C(Vec3(1.2, 0.74, 0), Vec3(1.2, 0.66 - lift, 0.16), Vec3(1.2, 0.48, 0.36), Vec3(1.2, 0.28, 0.42)),
        ]
        var (b, c) = try SkinKit.body(paths)
        let top = try b.addSkin(.init(kind: .network, curves: Array(c[0..<5])))
        try b.addSkin(.init(kind: .edges, curves: [c[0], c[5], c[6], c[7]],
                            seams: meeting == .touch ? nil : [.init(curve: c[0], surface: top, meeting: meeting)]))
        return b
    }

    @Test(arguments: ModelerSkin.Meeting.allCases) func oneSeamThreeWays(_ meeting: ModelerSkin.Meeting) throws {
        let b = try pair(meeting)
        let seam = try #require(b.skinSeams().first)
        print("Seam asked \(meeting.word): \(String(format: "%.3f", seam.angle)) degrees, \(String(format: "%.1f", seam.curvature * 100)) percent")
        #expect(seam.meeting == meeting)
        #expect(seam.corner < 1)
        show("seam-\(meeting.word)", b, .init(yaw: 18, pitch: 24, count: 11))
    }

    /// Side curves that leave a smooth seam at an angle are said so, as the
    /// panel has to bend back hard there.
    @Test func aCornerThatRipplesIsSaid() throws {
        let b = try pair(.tangent, lift: 0.06)
        let seam = try #require(b.skinSeams().first)
        #expect(seam.corner > 8 && seam.corner < 25, "\(seam.corner)")
        #expect(ModelerRead.surfaces(b).1?.first?.corner != nil)
        #expect(try ModelerRead.surfaces(pair(.tangent)).1?.first?.corner == nil)
    }
}
