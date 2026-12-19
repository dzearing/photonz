import Foundation
import Metal
import PhotonzCore
import SceneKit
import simd

/// The shade a model throws on the floor it stands on, for what Textured
/// mirrors and takes up of that floor: how much of the room's light reaches
/// each place round it, 0 to 1, worked out from the model cut into upright
/// columns. Coarse and quick (a few thousandths of a second for a whole
/// model), so it is made again whenever the model changes.
struct FloorShade {
    static let side = 40, columns = 40, steps = 16
    /// The middle of the ground it covers, and half of how far it reaches
    /// each way.
    var middle: SIMD2<Float> = .zero
    var reach: SIMD2<Float> = .one
    var ground: Float = 0
    /// How big the model is along its longest side.
    var size: Float = 1
    /// How much light reaches each place, rows along x.
    var seen: [Float] = []

    /// `sheer` names the surfaces light goes through.
    init(_ mesh: PrimitiveMesh, aims: [SIMD3<Float>], sheer: (String) -> Bool = { _ in false }) {
        seen = [Float](repeating: 1, count: Self.side * Self.side)
        guard !mesh.positions.isEmpty else { return }
        let (lo, hi) = mesh.bounds
        let size = simd_max(hi - lo, SIMD3(repeating: 1e-4))
        ground = lo.y
        self.size = max(size.x, size.y, size.z)
        middle = SIMD2((lo.x + hi.x) / 2, (lo.z + hi.z) / 2)
        let out = min(size.y, 2 * max(size.x, size.z)) * 1.6
        reach = SIMD2(size.x / 2 + out, size.z / 2 + out)
        guard !aims.isEmpty else { return }

        // The model as columns: how low and how high it goes over each cell.
        let n = Self.columns
        let cell = SIMD2(size.x, size.z) / Float(n), from = SIMD2(lo.x, lo.z)
        var low = [Float](repeating: .infinity, count: n * n), high = [Float](repeating: -.infinity, count: n * n)
        for surface in mesh.surfaces where !sheer(surface.name) {
            var k = 0
            while k + 2 < surface.indices.count {
                let a = mesh.positions[Int(surface.indices[k])], b = mesh.positions[Int(surface.indices[k + 1])],
                    c = mesh.positions[Int(surface.indices[k + 2])]
                k += 3
                let p = (SIMD2(a.x, a.z) - from) / cell, q = (SIMD2(b.x, b.z) - from) / cell, r = (SIMD2(c.x, c.z) - from) / cell
                let least = simd_min(p, simd_min(q, r)), most = simd_max(p, simd_max(q, r))
                let x0 = min(max(Int(least.x), 0), n - 1), x1 = min(max(Int(most.x), 0), n - 1)
                let y0 = min(max(Int(least.y), 0), n - 1), y1 = min(max(Int(most.y), 0), n - 1)
                let bottom = min(a.y, b.y, c.y), top = max(a.y, b.y, c.y)
                let small = x1 - x0 < 2 && y1 - y0 < 2
                let area = (q.x - p.x) * (r.y - p.y) - (r.x - p.x) * (q.y - p.y)
                for y in y0...y1 {
                    for x in x0...x1 {
                        var lowHere = bottom, highHere = top
                        if !small {
                            guard abs(area) > 1e-6 else { continue }
                            let m = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                            let u = ((q.x - m.x) * (r.y - m.y) - (r.x - m.x) * (q.y - m.y)) / area
                            let v = ((r.x - m.x) * (p.y - m.y) - (p.x - m.x) * (r.y - m.y)) / area
                            let w = 1 - u - v
                            guard u >= -0.05, v >= -0.05, w >= -0.05 else { continue }
                            lowHere = u * a.y + v * b.y + w * c.y
                            highHere = lowHere
                        }
                        let i = y * n + x
                        low[i] = min(low[i], lowHere)
                        high[i] = max(high[i], highHere)
                    }
                }
            }
        }

        let side = Self.side, steps = Self.steps, middle = middle, reach = reach, ground = ground, tallest = hi.y
        let share = 1 / Float(aims.count)
        seen.withUnsafeMutableBufferPointer { seen in
            nonisolated(unsafe) let seen = seen
            low.withUnsafeBufferPointer { low in high.withUnsafeBufferPointer { high in aims.withUnsafeBufferPointer { aims in
            nonisolated(unsafe) let low = low, high = high, aims = aims
            // Plain numbers, the model's corner at nought: this is a mode
            // switch's time, in a debug build too.
            let wideX = cell.x * Float(n), wideZ = cell.y * Float(n), perX = 1 / cell.x, perZ = 1 / cell.y
            let tall = tallest - ground, last = n - 1
            DispatchQueue.concurrentPerform(iterations: side) { j in
                let atZ = ((Float(j) + 0.5) / Float(side) * 2 - 1) * reach.y + middle.y - from.y
                for i in 0..<side {
                    let atX = ((Float(i) + 0.5) / Float(side) * 2 - 1) * reach.x + middle.x - from.x
                    var light: Float = 0
                    var k = 0
                    while k < aims.count {
                        let d = aims[k]
                        k += 1
                        // Up the ray through the box the model fills.
                        let dx = abs(d.x) < 1e-6 ? 1e-6 : d.x, dz = abs(d.z) < 1e-6 ? 1e-6 : d.z, dy = d.y
                        let ax = -atX / dx, bx = (wideX - atX) / dx, az = -atZ / dz, bz = (wideZ - atZ) / dz
                        var t0: Float = ax < bx ? ax : bx, t1: Float = ax < bx ? bx : ax
                        let z0 = az < bz ? az : bz, z1 = az < bz ? bz : az, top = tall / (dy > 0.02 ? dy : 0.02)
                        if z0 > t0 { t0 = z0 }
                        if t0 < 0 { t0 = 0 }
                        if z1 < t1 { t1 = z1 }
                        if top < t1 { t1 = top }
                        guard t1 > t0 else { light += share; continue }
                        let step = (t1 - t0) / Float(steps), rise = dy * step * 0.5
                        var t = t0 + 0.5 * step, s = 0, free = true
                        while s < steps {
                            var x = Int((atX + dx * t) * perX), z = Int((atZ + dz * t) * perZ)
                            if x < 0 { x = 0 } else if x > last { x = last }
                            if z < 0 { z = 0 } else if z > last { z = last }
                            let h = ground + dy * t, at = z * n + x
                            if h + rise >= low[at], h - rise <= high[at] { free = false; break }
                            t += step
                            s += 1
                        }
                        if free { light += share }
                    }
                    seen[j * side + i] = light
                }
            }
            } } }
        }
    }

