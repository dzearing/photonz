import Foundation

// MARK: - A part's colour and material, keyed on the timeline
//
// Task `animate-inside-a-3d-model-on-the-timeline-parts`. A part or a group of
// a model can be keyed to change colour (a door painted red becomes blue) and
// to change what it is made of (a wooden roof becomes glass). Both are the
// timeline's own keys (`LayerMotion`), kept beside the part with its move and
// turn (`ModelerPartKeys`):
//
// * a colour is a motion of `#RRGGBB` values, so it crossfades the way a
//   layer's colour does;
// * a material is a motion of numbers, each key's number naming its material
//   in the keys' own list (`ModelerPartKeys.materials`). Between two keys the
//   number runs from one to the other on the run's curve, and how far it has
//   run is how far the first material has dissolved into the second. Every
//   real property is tweened (`LitMaterial.dissolved`), so a change of
//   material never pops (reel floor 11: every change tweens).
//
// A group's colour or material reaches every part in it; a part's own wins
// over its group's. At a moment the renderer is handed each part's look on
// the copy of the layer drawn then (`ModeledSolid.shownLooks`).

/// What a part wears at a moment.
public struct ModelerPartLook: Hashable, Codable, Sendable {
    /// Its colour, `#RRGGBB`; nil is the model's own.
    public var colorHex: String?
    /// What it is made of; nil is what it wears unkeyed.
    public var material: NaturalMaterial?
    /// The material it is dissolving into, by `mix`.
    public var dissolvingTo: NaturalMaterial?
    /// How far `material` has dissolved into `dissolvingTo`, 0 to 1.
    public var mix: Double
    /// What is tuned on its materials for this part alone.
    public var finish: MaterialTuning?

    public init(colorHex: String? = nil, material: NaturalMaterial? = nil,
                dissolvingTo: NaturalMaterial? = nil, mix: Double = 0) {
        self.colorHex = colorHex
        self.material = material
        self.dissolvingTo = dissolvingTo
        self.mix = mix
    }

    public var isEmpty: Bool { colorHex == nil && material == nil }

    /// The real material it is at this moment, its colour taken from
    /// `colorHex`, else `baseHex` (the model's), by whichever material takes
    /// a colour; nil when no material is keyed (the part keeps what it
    /// wears, in its keyed colour).
    public func litMaterial(baseHex: String, finish: MaterialTuning? = nil) -> LitMaterial? {
        guard let material else { return nil }
        var tuned = self.finish.map { (finish ?? MaterialTuning()).changed(by: $0) } ?? finish
        if colorHex != nil { tuned?.colorHex = nil }
        let tint = colorHex ?? baseHex
        let from = material.material(tintHex: tint, finish: tuned).bounded
        guard let to = dissolvingTo, mix > 0 else { return from }
        return from.dissolved(into: to.material(tintHex: tint, finish: tuned).bounded, by: mix).bounded
    }

    /// Whether what it is made of at this moment keeps its own colour and
    /// picture (bare metal, wood) on both sides of a dissolve.
    public var keepsItsOwnColor: Bool {
        guard let material else { return false }
        return !material.takesColor && (dissolvingTo.map { !$0.takesColor } ?? true)
    }
}

// MARK: Dissolving one real material into another

extension LitMaterial {

    /// This material `t` of the way into `other` (0 is this, 1 is `other`):
    /// colour, polish, metal, coat and glass each tweened, so no frame
    /// jumps. What cannot be mixed is let go of smoothly: a grain of one
    /// kind fades out over the first half and the other's grows over the
    /// second; a metal's measured shine is handed to its own colour and
    /// metalness for the run, which are tweened.
    public func dissolved(into other: LitMaterial, by t: Double) -> LitMaterial {
        guard t > 0 else { return self }
        guard t < 1 else { return other }
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        var m = LitMaterial(colorHex: LitColor.hex(rgb + (other.rgb - rgb) * t),
                            roughness: mix(roughness, other.roughness), metalness: mix(metalness, other.metalness),
                            clearcoat: mix(clearcoat, other.clearcoat), transmission: mix(transmission, other.transmission))
        if surface != nil || other.surface != nil {
            m.surface = (surface ?? LitSurface()).dissolved(into: other.surface ?? LitSurface(), by: t)
            // A solid and a window: a window all the way, the solid share of
            // it thinning as the glass comes in. Only glass that bends has
            // to change over (half way): both are see-through. Smooth as the
            // window early in the run, while little of it is glass yet, or
            // its glass would be frosted until near the end.
            if let pane = surface?.window, other.surface?.isWindow != true, other.transmission < 0.5 {
                m.surface?.window = pane
                m.roughness = roughness + (other.roughness - roughness) * max(0, (t - 0.8) / 0.2)
            } else if let pane = other.surface?.window, surface?.isWindow != true, transmission < 0.5 {
                m.surface?.window = pane
                m.roughness = roughness + (other.roughness - roughness) * min(1, t / 0.2)
            }
        }
        return m
    }
}

