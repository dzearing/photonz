import AppKit
import PhotonzCore
import SceneKit
import simd

/// What one viewport draws over the model at a size on the screen: marks
/// (`ModelerMark`), and small pictures that stand at a point of the model or
/// of the view (a size, a snap hint, the view cube, a traced picture).
///
/// It is part of the scene, so the frame that draws the model draws these too,
/// with the same camera: SceneKit takes a camera and every node changed beside
/// it in one step, and the shaders below find each mark's place on the screen
/// from that camera. Nothing drawn here can be a frame ahead of the model or
/// behind it. **Anything new drawn over the model at a point of it goes here**,
/// never in a SwiftUI or AppKit view over the viewport: those reach the screen
/// on a clock of their own (`what-is-selected-stays-glued-to-the-model-while`).
///
/// Not of the main actor, so a camera's move can be made by
/// `ModelerSceneHand`'s thread: one thread at a time shows anything here, the
/// main one only once that one has settled, which is why it is `Sendable`
/// unchecked.
public final class ModelerMarkLayer: @unchecked Sendable {
    public let node = SCNNode()
    private var dots = Inked()
    private var marks = Inked()
    private var pictures: [String: SCNNode] = [:]
    private var shown: [String: Picture] = [:]
    private let category: Int

    /// Marks as two meshes: the faint under the solid, which the model's
    /// shadow does not fall on (`overlay`).
    private struct Inked {
        let faint = SCNNode(), solid = SCNNode()
        var drawn: Drawn?

        mutating func show(_ wanted: Drawn) {
            guard wanted != drawn else { return }
            drawn = wanted
            faint.geometry = ModelerMarkLayer.geometry(wanted.marks.filter { !$0.isSolid }, wanted, solid: false)
            solid.geometry = ModelerMarkLayer.geometry(wanted.marks.filter(\.isSolid), wanted, solid: true)
        }
    }

    private struct Drawn: Equatable {
        var marks: [ModelerMark]
        var scale: Double
        var inks: Inks
    }

    /// What each ink is, in linear light. Read where the marks are worked
    /// out: the accent and the system's colours follow the appearance of the
    /// thread that asks.
    public struct Inks: Equatable, Sendable {
        private var light: [ModelerMark.Ink: SIMD4<Float>] = [:]

        public init() {
            for ink in ModelerMark.Ink.allCases { light[ink] = ModelerMarkLayer.linear(ModelerMarkLayer.colour(ink)) }
        }

        subscript(_ ink: ModelerMark.Ink) -> SIMD4<Float> { light[ink] ?? SIMD4(0, 0, 0, 1) }
    }

    /// Everything over the model in one viewport.
    public struct Over: Sendable {
        public var marks: [ModelerMark]
        /// The dots of a cage, under the marks, apart because there can be
        /// thousands and they change seldom.
        public var dots: [ModelerMark]
        public var pictures: [String: Picture]
        /// Pixels a point.
        public var scale: Double
        public var inks: Inks

        public init(marks: [ModelerMark], dots: [ModelerMark], pictures: [String: Picture] = [:], scale: Double, inks: Inks) {
            (self.marks, self.dots, self.pictures, self.scale, self.inks) = (marks, dots, pictures, scale, inks)
        }
    }

    /// A picture drawn point for point: `size` points, its middle `offset`
    /// (down the screen) from where it stands.
    public struct Picture: Equatable, Sendable {
        public enum Place: Equatable, Sendable { case model(Vec3), view(CGPoint) }

        public var image: CGImage
        public var size: CGSize
        public var at: Place
        public var offset: CGSize
        /// The nearest its middle comes to the view's edges.
        public var inset: CGSize?
        /// Drawn only while the point it stands at is in the view.
        public var needsItsPoint: Bool
        public var opacity: Double
        /// Under the marks: the traced picture, which stands for the model.
        public var underMarks: Bool
        /// Seconds it takes to come up. It goes at once.
        public var fadesIn: Double
        /// How light the ground behind the model is: what is see-through in
        /// the picture is mixed as a canvas mixes it over that.
        public var ground: Double

