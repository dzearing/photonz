import AppKit
import Foundation
import Metal
import PhotonzCore
import SceneKit

// MARK: - A smooth object drawn so its cage can be dragged at 60 fps
//
// A modelled body is cut into triangles and handed to SceneKit whole, which is
// fine for a step but not for a drag: a cage of 5,000 quads at level 3 is
// 640,000 triangles. So the modelling view draws smooth objects apart from the
// rest (`ModelerViewport.Shape(_:drawsCages: false)`), each from buffers it
// keeps: its surface's corners, and its cage's wires. A dragged point changes
// a few hundred corners of them where they lie (`ModelerCageMesh.changed`),
// and the same geometry is drawn again. A new shape (an extrude, a loop cut,
// another level) makes new buffers.
//
// What it wears comes from `ModelerViewport.model`, asked to draw one stand-in
// triangle: the same materials as every other face, in every display mode.

public final class ModelerCageDrawing {

    /// Corner data as the GPU reads it: a place, a normal (for a wire, its
    /// other end) and a texture coordinate (for a wire, its side).
    private struct Corner {
        var x, y, z, nx, ny, nz, u, v: Float
    }

    /// Corners in a buffer SceneKit draws straight from.
    private struct Corners {
        let buffer: MTLBuffer
        let count: Int

        init?(_ device: MTLDevice, count: Int) {
            guard count > 0,
                  let b = device.makeBuffer(length: count * MemoryLayout<Corner>.stride, options: .storageModeShared)
            else { return nil }
            buffer = b
            self.count = count
        }

        func write(_ work: (UnsafeMutablePointer<Corner>) -> Void) {
            work(buffer.contents().bindMemory(to: Corner.self, capacity: count))
        }

        var sources: [SCNGeometrySource] {
            func source(_ semantic: SCNGeometrySource.Semantic, _ format: MTLVertexFormat, _ offset: Int) -> SCNGeometrySource {
                SCNGeometrySource(buffer: buffer, vertexFormat: format, semantic: semantic, vertexCount: count,
                                  dataOffset: offset, dataStride: MemoryLayout<Corner>.stride)
            }
            return [source(.vertex, .float3, 0), source(.normal, .float3, 12), source(.texcoord, .float2, 24)]
        }
    }

    public let id: Int
    private let device: MTLDevice
    private let plans: ModelerCagePlanCache
    private var cage: ModelerCage
    private var plan = -1
    private var revision = -1
    private var surface: Corners?
    private var triangles: SCNGeometryElement?
    private var wires: Corners?
    /// The edges behind the surface, as dots, in each drawing that shows them.
    private var dotted: [Int: SCNNode] = [:]
    private var wireBands: SCNGeometryElement?
    private var wireLines: SCNGeometryElement?
    /// The wires' edges, and which of them end on each cage point.
    private var edges: [ModelerCage.EdgeKey] = []
    private var edgesAt: [[Int32]] = []
    /// How far its faces are drawn behind its wires, in metres, from its size
    /// when its buffers were made.
    public private(set) var nudge: Float = 1e-4
    /// How low its cage goes: its surface lies inside it.
    public var lowest: Float? { cage.bounds.map { Float($0.0.y) } }
    /// The geometries each drawing of the model shows now, told their size
    /// as it changes.
    private var drawn: [Int: [SCNGeometry]] = [:]
    /// The faces each Textured drawing shows, and the look they are dressed
    /// in: what they wear holds the shade the surface throws on the floor.
    private var textured: [Int: (look: ModelerViewport.Look, faces: SCNGeometry)] = [:]
    /// Whether the surface has moved since that shade was worked out.
    private var shadeIsOld = false

    /// How many corners the last `update` wrote: the whole surface for a new
    /// shape, what a dragged point reaches for a drag.
    public private(set) var written = 0

    public init?(id: Int, cage: ModelerCage, device: MTLDevice, plans: ModelerCagePlanCache = .shared) {
        self.id = id
        self.plans = plans
        self.device = device
        self.cage = cage
        guard make(cage) else { return nil }
    }

