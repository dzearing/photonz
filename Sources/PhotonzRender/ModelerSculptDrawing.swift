import AppKit
import Foundation
import Metal
import PhotonzCore
import SceneKit

// MARK: - A sculpt drawn so it can be brushed at 60 fps
//
// The modelling view draws each sculpt from buffers it keeps, as it does the
// smooth objects (`ModelerCageDrawing`). A dab of a brush moves a few hundred
// points of a mesh of hundreds of thousands and makes and takes away a few
// triangles (`SculptChange`): only those are written, where they lie, and the
// same geometry is drawn again. The buffers are made with room to spare, since
// a pull adds triangles as it goes; when they fill up, bigger ones are made.

public final class ModelerSculptDrawing {

    /// A corner as the GPU reads it: a place, a normal, a texture place and
    /// how much of its own colour it keeps (`shade`, darker where masked).
    private struct Corner {
        var x, y, z, nx, ny, nz, u, v, r, g, b: Float

        /// A point on a hard edge is given next to no normal of its own, so
        /// a triangle that ends there is lit as its other corners are, right
        /// up to the edge, and never by a mix of the edge's two sides
        /// (`ModelerViewport.litByNormalsAsGiven`).
        init(_ p: SIMD3<Float>, _ whole: SIMD3<Float>, _ mask: UInt8, hard: Bool) {
            let n = hard ? whole * 0.001 : whole
            let shade = 1 - 0.78 * Float(mask) / 255
            (r, g, b) = (shade, shade, shade)
            (x, y, z, nx, ny, nz) = (p.x, p.y, p.z, n.x, n.y, n.z)
            // What `PrimitiveMesh.append` gives a sculpt, turned over as
            // SceneKit reads it.
            (u, v) = (p.x + p.z, 1 - p.y)
        }
    }

    /// How it is drawn: as the view's display mode draws the model, or as the
    /// skin over a skeleton's balls, clear so they show through.
    public enum Style: Equatable, Sendable { case model, skin }

    public let id: Int
    private let device: MTLDevice
    private var points: MTLBuffer
    private var corners: MTLBuffer
    private var pointRoom: Int
    private var triangleRoom: Int
    private var pointCount = 0
    private var triangleCount = 0
    private var lo = SIMD3<Float>(repeating: .infinity)
    private var hi = SIMD3<Float>(repeating: -.infinity)
    private var geometries: [Int: [SCNGeometry]] = [:]
    /// How far its faces are drawn behind its own triangles' lines, metres.
    public private(set) var nudge: Float = 1e-4
    /// The mesh it shows, as the body has it: what tells whether the body's
    /// needs drawing again. A brush at work leaves it as it was.
    public private(set) var mesh: SculptMesh
    /// How many points the last change wrote.
    public private(set) var written = 0

    public init?(id: Int, mesh: SculptMesh, device: MTLDevice) {
        let p = Self.room(for: mesh.positions.count), t = Self.room(for: mesh.triangles.count)
        guard !mesh.triangles.isEmpty, let points = Self.points(p, device), let corners = Self.corners(t, device) else { return nil }
        (self.id, self.device, self.mesh) = (id, device, mesh)
        (self.points, self.corners, pointRoom, triangleRoom) = (points, corners, p, t)
        write(mesh)
    }

    /// Half as much again: a long pull still fits.
    private static func room(for count: Int) -> Int { count + max(count / 2, 4_096) }

    private static func points(_ count: Int, _ device: MTLDevice) -> MTLBuffer? {
        device.makeBuffer(length: count * MemoryLayout<Corner>.stride, options: .storageModeShared)
    }

    private static func corners(_ count: Int, _ device: MTLDevice) -> MTLBuffer? {
        device.makeBuffer(length: count * 12, options: .storageModeShared)
    }

    private func write(_ mesh: SculptMesh) {
        let normals = mesh.normals, mask = mesh.mask, hard = mesh.hardPoints
        let to = points.contents().bindMemory(to: Corner.self, capacity: pointRoom)
        (lo, hi) = (SIMD3(repeating: .infinity), SIMD3(repeating: -.infinity))
        for (i, p) in mesh.positions.enumerated() {
            to[i] = Corner(p, normals[i], mask?[i] ?? 0, hard: hard[i])
            lo = pointwiseMin(lo, p)
            hi = pointwiseMax(hi, p)
        }
        let into = corners.contents().bindMemory(to: UInt32.self, capacity: triangleRoom * 3)
        for (i, t) in mesh.triangles.enumerated() { Self.put(t, at: i, into: into) }
        clear(from: mesh.triangles.count)
        (pointCount, triangleCount, written) = (mesh.positions.count, mesh.triangles.count, mesh.positions.count)
        let e = hi - lo
        nudge = max(max(e.x, e.y, e.z) * 0.0008, 1e-4)
        size()
    }

