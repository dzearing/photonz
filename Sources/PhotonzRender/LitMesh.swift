import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PhotonzCore
import SceneKit
import simd

/// A picture laid on one face of a solid (words, a picture or a clip put on
/// it, `SolidFace`): which face, where on it as shares of the face (top left
/// 0, 0, and it may reach past the face's edge as the layer did past the
/// solid's), and how far it stands off the face, in canvas points, so it is
/// drawn over the face and never into it.
public struct FaceSheet: @unchecked Sendable {
    public var picture: CGImage
    public var face: SolidFace
    public var rect: CGRect
    public var liftPoints: Double

    public init(picture: CGImage, face: SolidFace, rect: CGRect, liftPoints: Double = 0.15) {
        self.picture = picture
        self.face = face
        self.rect = rect
        self.liftPoints = liftPoints
    }

    /// Its corners, top left, top right, bottom right and bottom left as
    /// the picture is seen, for a solid `extent` big centred on its middle,
    /// at `unitsPerPoint` of the solid's units to a canvas point.
    public func corners(extent: SIMD3<Float>, unitsPerPoint: Double) -> [SIMD3<Float>] {
        let e = SIMD3<Double>(Double(extent.x), Double(extent.y), Double(extent.z))
        let lift = face.normal * (liftPoints * unitsPerPoint)
        let r = rect
        return [(r.minX, r.minY), (r.maxX, r.minY), (r.maxX, r.maxY), (r.minX, r.maxY)].map { s, t in
            let p = face.point(s: Double(s), t: Double(t), extent: e) + lift
            return SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z))
        }
    }

    /// The face's outward direction, in the solid's units.
    public var normal: SIMD3<Float> {
        let n = face.normal
        return SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z))
    }
}

/// A solid's surface as triangles, for the real-light renderer
/// (`LightTransport`): a model file's meshes or an extruded layer's block,
/// read out of SceneKit once and kept. Each triangle carries its corners'
/// normals and texture places and which of the mesh's surfaces it is; each
/// surface its colour, picture, roughness, metal and glow, as the file made
/// it. Positions are in the mesh's own units, centred on its bounds.
public struct LitMesh: @unchecked Sendable {
    public struct Surface {
        /// Linear base colour.
        public var color: SIMD3<Float>
        public var roughness: Float
        public var metalness: Float
        public var clearcoat: Float
        /// How much it glows with its own colour or picture (a screen).
        public var emission: Float
        /// The picture on it, if any, wrapped by its texture places.
        public var picture: CGImage?
        /// How much light passes through it, bending, as through glass.
        public var transmission: Float
        /// A display: it shines with its picture and a light in the room
        /// only gleams on its glass (its clear coat), never lighting the
        /// picture as paint, so a dark window on it stays dark under a spot.
        public var isDisplay: Bool
        /// A real material's layers beyond these (`NaturalMaterial`), nil
        /// for a plain surface.
        public var layers: LitSurface?
        /// A sheet laid on a solid's face (`FaceSheet`): there only as much
        /// as its picture covers, so the eye and the light pass through its
        /// clear parts to the face under it (the glass of a pane round a
        /// terminal's words).
        public var cutsOut = false

        public init(color: SIMD3<Float>, roughness: Float = 0.5, metalness: Float = 0, clearcoat: Float = 0,
                    emission: Float = 0, picture: CGImage? = nil, transmission: Float = 0,
                    isDisplay: Bool = false, layers: LitSurface? = nil) {
            self.color = color
            self.roughness = roughness
            self.metalness = metalness
            self.clearcoat = clearcoat
            self.emission = emission
            self.picture = picture
            self.transmission = transmission
            self.isDisplay = isDisplay
            self.layers = layers
        }

        /// A display's glass: smooth, with a clear coat that mirrors a light
        /// as a gleam.
        static let displayRoughness: Float = 0.2
        static let displayCoat: Float = 0.5
    }

    /// Three corners per triangle.
    public var positions: [SIMD3<Float>]
    public var normals: [SIMD3<Float>]
    public var uvs: [SIMD2<Float>]
    /// One per triangle: its surface's index.
    public var surfaceOfTriangle: [UInt16]
    public var surfaces: [Surface]
    /// Surface names, as the file names them, index for index.
    public var surfaceNames: [String?]
    /// The part of a model made a node per part each surface belongs to
    /// (`PrimitiveModel.partNodeName`), index for index; nil, or past the
    /// end, for a surface of no part.
    public var surfaceParts: [UUID?] = []
    /// How opaque each part its keys have faded is, 0 to 1; a part not
    /// listed is solid. The tracer draws a surface or none, so a fade is
    /// rooms with the part and without it, blended (`showing(at:of:)`).
    public var partOpacities: [UUID: Double] = [:]
    /// Width, height and depth of its bounds.
    public var extent: SIMD3<Float>
    /// Where its middle was in the file's own frame before it was centred:
    /// a position here plus this is the point in the model, which is where
    /// a pattern laid in the model's metres is measured from.
    public var middle: SIMD3<Float> = .zero
    /// Its units are real metres (a solid modelled here), so what a material
    /// says in metres (a flake, a tow of carbon, a window's thickness) is
    /// that big on the model however small the set draws it.
    public var inMetres = false
    /// How far each corner was sunk into the surface by its material's
    /// relief (`MaterialDisplacement`), in the mesh's own units; empty when
    /// none was. A pattern is read where the corner was, so its colour
    /// stays on the shape it carved.
    public var sinks: [Float] = []
    /// For an extruded layer, the outline it was pushed back from: where a
    /// material with fibres (fur, plush, felt) roots its strands.
    public var fibreOutline: FibreOutline?

