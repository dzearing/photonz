import Foundation

// MARK: - Solids rest on what is under them
//
// A person lays a set out flat: a plinth near the bottom of the canvas, a
// ball just over its top edge. Each stands in the lit room over its own
// frame (`LitStage.standSolid`), so the ball hangs a little over the plinth,
// at the back of it where every piece's back meets the same plane. A real
// set does not look like that: the ball sits on the plinth, in the middle of
// it. So a solid made from numbers that is laid out near what is under it
// comes to rest on it: it is brought forward to stand over the middle of
// what holds it (offset by however much deeper the person set it), then let
// down (or up, out of it) until it touches. One held well clear stays where
// it was put, so a ball can still float.
//
// Where it touches is found on the real shapes, coarse: a ray straight down
// from each of the solid's lower corners meets the triangles of every other
// solid made from numbers, and the floor.
//
// A flat picture (a card: an app's window) and a model brought in rest the
// same way, on a solid made from numbers under them: a window stands on a
// plinth. They do not drop to the floor, so a set built before solids made
// from numbers looks as it did, unless they are told to stand on it or are
// modelled here (`LitFloorHold`).

enum LitRest {

    /// What is let come to rest: a solid made from numbers (its real shape),
    /// a model (its box) or a card (its bottom edge, `footInset` metres up
    /// from its picture's bottom to where it draws).
    enum Mover: Hashable, Sendable {
        case primitive(SolidPrimitive)
        case box
        /// `drawn` is how tall what it draws is, in metres: its picture covers the canvas.
        case card(footInset: Double, drawn: Double)
        /// Words, a shape or a picture pushed back into a block: the edges of
        /// its underside, `foot` of its height up from its box's bottom
        /// (`LaidSolid`).
        case laid(foot: Double)

        /// What a solid piece rests as. A line of words settles on the floor
        /// too, as an object does; any other block stays where it was laid
        /// unless something holds it.
        init(_ solid: LitStageSolid) {
            if let primitive = solid.primitive {
                self = .primitive(primitive)
            } else if let laid = solid.laid {
                self = .laid(foot: laid.foot)
            } else {
                self = .box
            }
        }

        var primitive: SolidPrimitive? {
            if case let .primitive(p) = self { return p }
            return nil
        }
    }

    struct Resting: Sendable {
        var index: Int
        var piece: LitStagePiece
        var mover: Mover
    }

    /// How far a solid is let fall onto what is under it, or pushed up out
    /// of it, as a share of its own height. Further off, it is left alone.
    static let reach = 0.4

    /// A solid's coarse triangles, kept: the same few solids are asked for
    /// every frame.
    final class Memo: @unchecked Sendable {
        private let lock = NSLock()
        private var meshes: [SolidPrimitive: PrimitiveMesh] = [:]
        private var order: [SolidPrimitive] = []

        func mesh(_ primitive: SolidPrimitive) -> PrimitiveMesh {
            lock.lock()
            if let hit = meshes[primitive] { lock.unlock(); return hit }
            lock.unlock()
            let made = primitive.mesh(detail: .coarse)
            lock.lock()
            meshes[primitive] = made
            order.append(primitive)
            while order.count > 24 { meshes[order.removeFirst()] = nil }
            lock.unlock()
            return made
        }
    }

    static let memo = Memo()

    /// How much a coarse mesh is scaled to the size a solid stands at.
    static func scale(_ solid: LitSolid, _ mesh: PrimitiveMesh) -> Double {
        guard case let .mesh(_, size) = solid.shape else { return 1 }
        let e = mesh.extent
        var k = Double.infinity
        for (s, x) in [(size.x, e.x), (size.y, e.y), (size.z, e.z)] where x > 1e-9 && s > 1e-9 {
            k = min(k, s / Double(x))
        }
        return k.isFinite ? k : 1
    }

