import Foundation

// MARK: - Keys inside a model: parts that move, turn, grow and fade on their own
//
// Task `animate-inside-a-3d-model-on-the-timeline-parts`. A model's parts
// (`ModelerParts.swift`) are keyed on the timeline the way a layer is: a door
// swings open on its hinge, a roof lifts off, a group of walls rises.
//
// There is no second key model. Each keyed value of a part is a
// `LayerMotion`, the very thing a layer's keys are (`PropertyKeys.swift`), so
// its keys, curves, eases and retiming are the timeline's own; it is only
// kept beside the part it moves rather than on the layer, so nothing that
// reads a layer's motions can mistake a door's turn for the layer's.
//
// Keys are on the layer's own clock, as every key is
// (`Layer.motionClockMS(atDocumentTimeMS:)`). At a moment, every part's keys
// make its pose: moved, turned about its pivot, sized about it, faded. A
// group's pose carries every part inside it, outermost first, so a group of
// walls lifts with its door still swinging. The renderer is handed the poses
// on the copy of the layer drawn at that moment (`ModeledSolid.shownPoses`)
// and moves each part's node; nothing is rebuilt.

/// What can be keyed on a part or a group of parts.
public enum ModelerPartProperty: String, CaseIterable, Hashable, Codable, Sendable {
    /// How far it has moved from where it was built, in metres, along x, y
    /// (up) and z.
    case moveX, moveY, moveZ
    /// Degrees about its pivot's axis, anticlockwise seen from the end the
    /// axis points to (`ModelerMotion.rotate`).
    case turn
    /// Its size about its pivot, in percent: 100 is as built.
    case size
    /// How solid it looks, in percent: 0 is gone, 100 as built.
    case opacity
    /// What colour it wears, `#RRGGBB` keys that crossfade
    /// (`ModelerPartLooks.swift`); the model's own colour where unkeyed.
    case color
    /// What it is made of: each key holds a real material and the run
    /// between two keys dissolves one into the next (`ModelerPartLooks.swift`).
    case material
    /// How bright a lamp burns (`LampSpec.level`), in percent: 0 off, 100
    /// full on. On a group, every lamp in it.
    case light

    /// Whether it moves, turns, sizes or fades the part (its pose), rather
    /// than changing what it wears.
    public var poses: Bool { self != .color && self != .material && self != .light }

    /// What it is when nothing keys it.
    public var rest: Double {
        switch self {
        case .moveX, .moveY, .moveZ, .turn, .color, .material: 0
        case .size, .opacity, .light: 100
        }
    }

    /// The row's name on the timeline.
    public var title: String {
        switch self {
        case .moveX: "Move X"
        case .moveY: "Move Y"
        case .moveZ: "Move Z"
        case .turn: "Turn"
        case .size: "Size"
        case .opacity: "Opacity"
        case .color: "Colour"
        case .material: "Material"
        case .light: "Light"
        }
    }

    /// The layer value its keys are written as, so its row reads as the
    /// nearest thing a layer has: a turn as Rotation, a size as Scale.
    var carrier: MotionProperty {
        switch self {
        case .moveX, .moveY, .moveZ: .depth
        case .turn: .rotation
        case .size: .scale
        case .opacity, .material, .light: .opacity
        case .color: .color
        }
    }

    /// Why `value` cannot be a key of this, or nil when it can.
    public func problem(with value: Double) -> String? {
        guard value.isFinite else { return "\(rawValue) takes a number." }
        switch self {
        case .opacity where !(0...100).contains(value): return "opacity runs 0 to 100, not \(value)."
        case .light where !(0...100).contains(value): return "light runs 0 (off) to 100 (full on), not \(value)."
        case .size where value <= 0: return "size is a percent above 0: 100 is as built."
        default: return nil
        }
    }
}

/// What a part turns and grows about: a point and an axis through it, in the
/// model's metres. A door's is its hinge edge; nil on a part is the middle of
/// its bounds, upright.
public struct ModelerPartPivot: Hashable, Codable, Sendable {
    public var point: Vec3
    /// The way the turn's axis runs; length one.
    public var axis: Vec3

    public init(point: Vec3, axis: Vec3 = Vec3(0, 1, 0)) {
        self.point = point
        let a = axis.normalized
        self.axis = a.length > 0 ? a : Vec3(0, 1, 0)
    }

    /// The line from `from` to `to`: an edge to hinge on. Nil when the two
    /// are the same point.
    public static func hinge(from: Vec3, to: Vec3) -> ModelerPartPivot? {
        let run = to - from
        guard run.length > ModelerBody.tolerance else { return nil }
        return ModelerPartPivot(point: from, axis: run)
    }

