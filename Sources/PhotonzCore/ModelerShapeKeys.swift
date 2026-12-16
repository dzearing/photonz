import Foundation

// MARK: - Keys on the numbers that made a model's shape
//
// Task `animate-inside-a-3d-model-on-the-timeline-parts`, pass 2. Beside a
// part's place, turn, size and fade (`ModelerPartKeys.swift`), the numbers
// that made the shape are keyed too: how far a face was push-pulled, so a
// wall rises out of its footprint and a box grows to its height on screen.
//
// A model keeps the body its steps made, not the steps (`ModeledSolid.body`),
// so a push-pull's distance is read back from the body: how far the face
// stands from the first face behind it (`ModelerBody.pulledDepth`). A key
// says how far it stands at that moment, and the frame moves the face's
// corners along the way it looks by the difference, stretching the sides it
// stood up, exactly as the push-pull would have at that distance
// (`ModelerBody.transformUnchecked`). A face never passes its own base: it
// stops a millimetre short, the footprint it was pulled from.
//
// The keys are the timeline's own (`LayerMotion`), on the layer's clock, and
// the frame's copy of the layer carries only how far each keyed face is from
// where it was built (`ModeledSolid.shownShifts`). The renderer makes again
// only the node of the part that face belongs to (`ModelerShapes.meshes`),
// never the whole model file.

/// What can be keyed on a face of a model.
public enum ModelerShapeProperty: String, CaseIterable, Hashable, Codable, Sendable {
    /// How far a flat face stands from the face behind it, in metres: the
    /// push-pull that made it, at another distance.
    case pushPull

    /// The layer value its keys are written as.
    var carrier: MotionProperty { .depth }

    /// The least it can be when it was built further than that: a face never
    /// meets or passes its own base.
    public static let floor = 0.0005

    /// Why `value` cannot be a key of this, or nil when it can.
    public func problem(with value: Double) -> String? {
        value.isFinite ? nil : "\(rawValue) takes a number of metres."
    }
}

/// One keyed shape value of one face.
public struct ModelerShapeKeys: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID { motion.id }
    /// The face, by its id in the whole model (a part's faces are in its
    /// block, `ModelerAssembly.block`), as model_solid's answer names it.
    public var face: Int
    public var property: ModelerShapeProperty
    /// What it was when built: where the face stands with no keys.
    public var built: Double
    /// Its keys, exactly as a layer's are (`PropertyKeys.swift`).
    public var motion: LayerMotion

    public init(face: Int, property: ModelerShapeProperty, built: Double, motion: LayerMotion) {
        self.face = face
        self.property = property
        self.built = built
        self.motion = motion
    }

    /// `value` as the face can stand: never through its own base.
    public func held(_ value: Double) -> Double {
        built >= ModelerShapeProperty.floor ? max(value, ModelerShapeProperty.floor) : value
    }
}

extension ModeledSolid {

    /// The keys of `property` on `face`, if it has any.
    public func shapeMotion(_ face: Int, _ property: ModelerShapeProperty) -> LayerMotion? {
        (shapeKeys ?? []).first { $0.face == face && $0.property == property }?.motion
    }

    /// Whether any number that made its shape is keyed.
    public var hasShapeKeys: Bool { !(shapeKeys ?? []).isEmpty }

    /// Keys of `property` on `face` at moments of the layer's clock, each
    /// with the curve of the run leaving it; `built` is what the face stood
    /// at when made, kept from the first key on. `replace` makes these the
    /// only keys it has.
    public mutating func settingShapeKeys(_ face: Int, _ property: ModelerShapeProperty, built: Double,
                                          _ keys: [(atMS: Int, value: Double, curve: EasingCurve?)],
                                          replace: Bool = false) {
        if replace { removingShapeKeys(face, property) }
        var list = shapeKeys ?? []
        let at = list.firstIndex { $0.face == face && $0.property == property }
        var motion = at.map { list[$0].motion }
        for key in keys {
            motion = motion?.settingKey(atMS: key.atMS, value: .number(key.value))
                ?? .keyed(property.carrier, atMS: key.atMS, value: .number(key.value))
        }
        guard var made = motion else { return }
        made.pivot = nil
        for key in keys {
            guard let curve = key.curve, let index = made.keyIndex(near: key.atMS) else { continue }
            made = made.curvingStretch(index, curve)
        }
        if let at {
            list[at].motion = made
        } else {
            list.append(ModelerShapeKeys(face: face, property: property, built: built, motion: made))
        }
        shapeKeys = list
    }

    /// Takes keys off: the one near `atMS` of `property`, all of
    /// `property`'s, or (no property) every key on `face`. How many it took.
    @discardableResult
    public mutating func removingShapeKeys(_ face: Int, _ property: ModelerShapeProperty? = nil, atMS: Int? = nil) -> Int {
        var list = shapeKeys ?? []
        var removed = 0
        for i in list.indices.reversed() where list[i].face == face && (property == nil || list[i].property == property) {
            if let atMS {
                guard list[i].motion.keyIndex(near: atMS) != nil else { continue }
                removed += 1
                if let left = list[i].motion.removingKey(atMS: atMS) { list[i].motion = left } else { list.remove(at: i) }
            } else {
                removed += list[i].motion.keyframes.count
                list.remove(at: i)
            }
        }
        shapeKeys = list.isEmpty ? nil : list
        return removed
    }

