import AppKit
import CoreGraphics
import PhotonzCore
import SceneKit

// MARK: - A sculpt drawn in one of its clays
//
// The clay's ball (`SculptClay.Look`) is drawn once into a small picture, and
// each pixel of the sculpt is looked up in it by the way it faces from the
// eye. How the surface bends comes with each corner
// (`SculptChange.Point.bend`, the second texture coordinate), so a hollow is
// darkened and a ridge lightened at any angle and any distance. None of the
// scene's lights are asked and no shadow falls on it, so it costs less than
// the plain shading it stands in for.

/// Each clay's ball, drawn once.
private final class ClayBalls: @unchecked Sendable {
    static let shared = ClayBalls()
    private let lock = NSLock()
    private var kept: [SculptClay.Look: (picture: CGImage?, mid: Float)] = [:]

    func ball(_ clay: SculptClay.Look) -> (picture: CGImage?, mid: Float) {
        lock.withLock {
            if let ball = kept[clay] { return ball }
            let ball = (ModelerViewport.clayBall(clay), clay.mid)
            kept[clay] = ball
            return ball
        }
    }
}

extension ModelerViewport {

    /// Draws `m` in `clay`. `size` is what its bends are times (how big the
    /// sculpt is, `setClaySize`, or 1 where they have had that); `tint` what a picked one is tinted with.
    /// `bends` is false for what brings none with its corners: a skeleton's balls.
    static func wearClay(_ clay: SculptClay.Look, tint: NSColor?, size: Float, bends: Bool = true, on m: SCNMaterial) {
        m.lightingModel = .constant
        m.diffuse.contents = NSColor.white
        func number(_ v: Float) -> String { String(format: "%.6f", v) }
        func vector(_ v: SIMD3<Float>) -> String { "float3(\(number(v.x)), \(number(v.y)), \(number(v.z)))" }
        let picked = tint.map { "photonzClayed = mix(photonzClayed, \(vector(linear($0))) * photonzShade(photonzClayed, photonzClayMid), 0.55);" } ?? ""
        var modifiers = m.shaderModifiers ?? [:]
        // The bend, carried across each triangle.
        if bends, let geometry = modifiers[.geometry] {
            modifiers[.geometry] = geometry
                .replacingOccurrences(of: "#pragma varyings", with: "#pragma varyings\nfloat photonzBend;")
                .replacingOccurrences(of: "#pragma body", with: "#pragma body\nout.photonzBend = _geometry.texcoords[1].x;")
        }
        modifiers[.fragment] = """
        float photonzGrey(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
        float photonzShade(float3 c, float mid) { return min(0.5 * pow(max(photonzGrey(c), 0.0) / max(mid, 0.0001), 0.75), 1.1); }
        #pragma arguments
        texture2d<float> photonzClay;
        float photonzClaySize;
        float3 photonzHollow;
        float3 photonzRidge;
        float photonzClayMid;
        #pragma body
        constexpr sampler photonzSmooth(filter::linear, address::clamp_to_edge);
        // Which way the surface faces from the eye that sees it, so a ball
        // off to one side is lit as one in the middle.
        float3 photonzSee = normalize(_surface.view);
        float3 photonzFace = normalize(_surface.normal);
        float3 photonzRight = normalize(cross(float3(0.0, 1.0, 0.0), photonzSee));
        float2 photonzAt = float2(dot(photonzFace, photonzRight), -dot(photonzFace, cross(photonzSee, photonzRight)));
        float photonzFar = max(length(photonzAt), 1.0);
        float3 photonzClayed = photonzClay.sample(photonzSmooth, 0.5 + 0.5 * \(number(SculptClay.Look.reach)) * photonzAt / photonzFar).rgb;
        float photonzBent = \(bends ? "in.photonzBend" : "0.0") * photonzClaySize;
        float photonzInto = max(-photonzBent - \(number(SculptClay.Look.least)), 0.0);
        float photonzOut = max(photonzBent - \(number(SculptClay.Look.least)), 0.0);
        photonzInto /= photonzInto + \(number(SculptClay.Look.halfHollow));
        photonzOut /= photonzOut + \(number(SculptClay.Look.halfRidge));
        photonzClayed = photonzClayed * mix(float3(1.0), photonzHollow, photonzInto) + photonzRidge * photonzOut;
        \(picked)
        // What the sculpt itself wears over it: dark where masked, a region's
        // own colour where those show, the back of a face cool.
        float3 photonzWorn = _surface.diffuse.rgb;
        float photonzMost = max(max(photonzWorn.r, max(photonzWorn.g, photonzWorn.b)), 0.0001);
        float3 photonzHue = photonzWorn / photonzMost;
        float photonzStrong = smoothstep(0.0, 0.3, 1.0 - min(photonzHue.r, min(photonzHue.g, photonzHue.b)));
        float3 photonzLaid = photonzShade(photonzClayed, photonzClayMid) * photonzMost * photonzHue * photonzHue * 1.25;
        _output.color = float4(mix(photonzClayed * photonzWorn, photonzLaid, photonzStrong), 1.0);
        """
        m.shaderModifiers = modifiers
        changeClay(to: clay, on: m)
        setClaySize(size, on: m)
    }