    /// The points a piece touches with, in the room: every corner of a
    /// solid made from numbers, the corners and underside of a model's box,
    /// a card's bottom edge.
    static func points(of solid: LitSolid, _ mover: Mover) -> [Vec3] {
        switch mover {
        case let .primitive(primitive):
            let mesh = memo.mesh(primitive)
            let k = scale(solid, mesh)
            return mesh.positions.map { solid.toWorld(Vec3(Double($0.x), Double($0.y), Double($0.z)) * k) }
        case .box:
            guard case let .mesh(_, size) = solid.shape else { return [] }
            let h = size * 0.5
            var out: [Vec3] = []
            for sy in [-1.0, 1] { for i in 0...2 { for j in 0...2 {
                out.append(solid.toWorld(Vec3(h.x * (Double(i) - 1), h.y * sy, h.z * (Double(j) - 1))))
            } } }
            return out
        case let .laid(foot):
            guard case let .mesh(_, size) = solid.shape else { return [] }
            let h = size * 0.5, low = -h.y + min(max(foot, 0), 1) * size.y
            var out: [Vec3] = []
            for y in [low, h.y] { for i in 0...2 { for z in [-h.z, h.z] {
                out.append(solid.toWorld(Vec3(h.x * (Double(i) - 1), y, z)))
            } } }
            return out
        case let .card(inset, _):
            guard case let .cutout(w, h) = solid.shape else { return [] }
            return (0...4).map { solid.toWorld(Vec3(w * (Double($0) / 4 - 0.5), -h / 2 + min(max(inset, 0), h), 0)) }
        }
    }

    /// How tall a piece is: how far it may sink into what holds it is a
    /// share of this.
    static func height(of solid: LitSolid, _ mover: Mover, points: [Vec3]) -> Double {
        if case let .card(_, drawn) = mover, drawn > 0 { return drawn }
        switch solid.shape {
        case let .cutout(_, h): return h
        default:
            guard let lo = points.map(\.y).min(), let hi = points.map(\.y).max() else { return 0 }
            return hi - lo
        }
    }

    /// How big a piece is, what its reach down is a share of: its height,
    /// or its width where that is more, so a ring lying flat reaches as far
    /// as a ball of its size would. A card goes by its height alone.
    static func size(of solid: LitSolid, _ mover: Mover, points: [Vec3]) -> Double {
        let tall = height(of: solid, mover, points: points)
        if case .cutout = solid.shape { return tall }
        if case .laid = mover { return tall }
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max() else { return tall }
        return max(tall, right - left)
    }

    /// A solid's triangles in the room, sorted into columns across the
    /// floor's plane so a ray straight down meets only the few under it.
    struct Ground {
        var triangles: [(Vec3, Vec3, Vec3)] = []
        var lo = (x: 0.0, z: 0.0), cell = (x: 1.0, z: 1.0)
        var columns: [[Int]] = []
        static let side = 24

        init(_ solid: LitSolid, _ primitive: SolidPrimitive) {
            let mesh = memo.mesh(primitive)
            let k = scale(solid, mesh)
            let world = mesh.positions.map { solid.toWorld(Vec3(Double($0.x), Double($0.y), Double($0.z)) * k) }
            // Which way each corner faces in the room, up or down: only a
            // top holds anything. An underside over a piece is not a floor
            // for it, and until 2026-12-10 a pane rising over a still one
            // pushed it up onto its own underside (`LitStageMovingPiecesTests`).
            let origin = solid.toWorld(.zero)
            let up = mesh.normals.count == mesh.positions.count
                ? mesh.normals.map { solid.toWorld(Vec3(Double($0.x), Double($0.y), Double($0.z))).y - origin.y }
                : nil
            for surface in mesh.surfaces {
                var t = 0
                while t + 2 < surface.indices.count {
                    let i = Int(surface.indices[t]), j = Int(surface.indices[t + 1]), l = Int(surface.indices[t + 2])
                    t += 3
                    if let up, up[i] + up[j] + up[l] <= 0 { continue }
                    triangles.append((world[i], world[j], world[l]))
                }
            }
            guard !world.isEmpty else { return }
            let xs = world.map(\.x), zs = world.map(\.z)
            lo = (xs.min() ?? 0, zs.min() ?? 0)
            cell = (max(((xs.max() ?? 0) - lo.x) / Double(Self.side), 1e-6),
                    max(((zs.max() ?? 0) - lo.z) / Double(Self.side), 1e-6))
            columns = Array(repeating: [], count: Self.side * Self.side)
            for (i, (a, b, c)) in triangles.enumerated() {
                let x0 = column(min(a.x, b.x, c.x), lo.x, cell.x), x1 = column(max(a.x, b.x, c.x), lo.x, cell.x)
                let z0 = column(min(a.z, b.z, c.z), lo.z, cell.z), z1 = column(max(a.z, b.z, c.z), lo.z, cell.z)
                for zi in z0...z1 { for xi in x0...x1 { columns[zi * Self.side + xi].append(i) } }
            }
        }

        func column(_ v: Double, _ lo: Double, _ cell: Double) -> Int {
            min(max(Int((v - lo) / cell), 0), Self.side - 1)
        }