    private static func put(_ t: SIMD3<UInt32>, at i: Int, into: UnsafeMutablePointer<UInt32>) {
        into[3 * i] = t.x
        into[3 * i + 1] = t.y
        into[3 * i + 2] = t.z
    }

    /// Triangles not made yet draw nothing.
    private func clear(from: Int) {
        memset(corners.contents() + from * 12, 0, (triangleRoom - from) * 12)
    }

    /// The sculpt as the body has it now. False when new buffers were made,
    /// so its nodes must be made again (`nodes(look:)`). `again` writes it
    /// even when it is the one shown last: a stroke given up left its marks.
    public func show(_ new: SculptMesh, again: Bool = false) -> Bool {
        guard again || new != mesh else { return true }
        mesh = new
        var fits = true
        if new.positions.count > pointRoom || new.triangles.count > triangleRoom {
            let p = Self.room(for: new.positions.count), t = Self.room(for: new.triangles.count)
            guard let points = Self.points(p, device), let corners = Self.corners(t, device) else { return true }
            (self.points, self.corners, pointRoom, triangleRoom) = (points, corners, p, t)
            geometries = [:]
            fits = false
        }
        write(new)
        return fits
    }

    /// The body took what a brush made of it: this is what is shown already.
    public func settled(_ mesh: SculptMesh) { self.mesh = mesh }

    /// What a dab changed. False as for `show`.
    public func apply(_ change: SculptChange) -> Bool {
        var fits = true
        if change.pointCount > pointRoom || change.triangleCount > triangleRoom {
            let p = max(pointRoom, Self.room(for: change.pointCount)), t = max(triangleRoom, Self.room(for: change.triangleCount))
            guard let points = Self.points(p, device), let corners = Self.corners(t, device) else { return true }
            memcpy(points.contents(), self.points.contents(), pointCount * MemoryLayout<Corner>.stride)
            memcpy(corners.contents(), self.corners.contents(), triangleCount * 12)
            (self.points, self.corners, pointRoom, triangleRoom) = (points, corners, p, t)
            clear(from: triangleCount)
            geometries = [:]
            fits = false
        }
        let to = points.contents().bindMemory(to: Corner.self, capacity: pointRoom)
        for p in change.points where Int(p.index) < pointRoom {
            to[Int(p.index)] = Corner(p.position, p.normal, p.mask, hard: p.hard)
            lo = pointwiseMin(lo, p.position)
            hi = pointwiseMax(hi, p.position)
        }
        let into = corners.contents().bindMemory(to: UInt32.self, capacity: triangleRoom * 3)
        for t in change.triangles where Int(t.index) < triangleRoom { Self.put(t.corners, at: Int(t.index), into: into) }
        (pointCount, triangleCount, written) = (change.pointCount, change.triangleCount, change.points.count)
        size()
        return fits
    }

    /// Tells what is drawn how big it is, which also has SceneKit draw it
    /// again.
    private func size() {
        guard lo.x <= hi.x else { return }
        let box = (min: SCNVector3(lo.x, lo.y, lo.z), max: SCNVector3(hi.x, hi.y, hi.z))
        for g in geometries.values.joined() { g.boundingBox = box }
    }

    private func geometry(_ materials: [SCNMaterial], masked: Bool = false) -> SCNGeometry {
        func source(_ semantic: SCNGeometrySource.Semantic, _ format: MTLVertexFormat, _ offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(buffer: points, vertexFormat: format, semantic: semantic, vertexCount: pointRoom,
                              dataOffset: offset, dataStride: MemoryLayout<Corner>.stride)
        }
        var sources = [source(.vertex, .float3, 0), source(.normal, .float3, 12), source(.texcoord, .float2, 24)]
        if masked { sources.append(source(.color, .float3, 32)) }
        let made = SCNGeometry(sources: sources,
                               elements: [SCNGeometryElement(buffer: corners, primitiveType: .triangles,
                                                             primitiveCount: triangleRoom, bytesPerIndex: 4)])
        made.materials = materials
        return made
    }