    /// The middle of a box, turning upright.
    public static func middle(of box: (Vec3, Vec3)) -> ModelerPartPivot {
        ModelerPartPivot(point: (box.0 + box.1) * 0.5)
    }
}

/// One keyed value of one part or group.
public struct ModelerPartKeys: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID { motion.id }
    /// The part or group it moves (`ModelerPart.id`).
    public var part: UUID
    public var property: ModelerPartProperty
    /// Its keys, exactly as a layer's are (`PropertyKeys.swift`).
    public var motion: LayerMotion
    /// For a material's keys, the materials their numbers name, by index
    /// (`ModelerPartLooks.swift`); nil for anything else.
    public var materials: [NaturalMaterial]?
    /// What is tuned on those materials for this part (how dark its glass is,
    /// how bright its lamp), over the model's own; nil for nothing.
    public var finish: MaterialTuning?

    public init(part: UUID, property: ModelerPartProperty, motion: LayerMotion) {
        self.part = part
        self.property = property
        self.motion = motion
    }
}

/// Where a part is drawn at a moment: a turn and a size (`rows`), then a
/// slide (`t`), in the model's metres, and how solid it is.
public struct ModelerPartPose: Hashable, Codable, Sendable {
    /// The 3 by 3 part, row by row.
    public var r0: Vec3, r1: Vec3, r2: Vec3
    public var t: Vec3
    /// 0 to 1.
    public var opacity: Double

    public init(r0: Vec3, r1: Vec3, r2: Vec3, t: Vec3, opacity: Double = 1) {
        self.r0 = r0
        self.r1 = r1
        self.r2 = r2
        self.t = t
        self.opacity = opacity
    }

    public static let identity = ModelerPartPose(r0: Vec3(1, 0, 0), r1: Vec3(0, 1, 0), r2: Vec3(0, 0, 1), t: .zero)

    public var isIdentity: Bool {
        let e = 1e-12
        func near(_ a: Vec3, _ b: Vec3) -> Bool { (a - b).length < e }
        return near(r0, Vec3(1, 0, 0)) && near(r1, Vec3(0, 1, 0)) && near(r2, Vec3(0, 0, 1))
            && t.length < e && abs(opacity - 1) < 1e-9
    }

    /// Where this takes `p`.
    public func apply(_ p: Vec3) -> Vec3 {
        Vec3(r0.dot(p), r1.dot(p), r2.dot(p)) + t
    }

    /// The 3 by 3 part alone applied to `v` (a direction).
    func turning(_ v: Vec3) -> Vec3 { Vec3(r0.dot(v), r1.dot(v), r2.dot(v)) }

    /// This, then `next`: a part's own pose, then its group's.
    public func then(_ next: ModelerPartPose) -> ModelerPartPose {
        // The columns of this one's 3 by 3, each carried by next's.
        let c0 = next.turning(Vec3(r0.x, r1.x, r2.x))
        let c1 = next.turning(Vec3(r0.y, r1.y, r2.y))
        let c2 = next.turning(Vec3(r0.z, r1.z, r2.z))
        return ModelerPartPose(r0: Vec3(c0.x, c1.x, c2.x), r1: Vec3(c0.y, c1.y, c2.y), r2: Vec3(c0.z, c1.z, c2.z),
                               t: next.apply(t), opacity: opacity * next.opacity)
    }

    /// Moved by `move`, turned `degrees` and sized by `size` (a factor) about
    /// `pivot`, faded to `opacity` (0 to 1).
    public static func made(move: Vec3, degrees: Double, size: Double, opacity: Double,
                            pivot: ModelerPartPivot) -> ModelerPartPose {
        let k = pivot.axis.normalized
        let a = degrees * .pi / 180
        let c = cos(a), s = sin(a), v = 1 - c
        // Rodrigues, times the size.
        let m0 = Vec3(c + k.x * k.x * v, k.x * k.y * v - k.z * s, k.x * k.z * v + k.y * s) * size
        let m1 = Vec3(k.y * k.x * v + k.z * s, c + k.y * k.y * v, k.y * k.z * v - k.x * s) * size
        let m2 = Vec3(k.z * k.x * v - k.y * s, k.z * k.y * v + k.x * s, c + k.z * k.z * v) * size
        let p = pivot.point
        let turned = Vec3(m0.dot(p), m1.dot(p), m2.dot(p))
        return ModelerPartPose(r0: m0, r1: m1, r2: m2, t: p - turned + move, opacity: min(max(opacity, 0), 1))
    }

    /// Column by column, as a 4 by 4 a renderer takes (x, y, z, w columns).
    public var columns: [Double] {
        [r0.x, r1.x, r2.x, 0, r0.y, r1.y, r2.y, 0, r0.z, r1.z, r2.z, 0, t.x, t.y, t.z, 1]
    }
}

extension ModeledSolid {