    private static func isClay(_ m: SCNMaterial) -> Bool {
        m.shaderModifiers?[.fragment]?.contains("photonzClaySize") == true
    }

    /// Draws `m`, already in a clay, in another. The clays differ only in
    /// what they hand the one shader, so nothing is made or compiled again.
    public static func changeClay(to clay: SculptClay.Look, on m: SCNMaterial) {
        guard isClay(m) else { return }
        let kept = ClayBalls.shared.ball(clay)
        if let ball = kept.picture {
            let picture = SCNMaterialProperty(contents: ball)
            picture.mipFilter = .none
            m.setValue(picture, forKey: "photonzClay")
        }
        m.setValue(NSValue(scnVector3: SCNVector3(clay.hollow.x, clay.hollow.y, clay.hollow.z)), forKey: "photonzHollow")
        m.setValue(NSValue(scnVector3: SCNVector3(clay.ridge.x, clay.ridge.y, clay.ridge.z)), forKey: "photonzRidge")
        m.setValue(NSNumber(value: kept.mid), forKey: "photonzClayMid")
    }

    /// The same for everything under `node`.
    public static func changeClay(to clay: SculptClay.Look, under node: SCNNode) {
        node.enumerateHierarchy { one, _ in one.geometry?.materials.forEach { changeClay(to: clay, on: $0) } }
    }

    /// How big the sculpt is, metres: what its bends are measured against.
    static func setClaySize(_ size: Float, on m: SCNMaterial) {
        guard isClay(m) else { return }
        m.setValue(NSNumber(value: size), forKey: "photonzClaySize")
    }

    private static func linear(_ c: NSColor) -> SIMD3<Float> {
        let c = c.usingColorSpace(.sRGB) ?? .gray
        func one(_ v: CGFloat) -> Float { Float(v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)) }
        return SIMD3(one(c.redComponent), one(c.greenComponent), one(c.blueComponent))
    }

    /// The clay's ball as a picture.
    public static func clayBall(_ clay: SculptClay.Look, side: Int = 256) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = CGDataProvider(data: Data(clay.ballPicture(side)) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - A model's picture with its sculpts in clay

extension ModelRenderer {
    /// Every sculpt under `node` drawn in `clay` for one picture (an agent
    /// checking its forms); hands back what each wore, to be put back.
    static func putInClay(_ clay: SculptClay.Look, under node: SCNNode) -> [(node: SCNNode, geometry: SCNGeometry)] {
        var was: [(node: SCNNode, geometry: SCNGeometry)] = []
        node.enumerateHierarchy { one, _ in
            guard let geometry = one.geometry, geometry.materials.contains(where: { PrimitiveMesh.isSculpt($0.name ?? "") }),
                  let places = geometry.sources(for: .vertex).first, let facing = geometry.sources(for: .normal).first else { return }
            let positions = LitMesh.read3(places), normals = LitMesh.read3(facing)
            guard positions.count == normals.count, geometry.elements.count == geometry.materials.count else { return }
            var mesh = PrimitiveMesh(), materials = geometry.materials
            (mesh.positions, mesh.normals) = (positions, normals)
            for (i, element) in geometry.elements.enumerated() where PrimitiveMesh.isSculpt(materials[i].name ?? "") {
                let corners = LitMesh.triangles(element, vertexCount: positions.count)
                var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
                for c in corners { (lo, hi) = (pointwiseMin(lo, positions[c]), pointwiseMax(hi, positions[c])) }
                mesh.surfaces.append(.init(name: "Sculpt\(i)", indices: corners.map(UInt32.init)))
                let m = SCNMaterial(), e = hi - lo
                m.name = materials[i].name
                m.isDoubleSided = true
                ModelerViewport.seenFromEitherSide(m, backTint: true, nudge: 0)
                ModelerViewport.wearClay(clay, tint: nil, size: corners.isEmpty ? 1 : max(e.x, e.y, e.z), on: m)
                materials[i] = m
            }
            let bends = mesh.bends { _ in true }.map { CGPoint(x: CGFloat($0), y: 0) }
            let uvs = geometry.sources(for: .texcoord).first ?? SCNGeometrySource(textureCoordinates: [CGPoint](repeating: .zero, count: positions.count))
            let made = SCNGeometry(sources: [places, facing, uvs, SCNGeometrySource(textureCoordinates: bends)], elements: geometry.elements)
            made.materials = materials
            was.append((one, geometry))
            one.geometry = made
        }
        return was
    }
}