    /// Draws `cage` from now on. False when its buffers had to be made anew,
    /// so its nodes must be (`nodes(look:)`).
    public func update(_ new: ModelerCage) -> Bool {
        if new == cage {
            // Drawn again with nothing moved, as when a drag ends: the shade
            // on the floor, left where it was while points moved, catches up.
            if shadeIsOld { wearAgain() }
            written = 0
            return true
        }
        guard new.viewLevel == cage.viewLevel, new.faces == cage.faces, new.points.count == cage.points.count,
              new.creases == cage.creases, new.cornerCreases == cage.cornerCreases,
              let mesh = try? plans.mesh(new, level: new.viewLevel), mesh.plan == plan, mesh.plan >= 0, let surface else {
            drawn = [:]
            textured = [:]
            _ = make(new)
            return false
        }
        if mesh.revision == revision {
            written = 0
        } else if mesh.basis == revision {
            surface.write { to in for g in mesh.changed { to[Int(g)] = Self.corner(mesh, Int(g)) } }
            written = mesh.changed.count
        } else {
            surface.write { to in for g in 0..<surface.count { to[g] = Self.corner(mesh, g) } }
            written = surface.count
        }
        revision = mesh.revision
        let old = cage.points
        cage = new
        wires?.write { to in
            for p in new.points.indices where new.points[p] != old[p] {
                for e in edgesAt[p] { wire(Int(e), into: to) }
            }
        }
        for dots in dotted.values {
            for p in new.points.indices where new.points[p] != old[p] {
                for e in edgesAt[p] {
                    let edge = edges[Int(e)]
                    ModelerViewport.moveDottedRun(Int(e), of: dots, from: new.points[edge.a], to: new.points[edge.b])
                }
            }
        }
        size()
        shadeIsOld = !textured.isEmpty
        return true
    }

    private static func corner(_ mesh: ModelerCageMesh, _ g: Int) -> Corner {
        let p = mesh.positions[g], n = mesh.normals[g]
        // The texture coordinates `ModelerBody.mesh` gives a smooth object,
        // turned over as SceneKit reads them.
        return Corner(x: Float(p.x), y: Float(p.y), z: Float(p.z), nx: Float(n.x), ny: Float(n.y), nz: Float(n.z),
                      u: Float(p.x + p.z), v: Float(1 - p.y))
    }

    /// Edge `e` as the band `ModelerViewport.wideLines` draws: each corner
    /// on one end, carrying the other end and its side.
    private func wire(_ e: Int, into to: UnsafeMutablePointer<Corner>) {
        let a = cage.points[edges[e].a], b = cage.points[edges[e].b]
        func corner(_ p: Vec3, _ q: Vec3, _ side: Float) -> Corner {
            Corner(x: Float(p.x), y: Float(p.y), z: Float(p.z), nx: Float(q.x), ny: Float(q.y), nz: Float(q.z), u: side, v: 0)
        }
        to[4 * e] = corner(a, b, 1)
        to[4 * e + 1] = corner(a, b, -1)
        to[4 * e + 2] = corner(b, a, 1)
        to[4 * e + 3] = corner(b, a, -1)
    }

