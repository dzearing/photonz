import CoreGraphics
import Foundation
import Metal
import PhotonzCore
import SceneKit
import simd

/// The light a model stands in, ready for the modelling view's Textured
/// mode to shade by (`TexturedShader`): everything the real-light trace would
/// see from where the model stands (the dome, the light itself, the lit floor
/// below), as one map of the whole sphere, and the same blurred for every
/// polish. Made once for a light, then drawn from at any frame rate.
public final class ModelerRoom: @unchecked Sendable {
    /// What it was made for: `key(of:)`.
    let key: String
    /// The room as it is, 1024 by 512, all but the light itself (`panel`),
    /// which stands near enough to be seen from another side by each part of
    /// a model.
    let sharp: MTLTexture
    let panel: Panel?
    /// The room blurred for each roughness of `steps`, one under the other,
    /// and last of all spread over a whole half of the sky: what a matte
    /// surface facing each way takes in, over pi.
    let soft: MTLTexture
    /// How much of what a highlight gathers comes back, square on (red) and
    /// edge on (green), by how squarely it is seen across and by roughness
    /// down: the trace's own highlight summed over every way light comes.
    let share: MTLTexture
    /// Whether there is a floor for the model to darken.
    let hasFloor: Bool
    /// Where the light that falls on the floor comes from: ways up to it,
    /// each bringing the same share.
    let aims: [SIMD3<Float>]
    let device: MTLDevice

    static let width = 1024, height = 512
    static let softWidth = 256, softHeight = 128
    /// The roughnesses the soft rows are blurred for; the shader finds the
    /// two nearest (`photonzRoom`).
    static let steps: [Float] = [0.1, 0.2, 0.3, 0.4, 0.5, 0.65, 0.8, 1]

    private init(key: String, panel: Panel?, sharp: MTLTexture, soft: MTLTexture, share: MTLTexture, hasFloor: Bool, aims: [SIMD3<Float>],
                 device: MTLDevice) {
        self.panel = panel
        self.aims = aims
        self.device = device
        self.key = key
        self.sharp = sharp
        self.soft = soft
        self.share = share
        self.hasFloor = hasFloor
    }

    /// The light a document's models are seen in: its own where it is a real
    /// one, else the studio.
    public static func light(of document: SceneLight?) -> SceneLight {
        guard let document, document.real != nil else { return .studio }
        return document
    }