    /// The keys of `property` on `part`, if it has any.
    public func partMotion(_ part: UUID, _ property: ModelerPartProperty) -> LayerMotion? {
        (partKeys ?? []).first { $0.part == part && $0.property == property }?.motion
    }

    /// Whether anything inside the model is keyed.
    public var hasPartKeys: Bool { !(partKeys ?? []).isEmpty }

    /// A key at `clockMS` of the layer's own clock: `property` of `part`
    /// holds `value` there. A key already that close is rewritten
    /// (`LayerMotion.settingKey`). `curve` is the run leaving it.
    public mutating func settingPartKey(_ part: UUID, _ property: ModelerPartProperty, atMS clockMS: Int,
                                        value: Double, curve: EasingCurve? = nil) {
        var list = partKeys ?? []
        let at = list.firstIndex { $0.part == part && $0.property == property }
        var motion = at.map { list[$0].motion.settingKey(atMS: clockMS, value: .number(value)) }
            ?? .keyed(property.carrier, atMS: clockMS, value: .number(value))
        // A part's turn has its own pivot, not a layer's.
        motion.pivot = nil
        if let curve, let index = motion.keyIndex(near: clockMS) { motion = motion.curvingStretch(index, curve) }
        if let at {
            list[at].motion = motion
        } else {
            list.append(ModelerPartKeys(part: part, property: property, motion: motion))
        }
        partKeys = list
    }

    /// Several keys of `property` on `part` at once, as set_keys lands a
    /// layer's: each key at its moment, then each curve on the run leaving
    /// its key (a run needs the key after it). `replace` makes these the
    /// only keys it has.
    public mutating func settingPartKeys(_ part: UUID, _ property: ModelerPartProperty,
                                         _ keys: [(atMS: Int, value: Double, curve: EasingCurve?)],
                                         replace: Bool = false) {
        if replace { removingPartKeys(part, property) }
        for key in keys { settingPartKey(part, property, atMS: key.atMS, value: key.value) }
        guard let at = (partKeys ?? []).firstIndex(where: { $0.part == part && $0.property == property }) else { return }
        if let motion = partKeys?[at].motion {
            partKeys?[at].motion = motion.sayingRuns(keys.map { ($0.atMS, $0.curve) })
        }
    }

    /// Takes keys off: the one near `atMS` of `property`, all of
    /// `property`'s, or (no property) every key of `part`. How many it took.
    @discardableResult
    public mutating func removingPartKeys(_ part: UUID, _ property: ModelerPartProperty? = nil,
                                          atMS: Int? = nil) -> Int {
        var list = partKeys ?? []
        var removed = 0
        for i in list.indices.reversed() where list[i].part == part && (property == nil || list[i].property == property) {
            if let atMS {
                guard list[i].motion.keyIndex(near: atMS) != nil else { continue }
                removed += 1
                if let left = list[i].motion.removingKey(atMS: atMS) { list[i].motion = left } else { list.remove(at: i) }
            } else {
                removed += list[i].motion.keyframes.count
                list.remove(at: i)
            }
        }
        partKeys = list.isEmpty ? nil : list
        return removed
    }

    /// `property` of `part` at `ms` of the layer's clock: its keys' value,
    /// or the rest value when nothing keys it.
    public func partValue(_ part: UUID, _ property: ModelerPartProperty, atMS ms: Int, cycleMS: Int) -> Double {
        guard let motion = partMotion(part, property), case let .number(n) = motion.value(atMS: ms, cycleMS: cycleMS)
        else { return property == .light ? (partTree.node(part)?.lamp?.level ?? 1) * 100 : property.rest }
        return n
    }

    /// Every lamp's dimmer where its keys, or the nearest group's round it,
    /// put it at `ms`.
    mutating func dimLamps(atMS ms: Int, cycleMS: Int) {
        let keyed = Set((partKeys ?? []).filter { $0.property == .light }.map(\.part))
        guard !keyed.isEmpty else { return }
        var tree = partTree
        for part in tree.parts where part.lamp != nil {
            guard let owner = [part.id].first(where: keyed.contains)
                    ?? tree.ancestors(of: part.id).reversed().map(\.id).first(where: keyed.contains) else { continue }
            let level = partValue(owner, .light, atMS: ms, cycleMS: cycleMS) / 100
            _ = tree.update(part.id) { $0.lamp?.level = min(max(level, 0), 1) }
        }
        partTree = tree
    }