        public init(image: CGImage, size: CGSize, at: Place, offset: CGSize = .zero, inset: CGSize? = nil,
                    needsItsPoint: Bool = false, opacity: Double = 1, underMarks: Bool = false, fadesIn: Double = 0,
                    ground: Double = 0.13) {
            self.image = image
            self.size = size
            self.at = at
            self.offset = offset
            self.inset = inset
            self.needsItsPoint = needsItsPoint
            self.opacity = opacity
            self.underMarks = underMarks
            self.fadesIn = fadesIn
            self.ground = ground
        }

        public static func == (a: Picture, b: Picture) -> Bool {
            a.image === b.image && a.size == b.size && a.at == b.at && a.offset == b.offset && a.inset == b.inset
                && a.needsItsPoint == b.needsItsPoint && a.opacity == b.opacity && a.underMarks == b.underMarks
                && a.fadesIn == b.fadesIn && a.ground == b.ground
        }
    }

    /// Drawn by viewport `pane`'s camera alone.
    public init(pane: Int) {
        category = ModelerViewport.Category.overlay(pane)
        node.castsShadow = false
        for (i, child) in [dots.faint, dots.solid, marks.faint, marks.solid].enumerated() {
            child.renderingOrder = ModelerViewport.Order.marks + i
            child.castsShadow = false
            node.addChildNode(child)
        }
        ModelerViewport.setCategory(node, category)
    }

    /// Shows `over` and nothing else.
    public func show(_ over: Over) {
        marks.show(Drawn(marks: over.marks, scale: over.scale, inks: over.inks))
        dots.show(Drawn(marks: over.dots, scale: over.scale, inks: over.inks))
        for name in Set(shown.keys).union(over.pictures.keys) { show(over.pictures[name], as: name, scale: over.scale) }
    }

    /// The picture called `name`, or none.
    private func show(_ picture: Picture?, as name: String, scale: Double) {
        guard picture != shown[name] else { return }
        let was = shown[name]
        shown[name] = picture
        guard let picture else {
            pictures.removeValue(forKey: name)?.removeFromParentNode()
            return
        }
        let child = pictures[name] ?? {
            let new = SCNNode()
            new.castsShadow = false
            new.categoryBitMask = category
            node.addChildNode(new)
            pictures[name] = new
            return new
        }()
        child.renderingOrder = ModelerViewport.Order.marks + (picture.underMarks ? -1 : 4)
        let material = child.geometry?.firstMaterial ?? Self.pictureMaterial()
        if was?.image !== picture.image { material.diffuse.contents = Self.texture(of: picture.image) ?? picture.image }
        // The view cube is a new picture in the same place at every move.
        var other = picture
        other.image = was?.image ?? picture.image
        if other != was { child.geometry = Self.geometry(picture, material: material, scale: scale) }
        guard was == nil, picture.fadesIn > 0 else {
            child.opacity = picture.opacity
            return
        }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        child.opacity = 0
        SCNTransaction.commit()
        SCNTransaction.begin()
        SCNTransaction.animationDuration = picture.fadesIn
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        child.opacity = picture.opacity
        SCNTransaction.commit()
    }

    // MARK: Colours