    static func key(of light: SceneLight) -> String {
        var key = "\(light.real?.rawValue ?? "")|\(light.angle)|\(light.altitude)|\(light.softness)|\(light.strength)"
        key += "|\(light.shaftColorHex)|\(light.cone)"
        if let f = light.floor { key += "|\(f.gloss)|\(f.colorHex)" }
        if let e = light.environment?.bounded {
            key += "|\(e.kind.rawValue)|\(e.intensity)|\(e.turn)|\(e.picturePath ?? "")"
        }
        return key
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [ModelerRoom] = []
    nonisolated(unsafe) private static var filter: (device: MTLDevice, queue: MTLCommandQueue, soften: MTLComputePipelineState,
                                                   layFloor: MTLComputePipelineState, share: MTLTexture)?

    /// The room `light` makes, made once and kept (the last two). Nil with no
    /// graphics chip.
    public static func made(for light: SceneLight) -> ModelerRoom? {
        lock.lock()
        defer { lock.unlock() }
        let key = key(of: light)
        if let found = kept.first(where: { $0.key == key }) { return found }
        guard let room = make(light, key: key) else { return nil }
        kept = [room] + kept.prefix(1)
        return room
    }

    /// Makes `light`'s room ready in the background, so the first time
    /// Textured is picked it is there.
    public static func prepare(for light: SceneLight?) {
        let light = self.light(of: light)
        DispatchQueue.global(qos: .utility).async { _ = made(for: light) }
    }

    private static func make(_ light: SceneLight, key: String) -> ModelerRoom? {
        guard let device = MaterialPatternShader.device else { return nil }
        if filter == nil {
            guard let queue = device.makeCommandQueue(),
                  let library = try? device.makeLibrary(source: filterSource, options: nil),
                  let soften = library.makeFunction(name: "soften").flatMap({ try? device.makeComputePipelineState(function: $0) }),
                  let floor = library.makeFunction(name: "layFloor").flatMap({ try? device.makeComputePipelineState(function: $0) })
            else { return nil }
            guard let sum = library.makeFunction(name: "sumShare").flatMap({ try? device.makeComputePipelineState(function: $0) }),
                  let share = texture(device, 32, 32, mipmapped: false),
                  let buffer = queue.makeCommandBuffer(), let compute = buffer.makeComputeCommandEncoder() else { return nil }
            compute.setComputePipelineState(sum)
            compute.setTexture(share, index: 0)
            compute.dispatchThreads(MTLSize(width: 32, height: 32, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            compute.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
            filter = (device, queue, soften, floor, share)
        }
        guard let filter, let sharp = texture(device, width, height, mipmapped: true),
              let soft = texture(device, softWidth, softHeight * (steps.count + 1), mipmapped: false) else { return nil }
        guard let whole = texture(device, width, height, mipmapped: true) else { return nil }
        let panel = panel(light)
        let (dome, texels) = texels(light, panel)
        for (into, from) in [(whole, texels), (sharp, dome)] {
            from.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                into.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: base,
                             bytesPerRow: width * 16)
            }
        }
        var levels = steps
        var count = UInt32(levels.count)
        func mips(_ buffer: MTLCommandBuffer, _ of: MTLTexture) {
            guard let blit = buffer.makeBlitCommandEncoder() else { return }
            blit.generateMipmaps(for: of)
            blit.endEncoding()
        }
        func soften(_ buffer: MTLCommandBuffer) {
            mips(buffer, whole)
            guard let compute = buffer.makeComputeCommandEncoder() else { return }
            compute.setComputePipelineState(filter.soften)
            compute.setTexture(whole, index: 0)
            compute.setTexture(soft, index: 1)
            compute.setBytes(&levels, length: levels.count * 4, index: 0)
            compute.setBytes(&count, length: 4, index: 1)
            compute.dispatchThreads(MTLSize(width: softWidth, height: softHeight * (steps.count + 1), depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            compute.endEncoding()
        }
        guard let buffer = filter.queue.makeCommandBuffer() else { return nil }
        soften(buffer)
        // The floor lies under the dome, lit by it and mirroring it as far
        // as its gloss goes, so it is laid once the dome is blurred, and the
        // whole room blurred again with it in.
        if let floor = light.floor {
            var lit = floorLight(texels, floor)
            for into in [whole, sharp] {
                guard let compute = buffer.makeComputeCommandEncoder() else { return nil }
                compute.setComputePipelineState(filter.layFloor)
                compute.setTexture(into, index: 0)
                compute.setTexture(soft, index: 1)
                compute.setTexture(filter.share, index: 2)
                compute.setBytes(&lit, length: 16, index: 0)
                compute.dispatchThreads(MTLSize(width: width, height: height / 2, depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
                compute.endEncoding()
            }
            soften(buffer)
        }
        mips(buffer, sharp)
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }
        return ModelerRoom(key: key, panel: panel, sharp: sharp, soft: soft, share: filter.share, hasFloor: light.floor != nil,
                           aims: light.floor == nil ? [] : aims(texels), device: device)
    }

    private static func texture(_ device: MTLDevice, _ w: Int, _ h: Int, mipmapped: Bool) -> MTLTexture? {
        // Whole floats read in from the processor's side; the chip filters
        // them all the same.
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: w, height: h,
                                                            mipmapped: mipmapped)
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .shared
        return device.makeTexture(descriptor: desc)
    }

    // MARK: What is seen from where the model stands

    /// One of the scene's lights as it is seen from the model.
    struct Panel {
        var toward: SIMD3<Float>
        /// Its radiance, and its size as tangents off its middle.
        var light: SIMD3<Float>
        var across: SIMD3<Float>, up: SIMD3<Float>
        var half: Float
        var square: Bool
        /// How far off it stands, in metres of the lit room; 0 for the sun.
        var distance: Float
        /// The light it throws on a surface facing it.
        var reaching: SIMD3<Float>
    }

    static func panel(_ light: SceneLight) -> Panel? {
        let l = LitStage.light(light, width: LitStage.wallHeight * 2, height: LitStage.wallHeight)
        let power = LightTransport.linear(l.rgb) * Float(max(l.intensity, 0))
        let direction = l.direction == .zero ? Vec3(0, -1, 0) : l.direction
        let toward = l.kind == .sun || l.position == .zero ? direction * -1 : l.position.normalized
        let d = l.position.length
        var a = direction.cross(Vec3(0, 1, 0)).normalized
        if a == .zero { a = Vec3(1, 0, 0) }
        let b = a.cross(direction).normalized
        func f(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        switch l.kind {
        case .area:
            guard d > 0 else { return nil }
            let half = max(l.size, 0.01) / 2
            return Panel(toward: f(toward), light: simd_min(power / Float(4 * half * half), SIMD3(repeating: 40)),
                         across: f(a), up: f(b), half: Float(half / d), square: true, distance: Float(d), reaching: power / Float(d * d))
        case .sun, .spot, .omni:
            // A light too small for the map to hold is spread as wide as it
            // can, and throws as much.
            let radius = l.kind == .sun ? max(l.size, 0.05) / 2 * .pi / 180 : atan(max(l.size, 0.001) / 2 / max(d, 0.01))
            let wide = max(radius, 1.2 * .pi / 180)
            let reaching = l.kind == .sun ? power : power / Float(max(d * d, 0.01))
            return Panel(toward: f(toward), light: reaching / Float(2 * .pi * (1 - cos(wide))), across: f(a), up: f(b),
                         half: Float(tan(wide)), square: false, distance: l.kind == .sun ? 0 : Float(d), reaching: reaching)
        }
    }

    /// The dome round the model, and the same with the light itself in it.
    static func texels(_ light: SceneLight, _ panel: Panel?) -> (dome: [SIMD4<Float>], lit: [SIMD4<Float>]) {
        var dome = [SIMD4<Float>](repeating: SIMD4(repeating: 0), count: width * height)
        if let env = light.environment?.bounded, env.intensity > 0 {
            let map = env.kind == .picture
                ? env.picturePath.flatMap { EnvironmentMap(picture: URL(fileURLWithPath: $0), env: env, width: width, height: height) }
                : EnvironmentMap(procedural: env, width: width, height: height)
            if let map { dome = map.texels }
        } else {
            // The room's even light (`LitScene.ambient`).
            let even = Float(0.015 + 0.1 * (1 - light.strength))
            dome = dome.map { _ in SIMD4(even, even, even, 0) }
        }
        let bare = dome
        let w = width, h = height
        var turns = [SIMD2<Float>](repeating: .zero, count: w)
        for i in 0..<w {
            let a = (Float(i) + 0.5) / Float(w) * 2 * .pi - .pi
            turns[i] = SIMD2(sin(a), -cos(a))
        }
        func way(_ i: Int, _ t: (s: Float, c: Float)) -> SIMD3<Float> {
            SIMD3(t.s * turns[i].x, t.c, t.s * turns[i].y)
        }
        func tilt(_ j: Int) -> (s: Float, c: Float) {
            let a = (Float(j) + 0.5) / Float(h) * .pi
            return (sin(a), cos(a))
        }
        if let panel {
            // Its edge softened over a texel, so it is no staircase.
            let soft = 1.2 * Float.pi / Float(h)
            for j in 0..<h {
                let t = tilt(j)
                for i in 0..<w {
                    let d = way(i, t), facing = simd_dot(d, panel.toward)
                    guard facing > 0.02 else { continue }
                    let x = abs(simd_dot(d, panel.across)) / facing, y = abs(simd_dot(d, panel.up)) / facing
                    let far = panel.square ? max(x, y) : (x * x + y * y).squareRoot()
                    let inside = min(max((panel.half + soft / 2 - far) / soft, 0), 1)
                    if inside > 0 { dome[j * w + i] += SIMD4(panel.light * inside, 0) }
                }
            }
        }
        return (bare, dome)
    }

    /// What the floor takes in from above, given back in its colour, where
    /// nothing stands in the way; and in w, how glossy it is.
    static func floorLight(_ texels: [SIMD4<Float>], _ floor: SceneFloor) -> SIMD4<Float> {
        var sum = SIMD3<Float>.zero
        for j in 0..<height / 2 {
            let a = (Float(j) + 0.5) / Float(height) * .pi
            var row = SIMD3<Float>.zero
            for i in 0..<width { let c = texels[j * width + i]; row += SIMD3(c.x, c.y, c.z) }
            sum += row * (sin(a) * cos(a))
        }
        let area = Float(2 * Double.pi / Double(width) * Double.pi / Double(height))
        let colour = LightTransport.linear(LitMaterial(colorHex: floor.colorHex).rgb)
        return SIMD4(colour * sum * (area / .pi), Float(floor.gloss))
    }

    /// `aims`: the ways to the light above, as many to each part of it as it
    /// lights the floor.
    static func aims(_ texels: [SIMD4<Float>], count: Int = 36) -> [SIMD3<Float>] {
        var total: Float = 0
        var rows = [Float](repeating: 0, count: height / 2)
        func lum(_ c: SIMD4<Float>) -> Float { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
        func weight(_ j: Int) -> Float {
            let a = (Float(j) + 0.5) / Float(height) * .pi
            return sin(a) * cos(a)
        }
        for j in rows.indices {
            var row: Float = 0
            for i in 0..<width { row += lum(texels[j * width + i]) }
            rows[j] = row * weight(j)
            total += rows[j]
        }
        guard total > 0 else { return [] }
        var out: [SIMD3<Float>] = []
        var run: Float = 0, next: Float = 0.5
        for j in rows.indices {
            guard out.count < count else { break }
            if run + rows[j] < next / Float(count) * total { run += rows[j]; continue }
            let w = weight(j)
            for i in 0..<width {
                run += lum(texels[j * width + i]) * w
                while out.count < count, run >= next / Float(count) * total {
                    let d = LitEnvironment.direction(u: (Double(i) + 0.5) / Double(width), v: (Double(j) + 0.5) / Double(height))
                    out.append(SIMD3(Float(d.x), Float(d.y), Float(d.z)))
                    next += 1
                }
            }
        }
        return out
    }

    static let filterSource = """
    #include <metal_stdlib>
    using namespace metal;
    constant float PI = 3.14159265358979;
    inline float3 envDir(float u, float v) {
        float th = v * PI, ph = (u - 0.5) * 2 * PI;
        return float3(sin(th) * sin(ph), cos(th), -sin(th) * cos(ph));
    }
    inline float2 envUV(float3 d) {
        return float2(atan2(d.x, -d.z) * (0.5 / PI) + 0.5, acos(clamp(d.y, -1.0, 1.0)) / PI);
    }
    inline float radical(uint b) { return float(reverse_bits(b)) * 2.3283064365386963e-10; }
    /// The room as a surface of each polish facing each way sees it: the
    /// spread of its highlight (the same GGX the trace uses) gathered over
    /// the map, the rows past the last over a whole half of the sky.
    kernel void soften(texture2d<float> room [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                       constant float *steps [[buffer(0)]], constant uint &count [[buffer(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
        constexpr sampler s(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
        uint W = out.get_width(), H = out.get_height() / (count + 1);
        uint row = gid.y / H;
        float3 n = envDir((float(gid.x) + 0.5) / float(W), (float(gid.y % H) + 0.5) / float(H));
        float3 a = abs(n.y) < 0.99 ? normalize(cross(n, float3(0, 1, 0))) : float3(1, 0, 0);
        float3 b = cross(n, a);
        bool matte = row >= count;
        float rough = matte ? 1 : steps[row], g = rough * rough;
        const uint N = 512;
        float texel = 4 * PI / float(room.get_width() * room.get_height());
        float3 sum = float3(0);
        float weight = 0;
        for (uint i = 0; i < N; i++) {
            float2 r = float2((float(i) + 0.5) / float(N), radical(i));
            float phi = 2 * PI * r.x;
            float3 l;
            float pdf, w;
            if (matte) {
                float c = sqrt(1 - r.y), q = sqrt(r.y);
                l = a * (q * cos(phi)) + b * (q * sin(phi)) + n * c;
                pdf = c / PI;
                w = 1;
            } else {
                float c = sqrt((1 - r.y) / (1 + (g * g - 1) * r.y)), q = sqrt(max(1 - c * c, 0.0));
                float3 h = a * (q * cos(phi)) + b * (q * sin(phi)) + n * c;
                l = 2 * dot(n, h) * h - n;
                w = dot(n, l);
                if (w <= 0) continue;
                float d = c * c * (g * g - 1) + 1;
                pdf = g * g / (PI * d * d) * 0.25;
            }
            float lod = clamp(0.5 * log2(1.0 / (float(N) * max(pdf, 1e-6) * texel)) + 1.0, 0.0, 6.0);
            sum += room.sample(s, envUV(l), level(lod)).rgb * w;
            weight += w;
        }
        out.write(float4(sum / max(weight, 1e-4), 1), gid);
    }
    kernel void sumShare(texture2d<float, access::write> out [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
        float nv = (float(gid.x) + 0.5) / 32.0, rough = (float(gid.y) + 0.5) / 32.0;
        float g = max(rough * rough, 0.002), k = g * 0.5 + 1e-4;
        float3 v = float3(sqrt(1 - nv * nv), 0, nv);
        float a = 0, b = 0;
        const uint N = 1024;
        for (uint i = 0; i < N; i++) {
            float2 r = float2((float(i) + 0.5) / float(N), radical(i));
            float phi = 2 * PI * r.x, c = sqrt((1 - r.y) / (1 + (g * g - 1) * r.y)), q = sqrt(max(1 - c * c, 0.0));
            float3 h = float3(q * cos(phi), q * sin(phi), c), l = 2 * dot(v, h) * h - v;
            if (l.z <= 0) continue;
            float vh = max(dot(v, h), 1e-4);
            float G = (nv / (nv * (1 - k) + k)) * (l.z / (l.z * (1 - k) + k)) * vh / (max(c, 1e-4) * nv);
            float f = pow(1 - vh, 5.0);
            a += (1 - f) * G;
            b += f * G;
        }
        out.write(float4(a / float(N), b / float(N), 0, 1), gid);
    }
    /// The floor, from the horizon down: its own colour lit, under what its
    /// gloss mirrors (`LitMaterial` as the trace lays a floor: roughness 0.9
    /// less 0.87 of the gloss, and a coat as strong as the gloss).
    kernel void layFloor(texture2d<float, access::read_write> room [[texture(0)]], texture2d<float> soft [[texture(1)]],
                         texture2d<float> shares [[texture(2)]], constant float4 &lit [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
        constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
        uint W = room.get_width(), H = room.get_height();
        uint2 at = uint2(gid.x, H - 1 - gid.y);
        float2 uv = float2((float(gid.x) + 0.5) / float(W), (float(gid.y) + 0.5) / float(H));
        float nv = max(cos(uv.y * PI), 0.02);
        float gloss = lit.w, rough = 0.9 - 0.87 * gloss;
        // The blurred row of its own polish.
        float row = rough < 0.5 ? clamp(rough * 10 - 1, 0.0, 4.0) : (rough < 0.8 ? 4 + (rough - 0.5) / 0.15 : 6 + (rough - 0.8) / 0.2);
        float v = min(uv.y, 0.5) ;
        float r0 = floor(row), k = row - r0;
        float3 a = soft.sample(s, float2(uv.x, (r0 + v) / 9.0)).rgb, b = soft.sample(s, float2(uv.x, (min(r0 + 1, 7.0) + v) / 9.0)).rgb;
        constexpr sampler e(filter::linear, address::clamp_to_edge);
        float2 ab = shares.sample(e, float2(nv, rough)).rg;
        float share = 0.04 * ab.x + ab.y;
        float3 c = lit.rgb * (1 - share) + mix(a, b, k) * share;
        float f = 0.04 + 0.96 * pow(1 - nv, 5.0);
        c = c * (1 - gloss * f) + gloss * f * min(soft.sample(s, float2(uv.x, (1 + v) / 9.0)).rgb, float3(1.5));
        room.write(float4(c, 0), at);
    }
    """
}