    /// The pose `node`'s own keys give it at `ms`; nil when nothing keys it.
    public func ownPose(of node: ModelerPart, atMS ms: Int, cycleMS: Int) -> ModelerPartPose? {
        guard (partKeys ?? []).contains(where: { $0.part == node.id && $0.property.poses }) else { return nil }
        func v(_ p: ModelerPartProperty) -> Double { partValue(node.id, p, atMS: ms, cycleMS: cycleMS) }
        let pivot = node.pivot ?? ModelerPartPivot(point: .zero)
        return .made(move: Vec3(v(.moveX), v(.moveY), v(.moveZ)), degrees: v(.turn), size: max(v(.size), 0) / 100,
                     opacity: v(.opacity) / 100, pivot: pivot)
    }

    /// Where every part stands at `ms`: its own keys, then each group's round
    /// it, inside out. Only parts something moves or fades are listed; the
    /// rest stand where they were built.
    public func partPoses(atMS ms: Int, cycleMS: Int) -> [UUID: ModelerPartPose] {
        guard hasPartKeys else { return [:] }
        let tree = partTree
        var own: [UUID: ModelerPartPose] = [:]
        for node in tree.all {
            if let pose = ownPose(of: node, atMS: ms, cycleMS: cycleMS) { own[node.id] = pose }
        }
        guard !own.isEmpty else { return [:] }
        var out: [UUID: ModelerPartPose] = [:]
        for part in tree.parts {
            var pose = own[part.id] ?? .identity
            var moved = own[part.id] != nil
            for group in tree.ancestors(of: part.id).reversed() {
                guard let g = own[group.id] else { continue }
                pose = pose.then(g)
                moved = true
            }
            if moved, !pose.isIdentity { out[part.id] = pose }
        }
        return out
    }

    /// The moments, on the layer's clock, any part is keyed at, first first.
    public var partKeyMoments: [Int] {
        Array(Set((partKeys ?? []).flatMap { $0.motion.keyframes.map(\.atMS) })).sorted()
    }
}

extension Layer {
    /// This model as drawn at `ms` of its own clock: where each part's keys
    /// put it, for the renderer (`ModeledSolid.shownPoses`). Everything else
    /// comes back as it was.
    func withModelPartsShown(atMotionMS ms: Int, cycleMS: Int) -> Layer {
        guard var content = model, var modeled = content.modeled, modeled.hasPartKeys else { return self }
        let poses = modeled.partPoses(atMS: ms, cycleMS: cycleMS)
        modeled.shownPoses = poses.isEmpty ? nil : poses
        // ...and wear the colour and material their keys give them now
        // (`ModelerPartLooks.swift`).
        let looks = modeled.partLooks(atMS: ms, cycleMS: cycleMS)
        modeled.shownLooks = looks.isEmpty ? nil : looks
        modeled.dimLamps(atMS: ms, cycleMS: cycleMS)
        content.modeled = modeled
        var shown = self
        shown.model = content
        return shown
    }
}

// MARK: - A model file with a node per part

extension ModelerAssembly {
    /// The part a mesh surface belongs to, by the id at the end of its name
    /// ("Face20000003", "Sweep10000001"); nil for the loose body's.
    public func part(ofSurface name: String) -> ModelerPart? {
        let digits = name.reversed().prefix { $0.isNumber }
        guard !digits.isEmpty, let id = Int(String(digits.reversed())) else { return nil }
        return part(owning: id)
    }
}

extension PrimitiveMesh {
    /// The mesh cut into one mesh per key `group` gives a surface (nil is its
    /// own), each holding only its own corners, first seen first. Surfaces
    /// keep their names.
    public func splitting<Key: Hashable>(by group: (String) -> Key?) -> [(key: Key?, mesh: PrimitiveMesh)] {
        var order: [Key?] = []
        var meshes: [Key?: PrimitiveMesh] = [:]
        var remaps: [Key?: [UInt32: UInt32]] = [:]
        for surface in surfaces {
            let key = group(surface.name)
            if meshes[key] == nil {
                meshes[key] = PrimitiveMesh()
                remaps[key] = [:]
                order.append(key)
            }
            var mesh = meshes[key] ?? PrimitiveMesh()
            var remap = remaps[key] ?? [:]
            var indices: [UInt32] = []
            indices.reserveCapacity(surface.indices.count)
            for i in surface.indices {
                if let hit = remap[i] {
                    indices.append(hit)
                    continue
                }
                let n = UInt32(mesh.positions.count)
                let k = Int(i)
                mesh.positions.append(positions[k])
                mesh.normals.append(k < normals.count ? normals[k] : .zero)
                mesh.uvs.append(k < uvs.count ? uvs[k] : .zero)
                remap[i] = n
                indices.append(n)
            }
            mesh.surfaces.append(Surface(name: surface.name, indices: indices))
            meshes[key] = mesh
            remaps[key] = remap
        }
        return order.map { key in
            var mesh = meshes[key] ?? PrimitiveMesh()
            let (lo, hi) = mesh.bounds
            mesh.extent = hi - lo
            return (key, mesh)
        }
    }
}