    /// One triangle wearing what the sculpt wears, for the materials every
    /// other face is drawn in.
    private func standIn(for look: ModelerViewport.Look) -> ModelerViewport.Shape {
        var one = PrimitiveMesh()
        one.positions = [.zero, SIMD3(1, 0, 0), SIMD3(0, 1, 0)]
        one.normals = Array(repeating: SIMD3(0, 0, 1), count: 3)
        one.uvs = Array(repeating: .zero, count: 3)
        one.surfaces = [.init(name: "Sculpt\(id)", indices: [0, 1, 2])]
        var whole: PrimitiveMesh?
        if look.display == .textured {
            whole = PrimitiveMesh()
            whole?.positions = mesh.positions
            whole?.surfaces = [.init(name: "Sculpt\(id)", indices: mesh.triangles.flatMap { [$0.x, $0.y, $0.z] })]
        }
        return ModelerViewport.Shape(mesh: one, runs: [], nudge: nudge, shade: FloorShadeMemo(standing: whole))
    }

    /// The lines of a sculpt's own triangles, one pixel wide: Wireframe.
    static func triangleLines(_ look: ModelerViewport.Look) -> SCNMaterial {
        let m = ModelerViewport.flat(look.edgeColour.withAlphaComponent(0.55))
        m.fillMode = .lines
        m.writesToDepthBuffer = false
        return m
    }

    /// The clear skin over a skeleton's balls: strongest at its outline, so
    /// its shape reads and the balls do too.
    static func clearSkin(_ look: ModelerViewport.Look) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = look.dark ? NSColor(srgbRed: 0.81, green: 0.83, blue: 0.85, alpha: 1) : NSColor(srgbRed: 0.30, green: 0.33, blue: 0.38, alpha: 1)
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        m.isDoubleSided = false
        // Without the pragma nothing in it says clear, and it is drawn solid.
        m.shaderModifiers = [.fragment: """
        #pragma transparent
        #pragma body
        float photonzRim = 1.0 - clamp(abs(dot(normalize(_surface.normal), normalize(_surface.view))), 0.0, 1.0);
        float photonzClear = 0.14 + 0.46 * photonzRim * photonzRim;
        _output.color = float4(_output.color.rgb * photonzClear, photonzClear);
        """]
        return m
    }

    /// Nodes to draw it as `look` does in drawing `slot` of the model, over
    /// its own buffers: they follow every change that says true.
    public func nodes(look: ModelerViewport.Look, style: Style = .model, slot: Int = 0) -> ModelerViewport.Model {
        guard style == .model else {
            let skin = geometry([Self.clearSkin(look)])
            geometries[slot] = [skin]
            size()
            let node = SCNNode(geometry: skin)
            node.renderingOrder = ModelerViewport.Order.seeThrough
            return ModelerViewport.Model(faces: nil, depth: nil, edges: node, runs: [], triangles: triangleCount)
        }
        var made = ModelerViewport.model(standIn(for: look), look: look)
        made.triangles = triangleCount
        var shown: [SCNGeometry] = []
        for node in [made.faces, made.depth].compactMap({ $0 }) {
            let (materials, order) = ModelerCageDrawing.worn(by: node)
            materials.forEach(ModelerViewport.litByNormalsAsGiven)
            let whole = geometry(materials, masked: true)
            node.renderingOrder = order
            node.childNodes.forEach { $0.removeFromParentNode() }
            node.geometry = whole
            shown.append(whole)
        }
        if look.display == .wireframe {
            let wires = geometry([Self.triangleLines(look)])
            let node = SCNNode(geometry: wires)
            node.renderingOrder = ModelerViewport.Order.edges
            made.edges = node
            shown.append(wires)
        }
        geometries[slot] = shown
        size()
        return made
    }

    /// Lets go of drawing `slot`'s nodes.
    public func forget(slot: Int) { geometries[slot] = nil }
}

@inline(__always) private func pointwiseMin(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    a.replacing(with: b, where: b .< a)
}

@inline(__always) private func pointwiseMax(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    a.replacing(with: b, where: b .> a)
}