extension LitSurface {

    func dissolved(into other: LitSurface, by t: Double) -> LitSurface {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        func hex(_ a: String, _ b: String) -> String {
            let x = LitColor.rgb(a), y = LitColor.rgb(b)
            return LitColor.hex(x + (y - x) * t)
        }
        var s = LitSurface(ior: mix(ior, other.ior), absorptionDistance: mix(absorptionDistance, other.absorptionDistance),
                           anisotropy: mix(anisotropy, other.anisotropy), coatRoughness: mix(coatRoughness, other.coatRoughness),
                           sheen: mix(sheen, other.sheen), sheenHex: hex(sheenHex, other.sheenHex),
                           sheenRoughness: mix(sheenRoughness, other.sheenRoughness),
                           subsurface: mix(subsurface, other.subsurface),
                           subsurfaceHex: hex(subsurfaceHex, other.subsurfaceHex))
        // Two metals tween their measured constants; one alone hands its
        // shine to the colour and metalness the material tweens.
        if let a = conductor, let b = other.conductor {
            s.conductor = LitConductor(n: a.n + (b.n - a.n) * t, k: a.k + (b.k - a.k) * t)
        }
        // One grain into another: the same kind tweens; two kinds fade one
        // out and the other in, meeting at nothing half way.
        if detail == other.detail {
            s.detail = detail
            s.detailScale = mix(detailScale, other.detailScale)
            s.detailStrength = mix(detailStrength, other.detailStrength)
        } else if t < 0.5 {
            s.detail = detail
            s.detailScale = detailScale
            s.detailStrength = detailStrength * (1 - 2 * t)
        } else {
            s.detail = other.detail
            s.detailScale = other.detailScale
            s.detailStrength = other.detailStrength * (2 * t - 1)
        }
        if wear != nil || other.wear != nil { s.wear = mix(wear ?? 0, other.wear ?? 0) }
        // A pattern cannot be mixed with another: each holds its half.
        s.pattern = t < 0.5 ? pattern : other.pattern
        s.placement = t < 0.5 ? placement : other.placement
        // Flake thins out or comes in, a light dims or comes up; window glass
        // turns into glass that bends half way.
        if flake != nil || other.flake != nil {
            s.flake = mix(flake ?? 0, other.flake ?? 0)
            s.flakeSize = mix(flakeSize ?? other.flakeSize ?? 0, other.flakeSize ?? flakeSize ?? 0)
        }
        if emission != nil || other.emission != nil { s.emission = mix(emission ?? 0, other.emission ?? 0) }
        if beam != nil || other.beam != nil { s.beam = mix(beam ?? 0, other.beam ?? 0) }
        s.window = t < 0.5 ? window : other.window
        // Fibres shrink to nothing on the way out and grow on the way in.
        let shortest = LitFibre.shortest
        if t < 0.5, var f = fibre {
            f.length = shortest + (f.length - shortest) * (1 - 2 * t)
            s.fibre = f
        } else if t >= 0.5, var f = other.fibre {
            f.length = shortest + (f.length - shortest) * (2 * t - 1)
            s.fibre = f
        }
        return s
    }
}

// MARK: Keying a part's colour and material

extension ModeledSolid {

    /// Colour keys on `part`: each `#RRGGBB` at its moment of the layer's
    /// clock, its curve the run leaving it. `replace` makes these the only
    /// colour keys it has.
    public mutating func settingPartColorKeys(_ part: UUID, _ keys: [(atMS: Int, hex: String, curve: EasingCurve?)],
                                              replace: Bool = false) {
        settingLookKeys(part, .color, keys.map { ($0.atMS, MotionValue.color($0.hex.uppercased()), $0.curve) },
                        replace: replace)
    }

    /// Material keys on `part`: each a real material at its moment; the run
    /// leaving a key dissolves it into the next on its curve. `replace`
    /// makes these the only material keys it has.
    public mutating func settingPartMaterialKeys(_ part: UUID,
                                                 _ keys: [(atMS: Int, material: NaturalMaterial, curve: EasingCurve?)],
                                                 replace: Bool = false) {
        let was = (partKeys ?? []).first { $0.part == part && $0.property == .material }?.finish
        if replace { removingPartKeys(part, .material) }
        // Each key's number names its material in the keys' own list: a
        // material already there keeps its number.
        var palette = (partKeys ?? []).first { $0.part == part && $0.property == .material }?.materials ?? []
        let values: [(Int, MotionValue, EasingCurve?)] = keys.map { key in
            let index = palette.firstIndex(of: key.material) ?? {
                palette.append(key.material)
                return palette.count - 1
            }()
            return (key.atMS, .number(Double(index)), key.curve)
        }
        settingLookKeys(part, .material, values, replace: false)
        if let at = partKeys?.firstIndex(where: { $0.part == part && $0.property == .material }) {
            partKeys?[at].materials = palette
            partKeys?[at].finish = was
        }
    }