    /// Which pose of a moving model this is (`Posable`), part of its
    /// `shapeKey`: 0 for a mesh that holds still.
    public var pose = 0

    /// An extruded block's outline, in the mesh's own units with the origin
    /// top left over a box `size` big (the block is centred on that box's
    /// middle, front face toward +z), `depth` deep with edges rounded by
    /// `bevel`. `key` names it, so its strands' roots are worked out once.
    public struct FibreOutline: @unchecked Sendable {
        public var path: CGPath
        public var size: CGSize
        public var depth: Double
        public var bevel: Double
        public var key: Int

        public init(path: CGPath, size: CGSize, depth: Double, bevel: Double, key: Int) {
            self.path = path
            self.size = size
            self.depth = depth
            self.bevel = bevel
            self.key = key
        }
    }

    public var triangleCount: Int { surfaceOfTriangle.count }

    /// A cheap print of its shape for the traced picture's keys: up to 97
    /// corners read evenly through it (ends included), so two meshes with
    /// the same count, size and ends but a different middle (two Follow
    /// Path blends eased differently) are told apart. `LitMeshShapeKeyTests`.
    public var shapeKey: Int {
        var hasher = Hasher()
        let n = positions.count
        hasher.combine(n)
        hasher.combine(pose)
        guard n > 0 else { return hasher.finalize() }
        let reads = min(n, 97)
        for k in 0..<reads {
            let p = positions[reads == 1 ? 0 : k * (n - 1) / (reads - 1)]
            hasher.combine(p.x.bitPattern)
            hasher.combine(p.y.bitPattern)
            hasher.combine(p.z.bitPattern)
        }
        return hasher.finalize()
    }

    /// The most triangles one mesh brings; a bigger one leaves out its
    /// smallest. A car of 200 modelled parts with rolled panel edges is about
    /// a million: at 400,000 (until 2026-12-19) it came out full of holes. A
    /// creature sculpted down to its scales is four million, all the smallest
    /// of them the scales: at 1,600,000 (until 2026-12-22) its face was gone.
    /// About 120 bytes each while the mesh is kept.
    public static let mostTriangles = 10_000_000

    /// The mesh with the named surfaces wearing `screens` and glowing as a
    /// screen does.
    public func dressed(screens: [String: CGImage]) -> LitMesh {
        guard !screens.isEmpty else { return self }
        var copy = self
        for (i, name) in surfaceNames.enumerated() {
            guard let name, let picture = screens[name] else { continue }
            copy.surfaces[i] = Surface(color: SIMD3(1, 1, 1), roughness: Surface.displayRoughness, metalness: 0,
                                       clearcoat: Surface.displayCoat, emission: 1, picture: picture,
                                       isDisplay: true)
        }
        return copy
    }

    /// The mesh with `sheets` laid on its faces: two triangles each, a
    /// surface of their own that shines with the sheet's picture as a screen
    /// does and is there only where the picture covers. Its extent stays the
    /// solid's own, so carrying words never changes the solid's size.
    /// `unitsPerPoint`: the mesh's units to a canvas point.
    public func carrying(_ sheets: [FaceSheet], unitsPerPoint: Double) -> LitMesh {
        guard !sheets.isEmpty, unitsPerPoint.isFinite, unitsPerPoint > 0 else { return self }
        var copy = self
        for sheet in sheets {
            guard copy.surfaces.count < Int(UInt16.max) else { continue }
            let slot = UInt16(copy.surfaces.count)
            var surface = Surface(color: SIMD3(1, 1, 1), roughness: Surface.displayRoughness, metalness: 0,
                                  clearcoat: Surface.displayCoat, emission: 1, picture: sheet.picture, isDisplay: true)
            surface.cutsOut = true
            copy.surfaces.append(surface)
            copy.surfaceNames.append(nil)
            let c = sheet.corners(extent: extent, unitsPerPoint: unitsPerPoint)
            let uv: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
            for (a, b, d) in [(0, 3, 2), (0, 2, 1)] {
                for k in [a, b, d] {
                    copy.positions.append(c[k])
                    copy.normals.append(sheet.normal)
                    copy.uvs.append(uv[k])
                }
                copy.surfaceOfTriangle.append(slot)
            }
        }
        return copy
    }