    private func make(_ new: ModelerCage) -> Bool {
        cage = new
        guard let mesh = try? plans.mesh(new, level: new.viewLevel),
              let surface = Corners(device, count: mesh.positions.count) else {
            self.surface = nil
            return false
        }
        plan = mesh.plan
        revision = mesh.revision
        surface.write { to in for g in 0..<surface.count { to[g] = Self.corner(mesh, g) } }
        written = surface.count
        self.surface = surface
        var indices: [UInt32] = []
        indices.reserveCapacity(mesh.triangles.count * 3)
        for t in mesh.triangles {
            indices.append(UInt32(t.0))
            indices.append(UInt32(t.1))
            indices.append(UInt32(t.2))
        }
        triangles = SCNGeometryElement(indices: indices, primitiveType: .triangles)

        edges = new.edges
        edgesAt = Array(repeating: [], count: new.points.count)
        for (i, e) in edges.enumerated() {
            edgesAt[e.a].append(Int32(i))
            edgesAt[e.b].append(Int32(i))
        }
        let wires = Corners(device, count: edges.count * 4)
        self.wires = wires
        wires?.write { to in for e in edges.indices { wire(e, into: to) } }
        var bands: [UInt32] = [], lines: [UInt32] = []
        for e in edges.indices {
            let s = UInt32(4 * e)
            bands += [s, s + 1, s + 2, s, s + 2, s + 3]
            lines += [s, s + 2]
        }
        wireBands = SCNGeometryElement(indices: bands, primitiveType: .triangles)
        wireLines = SCNGeometryElement(indices: lines, primitiveType: .line)

        var extent = 0.0
        if let (lo, hi) = new.bounds { extent = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z) }
        nudge = Float(max(extent * 0.0008, 1e-4))
        return true
    }

    /// Tells what is drawn how big it is now, so SceneKit neither leaves it
    /// out nor cuts its shadow short. The smooth surface lies inside the box
    /// round its cage.
    private func size() {
        guard let (lo, hi) = cage.bounds else { return }
        let box = (min: SCNVector3(lo.x, lo.y, lo.z), max: SCNVector3(hi.x, hi.y, hi.z))
        for g in drawn.values.joined() { g.boundingBox = box }
    }

    /// One stand-in triangle, named as this surface is, dressed as the view
    /// dresses any face, in the shade the whole surface throws.
    private func standIn(for look: ModelerViewport.Look) -> ModelerViewport.Shape {
        var mesh = PrimitiveMesh()
        mesh.positions = [.zero, SIMD3(1, 0, 0), SIMD3(0, 1, 0)]
        mesh.normals = Array(repeating: SIMD3(0, 0, 1), count: 3)
        mesh.uvs = Array(repeating: .zero, count: 3)
        mesh.surfaces = [.init(name: "Cage\(id)", indices: [0, 1, 2])]
        return ModelerViewport.Shape(mesh: mesh, runs: [], cageRuns: [[.zero, Vec3(1, 0, 0)]], nudge: nudge,
                                     shade: FloorShadeMemo(standing: look.display == .textured ? whole() : nil))
    }

    /// The smooth surface as it is now, for the shade it throws.
    private func whole() -> PrimitiveMesh? {
        guard let mesh = try? plans.mesh(cage, level: cage.viewLevel) else { return nil }
        var made = PrimitiveMesh()
        made.positions = mesh.positions.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }
        made.surfaces = [.init(name: "Cage\(id)", indices: mesh.triangles.flatMap { [UInt32($0.0), UInt32($0.1), UInt32($0.2)] })]
        return made
    }

    /// The materials of `node`'s faces; glass is drawn on a node of its own
    /// under it, over what stands behind.
    static func worn(by node: SCNNode) -> (materials: [SCNMaterial], order: Int) {
        if let own = node.geometry?.materials { return (own, node.renderingOrder) }
        let pane = node.childNodes.first
        return (pane?.geometry?.materials ?? [], pane?.renderingOrder ?? node.renderingOrder)
    }

    private func wearAgain() {
        shadeIsOld = false
        for (look, faces) in textured.values {
            guard let node = ModelerViewport.model(standIn(for: look), look: look).faces else { continue }
            faces.materials = Self.worn(by: node).materials
        }
    }

    /// Nodes to draw it as `look` does in drawing `slot` of the model, over
    /// its own buffers: they follow every `update` that says true.
    public func nodes(look: ModelerViewport.Look, slot: Int = 0) -> ModelerViewport.Model {
        var shown: [SCNGeometry] = []
        var made = ModelerViewport.model(standIn(for: look), look: look)
        textured[slot] = nil
        made.edges = nil
        made.triangles = triangles?.primitiveCount ?? 0
        if let surface, let triangles {
            let sources = surface.sources
            for node in [made.faces, made.depth].compactMap({ $0 }) {
                let geometry = SCNGeometry(sources: sources, elements: [triangles])
                let worn = Self.worn(by: node)
                geometry.materials = worn.materials
                node.renderingOrder = worn.order
                node.childNodes.forEach { $0.removeFromParentNode() }
                node.geometry = geometry
                shown.append(geometry)
                if look.display == .textured, node === made.faces {
                    textured[slot] = (look, geometry)
                    shadeIsOld = false
                }
            }
        }
        if let cage = made.cage, let wires, let wireBands, let wireLines {
            let asLines = cage.geometry?.elements.first?.primitiveType == .line
            let geometry = SCNGeometry(sources: wires.sources, elements: [asLines ? wireLines : wireBands])
            geometry.materials = cage.geometry?.materials ?? []
            cage.geometry = geometry
            shown.append(geometry)
            // The stand-in's dots make way for this cage's own.
            dotted[slot] = nil
            if !cage.childNodes.isEmpty {
                cage.childNodes.forEach { $0.removeFromParentNode() }
                let points = self.cage.points
                let runs = edges.map { [points[$0.a], points[$0.b]] }
                if let dots = ModelerViewport.hiddenEdges(runs, look: look, keepsAll: true) {
                    cage.addChildNode(dots)
                    dotted[slot] = dots
                    if let geometry = dots.geometry { shown.append(geometry) }
                }
            }
        }
        drawn[slot] = shown
        size()
        return made
    }
}
