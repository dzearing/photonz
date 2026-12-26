import CoreGraphics
import Foundation
import PhotonzCore
import SceneKit

// MARK: - A solid made from numbers, as a model file
//
// `SolidPrimitive` builds its triangles in PhotonzCore; here they become a
// SceneKit node with one named material per surface in the solid's colour,
// and that node is written out as USDZ: the model file a layer keeps in the
// store, so a sphere or a draped cloth is drawn, lit, dressed, saved and
// copied exactly as a model a person brought in.

public enum PrimitiveModel {

    /// The kind of file a solid drawn and push-pulled here is written as
    /// (`make(_:colorHex:)` on a body says why).
    static let modelledExtension = "scn"

    /// A solid's file, ready to keep: its bytes, its kind, the surfaces it
    /// names and how wide it is for its height.
    public struct Made: Sendable {
        public var data: Data
        public var fileExtension: String
        public var materials: [String]
        public var aspect: CGFloat
    }

    /// The node for `mesh`: one geometry, one element and one named
    /// material per surface, every surface in `colorHex`.
    public static func node(_ mesh: PrimitiveMesh, colorHex: String) -> SCNNode {
        let vertices = SCNGeometrySource(vertices: mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) })
        let normals = SCNGeometrySource(normals: mesh.normals.map { SCNVector3($0.x, $0.y, $0.z) })
        let uvs = SCNGeometrySource(textureCoordinates: mesh.uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat(1 - $0.y)) })
        let elements = mesh.surfaces.map { SCNGeometryElement(indices: $0.indices, primitiveType: .triangles) }
        let geometry = SCNGeometry(sources: [vertices, normals, uvs], elements: elements)
        let colour = Self.color(colorHex)
        geometry.materials = mesh.surfaces.map { surface in
            let material = SCNMaterial()
            material.name = surface.name
            material.lightingModel = .physicallyBased
            material.diffuse.contents = colour
            material.roughness.contents = 0.55
            material.metalness.contents = 0.0
            material.isDoubleSided = false
            return material
        }
        let node = SCNNode(geometry: geometry)
        node.name = "Solid"
        return node
    }

    /// The solid as a USDZ file. Nil where the Mac cannot write one.
    public static func make(_ solid: SolidPrimitive) -> Made? {
        make(solid.mesh(detail: .fine), colorHex: solid.colorHex)
    }

    /// A drawn and push-pulled body (`ModelerBody`) as a model file, its
    /// faces the file's surfaces (`Face<id>`), cut as finely as the screen
    /// needs (`ModelerDetail.standard`). Nil for a body with no faces.
    ///
    /// Written as SceneKit's own archive, not USDZ: a USDZ written here
    /// merges surfaces whose materials are alike and keeps one name for
    /// them (four faces of one colour came back all named after the first,
    /// measured 2026-12-12), and a body's faces are all one colour until
    /// something is worn, so its faces could not be dressed one by one.
    ///
    /// Its faces are drawn on both sides: a body can be open (a flat face
    /// drawn on the ground, a surface not yet closed), and a face seen from
    /// behind must never vanish on the canvas when it reads in the modelling
    /// view. SceneKit lights a two-sided face's back from the side it is
    /// seen, as the modelling view does.
    public static func make(_ body: ModelerBody, colorHex: String) -> Made? {
        make(body.mesh(detail: .standard), colorHex: colorHex, fileExtension: modelledExtension, twoSided: true)
    }

    /// The name of the node a part's faces are drawn in, in a model file
    /// made with a node per part (`make(_:colorHex:)` on an assembly): what
    /// the renderer moves when the part's keys move it.
    public static func partNodeName(_ id: UUID) -> String { "\(partNodePrefix)\(id.uuidString)" }
    public static let partNodePrefix = "photonzPart:"

    /// The part a node in such a file draws, from its name.
    public static func part(ofNode name: String?) -> UUID? {
        guard let name, name.hasPrefix(partNodePrefix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(partNodePrefix.count)))
    }

    /// A model with parts as a model file with a node of its own per part
    /// (`ModelerPartKeys.swift`), so keys can move one part and leave the
    /// rest: the loose body is one node ("Solid"), each shown part another
    /// (`partNodeName`). Every face keeps the surface name it would have in
    /// one node, so what is worn on a face finds it either way. Nil for a
    /// model with no faces.
    public static func make(_ assembly: ModelerAssembly, colorHex: String) -> Made? {
        let whole = assembly.body.mesh(detail: .standard)
        guard whole.triangleCount > 0 else { return nil }
        let scene = SCNScene()
        let own = srgb(colorHex)
        for (part, split) in whole.splitting(by: { assembly.part(ofSurface: $0)?.id }) where split.triangleCount > 0 {
            // A plant's or a lamp's body is the box it fills: the plant or
            // the lamp is drawn in its place (`ModelerGrowth`).
            var mesh = split
            if let part, let grown = assembly.parts.first(where: { $0.id == part })?.growth {
                mesh = grown.fill(box: split, variant: PlantSpec.variant(of: part))
            }
            let solid = node(mesh, colorHex: colorHex)
            solid.name = part.map(partNodeName) ?? "Solid"
            for material in solid.geometry?.materials ?? [] {
                material.isDoubleSided = true
                material.diffuse.contents = own
            }
            scene.rootNode.addChildNode(solid)
        }
        guard let data = write(scene) else { return nil }
        let e = whole.extent
        return Made(data: data, fileExtension: modelledExtension, materials: whole.surfaceNames,
                    aspect: e.y > 1e-6 ? CGFloat(e.x / e.y) : 1)
    }

    /// A model with nothing left in it to draw (its last face deleted, its
    /// lines kept): a file that draws nothing, so the layer stays to be drawn
    /// on again and one undo brings it all back.
    public static func empty() -> Made? {
        let scene = SCNScene()
        let node = SCNNode()
        node.name = "Solid"
        scene.rootNode.addChildNode(node)
        return write(scene).map { Made(data: $0, fileExtension: modelledExtension, materials: [], aspect: 1) }
    }

    private static func write(_ scene: SCNScene) -> Data? {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-solid-\(UUID().uuidString).scn")
        defer { try? FileManager.default.removeItem(at: staging) }
        guard scene.write(to: staging, options: nil, delegate: nil, progressHandler: nil) else { return nil }
        return try? Data(contentsOf: staging)
    }

    /// `mesh` as a model file in `colorHex`: USDZ, or `scn` (SceneKit's own
    /// archive, which keeps every surface and its colour as given).
    public static func make(_ mesh: PrimitiveMesh, colorHex: String, fileExtension: String = "usdz",
                            twoSided: Bool = false) -> Made? {
        guard mesh.triangleCount > 0 else { return nil }
        let scene = SCNScene()
        let solid = node(mesh, colorHex: colorHex)
        if twoSided { solid.geometry?.materials.forEach { $0.isDoubleSided = true } }
        if fileExtension == "scn" {
            // Kept as given and read back as given: the colour in sRGB.
            let own = srgb(colorHex)
            for material in solid.geometry?.materials ?? [] { material.diffuse.contents = own }
        }
        scene.rootNode.addChildNode(solid)
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-solid-\(UUID().uuidString).\(fileExtension)")
        defer { try? FileManager.default.removeItem(at: staging) }
        guard scene.write(to: staging, options: nil, delegate: nil, progressHandler: nil),
              let data = try? Data(contentsOf: staging) else { return nil }
        let e = mesh.extent
        return Made(data: data, fileExtension: fileExtension, materials: mesh.surfaceNames,
                    aspect: e.y > 1e-6 ? CGFloat(e.x / e.y) : 1)
    }

    /// The solid's triangles straight into the tracer's form, without a
    /// file between: a seamless backdrop built to a room's own size.
    public static func litMesh(_ mesh: PrimitiveMesh, colorHex: String) -> LitMesh? {
        let root = SCNNode()
        root.addChildNode(node(mesh, colorHex: colorHex))
        guard var lit = LitMesh.make(from: root) else { return nil }
        // Straight from the node, nothing reads the colour back as a file
        // does, so the numbers `color(_:)` gives for the file would be made
        // linear a second time and read far too dark: the hex's own light.
        if case let .color(own) = LitMesh.color(srgb(colorHex)) {
            for i in lit.surfaces.indices { lit.surfaces[i].color = own }
        }
        return lit
    }

    /// The colour as written, in sRGB.
    static func srgb(_ hex: String) -> CGColor {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0xD9D6D0
        let parts = [v >> 16, v >> 8, v].map { CGFloat($0 & 0xFF) / 255 }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: parts + [1]) ?? CGColor(gray: 0.7, alpha: 1)
    }

    /// The colour as a USDZ file has to be given it. SceneKit writes a
    /// colour's numbers as they were given and reads them back as linear
    /// Display P3, so a colour given as it is comes back far paler and
    /// redder (#C23A2B read as a salmon pink, 0.76 red where it is 0.54).
    /// Given its linear light in Display P3's numbers, it reads back as
    /// itself.
    static func color(_ hex: String) -> CGColor {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0xD9D6D0
        func linear(_ c: UInt32) -> CGFloat {
            let x = CGFloat(c & 0xFF) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let (r, g, b) = (linear(v >> 16), linear(v >> 8), linear(v))
        // Linear sRGB to linear Display P3.
        let p3 = [0.822462 * r + 0.177538 * g, 0.033194 * r + 0.966806 * g, 0.017083 * r + 0.072397 * g + 0.910520 * b]
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: p3.map { min(max($0, 0), 1) } + [1])
            ?? CGColor(gray: 0.7, alpha: 1)
    }
}
