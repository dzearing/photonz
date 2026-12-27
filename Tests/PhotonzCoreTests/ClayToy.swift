import Foundation
@testable import PhotonzCore

/// Something made up to take pictures of: a lump with two lobes at its sides,
/// a knob in front with a dent under it, and a ridge over that. Each can be
/// changed, so what is wrong with a copy is known.
struct ClayToy {
    var lobes: Float = 0.45, knob: Float = 0.35, dent: Float = 0.14, ridge: Float = 0.12, crown: Float = 0
    /// How far up or down the knob sits, as the way it points.
    var knobUp: Float = 0
    /// One lobe unlike the other.
    var isLopsided = false

    static let tall: Float = 0.24

    private func bump(_ d: SIMD3<Float>, _ at: SIMD3<Float>, _ width: Float) -> Float {
        let c = at / sculptLength(at), k = 1 - sculptDot(d, c)
        return exp(-k / (width * width))
    }

    func mesh(_ cuts: Int = 40) -> SculptMesh {
        // A cube's faces blown up into a ball, its seams welded.
        var points: [SIMD3<Float>] = [], corners: [SIMD3<Int>: UInt32] = [:], triangles: [SIMD3<UInt32>] = []
        func corner(_ k: SIMD3<Int>) -> UInt32 {
            if let i = corners[k] { return i }
            let v = SIMD3(Float(k.x), Float(k.y), Float(k.z)) / Float(cuts), d = v / sculptLength(v)
            corners[k] = UInt32(points.count)
            points.append(place(d))
            return UInt32(points.count - 1)
        }
        for axis in 0..<3 {
            for turn in [1, -1] {
                for i in stride(from: -cuts, to: cuts, by: 2) {
                    for j in stride(from: -cuts, to: cuts, by: 2) {
                        func at(_ a: Int, _ b: Int) -> UInt32 {
                            var k = SIMD3<Int>.zero
                            (k[axis], k[(axis + 1) % 3], k[(axis + 2) % 3]) = (cuts * turn, a, b)
                            return corner(k)
                        }
                        let (a, b, c, d) = (at(i, j), at(i + 2, j), at(i + 2, j + 2), at(i, j + 2))
                        triangles += turn > 0 ? [SIMD3(a, b, c), SIMD3(a, c, d)] : [SIMD3(a, c, b), SIMD3(a, d, c)]
                    }
                }
            }
        }
        return SculptMesh(positions: points, triangles: triangles)
    }

    private func place(_ d: SIMD3<Float>) -> SIMD3<Float> {
        var r: Float = 1
        r += lobes * bump(d, SIMD3(1, 0.1, -0.1), 0.2) + (isLopsided ? 0.4 : 1) * lobes * bump(d, SIMD3(-1, 0.1, -0.1), 0.2)
        r += knob * bump(d, SIMD3(0, knobUp, 1), 0.2) - dent * bump(d, SIMD3(0, -0.55, 0.85), 0.16)
        r += ridge * exp(-pow((d.y - 0.45) / 0.09, 2)) * max(d.z, 0) - crown * bump(d, SIMD3(0, 1, 0), 0.4)
        return SIMD3(d.x * 0.075, d.y * 0.12, d.z * 0.09) * r + SIMD3(0, 0.12, 0)
    }

    static let views: [(yaw: Double, pitch: Double)] = [(0, 0), (90, 0), (45, 0)]

    /// Drawn exactly, `side` pixels across.
    static func pictures(_ mesh: SculptMesh, side: Int = 256, views: [(yaw: Double, pitch: Double)] = views) -> [ClayPicture] {
        views.map { v in
            mesh.drawn(like: ClayPicture(width: side, height: side, yaw: v.yaw, pitch: v.pitch, scale: Float(side) / 0.31,
                                         origin: SIMD2(Float(side) / 2, Float(side) * 0.88))).picture
        }
    }

    /// Where things are in those pictures.
    static let areas: [ClayArea] = {
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ClayArea.Box { .init(x: x, y: y, width: w, height: h) }
        return [ClayArea(name: "right lobe", boxes: [0: box(0.7, 0.35, 0.2, 0.26), 1: box(0.36, 0.33, 0.3, 0.3)]),
                ClayArea(name: "left lobe", boxes: [0: box(0.1, 0.35, 0.2, 0.26)]),
                ClayArea(name: "knob", boxes: [0: box(0.38, 0.37, 0.24, 0.24), 1: box(0.04, 0.37, 0.18, 0.24)]),
                ClayArea(name: "dent", boxes: [0: box(0.38, 0.62, 0.24, 0.17)]),
                ClayArea(name: "ridge", boxes: [0: box(0.3, 0.24, 0.4, 0.13)]),
                ClayArea(name: "crown", boxes: [0: box(0.3, 0.06, 0.4, 0.17), 1: box(0.3, 0.06, 0.4, 0.17)])]
    }()

    /// A photo whose colours say which way each pixel faces, so a made up
    /// reader can read it back, and our own clay in its light the same way.
    static func photo(_ p: ClayPicture, yaw: Double, pitch: Double = 0) -> ClayPhoto {
        var rgba = [UInt8](repeating: 255, count: p.mask.count * 4)
        for k in p.mask.indices {
            for a in 0..<3 { rgba[k * 4 + a] = p.mask[k] >= 0.5 ? UInt8((pow(p.normals[k][a] * 0.5 + 0.5, 1 / 2.2) * 255).rounded()) : 0 }
        }
        return ClayPhoto(shot: ClayShot(width: p.width, height: p.height, mask: p.mask, yaw: yaw, pitch: pitch), rgba: rgba)
    }

    static let reader: ClayWork.Reader = { rgb in
        let n = rgb.count / 3, side = Int(Double(n).squareRoot())
        var facing = [SIMD3<Float>](repeating: SIMD3(0, 0, 1), count: n), on = [Float](repeating: 0, count: n)
        for k in 0..<n where !(0..<3).allSatisfy({ rgb[k * 3 + $0] == ClayLight.ground }) {
            on[k] = 1
            let n = ClayReading.unit3(SIMD3(0, 1, 2).asFloats { pow(Float(rgb[k * 3 + $0]) / 255, 2.2) * 2 - 1 })
            // Shallower than it is, as the network says it.
            facing[k] = ClayMatcher.steeper(n, 1 / 1.5)
        }
        return (facing, ClayJudge.height(facing, on, side, side))
    }
}

private extension SIMD3<Int> {
    func asFloats(_ of: (Int) -> Float) -> SIMD3<Float> { SIMD3<Float>(of(x), of(y), of(z)) }
}