    /// The fades its surfaces are in, the whole mesh faded by `whole`.
    public func fades(of whole: LitFade) -> [LitFade] {
        [whole] + Set(partOpacities.values).map { LitFade(opacity: $0).inside(whole) }
    }

    /// The mesh as it stands in the room `at` of the way along the ones a
    /// frame is blended from (`LitFade.rooms`): only the triangles whose part
    /// is there, its size and middle its own whatever is missing.
    public func showing(at: Double, of whole: LitFade) -> LitMesh {
        let there = surfaces.indices.map { i -> Bool in
            guard i < surfaceParts.count, let part = surfaceParts[i], let opacity = partOpacities[part] else {
                return whole.shows(at: at)
            }
            return LitFade(opacity: opacity).inside(whole).shows(at: at)
        }
        if there.allSatisfy({ $0 }) { return self }
        var copy = self
        copy.positions = []; copy.normals = []; copy.uvs = []; copy.surfaceOfTriangle = []; copy.sinks = []
        let sunk = sinks.count == positions.count
        // Run by run: a part's triangles lie together.
        var t = 0
        while t < triangleCount {
            let shown = there[Int(surfaceOfTriangle[t])]
            var end = t + 1
            while end < triangleCount, there[Int(surfaceOfTriangle[end])] == shown { end += 1 }
            if shown {
                copy.positions += positions[t * 3..<end * 3]
                copy.normals += normals[t * 3..<end * 3]
                copy.uvs += uvs[t * 3..<end * 3]
                copy.surfaceOfTriangle += surfaceOfTriangle[t..<end]
                if sunk { copy.sinks += sinks[t * 3..<end * 3] }
            }
            t = end
        }
        return copy
    }

    /// The mesh with every surface made of `material`: its layers, polish,
    /// metal, coat and glass. A material that takes a colour keeps each
    /// surface's own colour and picture (the layer's colour, the words on
    /// its face); one with its own (a bare metal, wood) wears that instead.
    /// `colorDepth`, for glass: how far through it light goes before it has
    /// taken the colour once, in metres (the material's own when nil).
    public func wearing(_ material: NaturalMaterial, colorDepth: Double? = nil, fibres: FibreLook? = nil) -> LitMesh {
        wearing(colorDepth: colorDepth, fibres: fibres, finish: { _ in nil }) { _ in material }
    }

    /// The mesh with each surface made of the material `material(for:)`
    /// gives its name (nil for a surface with none, which stays as the
    /// file made it). A screen showing a picture is never dressed.
    /// `finish(for:)` is what is tuned on that surface's material.
    public func wearing(colorDepth: Double? = nil, fibres: FibreLook? = nil,
                        finish: (String?) -> MaterialTuning? = { _ in nil },
                        _ material: (String?) -> NaturalMaterial?) -> LitMesh {
        var copy = self
        for i in copy.surfaces.indices where !copy.surfaces[i].isDisplay {
            let name = i < surfaceNames.count ? surfaceNames[i] : nil
            guard let worn = material(name) else { continue }
            let look = finish(name)
            var s = copy.surfaces[i]
            // Its sheen, its skin and the light under it go by the colour it
            // really is (a picture on it has no one colour to go by).
            let tint = worn.takesColor && s.picture == nil ? LightTransport.hex(linear: s.color) : nil
            let made = worn.material(tintHex: tint, fibres: fibres, finish: look).bounded
            if !worn.takesColor || look?.colorHex != nil {
                s.color = LightTransport.linear(made.rgb)
                s.picture = nil
            }
            s.color = Self.windowColor(made.surface, s.color, glass: made.transmission)
            s.roughness = Float(made.roughness)
            s.metalness = Float(made.metalness)
            s.clearcoat = Float(made.clearcoat)
            s.transmission = Float(made.transmission)
            s.emission = 0
            s.layers = made.surface
            if let colorDepth, colorDepth > 0, made.surface?.isWindow != true { s.layers?.absorptionDistance = colorDepth }
            copy.surfaces[i] = s
        }
        return copy
    }

    /// A window's colour as the trace takes it: what its pane lets through.
    /// One part way out of a solid (`glass`, the share of it that is glass
    /// yet) has one colour for its paint and its pane, and a pane's is pale:
    /// it comes over as the cube of the share, so the paint that is left
    /// never brightens on the way (it went white half way, 2026-12-19).
    static func windowColor(_ layers: LitSurface?, _ color: SIMD3<Float>, glass: Double) -> SIMD3<Float> {
        guard let layers, layers.isWindow else { return color }
        let pane = layers.windowPane(color: Vec3(Double(color.x), Double(color.y), Double(color.z)))
        let share = Float(min(max(glass, 0), 1))
        return color + (SIMD3(Float(pane.x), Float(pane.y), Float(pane.z)) - color) * (share * share * share)
    }