    func texture(_ device: MTLDevice) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: Self.side, height: Self.side,
                                                            mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        seen.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, Self.side, Self.side), mipmapLevel: 0, withBytes: base,
                            bytesPerRow: Self.side * 4)
        }
        return texture
    }
}

/// The last shade worked out for one cut of a model, kept with it: picking a
/// face or changing a finish draws the model again, and its shade is the
/// same.
final class FloorShadeMemo: @unchecked Sendable {
    private let lock = NSLock()
    /// What throws the shade, where the cut it is kept with only stands in
    /// for something drawn another way (`ModelerCageDrawing`).
    private let standing: PrimitiveMesh?

    init(standing: PrimitiveMesh? = nil) { self.standing = standing }

    private var last: (room: String, sheer: Set<String?>, shade: FloorShade, texture: MTLTexture?)?

    func shade(_ mesh: PrimitiveMesh, in room: ModelerRoom?, sheer: Set<String?>,
               goesThrough: (String) -> Bool) -> (FloorShade, MTLTexture?) {
        lock.lock()
        defer { lock.unlock() }
        let key = room?.key ?? ""
        if let last, last.room == key, last.sheer == sheer { return (last.shade, last.texture) }
        let shade = FloorShade(standing ?? mesh, aims: room?.aims ?? [], sheer: goesThrough)
        let texture = room.flatMap { $0.hasFloor ? shade.texture($0.device) : nil }
        last = (key, sheer, shade, texture)
        return (shade, texture)
    }
}