    /// How far each keyed face stands from where it was built at `ms` of
    /// the layer's clock, along the way it looks. Faces at their built
    /// place are left out, so a model at rest is drawn from its own file.
    public func shapeShifts(atMS ms: Int, cycleMS: Int) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for keys in shapeKeys ?? [] where keys.property == .pushPull {
            guard case let .number(n) = keys.motion.value(atMS: ms, cycleMS: cycleMS) else { continue }
            let shift = keys.held(n) - keys.built
            if abs(shift) > 1e-9 { out[keys.face, default: 0] += shift }
        }
        return out
    }

    /// The moments, on the layer's clock, any shape value is keyed at.
    public var shapeKeyMoments: [Int] {
        Array(Set((shapeKeys ?? []).flatMap { $0.motion.keyframes.map(\.atMS) })).sorted()
    }
}

extension ModelerBody {

    /// How far a flat face stands from the first face behind it: the depth
    /// a push-pull gave it (a box's top reads the box's height). Nil for a
    /// face that is not there, is not flat, or has nothing behind it.
    public func pulledDepth(of faceID: Int) -> Double? {
        guard let face = faces[faceID], case .plane(let plane) = face.surface,
              let (lo, hi) = bounds(detail: .coarse) else { return nil }
        let reach = max((hi - lo).length * 2, 1)
        let free = freeTravel(faceID, along: -plane.normal, within: reach)
        guard free.isFinite, free < reach else { return nil }
        return free
    }

    /// The body with the flat face `faceID` moved `shift` along the way it
    /// looks, its sides stretched with it: the push-pull that made it, at
    /// another distance. Nil when the face is not a flat face here or the
    /// move would bend a face.
    public func shiftingFace(_ faceID: Int, by shift: Double) -> ModelerBody? {
        guard let face = faces[faceID], case .plane(let plane) = face.surface, shift.isFinite else { return nil }
        guard abs(shift) > 1e-12 else { return self }
        var out = self
        do {
            try out.transformUnchecked(corners(of: [.face(faceID)]), .move(plane.normal * shift))
        } catch {
            return nil
        }
        return out
    }
}

/// A model's nodes made again for a frame whose shape values are keyed.
public enum ModelerShapes {

    /// The mesh of each node of the model's file (`PrimitiveModel.make` on an
    /// assembly) a keyed face changes at a frame: the loose body's under nil,
    /// a part's under its id. Each face keeps the name it has in the file;
    /// `shifts` is `ModeledSolid.shapeShifts`; `bodies` reads a part's
    /// stored body. A node no face of `shifts` belongs to is not listed.
    public static func meshes(loose: ModelerBody?, tree: ModelerPartTree, shifts: [Int: Double],
                              detail: ModelerDetail = .standard,
                              bodies: (ModelRef) -> ModelerBody?) -> [UUID?: PrimitiveMesh] {
        guard !shifts.isEmpty else { return [:] }
        let parts = tree.parts
        var byNode: [Int: [(Int, Double)]] = [:]
        for (face, shift) in shifts {
            let n = face / ModelerAssembly.block - 1
            byNode[n, default: []].append((face, shift))
        }
        var out: [UUID?: PrimitiveMesh] = [:]
        for (n, moves) in byNode {
            var body: ModelerBody
            let key: UUID?
            if n < 0 {
                guard let loose else { continue }
                body = loose
                key = nil
            } else {
                guard parts.indices.contains(n), let ref = parts[n].body, let stored = bodies(ref),
                      let placed = try? stored.placed(at: parts[n].place) else { continue }
                body = ModelerBody().placing(placed, shift: ModelerAssembly.block * (n + 1))
                key = parts[n].id
            }
            var moved = false
            for (face, shift) in moves.sorted(by: { $0.0 < $1.0 }) {
                guard let next = body.shiftingFace(face, by: shift) else { continue }
                body = next
                moved = true
            }
            guard moved else { continue }
            out[key] = body.mesh(detail: detail)
        }
        return out
    }
}

extension Layer {
    /// This model as drawn at `ms` of its own clock: how far each keyed face
    /// stands from where it was built (`ModeledSolid.shownShifts`).
    func withModelShapesShown(atMotionMS ms: Int, cycleMS: Int) -> Layer {
        guard var content = model, var modeled = content.modeled, modeled.hasShapeKeys else { return self }
        let shifts = modeled.shapeShifts(atMS: ms, cycleMS: cycleMS)
        modeled.shownShifts = shifts.isEmpty ? nil : shifts
        content.modeled = modeled
        var shown = self
        shown.model = content
        return shown
    }
}