    /// The mesh with the pattern `pattern(for:)` gives a surface's name
    /// laid on the material it wears (`MaterialPattern`), where its
    /// placement says. A surface with no material, or a screen, is left
    /// alone.
    public func laying(_ pattern: (String?) -> (MaterialPattern, MaterialPlacement)?) -> LitMesh {
        var copy = self
        var onFaces: Set<Int> = [], timbers: Set<Int> = [], starts: Set<Int> = []
        for i in copy.surfaces.indices where !copy.surfaces[i].isDisplay && copy.surfaces[i].layers != nil {
            guard let (laid, place) = pattern(i < surfaceNames.count ? surfaceNames[i] : nil) else { continue }
            copy.surfaces[i].layers?.pattern = laid
            copy.surfaces[i].layers?.placement = place
            if laid.kind.liesOnFaces { onFaces.insert(i) }
            if laid.followsTimber { timbers.insert(i) }
            if place.start != nil { starts.insert(i) }
            if let finish = laid.wood?.finish {
                var m = LitMaterial(colorHex: "#808080")
                m.surface = copy.surfaces[i].layers
                finish.dress(&m)
                copy.surfaces[i].roughness = Float(m.roughness)
                copy.surfaces[i].clearcoat = Float(m.clearcoat)
                copy.surfaces[i].layers = m.surface
            }
            if laid.wood != nil { copy.surfaces[i].layers?.detailStrength = 0 }
        }
        for (i, timber) in self.timbers(of: timbers) { copy.surfaces[i].layers?.placement?.timber = timber }
        for i in starts {
            let begun = copy.surfaces[i].layers?.placement?.started(at: corners(of: i))
            copy.surfaces[i].layers?.placement = begun
        }
        for (i, round) in rounds(of: onFaces) {
            let place = copy.surfaces[i].layers?.placement
            copy.surfaces[i].layers?.placement = place?.rolled(round)
        }
        return copy
    }

    /// Every corner of surface `i`, in the model's own frame.
    private func corners(of i: Int) -> [Vec3] {
        var out: [Vec3] = []
        for t in 0..<triangleCount where Int(surfaceOfTriangle[t]) == i {
            for k in 0..<3 {
                let p = positions[t * 3 + k] + middle
                out.append(Vec3(Double(p.x), Double(p.y), Double(p.z)))
            }
        }
        return out
    }