        /// The highest point of the solid straight under (or a little over)
        /// `p`, no higher than `ceiling`.
        func surface(under p: Vec3, ceiling: Double) -> Double? {
            guard !columns.isEmpty else { return nil }
            let xi = Int(floor((p.x - lo.x) / cell.x)), zi = Int(floor((p.z - lo.z) / cell.z))
            guard xi >= 0, zi >= 0, xi < Self.side, zi < Self.side else { return nil }
            var best: Double?
            for i in columns[zi * Self.side + xi] {
                let (a, b, c) = triangles[i]
                // Where the vertical line through p meets the triangle, by
                // its corners' weights in the floor's plane.
                let d = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
                guard abs(d) > 1e-14 else { continue }
                let w0 = ((b.z - c.z) * (p.x - c.x) + (c.x - b.x) * (p.z - c.z)) / d
                let w1 = ((c.z - a.z) * (p.x - c.x) + (a.x - c.x) * (p.z - c.z)) / d
                let w2 = 1 - w0 - w1
                guard w0 >= -1e-9, w1 >= -1e-9, w2 >= -1e-9 else { continue }
                let y = a.y * w0 + b.y * w1 + c.y * w2
                if y <= ceiling, y > (best ?? -.infinity) { best = y }
            }
            return best
        }
    }
}

extension LitStage {