    /// Tunes the materials `part`'s keys name, for that part: what `change`
    /// leaves out stays as it was. Nothing where its material is not keyed.
    public mutating func tuningPartMaterial(_ part: UUID, _ change: MaterialTuning) {
        guard let at = partKeys?.firstIndex(where: { $0.part == part && $0.property == .material }) else { return }
        let made = (partKeys?[at].finish ?? MaterialTuning()).changed(by: change)
        partKeys?[at].finish = made.isEmpty ? nil : made
    }

    private mutating func settingLookKeys(_ part: UUID, _ property: ModelerPartProperty,
                                          _ keys: [(Int, MotionValue, EasingCurve?)], replace: Bool) {
        if replace { removingPartKeys(part, property) }
        var list = partKeys ?? []
        for (atMS, value, _) in keys {
            if let at = list.firstIndex(where: { $0.part == part && $0.property == property }) {
                list[at].motion = list[at].motion.settingKey(atMS: atMS, value: value)
            } else {
                var motion = LayerMotion.keyed(property.carrier, atMS: atMS, value: value)
                motion.pivot = nil
                list.append(ModelerPartKeys(part: part, property: property, motion: motion))
            }
        }
        if let at = list.firstIndex(where: { $0.part == part && $0.property == property }) {
            for (atMS, _, curve) in keys {
                guard let curve, let index = list[at].motion.keyIndex(near: atMS) else { continue }
                list[at].motion = list[at].motion.curvingStretch(index, curve)
            }
        }
        partKeys = list.isEmpty ? nil : list
    }

    /// `part`'s own keyed colour at `ms`; nil when its colour is not keyed.
    public func partColor(_ part: UUID, atMS ms: Int, cycleMS: Int) -> String? {
        guard let motion = partMotion(part, .color), case let .color(hex) = motion.value(atMS: ms, cycleMS: cycleMS)
        else { return nil }
        return String(hex.prefix(7))
    }

    /// `part`'s own keyed material at `ms`: the material, the one it is
    /// dissolving into and how far; nil when its material is not keyed.
    public func partMaterial(_ part: UUID, atMS ms: Int,
                             cycleMS: Int) -> (material: NaturalMaterial, into: NaturalMaterial?, mix: Double)? {
        guard let keys = (partKeys ?? []).first(where: { $0.part == part && $0.property == .material }),
              let palette = keys.materials, !palette.isEmpty else { return nil }
        func named(_ value: MotionValue) -> NaturalMaterial? {
            guard case let .number(n) = value, n.isFinite else { return nil }
            let i = Int(n.rounded())
            return palette.indices.contains(i) ? palette[i] : nil
        }
        let stops = keys.motion.keyframes.sorted { $0.atMS < $1.atMS }
        guard let first = stops.first, let firstMaterial = named(first.value) else { return nil }
        guard let before = stops.last(where: { $0.atMS <= ms }) else { return (firstMaterial, nil, 0) }
        guard let after = stops.first(where: { $0.atMS > ms }),
              case let .number(a) = before.value, case let .number(b) = after.value, a != b,
              case let .number(v) = keys.motion.value(atMS: ms, cycleMS: cycleMS)
        else { return named(before.value).map { ($0, nil, 0) } }
        guard let from = named(before.value), let to = named(after.value) else { return nil }
        let t = min(max((v - a) / (b - a), 0), 1)
        if t <= 0 { return (from, nil, 0) }
        if t >= 1 { return (to, nil, 0) }
        return (from, to, t)
    }

    /// What every part wears at `ms` where its colour or material is keyed,
    /// on it or on a group round it (the innermost key wins): only parts
    /// something changes are listed.
    public func partLooks(atMS ms: Int, cycleMS: Int) -> [UUID: ModelerPartLook] {
        let keyed = Set((partKeys ?? []).filter { $0.property == .color || $0.property == .material }.map(\.part))
        guard !keyed.isEmpty else { return [:] }
        let tree = partTree
        var out: [UUID: ModelerPartLook] = [:]
        for part in tree.parts {
            var look = ModelerPartLook()
            for node in tree.ancestors(of: part.id).map(\.id) + [part.id] where keyed.contains(node) {
                if let hex = partColor(node, atMS: ms, cycleMS: cycleMS) { look.colorHex = hex }
                if let m = partMaterial(node, atMS: ms, cycleMS: cycleMS) {
                    look.material = m.material
                    look.dissolvingTo = m.into
                    look.mix = m.mix
                    look.finish = (partKeys ?? []).first { $0.part == node && $0.property == .material }?.finish
                }
            }
            if !look.isEmpty { out[part.id] = look }
        }
        return out
    }
}