    /// The timbers the surfaces `wanted` belong to (`TimberFinder`), in the
    /// model's own frame.
    func timbers(of wanted: Set<Int>) -> [Int: MaterialPlacement.Timber] {
        guard !wanted.isEmpty else { return [:] }
        func vector(_ v: SIMD3<Float>) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }
        return TimberFinder.timbers(corners: positions.prefix(triangleCount * 3).map { vector($0 + middle) },
                                    normals: normals.prefix(triangleCount * 3).map(vector),
                                    surface: surfaceOfTriangle.prefix(triangleCount).map(Int.init), wanted: wanted) { i in
            i < surfaceNames.count ? ModelerAssembly.partNumber(ofSurface: surfaceNames[i]) : 0
        }
    }

    /// The round faces among the surfaces `wanted`, in the model's own
    /// frame, for boards and photos to be rolled round
    /// (`MaterialPlacement.Round`). Read off a few dozen corners of each.
    func rounds(of wanted: Set<Int>) -> [Int: MaterialPlacement.Round] {
        guard !wanted.isEmpty else { return [:] }
        let isWanted = surfaces.indices.map { wanted.contains($0) }
        var counts = [Int](repeating: 0, count: surfaces.count)
        for s in surfaceOfTriangle where Int(s) < counts.count { counts[Int(s)] += 1 }
        var seen = [Int](repeating: 0, count: surfaces.count)
        var points: [Int: [Vec3]] = [:], normals: [Int: [Vec3]] = [:]
        for t in 0..<triangleCount {
            let s = Int(surfaceOfTriangle[t])
            guard s < isWanted.count, isWanted[s] else { continue }
            defer { seen[s] += 1 }
            guard seen[s] % max(1, counts[s] / 64) == 0 else { continue }
            for k in 0..<3 {
                let p = positions[t * 3 + k] + middle, n = self.normals[t * 3 + k]
                points[s, default: []].append(Vec3(Double(p.x), Double(p.y), Double(p.z)))
                normals[s, default: []].append(Vec3(Double(n.x), Double(n.y), Double(n.z)))
            }
        }
        return points.reduce(into: [:]) { out, entry in
            out[entry.key] = MaterialPlacement.Round(points: entry.value, normals: normals[entry.key] ?? [])
        }
    }

    /// The mesh with each keyed part wearing its look at this moment
    /// (`ModelerPartLooks.swift`): a material, dissolved as far as its keys
    /// have it, made in full; a colour alone recolours what the part wears
    /// (`worn` gives a surface's material by name) unless that keeps its own
    /// colour. `base` is the model's own colour.
    public func looking(_ looks: [UUID: ModelerPartLook], base: String,
                        finish: (String?) -> MaterialTuning? = { _ in nil },
                        worn: (String?) -> NaturalMaterial?) -> LitMesh {
        guard !looks.isEmpty else { return self }
        var copy = self
        for i in copy.surfaces.indices where !copy.surfaces[i].isDisplay {
            guard i < surfaceParts.count, let part = surfaceParts[i], let look = looks[part] else { continue }
            let name = i < surfaceNames.count ? surfaceNames[i] : nil
            var s = copy.surfaces[i]
            if let made = look.litMaterial(baseHex: base, finish: finish(name)) {
                s.color = Self.windowColor(made.surface, LightTransport.linear(made.rgb), glass: made.transmission)
                if look.keepsItsOwnColor { s.picture = nil }
                s.roughness = Float(made.roughness)
                s.metalness = Float(made.metalness)
                s.clearcoat = Float(made.clearcoat)
                s.transmission = Float(made.transmission)
                s.emission = 0
                s.layers = made.surface
            } else if let hex = look.colorHex {
                if worn(name)?.takesColor == false { continue }
                s.color = Self.windowColor(s.layers, LightTransport.linear(LitMaterial(colorHex: hex).rgb), glass: Double(s.transmission))
            }
            copy.surfaces[i] = s
        }
        return copy
    }

    // MARK: Reading SceneKit

    /// Every triangle under `root`, in `root`'s own frame, centred on their
    /// bounds. Nil when there are none.
    public static func make(from root: SCNNode) -> LitMesh? { make(from: root, box: nil) }

    /// Every triangle under `root`, already centred on the middle of a box
    /// `box` big (an extruded layer's own box, which its outline may not
    /// fill): kept where they are, and the box taken as the extent.
    public static func make(from root: SCNNode, box: SIMD3<Float>?) -> LitMesh? {
        // A made shape (a box, an extruded outline) takes its settings only
        // when a transaction is flushed, and a render thread has no run loop
        // to flush it: until then its triangles are a unit cube or nothing.
        SCNTransaction.flush()
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var surfaceOf: [UInt16] = []
        var surfaces: [Surface] = []
        var names: [String?] = []
        var parts: [UUID?] = []
        // By the part too: two parts sharing a material fade on their own.
        struct SurfaceKey: Hashable { let material: ObjectIdentifier, part: UUID? }
        var surfaceIndex: [SurfaceKey: UInt16] = [:]

        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, !node.isHidden else { return }
            // The part whose node this sits in, if any.
            var part: UUID?
            var up: SCNNode? = node
            while let n = up, part == nil, n !== root {
                part = PrimitiveModel.part(ofNode: n.name)
                up = n.parent
            }
            let toRoot = root.simdConvertTransform(matrix_identity_float4x4, from: node)
            let normalMatrix = simd_transpose(simd_inverse(simd_float3x3(
                SIMD3(toRoot.columns.0.x, toRoot.columns.0.y, toRoot.columns.0.z),
                SIMD3(toRoot.columns.1.x, toRoot.columns.1.y, toRoot.columns.1.z),
                SIMD3(toRoot.columns.2.x, toRoot.columns.2.y, toRoot.columns.2.z))))
            guard let vertexSource = geometry.sources(for: .vertex).first else { return }
            let vertices = Self.read3(vertexSource)
            let normalSource = geometry.sources(for: .normal).first
            let vertexNormals = normalSource.map(Self.read3) ?? []
            let texSource = geometry.sources(for: .texcoord).first
            let vertexUVs = texSource.map(Self.read2) ?? []
            let materials = geometry.materials
            for (elementIndex, element) in geometry.elements.enumerated() {
                let indices = Self.triangles(element, vertexCount: vertices.count)
                guard !indices.isEmpty else { continue }
                var slot: UInt16 = 0
                if !materials.isEmpty {
                    let material = materials[elementIndex % materials.count]
                    let key = SurfaceKey(material: ObjectIdentifier(material), part: part)
                    if let hit = surfaceIndex[key] {
                        slot = hit
                    } else if surfaces.count < Int(UInt16.max) {
                        slot = UInt16(surfaces.count)
                        surfaceIndex[key] = slot
                        surfaces.append(Self.surface(of: material))
                        names.append(material.name)
                        parts.append(part)
                    }
                } else if surfaces.isEmpty {
                    surfaces.append(Surface(color: SIMD3(0.7, 0.7, 0.7)))
                    names.append(nil)
                    parts.append(nil)
                }
                var t = 0
                while t + 2 < indices.count {
                    for k in 0..<3 {
                        let i = indices[t + k]
                        let v = vertices[i]
                        let w = toRoot * SIMD4(v.x, v.y, v.z, 1)
                        positions.append(SIMD3(w.x, w.y, w.z))
                        let n = i < vertexNormals.count ? simd_normalize(normalMatrix * vertexNormals[i]) : .zero
                        normals.append(n.x.isFinite ? n : .zero)
                        uvs.append(i < vertexUVs.count ? vertexUVs[i] : .zero)
                    }
                    surfaceOf.append(slot)
                    t += 3
                }
            }
        }
        guard !surfaceOf.isEmpty, !surfaces.isEmpty else { return nil }

        // Corners with no normal of their own take their triangle's face.
        for t in 0..<surfaceOf.count {
            let a = positions[t * 3], b = positions[t * 3 + 1], c = positions[t * 3 + 2]
            let face = simd_normalize(simd_cross(b - a, c - a))
            for k in 0..<3 where simd_length_squared(normals[t * 3 + k]) < 0.5 {
                normals[t * 3 + k] = face.x.isFinite ? face : SIMD3(0, 0, 1)
            }
        }

        var mesh = LitMesh(positions: positions, normals: normals, uvs: uvs, surfaceOfTriangle: surfaceOf,
                           surfaces: surfaces, surfaceNames: names, extent: .zero)
        mesh.surfaceParts = parts
        if mesh.triangleCount > mostTriangles { mesh.thin(to: mostTriangles) }
        if let box {
            mesh.extent = box
        } else {
            mesh.centre()
        }
        return mesh
    }

    /// A model file's meshes, its own lights and cameras left out.
    /// What the file was read into is let go here and not when the caller's
    /// job ends, which for an export is the whole film.
    public static func make(modelData data: Data, fileExtension: String) -> LitMesh? {
        autoreleasepool {
            scene(of: data, fileExtension: fileExtension).flatMap { make(from: $0.rootNode) }
        }
    }

    /// A model file's scene, read through a file of its own.
    static func scene(of data: Data, fileExtension: String) -> SCNScene? {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-litmesh-\(UUID().uuidString).\(fileExtension)")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? data.write(to: file)) != nil else { return nil }
        return try? SCNScene(url: file, options: nil)
    }

    /// A model file's meshes with each part node of a file made per part
    /// (`PrimitiveModel.partNodeName`) moved where `posed` has it, about the
    /// middle the whole has at rest and at its rest size: the model holds
    /// still while its parts move and fade. A part faded right out is left
    /// out, and with every part out the mesh is empty, still the model's
    /// size; one part way is whole, its fade in `partOpacities`. `reshaped` is the nodes a keyed
    /// shape makes again, by name (`ModelShapeMemo`).
    public static func make(modelData data: Data, fileExtension: String,
                            posed: [UUID: ModelerPartPose], reshaped: [String: PrimitiveMesh] = [:]) -> LitMesh? {
        autoreleasepool { read(data, fileExtension: fileExtension, posed: posed, reshaped: reshaped) }
    }

    private static func read(_ data: Data, fileExtension: String, posed: [UUID: ModelerPartPose],
                             reshaped: [String: PrimitiveMesh]) -> LitMesh? {
        guard let scene = scene(of: data, fileExtension: fileExtension) else { return nil }
        guard let rest = make(from: scene.rootNode) else { return nil }
        let (lo, hi) = scene.rootNode.boundingBox
        let middle = SIMD3<Float>(Float(lo.x + hi.x) / 2, Float(lo.y + hi.y) / 2, Float(lo.z + hi.z) / 2)
        let holder = SCNNode(), inner = SCNNode()
        for child in scene.rootNode.childNodes { inner.addChildNode(child) }
        inner.simdPosition = -middle
        holder.addChildNode(inner)
        // Keyed faces as far out as their keys have them (`ModelShapeMemo`).
        var built: [String: SCNGeometry] = [:]
        if !reshaped.isEmpty { inner.reshapeModelParts(reshaped, rest: &built) }
        inner.enumerateHierarchy { node, _ in
            guard let id = PrimitiveModel.part(ofNode: node.name), let pose = posed[id] else { return }
            node.simdTransform = ModelRenderer.matrix(pose)
            node.isHidden = LitFade(opacity: pose.opacity).isGone
        }
        // Nothing showing is a model with nothing to show, not one that
        // cannot be read: that is stood up as a flat card of its picture, at
        // the card's size and place, for the frames before its first part
        // came in.
        var mesh = make(from: holder, box: rest.extent)
            ?? LitMesh(positions: [], normals: [], uvs: [], surfaceOfTriangle: [], surfaces: [], surfaceNames: [],
                       extent: rest.extent)
        mesh.partOpacities = posed.mapValues(\.opacity).filter { !LitFade(opacity: $0.value).isSolid }
        mesh.pose = poseKey(posed)
        return mesh
    }

    static func poseKey(_ poses: [UUID: ModelerPartPose]) -> Int {
        var hasher = Hasher()
        hasher.combine(poses)
        return hasher.finalize()
    }

    private mutating func centre() {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
        for p in positions { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        let middle = (lo + hi) / 2
        for i in positions.indices { positions[i] -= middle }
        self.middle += middle
        extent = hi - lo
    }

    /// Leaves out the smallest triangles past `most`: dropping every third
    /// one alike puts a hole in the widest, flattest face.
    mutating func thin(to most: Int) {
        let n = triangleCount
        guard n > most, most > 0 else { return }
        var areas = [Float](repeating: 0, count: n)
        for t in 0..<n {
            let a = positions[t * 3], b = positions[t * 3 + 1], c = positions[t * 3 + 2]
            areas[t] = simd_length(simd_cross(b - a, c - a))
        }
        var keep = [Bool](repeating: false, count: n)
        let widest = Array(0..<n).sorted { (x: Int, y: Int) -> Bool in
            areas[x] == areas[y] ? x < y : areas[x] > areas[y]
        }
        for t in widest.prefix(most) { keep[t] = true }
        var p: [SIMD3<Float>] = [], nn: [SIMD3<Float>] = [], u: [SIMD2<Float>] = [], s: [UInt16] = []
        p.reserveCapacity(most * 3)
        for t in 0..<n where keep[t] {
            for k in 0..<3 { p.append(positions[t * 3 + k]); nn.append(normals[t * 3 + k]); u.append(uvs[t * 3 + k]) }
            s.append(surfaceOfTriangle[t])
        }
        positions = p; normals = nn; uvs = u; surfaceOfTriangle = s
    }

    // MARK: Sources and elements

    static func read3(_ source: SCNGeometrySource) -> [SIMD3<Float>] {
        readFloats(source, components: 3).map { SIMD3($0[0], $0[1], $0[2]) }
    }

    static func read2(_ source: SCNGeometrySource) -> [SIMD2<Float>] {
        readFloats(source, components: 2).map { SIMD2($0[0], $0[1]) }
    }

    private static func readFloats(_ source: SCNGeometrySource, components: Int) -> [[Float]] {
        let count = source.vectorCount
        let per = source.componentsPerVector
        let bytes = source.bytesPerComponent
        let stride = source.dataStride
        let offset = source.dataOffset
        let floats = source.usesFloatComponents
        guard count > 0, per >= components, stride > 0 else { return [] }
        let data = source.data
        var out: [[Float]] = []
        out.reserveCapacity(count)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for v in 0..<count {
                var item = [Float](repeating: 0, count: components)
                for c in 0..<components {
                    let at = offset + v * stride + c * bytes
                    guard at + bytes <= raw.count else { continue }
                    switch (floats, bytes) {
                    case (true, 4): item[c] = raw.loadUnaligned(fromByteOffset: at, as: Float.self)
                    case (true, 8): item[c] = Float(raw.loadUnaligned(fromByteOffset: at, as: Double.self))
                    case (false, 1): item[c] = Float(raw.load(fromByteOffset: at, as: UInt8.self))
                    case (false, 2): item[c] = Float(raw.loadUnaligned(fromByteOffset: at, as: Int16.self))
                    case (false, 4): item[c] = Float(raw.loadUnaligned(fromByteOffset: at, as: Int32.self))
                    default: break
                    }
                }
                out.append(item)
            }
        }
        return out
    }

    /// An element's triangles as corner indices, three by three.
    static func triangles(_ element: SCNGeometryElement, vertexCount: Int) -> [Int] {
        let size = element.bytesPerIndex
        let data = element.data
        func index(_ i: Int, _ raw: UnsafeRawBufferPointer) -> Int {
            let at = i * size
            guard at + size <= raw.count else { return -1 }
            switch size {
            case 1: return Int(raw.load(fromByteOffset: at, as: UInt8.self))
            case 2: return Int(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))
            case 4: return Int(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
            default: return -1
            }
        }
        var out: [Int] = []
        data.withUnsafeBytes { raw in
            let count = raw.count / max(size, 1)
            switch element.primitiveType {
            case .triangles:
                out.reserveCapacity(count)
                for i in 0..<(element.primitiveCount * 3) where i < count { out.append(index(i, raw)) }
            case .triangleStrip:
                let n = element.primitiveCount + 2
                guard n >= 3 else { break }
                for i in 0..<(n - 2) where i + 2 < count {
                    let a = index(i, raw), b = index(i + 1, raw), c = index(i + 2, raw)
                    out += i % 2 == 0 ? [a, b, c] : [b, a, c]
                }
            case .polygon:
                // The first primitiveCount entries are each polygon's corner
                // count, then the corners; each is fanned from its first.
                var cursor = element.primitiveCount
                for p in 0..<element.primitiveCount where p < count {
                    let corners = index(p, raw)
                    guard corners >= 3 else { cursor += max(corners, 0); continue }
                    let first = index(cursor, raw)
                    for k in 1..<(corners - 1) {
                        out += [first, index(cursor + k, raw), index(cursor + k + 1, raw)]
                    }
                    cursor += corners
                }
            default:
                break
            }
        }
        // Any triangle naming a corner that is not there is dropped whole.
        var kept: [Int] = []
        kept.reserveCapacity(out.count)
        var t = 0
        while t + 2 < out.count {
            let tri = out[t..<t + 3]
            if tri.allSatisfy({ $0 >= 0 && $0 < vertexCount }) { kept += tri }
            t += 3
        }
        return kept
    }

    // MARK: Materials

    static func surface(of material: SCNMaterial) -> Surface {
        var color = SIMD3<Float>(0.7, 0.7, 0.7)
        var picture: CGImage?
        switch contents(material.diffuse.contents) {
        case let .color(c): color = c
        case let .picture(p): picture = p; color = SIMD3(1, 1, 1)
        case .none: break
        }
        color *= Float(material.diffuse.intensity)
        let pbr = material.lightingModel == .physicallyBased
        let roughness = scalar(material.roughness.contents) ?? (pbr ? 0.5 : 0.45)
        let metalness = pbr ? (scalar(material.metalness.contents) ?? 0) : 0
        var emission: Float = 0
        var display = false
        if case let .color(e) = contents(material.emission.contents), simd_reduce_max(e) > 0.02 {
            // A glowing colour glows as that colour over the base.
            emission = simd_reduce_max(e) * Float(material.emission.intensity)
            if picture == nil { color = e }
        } else if case let .picture(p) = contents(material.emission.contents) {
            emission = Float(material.emission.intensity)
            picture = p
            color = SIMD3(1, 1, 1)
            // A surface glowing with a picture is a screen: it shines, and
            // its glass gleams.
            display = true
        }
        var coat = pbr ? (scalar(material.clearCoat.contents) ?? 0) : 0
        var smoothness = roughness
        if display {
            coat = max(coat, Surface.displayCoat)
            smoothness = min(smoothness, Surface.displayRoughness)
        }
        return Surface(color: color, roughness: min(max(smoothness, LitMaterialBounds.smoothest), 1),
                       metalness: display ? 0 : min(max(metalness, 0), 1), clearcoat: min(max(coat, 0), 1),
                       emission: emission, picture: picture, isDisplay: display)
    }

    enum Contents { case color(SIMD3<Float>), picture(CGImage), none }

    static func contents(_ value: Any?) -> Contents {
        guard let value else { return .none }
        if CFGetTypeID(value as CFTypeRef) == CGColor.typeID {
            // The type was just checked: a Core Foundation cast cannot fail.
            return color(unsafeBitCast(value as AnyObject, to: CGColor.self))
        }
        if let ns = value as? NSColor { return color(ns.cgColor) }
        if CFGetTypeID(value as CFTypeRef) == CGImage.typeID {
            return .picture(unsafeBitCast(value as AnyObject, to: CGImage.self))
        }
        if let image = value as? NSImage, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return .picture(cg)
        }
        var url: URL?
        if let u = value as? URL { url = u }
        if let s = value as? String { url = s.hasPrefix("file:") ? URL(string: s) : URL(fileURLWithPath: s) }
        if let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return .picture(cg)
        }
        return .none
    }

    static func color(_ c: CGColor) -> Contents {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let s = c.converted(to: space, intent: .defaultIntent, options: nil),
              let comps = s.components, comps.count >= 3 else {
            let g = Float(c.components?.first ?? 0.7)
            return .color(SIMD3(repeating: linear(g)))
        }
        return .color(SIMD3(linear(Float(comps[0])), linear(Float(comps[1])), linear(Float(comps[2]))))
    }

    static func linear(_ v: Float) -> Float {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    static func scalar(_ value: Any?) -> Float? {
        if let n = value as? NSNumber { return n.floatValue }
        if let d = value as? Double { return Float(d) }
        if let f = value as? CGFloat { return Float(f) }
        if case let .color(c) = contents(value) { return simd_reduce_max(c) }
        return nil
    }
}

/// The smoothest a surface may be (a perfect mirror is all sparkle and no
/// picture): `LitMaterial.smoothest`.
enum LitMaterialBounds {
    static let smoothest: Float = Float(LitMaterial.smoothest)
}