    /// Each solid made from numbers in `resting` (its place in `solids`, its
    /// piece and what it was made from) brought to rest on what is under it:
    /// the other solids made from numbers and the floor, whose top is
    /// `floorTop`. The lowest are settled first, so what holds a solid has
    /// already settled when it is let down.
    static func rest(_ resting: [LitRest.Resting], in solids: inout [LitSolid], floorTop: Double?, unit: Double) {
        guard !resting.isEmpty else { return }
        let eye = eyeDistance()
        var feet: [Int: Double] = [:]
        for entry in resting { feet[entry.index] = LitRest.points(of: solids[entry.index], entry.mover).map(\.y).min() }
        let order = resting.sorted { (feet[$0.index] ?? 0) < (feet[$1.index] ?? 0) }
        // How far each has gone down as it settled, so what was laid on it
        // goes down with it: linen settling onto the floor takes the cup
        // laid on it along, rather than leaving it in the air.
        var settled: [Int: Double] = [:]
        // The floor's curve, where it sweeps up into the wall.
        var sweep: (top: Double, radius: Double)?
        if let floor = solids.first(where: { $0.name == floorName }), case let .mesh(_, size) = floor.shape,
           let top = floorTop {
            sweep = (top, size.y - sweepThickness)
        }
        // A piece its keys carry about stands where they put it, and nothing
        // rests on it: judged anew every frame, resting let a pane rising
        // past another jump onto its top and off again. One told to stand
        // on the floor (`SolidPrimitive.standsOnFloor`) is stood on it
        // every frame however its keys turn it, and on nothing else.
        // A modelled solid its keys only turn stays on the floor it rests on
        // the same way (`LitFloorHold.rests`).
        for entry in order {
            let grounded = entry.mover.primitive?.standsOnFloor == true || entry.piece.hold == .stands
            guard !entry.piece.moves || grounded || entry.piece.hold == .rests else { continue }
            let laid = entry.piece.solid?.laid
            guard laid?.settles != false else { continue }
            var mover = solids[entry.index]
            var points = LitRest.points(of: mover, entry.mover)
            let height = LitRest.height(of: mover, entry.mover, points: points)
            guard let low = points.map(\.y).min(), height > 0 else { continue }
            // How far it reaches down to what holds it, and how far it may
            // sink into it (by its height alone, so a wide piece never takes
            // what stands over it for its holder).
            let reach = LitRest.reach * LitRest.size(of: mover, entry.mover, points: points)
            let sink = LitRest.reach * height
            // Told to stand on the floor, it falls (or rises) to it from
            // anywhere: nothing it was laid near decides it.
            let fall = grounded ? Double.infinity : reach
            let rise = grounded ? Double.infinity : sink
            // What can hold it: the other solids made from numbers. Only a
            // solid made from numbers, or a line of words, stands on the floor.
            let others = entry.piece.moves ? [] : resting.filter {
                $0.index != entry.index && $0.mover.primitive != nil && !$0.piece.moves
            }
            let grounds = others.compactMap { other in
                other.mover.primitive.map { (entry: other, ground: LitRest.Ground(solids[other.index], $0)) }
            }
            let floorTop = entry.mover.primitive == nil && entry.piece.hold == .asLaid && laid?.baseline == nil ? nil : floorTop

            // What it would stand on: the highest other solid whose top is
            // under its foot (or a little over it) and that it is over.
            var holder: (entry: LitRest.Resting, lo: Vec3, hi: Vec3)?
            let centreX = ((points.map(\.x).min() ?? 0) + (points.map(\.x).max() ?? 0)) / 2
            let ownBack = points.map(\.z).min() ?? 0, ownFront = points.map(\.z).max() ?? 0
            for other in others {
                let p = LitRest.points(of: solids[other.index], other.mover)
                let lo = Vec3(p.map(\.x).min() ?? 0, p.map(\.y).min() ?? 0, p.map(\.z).min() ?? 0)
                let hi = Vec3(p.map(\.x).max() ?? 0, p.map(\.y).max() ?? 0, p.map(\.z).max() ?? 0)
                // Judged where it was laid out, before it settled.
                let laidTop = hi.y + (settled[other.index] ?? 0)
                guard centreX >= lo.x, centreX <= hi.x, laidTop <= low + sink, laidTop >= low - fall else { continue }
                // Only over its depth too, give or take its reach: words
                // lying on the wall are not held by a pane standing well in
                // front of them, however near its top is on screen.
                guard ownFront >= lo.z - reach, ownBack <= hi.z + reach else { continue }
                if holder.map({ laidTop > $0.hi.y + (settled[$0.entry.index] ?? 0) }) ?? true { holder = (other, lo, hi) }
            }
            // Stood over the middle of what holds it, as deep again as the
            // person set it off that, still where it was across the screen.
            if let holder {
                let moverDepth = (points.map(\.z).max() ?? 0) - (points.map(\.z).min() ?? 0)
                let holderDepth = holder.hi.z - holder.lo.z
                if moverDepth < holderDepth {
                    let offset = ((entry.piece.lift.isFinite ? entry.piece.lift : 0)
                                  - (holder.entry.piece.lift.isFinite ? holder.entry.piece.lift : 0)) * unit
                    let middleZ = (holder.lo.z + holder.hi.z) / 2
                    let half = (holderDepth - moverDepth) / 2
                    let z = middleZ + min(max(offset, -half), half)
                    let ownMiddle = ((points.map(\.z).min() ?? 0) + (points.map(\.z).max() ?? 0)) / 2
                    let shift = z - ownMiddle
                    // Across, it stays where it was on screen; its height in
                    // the room stays as it was, since it was laid on the top's
                    // far edge as the screen shows it: keeping its height on
                    // screen instead would lift it off a deep holder's top.
                    let before = mover.position
                    let grow = (eye - (before.z + shift)) / max(eye - before.z, 1e-6)
                    mover.position = Vec3(before.x * grow, before.y, before.z + shift)
                    points = LitRest.points(of: mover, entry.mover)
                }
            }
            // Down as far as what holds it went.
            let carried = holder.flatMap { settled[$0.entry.index] } ?? 0
            if carried != 0 {
                mover.position = Vec3(mover.position.x, mover.position.y - carried, mover.position.z)
                points = LitRest.points(of: mover, entry.mover)
                solids[entry.index] = mover
                settled[entry.index] = carried
            }
            // Let down (or up) until its lowest touching corner touches.
            guard let newLow = points.map(\.y).min() else { continue }
            let lower = points.filter { $0.y <= newLow + height * 0.5 }
            let stride = max(lower.count / 300, 1)
            var gap = Double.infinity
            for (i, p) in lower.enumerated() where i % stride == 0 {
                let ceiling = p.y + sink
                var under: Double? = nil
                for (_, ground) in grounds {
                    if let y = ground.surface(under: p, ceiling: ceiling), y > (under ?? -.infinity) { under = y }
                }
                if let top = floorTop {
                    var y = top
                    if let sweep, p.z < sweep.radius, p.z > 0 {
                        let dz = sweep.radius - p.z
                        y = sweep.top + sweep.radius - (max(sweep.radius * sweep.radius - dz * dz, 0)).squareRoot()
                    }
                    if y <= p.y + rise, y > (under ?? -.infinity) { under = y }
                }
                if let under { gap = min(gap, p.y - under) }
            }
            // Nothing near enough under it: it stays exactly where it was put.
            guard gap.isFinite, gap <= fall, gap >= -rise else { continue }
            mover.position = Vec3(mover.position.x, mover.position.y - gap, mover.position.z)
            solids[entry.index] = mover
            settled[entry.index] = carried + gap
        }
    }
}