    /// A colour as the shaders take it: in linear light, its alpha beside it.
    static func linear(_ colour: NSColor) -> SIMD4<Float> {
        let c = colour.usingColorSpace(.sRGB) ?? .black
        func light(_ v: CGFloat) -> Float { Float(v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)) }
        return SIMD4(light(c.redComponent), light(c.greenComponent), light(c.blueComponent), Float(c.alphaComponent))
    }

    private static func colour(_ ink: ModelerMark.Ink) -> NSColor {
        switch ink {
        case .accent: .controlAccentColor
        case .white: .white
        case .black: .black
        case .pink: .systemPink
        case .redline: NSColor(srgbRed: 1, green: 0x3B / 255, blue: 0x30 / 255, alpha: 1)
        case .band: .systemBlue
        case .grey: .systemGray
        }
    }

    /// An ink at an opacity.
    private static func colour(_ ink: ModelerMark.Ink, _ opacity: Double, _ inks: Inks) -> SIMD4<Float> {
        var c = inks[ink]
        // The scene mixes in linear light, where a clear white reads whiter
        // and a clear black paler than on a canvas: weighed back.
        let alpha = switch ink {
        case .white: pow(opacity, 1.8)
        case .black: 1 - pow(1 - opacity, 2.2)
        default: opacity
        }
        c.w = Float(alpha)
        return c
    }

    // MARK: Geometry

    private static func source<V>(_ values: [V], _ semantic: SCNGeometrySource.Semantic, _ count: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: values.count,
                          usesFloatComponents: true, componentsPerVector: count, bytesPerComponent: 4, dataOffset: 0,
                          dataStride: MemoryLayout<V>.stride)
    }

    /// Everything, as SceneKit sees it when it decides what a camera can see:
    /// a mark reaches past its place, and one placed on the view has none in
    /// the model.
    nonisolated(unsafe) private static let everywhere = (min: SCNVector3(-1e4, -1e4, -1e4), max: SCNVector3(1e4, 1e4, 1e4))

    private static func geometry(_ marks: [ModelerMark], _ drawn: Drawn, solid: Bool) -> SCNGeometry? {
        guard !marks.isEmpty else { return nil }
        let mesh = ModelerMarkMesh(marks, scale: drawn.scale) { colour($0, $1, drawn.inks) }
        guard !mesh.isEmpty else { return nil }
        let geometry = SCNGeometry(
            sources: [source(mesh.places, .vertex, 3), source(mesh.before, .normal, 3), source(mesh.after, .tangent, 4),
                      source(mesh.colours, .color, 4), source(mesh.corners, .texcoord, 2), source(mesh.facts, .texcoord, 2)],
            elements: [SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)])
        geometry.materials = [solid ? solidMarks : faintMarks]
        geometry.boundingBox = everywhere
        return geometry
    }

    /// Lit by nothing and in front of everything. The key light's shadow is
    /// laid over the whole frame at the end, read off the depth buffer
    /// (`ModelerGroundShadow`), so what is `solid` says it is 300 metres off,
    /// where no shadow falls; what is faint leaves the shadow under it be.
    private static func overlay(solid: Bool) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor.white
        m.isDoubleSided = true
        m.blendMode = .alpha
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = solid
        return m
    }

    /// Where a corner lies `photonzShift` pixels (y down) from a place on the
    /// screen, found with the frame's own camera, in the eye's own space: not
    /// back through the projection, whose inverse loses depth
    /// (`ModelerViewport.wideLines`).
    private static let onScreen = """
        float4 photonzEye(float2 ndc, float4x4 projection) {
            float depth = projection[3][3] > 0.5 ? 1.0 : 300.0;
            return float4(ndc.x * depth / projection[0][0], ndc.y * depth / projection[1][1], -300.0, 1.0);
        }
        """

    // Made once and never changed.
    nonisolated(unsafe) private static let solidMarks = markMaterial(solid: true)
    nonisolated(unsafe) private static let faintMarks = markMaterial(solid: false)

    private static func markMaterial(solid: Bool) -> SCNMaterial {
        let m = overlay(solid: solid)
        m.shaderModifiers = [.geometry: """
        \(onScreen)
        // A place on the screen in pixels from its middle, y up, and how far
        // off it is. What is behind the eye is brought up to just before it,
        // along the way to `to`: a little past the 0.011 under which nothing
        // is drawn, or rounding leaves half of them under it and the whole
        // line is gone.
        float3 photonzPixel(float3 p, float3 to, bool onView, float4x4 mvp, float2 halfView) {
            if (onView) { return float3(p.x - halfView.x, halfView.y - p.y, 1.0); }
            float4 c = mvp * float4(p, 1.0);
            if (c.w < 0.012) {
                float4 t = mvp * float4(to, 1.0);
                if (t.w > 0.012) { c = mix(t, c, (t.w - 0.012) / (t.w - c.w)); }
            }
            float w = max(c.w, 0.011);
            return float3(c.xy / w * halfView, c.w);
        }
        #pragma varyings
        float4 photonzShape;
        float4 photonzInk;
        #pragma body
        uint photonzCode = uint(_geometry.texcoords[1].y + 0.5);
        uint photonzKind = photonzCode % 4;
        bool photonzOnView = photonzCode >= 128;
        float photonzSize = _geometry.texcoords[1].x;
        float2 photonzHalf = 0.5 / scn_frame.inverseResolution;
        float4x4 photonzMVP = scn_node.modelViewProjectionTransform;
        float3 photonzHere = _geometry.position.xyz;
        float3 photonzPrior = _geometry.normal;
        float3 photonzNext = _geometry.tangent.xyz;
        bool photonzStart = (photonzCode / 4) % 2 == 1, photonzEnd = (photonzCode / 8) % 2 == 1;
        float3 photonzAt = photonzPixel(photonzHere, photonzStart ? photonzNext : photonzPrior, photonzOnView, photonzMVP, photonzHalf);
        float2 photonzPut = photonzAt.xy;
        out.photonzInk = _geometry.color;
        out.photonzShape = float4(0.0, -1.0, 1.0, float(photonzKind));
        if (photonzKind == 0) {
            float2 photonzA = photonzPixel(photonzPrior, photonzHere, photonzOnView, photonzMVP, photonzHalf).xy;
            float2 photonzB = photonzPixel(photonzNext, photonzHere, photonzOnView, photonzMVP, photonzHalf).xy;
            float2 photonzIn = photonzAt.xy - photonzA, photonzOut = photonzB - photonzAt.xy;
            float photonzLIn = length(photonzIn), photonzLOut = length(photonzOut);
            float2 photonzD1 = photonzLIn > 1e-3 ? photonzIn / photonzLIn : float2(0.0);
            float2 photonzD2 = photonzLOut > 1e-3 ? photonzOut / photonzLOut : float2(0.0);
            if (photonzStart || photonzLIn <= 1e-3) { photonzD1 = photonzD2; }
            if (photonzEnd || photonzLOut <= 1e-3) { photonzD2 = photonzD1; }
            float2 photonzN = float2(-photonzD1.y, photonzD1.x);
            float2 photonzM = photonzN + float2(-photonzD2.y, photonzD2.x);
            float photonzML = length(photonzM);
            photonzM = photonzML > 1e-3 ? photonzM / photonzML : photonzN;
            // A pixel wider than the line, for its soft edge.
            float photonzWide = photonzSize + 1.0, photonzSide = _geometry.texcoords[0].x;
            photonzPut += photonzM * photonzSide * photonzWide / max(dot(photonzM, photonzN), 0.4);
            float photonzBefore = -1.0, photonzPast = -1.0;
            if ((photonzCode / 64) % 2 == 1) {
                photonzBefore = (photonzCode / 16) % 2 == 1 ? -photonzLIn : -1e4;
                photonzPast = (photonzCode / 32) % 2 == 1 ? -photonzLOut : -1e4;
                if (photonzStart) { photonzPut -= photonzD2 * photonzWide; photonzBefore = photonzWide; }
                if (photonzEnd) { photonzPut += photonzD1 * photonzWide; photonzPast = photonzWide; }
                if (photonzStart && (photonzCode / 32) % 2 == 1) { photonzPast = -photonzLOut - photonzWide; }
                if (photonzEnd && (photonzCode / 16) % 2 == 1) { photonzBefore = -photonzLIn - photonzWide; }
            }
            out.photonzShape = float4(photonzSide * photonzWide, photonzBefore, photonzSize, photonzPast);
            // Which kind it is rides on the ink, whose alpha is never over 1.
            out.photonzInk.a += 2.0;
        } else if (photonzKind == 1) {
            float2 photonzCorner = _geometry.texcoords[0] * (photonzSize + 1.0);
            photonzPut += photonzCorner;
            out.photonzShape = float4(photonzCorner, photonzSize, photonzPrior.x);
            out.photonzInk.a += 4.0;
        } else if (photonzKind == 3) {
            bool photonzTurned = (photonzCode / 64) % 2 == 1;
            float2 photonzCorner = _geometry.texcoords[0] * ((photonzTurned ? photonzSize * 1.4143 : photonzSize) + 1.0);
            photonzPut += photonzCorner;
            out.photonzShape = float4(photonzCorner, photonzSize, 0.0);
            out.photonzInk.a += photonzTurned ? 8.0 : 6.0;
        }
        if (photonzKind != 2 && photonzAt.z < 0.011) { photonzPut = float2(1e6); }
        _geometry.position = scn_node.inverseModelViewTransform
            * photonzEye(photonzPut / photonzHalf, scn_frame.projectionTransform);
        """, .fragment: """
        #pragma transparent
        #pragma varyings
        float4 photonzShape;
        float4 photonzInk;
        #pragma body
        float photonzAlpha = in.photonzInk.a;
        float photonzCover = 1.0;
        if (photonzAlpha > 5.5) {
            bool turned = photonzAlpha > 7.5;
            photonzAlpha -= turned ? 8.0 : 6.0;
            float2 off = abs(in.photonzShape.xy);
            float r = turned ? (off.x + off.y) * 0.70711 : max(off.x, off.y);
            photonzCover = clamp(in.photonzShape.z - r + 0.5, 0.0, 1.0);
        } else if (photonzAlpha > 3.5) {
            photonzAlpha -= 4.0;
            float r = length(in.photonzShape.xy);
            photonzCover = clamp(in.photonzShape.z - r + 0.5, 0.0, 1.0) * clamp(r - in.photonzShape.w + 0.5, 0.0, 1.0);
        } else if (photonzAlpha > 1.5) {
            photonzAlpha -= 2.0;
            float past = max(max(in.photonzShape.y, in.photonzShape.w), 0.0);
            photonzCover = clamp(in.photonzShape.z - length(float2(in.photonzShape.x, past)) + 0.5, 0.0, 1.0);
        }
        photonzAlpha *= photonzCover;
        if (photonzAlpha < 0.01) { discard_fragment(); }
        _output.color = float4(in.photonzInk.rgb * photonzAlpha, photonzAlpha);
        """]
        return m
    }

    private static func pictureMaterial() -> SCNMaterial {
        let m = overlay(solid: true)
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.diffuse.mipFilter = .none
        m.diffuse.wrapS = .clamp
        m.diffuse.wrapT = .clamp
        m.shaderModifiers = [.geometry: """
        \(onScreen)
        #pragma varyings
        float photonzGround;
        #pragma body
        out.photonzGround = _geometry.texcoords[1].x;
        float2 photonzView = 1.0 / scn_frame.inverseResolution;
        float2 photonzHalf = _geometry.normal.xy;
        float photonzFlags = _geometry.normal.z;
        float2 photonzAt;
        bool photonzGone = false;
        if (photonzFlags >= 2.0) {
            photonzAt = _geometry.position.xy;
            photonzFlags -= 2.0;
        } else {
            float4 c = scn_node.modelViewProjectionTransform * float4(_geometry.position.xyz, 1.0);
            photonzGone = c.w < 0.011;
            photonzAt = (c.xy / max(c.w, 0.011) * float2(0.5, -0.5) + 0.5) * photonzView;
            if (photonzFlags >= 1.0 && (any(photonzAt < 0.0) || any(photonzAt > photonzView))) { photonzGone = true; }
        }
        photonzAt += _geometry.tangent.xy;
        if (_geometry.tangent.z >= 0.0) {
            photonzAt = max(min(photonzAt, photonzView - _geometry.tangent.zw), _geometry.tangent.zw);
        }
        // On whole pixels, so its letters are as sharp as they were made.
        float2 photonzPut = round(photonzAt - photonzHalf) + _geometry.texcoords[0] * photonzHalf * 2.0;
        float2 photonzNDC = float2(photonzPut.x / photonzView.x * 2.0 - 1.0, 1.0 - photonzPut.y / photonzView.y * 2.0);
        if (photonzGone) { photonzNDC = float2(1e6); }
        _geometry.position = scn_node.inverseModelViewTransform * photonzEye(photonzNDC, scn_frame.projectionTransform);
        """, .fragment: """
        #pragma transparent
        #pragma varyings
        float photonzGround;
        #pragma declaration
        float3 photonzLight(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }
        float3 photonzCoded(float3 c) { return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }
        #pragma body
        // The scene mixes in linear light, a canvas in coded colour, where a
        // shadow reads darker and a light paler. What a canvas would show over
        // the ground, less what the ground will add.
        float photonzAlpha = _output.color.a;
        if (photonzAlpha < 0.01) { discard_fragment(); }
        if (photonzAlpha > 0.0 && photonzAlpha < 1.0) {
            float3 photonzUnder = photonzLight(float3(in.photonzGround));
            float3 photonzWant = photonzLight(photonzCoded(saturate(_output.color.rgb / photonzAlpha)) * photonzAlpha
                                              + in.photonzGround * (1.0 - photonzAlpha));
            float3 photonzLeft = photonzWant / max(photonzUnder, 1e-4);
            photonzAlpha = max(photonzAlpha, 1.0 - min(photonzLeft.r, min(photonzLeft.g, photonzLeft.b)));
            _output.color = float4(max(photonzWant - (1.0 - photonzAlpha) * photonzUnder, 0.0), photonzAlpha);
        }
        """]
        return m
    }

    private static let device = MTLCreateSystemDefaultDevice()

    /// A colour times its alpha, as Core Graphics draws it, to the colour
    /// alone, as SceneKit takes a texture's: one row an alpha.
    private static let alone: [UInt8] = {
        var out = [UInt8](repeating: 0, count: 1 << 16)
        for a in 1..<256 {
            for v in 0..<256 {
                let whole = (v * 255 + a / 2) / a
                out[(a << 8) + v] = UInt8(min(whole, 255))
            }
        }
        return out
    }()

    /// A small picture as the graphics chip takes it. SceneKit makes one of a
    /// `CGImage` itself, a pixel at a time, which took a millisecond of every
    /// move of an orbit for the view cube alone.
    private static func texture(of image: CGImage) -> MTLTexture? {
        let width = image.width, height = image.height
        guard width * height <= 1 << 18, width > 0, height > 0, let device, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        alone.withUnsafeBufferPointer { alone in
            for i in stride(from: 0, to: width * height * 4, by: 4) where bytes[i + 3] > 0 && bytes[i + 3] < 255 {
                let row = Int(bytes[i + 3]) << 8
                for k in i..<(i + 3) { bytes[k] = alone[row + Int(bytes[k])] }
            }
        }
        let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        wanted.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: wanted) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        return texture
    }

    private static func geometry(_ p: Picture, material: SCNMaterial, scale: Double) -> SCNGeometry {
        var at = SIMD3<Float>.zero
        var flags: Float = p.needsItsPoint ? 1 : 0
        switch p.at {
        case .model(let v): at = SIMD3(Float(v.x), Float(v.y), Float(v.z))
        case .view(let v):
            at = SIMD3(Float(v.x * scale), Float(v.y * scale), 0)
            flags += 2
        }
        let half = SIMD3(Float(p.size.width * scale / 2), Float(p.size.height * scale / 2), flags)
        let inset = p.inset.map { SIMD2(Float($0.width * scale), Float($0.height * scale)) } ?? SIMD2(-1, -1)
        let offset = SIMD4(Float(p.offset.width * scale), Float(p.offset.height * scale), inset.x, inset.y)
        let corners = [SIMD2<Float>(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        let geometry = SCNGeometry(
            sources: [source([at, at, at, at], .vertex, 3), source([half, half, half, half], .normal, 3),
                      source([offset, offset, offset, offset], .tangent, 4), source(corners, .texcoord, 2),
                      source([SIMD2<Float>](repeating: SIMD2(Float(p.ground), 0), count: 4), .texcoord, 2)],
            elements: [SCNGeometryElement(indices: [0, 1, 2, 0, 2, 3] as [UInt32], primitiveType: .triangles)])
        geometry.materials = [material]
        geometry.boundingBox = everywhere
        return geometry
    }
}
