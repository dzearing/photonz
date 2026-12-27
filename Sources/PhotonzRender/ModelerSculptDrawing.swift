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
    /// how much of its own colour it keeps (`shade`, darker where masked), and
    /// how the surface bends there.
    private struct Corner {
        var x, y, z, nx, ny, nz, u, v, r, g, b, bend, spare: Float

        /// A point on a hard edge is given next to no normal of its own, so
        /// a triangle that ends there is lit as its other corners are, right
        /// up to the edge, and never by a mix of the edge's two sides
        /// (`ModelerViewport.litByNormalsAsGiven`).
        init(_ point: SculptChange.Point, tint: SIMD3<Float>) {
            let p = point.position
            let n = point.hard ? point.normal * 0.001 : point.normal
            let shade = 1 - 0.78 * Float(point.mask) / 255
            (bend, spare) = (point.bend, 0)
            (r, g, b) = (shade * tint.x, shade * tint.y, shade * tint.z)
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
    /// Every triangle's corners, each where its clumps have it stand
    /// (`SculptClumps.place(of:)`).
    private var corners: MTLBuffer
    private var pointRoom: Int
    private var triangleRoom: Int
    private var pointCount = 0
    private var triangleCount = 0
    private var lo = SIMD3<Float>(repeating: .infinity)
    private var hi = SIMD3<Float>(repeating: -.infinity)
    /// How low it goes, or has gone while a brush is at work.
    public var lowest: Float? { lo.y.isFinite ? lo.y : nil }
    private var clumps: SculptClumps
    /// No hole in it, so what faces away never shows.
    private var isClosed = true
    /// Coarser drawings of it, worked out beside; nil until they are, and it
    /// is drawn whole meanwhile.
    private var levels: SculptLevels?
    private var making: Making?
    /// Its nodes, by the drawing of the model they are in.
    private var shown: [Int: Shown] = [:]
    /// How far its faces are drawn behind its own triangles' lines, metres.
    public private(set) var nudge: Float = 1e-4
    /// How big it is, or was when its buffers were last written whole: what a
    /// clay measures its bends against, so none of them changes under a brush.
    private var size: Float = 1
    /// Each painted region in a colour of its own, while they are what is
    /// being painted. Shown from the next `show` on.
    public var tintsRegions = false
    private static let tints: [SIMD3<Float>] = (0..<256).map(SculptRegionTint.rgb)
    private func tint(_ region: UInt8) -> SIMD3<Float> { tintsRegions ? Self.tints[Int(region)] : SIMD3(repeating: 1) }
    /// Where its two sides meet, drawn as a line on its surface; nil for none.
    /// Every pixel asks how far it is from there, so the line is on the surface
    /// however a brush is changing it.
    public var middle: SculptMiddle? {
        didSet {
            guard middle != oldValue else { return }
            for one in shown.values { place(middleOf: one) }
        }
    }

    /// Drawn fainter and grey, not as the line two sides meet on: it only says where the middle is, with symmetry off.
    public var middleIsFaint = false {
        didSet {
            guard middleIsFaint != oldValue, middle != nil else { return }
            for one in shown.values { place(middleOf: one) }
        }
    }

    private func place(middleOf one: Shown) {
        // Nowhere is near a middle that faces no way.
        // How long its normal is says how strong the line is.
        let strong = middleIsFaint ? 0.6 : 1.0
        let at = middle.map { SCNVector4($0.normal.x * strong, $0.normal.y * strong, $0.normal.z * strong, $0.offset) } ?? SCNVector4(0, 0, 0, 1)
        for node in one.nodes { for m in node.materials where m.shaderModifiers?[.fragment]?.contains("photonzMiddle") == true {
            m.setValue(NSValue(scnVector4: at), forKey: "photonzMiddle")
        } }
    }

    /// Lets `material` show the line, over whatever else it draws.
    private static func showsMiddle(_ material: SCNMaterial) {
        let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        // What a material already has before its body (functions, arguments)
        // stays there, and the line goes after all it draws.
        let was = material.shaderModifiers?[.fragment] ?? "#pragma body\n"
        guard let body = was.range(of: "#pragma body") else { return }
        let before = was[..<body.lowerBound]
        material.shaderModifiers = (material.shaderModifiers ?? [:]).merging([.fragment: """
        \(before)
        \(before.contains("#pragma arguments") ? "" : "#pragma arguments")
        float4 photonzMiddle;
        \(was[body.lowerBound...])
        {
            float4 photonzAt = scn_node.inverseModelViewTransform * float4(_surface.position, 1.0);
            float photonzStrong = length(photonzMiddle.xyz);
            float photonzOff = dot(photonzAt.xyz, photonzMiddle.xyz) / max(photonzStrong, 1e-6) - photonzMiddle.w;
            float photonzPixels = abs(photonzOff) / max(fwidth(photonzOff), 1e-7);
            // A dark edge under a light line, as the brush's ring has, so it
            // reads on a clay of its own colour and on a pale one.
            float photonzFull = photonzStrong > 0.9 ? 1.0 : 0.5;
            float photonzEdge = 0.75 * photonzFull * (1.0 - smoothstep(2.0, 3.0, photonzPixels));
            float photonzLine = 0.9 * photonzFull * (1.0 - smoothstep(0.8, 1.6, photonzPixels));
            float3 photonzInk = photonzStrong > 0.9 ? float3(\(c.redComponent), \(c.greenComponent), \(c.blueComponent)) : float3(0.45);
            _output.color = mix(_output.color, float4(0.0, 0.0, 0.0, 1.0), photonzEdge);
            _output.color = mix(_output.color, float4(photonzInk, 1.0), photonzLine);
        }
        """]) { $1 }
        material.setValue(NSValue(scnVector4: SCNVector4(0, 0, 0, 1)), forKey: "photonzMiddle")
    }

    /// The mesh it shows, as the body has it: what tells whether the body's
    /// needs drawing again. A brush at work leaves it as it was.
    public private(set) var mesh: SculptMesh
    /// How many points the last change wrote.
    public private(set) var written = 0
    /// Its buffers were made anew since its nodes were: it has grown by half
    /// or more, and what is worked out once for a look (its shade on the
    /// floor) is of the shape it had.
    public private(set) var hasOutgrown = false
    /// Changes are being taken in together: what is drawn is made up once,
    /// when this ends. A list a frame may still be reading comes round again
    /// after four, so they are not to be used up several at a time.
    public var isHeld = false {
        didSet {
            guard !isHeld else { return }
            for one in shown.values where one.isDue { fill(one, changed: true) }
        }
    }

    /// One drawing's nodes, and the triangles given them to draw.
    private final class Shown {
        var nodes: [(node: SCNNode, materials: [SCNMaterial], masked: Bool)] = []
        var shadow: (node: SCNNode, materials: [SCNMaterial])?
        /// The far side shows through: lines, glass, the clear skin.
        var seesBacks = true
        /// May be drawn with fewer triangles where they are too small to see:
        /// not where the triangles themselves are what is drawn.
        var mayReduce = false
        var eyes: [SculptEye] = []
        /// What it draws: a little more than its eyes see, so a view that
        /// turns has not to be given a new list for every move. `turn` counts
        /// the sights it has had.
        var sight: SculptSight?
        var turn = 0
        /// Where each clump of the sight stands in the list, -1 for none.
        var starts: [Int32] = []
        /// Used in turn: a frame still being drawn reads the last ones.
        var lists: [List?] = Array(repeating: nil, count: 4)
        var next = 0
        var drawn = 0
        /// Something of it changed while changes were held.
        var isDue = false
    }

    /// The corners of the triangles to draw, and the geometries over them.
    private struct List {
        var corners: MTLBuffer
        var room: Int
        var element: SCNGeometryElement
        var geometries: [SCNGeometry]
        /// The sight it was last written for, and the clumps changed since.
        var turn = -1
        var old: [Int] = []
    }

    /// The coarser drawings, made on a queue of their own.
    private final class Making: @unchecked Sendable {
        private let lock = NSLock()
        private var made: SculptLevels?
        /// Clumps touched while they were being made. The main thread's.
        var touched: [Int] = []
        let done = DispatchGroup()

        init(_ clumps: SculptClumps, _ mesh: SculptMesh) {
            DispatchQueue.global(qos: .utility).async(group: done) { [self] in
                let levels = SculptLevels(clumps, triangles: mesh.triangles, positions: mesh.positions)
                lock.withLock { made = levels }
            }
        }

        func take() -> SculptLevels? { lock.withLock { made } }
    }

    /// Fewer triangles than this are never worth reducing.
    private static let worthReducing = 60_000

    public init?(id: Int, mesh: SculptMesh, device: MTLDevice, tintsRegions: Bool = false) {
        let clumps = SculptClumps(mesh)
        let p = Self.room(for: mesh.positions.count), t = Self.room(for: clumps.placeCount)
        guard !mesh.triangles.isEmpty, let points = Self.points(p, device), let corners = Self.corners(t, device) else { return nil }
        (self.id, self.device, self.mesh) = (id, device, mesh)
        (self.points, self.corners, pointRoom, triangleRoom) = (points, corners, p, t)
        self.clumps = clumps
        self.tintsRegions = tintsRegions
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

    /// All of `mesh`, whose clumps are `clumps`.
    private func write(_ mesh: SculptMesh) {
        let to = points.contents().bindMemory(to: Corner.self, capacity: pointRoom)
        (lo, hi) = (SIMD3(repeating: .infinity), SIMD3(repeating: -.infinity))
        for p in mesh.drawn {
            to[Int(p.index)] = Corner(p, tint: tint(p.region))
            lo = pointwiseMin(lo, p.position)
            hi = pointwiseMax(hi, p.position)
        }
        let into = corners.contents().bindMemory(to: UInt32.self, capacity: triangleRoom * 3)
        // A hidden region's triangles draw nothing and stop no ray.
        let gone = mesh.outOfSight
        for (i, t) in clumps.order.enumerated() {
            let t = Int(t)
            Self.put(t < mesh.triangles.count && (gone.isEmpty || !gone[t]) ? mesh.triangles[t] : .zero, at: i, into: into)
        }
        clear(from: clumps.placeCount)
        (pointCount, triangleCount, written) = (mesh.positions.count, mesh.triangles.count, mesh.positions.count)
        let e = hi - lo
        size = max(e.x, e.y, e.z)
        nudge = max(size * 0.0008, 1e-4)
        for one in shown.values { for node in one.nodes { node.materials.forEach { ModelerViewport.setClaySize(size, on: $0) } } }
        // With part of it hidden the inside shows, and a coarser drawing of
        // it would bring that part back.
        isClosed = gone.isEmpty && mesh.hasNoHoles
        levels = nil
        making = gone.isEmpty && mesh.triangles.count >= Self.worthReducing ? Making(clumps, mesh) : nil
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

    /// The sculpt as the body has it now. False when bigger buffers were made;
    /// its nodes draw from them already. `again` writes it even when it is
    /// the one shown last: a stroke given up left its marks.
    @discardableResult
    public func show(_ new: SculptMesh, again: Bool = false) -> Bool {
        guard again || new != mesh else { return true }
        let clumps = SculptClumps(new)
        let fits = new.positions.count <= pointRoom && clumps.placeCount <= triangleRoom
        let p = fits ? pointRoom : Self.room(for: new.positions.count), t = fits ? triangleRoom : Self.room(for: clumps.placeCount)
        // Never written over the last one: a frame may still be drawing it,
        // and its triangles over these points are a torn shape.
        guard let points = Self.points(p, device), let corners = Self.corners(t, device) else { return true }
        (mesh, self.clumps) = (new, clumps)
        (self.points, self.corners, pointRoom, triangleRoom) = (points, corners, p, t)
        write(new)
        refresh(afresh: true, outgrown: !fits)
        return fits
    }

    /// The body took what a brush made of it: this is what is shown already.
    public func settled(_ mesh: SculptMesh) { self.mesh = mesh }

    /// What a dab changed. False as for `show`.
    @discardableResult
    public func apply(_ change: SculptChange) -> Bool {
        var fits = true
        if change.pointCount > pointRoom || change.placeCount > triangleRoom {
            let p = max(pointRoom, Self.room(for: change.pointCount)), t = max(triangleRoom, Self.room(for: change.placeCount))
            guard let points = Self.points(p, device), let corners = Self.corners(t, device) else { return true }
            memcpy(points.contents(), self.points.contents(), pointCount * MemoryLayout<Corner>.stride)
            memcpy(corners.contents(), self.corners.contents(), clumps.placeCount * 12)
            (self.points, self.corners, pointRoom, triangleRoom) = (points, corners, p, t)
            clear(from: clumps.placeCount)
            fits = false
        }
        let to = points.contents().bindMemory(to: Corner.self, capacity: pointRoom)
        for p in change.points where Int(p.index) < pointRoom {
            to[Int(p.index)] = Corner(p, tint: tint(p.region))
            lo = pointwiseMin(lo, p.position)
            hi = pointwiseMax(hi, p.position)
        }
        let into = corners.contents().bindMemory(to: UInt32.self, capacity: triangleRoom * 3)
        for t in change.triangles where Int(t.place) < triangleRoom { Self.put(t.corners, at: Int(t.place), into: into) }
        clumps.take(change)
        for c in change.clumps { levels?.touch(c.index) }
        let touched = change.clumps.map(\.index)
        making?.touched += touched
        (pointCount, triangleCount, written) = (change.pointCount, change.triangleCount, change.points.count)
        refresh(afresh: !fits, outgrown: !fits, touched: touched)
        return fits
    }

    /// Where `ray` meets the sculpt from outside as it is drawn now, a stroke
    /// still being laid included.
    public func hit(_ ray: ModelerRay) -> SculptHit? {
        let all = corners.contents().bindMemory(to: UInt32.self, capacity: triangleRoom * 3)
        let at = points.contents().bindMemory(to: Corner.self, capacity: pointRoom)
        func place(_ i: UInt32) -> SIMD3<Float> { SIMD3(at[Int(i)].x, at[Int(i)].y, at[Int(i)].z) }
        func corner(_ k: Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) { (place(all[3 * k]), place(all[3 * k + 1]), place(all[3 * k + 2])) }
        return clumps.hit(ray, corners: corner) { k in
            let (a, b, c) = corner(k), u = b - a, v = c - a
            return SIMD3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
        }
    }

    // MARK: What can be seen

    /// Draws drawing `slot` for the viewports looking from `eyes`: only what
    /// one of them can see. Until it is told, all of it is drawn.
    public func reveal(to eyes: [SculptEye], slot: Int) {
        guard let one = shown[slot], one.eyes != eyes else { return }
        // All of it was drawn while nobody was known to look.
        if one.eyes.isEmpty { one.sight = nil }
        one.eyes = eyes
        fill(one)
    }

    /// How many triangles drawing `slot` gives to be drawn now.
    public func drawnTriangles(slot: Int = 0) -> Int { shown[slot]?.drawn ?? 0 }

    /// Waits until its coarser drawings are made (a test's).
    func waitForLevels() { making?.done.wait() }

    /// The buffers changed: every drawing of it follows. `afresh` when they
    /// are new ones, `outgrown` when bigger ones; `touched` the clumps that
    /// did, nil for all of them.
    private func refresh(afresh: Bool, outgrown: Bool, touched: [Int]? = nil) {
        for one in shown.values {
            if outgrown { hasOutgrown = true }
            if afresh {
                one.lists = Array(repeating: nil, count: one.lists.count)
                castShadow(one)
            }
            if touched == nil { one.sight = nil }
            for k in one.lists.indices { one.lists[k]?.old += touched ?? [] }
            if isHeld { one.isDue = true } else { fill(one, changed: true) }
            one.shadow?.node.geometry?.boundingBox = box
        }
    }

    private var box: (min: SCNVector3, max: SCNVector3) {
        lo.x <= hi.x ? (SCNVector3(lo.x, lo.y, lo.z), SCNVector3(hi.x, hi.y, hi.z)) : (SCNVector3Zero, SCNVector3Zero)
    }

    /// Gives `one` the triangles its eyes see. `changed` when what it draws
    /// already is not as it was.
    private func fill(_ one: Shown, changed: Bool = false) {
        if let made = making?.take() {
            levels = made
            for c in making?.touched ?? [] { levels?.touch(c) }
            making = nil
        }
        if changed { one.isDue = false }
        let seesBacks = one.seesBacks || !isClosed || one.eyes.contains { isInside($0.at) }
        func look(roomy: Bool) -> SculptSight {
            clumps.sight(from: one.eyes, seesBacks: seesBacks, loose: nudge * 2,
                         levels: one.mayReduce ? levels : nil, roomy: roomy)
        }
        if one.sight?.isEnough(for: look(roomy: false)) != true {
            let sight = look(roomy: true)
            (one.sight, one.turn) = (sight, one.turn + 1)
            one.starts = Array(repeating: -1, count: clumps.bounds.count)
            for (i, c) in sight.clumps.enumerated() { one.starts[Int(c)] = Int32(i * SculptClumps.size) }
        } else if !changed { return }
        guard let sight = one.sight else { return }
        let k = one.next
        if (one.lists[k]?.room ?? 0) < sight.triangles {
            one.lists[k] = nil
            guard let made = list(sight.triangles + sight.triangles / 4 + 1_024, one) else { return }
            one.lists[k] = made
        }
        guard var list = one.lists[k] else { return }
        let to = list.corners.contents().bindMemory(to: UInt32.self, capacity: list.room * 3)
        let all = corners.contents().bindMemory(to: UInt32.self, capacity: triangleRoom * 3)
        if list.turn == one.turn, sight.levels.isEmpty {
            // Only what a brush touched since this one was last used.
            for c in list.old where c < one.starts.count && one.starts[c] >= 0 {
                clumps.write(c, corners: all, to: to, at: Int(one.starts[c]))
            }
        } else {
            let count = clumps.write(sight, levels: levels, corners: all, to: to)
            if count == 0 { Self.put(.zero, at: 0, into: to) }
            list.element.primitiveRange = NSRange(location: 0, length: max(count, 1))
            one.drawn = count
        }
        list.turn = one.turn
        list.old.removeAll(keepingCapacity: true)
        for (i, geometry) in list.geometries.enumerated() {
            geometry.boundingBox = box
            one.nodes[i].node.geometry = geometry
        }
        one.lists[k] = list
        one.next = (k + 1) % one.lists.count
    }

    /// Whether an eye at `p` has gone in through the skin.
    private func isInside(_ p: SIMD3<Float>) -> Bool {
        guard all(p .> lo), all(p .< hi) else { return false }
        let ends = corners.contents().bindMemory(to: UInt32.self, capacity: triangleRoom * 3)
        let at = points.contents().bindMemory(to: Corner.self, capacity: pointRoom)
        func place(_ i: UInt32) -> SIMD3<Float> { SIMD3(at[Int(i)].x, at[Int(i)].y, at[Int(i)].z) }
        return clumps.holds(p) { k in
            ends[3 * k] == ends[3 * k + 1] ? nil : (place(ends[3 * k]), place(ends[3 * k + 1]), place(ends[3 * k + 2]))
        }
    }

    private func list(_ room: Int, _ one: Shown) -> List? {
        guard let corners = Self.corners(room, device) else { return nil }
        let element = SCNGeometryElement(buffer: corners, primitiveType: .triangles, primitiveCount: room, bytesPerIndex: 4)
        let plain = sources(masked: false), masked = sources(masked: true)
        return List(corners: corners, room: room, element: element, geometries: one.nodes.map { each in
            let made = SCNGeometry(sources: each.masked ? masked : plain, elements: [element])
            made.materials = each.materials
            return made
        })
    }

    /// The whole sculpt, drawn by no viewport, for its shadow.
    private func castShadow(_ one: Shown) {
        guard let shadow = one.shadow else { return }
        let whole = SCNGeometry(sources: sources(masked: false),
                                elements: [SCNGeometryElement(buffer: corners, primitiveType: .triangles, primitiveCount: triangleRoom, bytesPerIndex: 4)])
        whole.materials = shadow.materials
        whole.boundingBox = box
        shadow.node.geometry = whole
    }

    private func sources(masked: Bool) -> [SCNGeometrySource] {
        func source(_ semantic: SCNGeometrySource.Semantic, _ format: MTLVertexFormat, _ offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(buffer: points, vertexFormat: format, semantic: semantic, vertexCount: pointRoom,
                              dataOffset: offset, dataStride: MemoryLayout<Corner>.stride)
        }
        return [source(.vertex, .float3, 0), source(.normal, .float3, 12), source(.texcoord, .float2, 24)]
            + (masked ? [source(.color, .float3, 32), source(.texcoord, .float2, 44)] : [])
    }

    /// One triangle wearing what the sculpt wears, for the materials every
    /// other face is drawn in.
    private func standIn(for look: ModelerViewport.Look) -> ModelerViewport.Shape {
        var one = PrimitiveMesh()
        one.positions = [.zero, SIMD3(1, 0, 0), SIMD3(0, 1, 0)]
        one.normals = Array(repeating: SIMD3(0, 0, 1), count: 3)
        one.uvs = Array(repeating: .zero, count: 3)
        one.surfaces = [.init(name: "Sculpt\(id)", indices: [0, 1, 2])]
        let whole = look.display == .textured ? standing() : nil
        return ModelerViewport.Shape(mesh: one, runs: [], nudge: nudge, shade: FloorShadeMemo(standing: whole))
    }

    /// What throws the sculpt's shade on the floor (`FloorShade`), which asks
    /// only how low and how high it goes over each of 40 by 40 places. A clump
    /// much smaller than a place says that by its box, given as one triangle
    /// from corner to corner; a bigger one by its own triangles.
    private func standing() -> PrimitiveMesh {
        var out = PrimitiveMesh(), indices: [UInt32] = []
        let small = max(min(hi.x - lo.x, hi.z - lo.z), 0) / Float(FloorShade.columns) / 3
        let all = corners.contents().bindMemory(to: UInt32.self, capacity: triangleRoom * 3)
        let at = points.contents().bindMemory(to: Corner.self, capacity: pointRoom)
        for (c, b) in clumps.bounds.enumerated() where !b.isEmpty {
            if b.high.x - b.low.x < small, b.high.z - b.low.z < small {
                indices += (0..<3).map { UInt32(out.positions.count + $0) }
                out.positions += [b.low, b.high, SIMD3(b.low.x, b.high.y, b.high.z)]
                continue
            }
            for k in SculptClumps.places(c) where all[3 * k] != all[3 * k + 1] {
                for i in 0..<3 {
                    let p = at[Int(all[3 * k + i])]
                    indices.append(UInt32(out.positions.count))
                    out.positions.append(SIMD3(p.x, p.y, p.z))
                }
            }
        }
        out.surfaces = [.init(name: "Sculpt\(id)", indices: indices)]
        return out
    }

    /// The lines of a sculpt's own triangles, one pixel wide: Wireframe.
    static func triangleLines(_ look: ModelerViewport.Look) -> SCNMaterial {
        let m = ModelerViewport.flat(look.edgeColour.withAlphaComponent(0.55))
        m.fillMode = .lines
        m.writesToDepthBuffer = false
        return m
    }

    /// The clear skin over a skeleton's balls: strongest at its outline, so
    /// its shape reads, and next to nothing where it faces the eye, so the
    /// balls keep the colour of their clay.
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
        float photonzClear = 0.04 + 0.56 * photonzRim * photonzRim;
        _output.color = float4(_output.color.rgb * photonzClear, photonzClear);
        """]
        return m
    }

    /// What a skeleton's balls and links are drawn in: the clay they will be
    /// turned into, so picking one shows at once. `shade` is how light, 1 as
    /// the clay is; the links are a little darker than the balls.
    public static func ballInk(_ clay: SculptClay.Look, shade: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.shaderModifiers = [
            .geometry: """
            #pragma arguments
            float photonzBack;
            #pragma body
            \(ModelerViewport.behind("photonzBack"))
            """,
        ]
        ModelerViewport.wearClay(clay, tint: nil, size: 1, bends: false, on: m)
        m.diffuse.contents = NSColor(white: shade, alpha: 1)
        standBack(m, by: 0)
        return m
    }

    /// Draws balls `distance` metres further from the eye, in the same place
    /// on the screen. A ball being dragged is a step ahead of the clear skin
    /// made for it, and would come out through it on every other frame.
    public static func standBack(_ ink: SCNMaterial, by distance: Double) {
        ink.setValue(NSNumber(value: Float(distance)), forKey: "photonzBack")
    }

    /// Nodes to draw it as `look` does in drawing `slot` of the model, over
    /// its own buffers: they follow every change, and what `reveal` says can
    /// be seen.
    public func nodes(look: ModelerViewport.Look, style: Style = .model, slot: Int = 0) -> ModelerViewport.Model {
        let one = Shown()
        one.eyes = shown[slot]?.eyes ?? []
        shown[slot] = one
        hasOutgrown = false
        defer {
            place(middleOf: one)
            fill(one, changed: true)
        }
        guard style == .model else {
            let node = SCNNode(), skin = Self.clearSkin(look)
            Self.showsMiddle(skin)
            one.nodes = [(node, [skin], false)]
            node.renderingOrder = ModelerViewport.Order.seeThrough
            return ModelerViewport.Model(faces: nil, depth: nil, edges: node, runs: [], triangles: triangleCount)
        }
        var made = ModelerViewport.model(standIn(for: look), look: look)
        made.triangles = triangleCount
        for node in [made.faces, made.depth].compactMap({ $0 }) {
            let (materials, order) = ModelerCageDrawing.worn(by: node)
            materials.forEach(ModelerViewport.litByNormalsAsGiven)
            node.renderingOrder = order
            node.childNodes.forEach { $0.removeFromParentNode() }
            one.nodes.append((node, materials, true))
        }
        if let faces = made.faces {
            let shadow = SCNNode()
            // Its own shade is all that is asked of it, whatever the faces wear.
            one.shadow = (shadow, look.clay == nil ? one.nodes[0].materials : [SCNMaterial()])
            made.shadow = shadow
            one.nodes[0].materials.forEach {
                ModelerViewport.setClaySize(size, on: $0)
                Self.showsMiddle($0)
            }
            castShadow(one)
            faces.castsShadow = false
        }
        let isGlass = look.dress.worn.contains { $0.material == .tintedGlass || $0.material == .clearGlass }
        let isSolid = look.display == .shaded || (look.display == .textured && !isGlass)
        (one.seesBacks, one.mayReduce) = (!isSolid, isSolid)
        if look.display == .wireframe {
            let node = SCNNode()
            node.renderingOrder = ModelerViewport.Order.edges
            made.edges = node
            let lines = Self.triangleLines(look)
            Self.showsMiddle(lines)
            one.nodes.append((node, [lines], false))
        }
        return made
    }

    /// Its nodes in another clay (`ModelerViewport.changeClay`).
    public func changeClay(to clay: SculptClay.Look) {
        for one in shown.values { for node in one.nodes { node.materials.forEach { ModelerViewport.changeClay(to: clay, on: $0) } } }
    }

    /// Lets go of drawing `slot`'s nodes.
    public func forget(slot: Int) { shown[slot] = nil }
}

@inline(__always) private func pointwiseMin(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    a.replacing(with: b, where: b .< a)
}

@inline(__always) private func pointwiseMax(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    a.replacing(with: b, where: b .> a)
}
