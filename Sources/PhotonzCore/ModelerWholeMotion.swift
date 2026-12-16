import Foundation

// A part carried whole (with its group, or to where a component copy
// stands): its sweeps, paths and smooth objects go with its faces. Each is
// kept as its own curves, so each is moved as curves here.

/// A linear map of a profile's (across, up) plane: x' = a x + b y,
/// y' = c x + d y.
struct ModelerProfileMap: Sendable {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0
    static let identity = ModelerProfileMap()
    static func scale(_ k: Double) -> ModelerProfileMap { ModelerProfileMap(a: k, b: 0, c: 0, d: k) }
    var isIdentity: Bool { abs(a - 1) < 1e-12 && abs(b) < 1e-12 && abs(c) < 1e-12 && abs(d - 1) < 1e-12 }

    func callAsFunction(_ p: ModelerXY) -> ModelerXY { ModelerXY(a * p.x + b * p.y, c * p.x + d * p.y) }

    func callAsFunction(_ loop: ModelerProfileLoop) -> ModelerProfileLoop {
        ModelerProfileLoop(start: self(loop.start), segments: loop.segments.map {
            switch $0 {
            case .line(let to): .line(to: self(to))
            case .curve(let h1, let h2, let to): .curve(self(h1), self(h2), to: self(to))
            case .arc(let through, let to): .arc(through: self(through), to: self(to))
            }
        })
    }

    func callAsFunction(_ profile: ModelerProfile) -> ModelerProfile {
        guard !isIdentity else { return profile }
        return ModelerProfile(outline: self(profile.outline), holes: profile.holes.map { self($0) })
    }
}

extension ModelerMotion {
    /// The factor a scale grows everything by when it is the same every way;
    /// 1 for a move or a turn, nil for a stretch.
    var evenFactor: Double? {
        guard case .scale(_, let f) = self else { return 1 }
        guard abs(f.x - f.y) < 1e-12, abs(f.y - f.z) < 1e-12 else { return nil }
        return f.x
    }
}

extension ModelerSweepPath {
    /// The path carried by `motion`. Lines and curves follow any motion;
    /// an arc or a helix refuses one that would make it oval.
    func moved(_ motion: ModelerMotion) throws -> ModelerSweepPath {
        guard !motion.isNothing else { return self }
        var out = self
        out.start = motion.apply(start)
        out.segments = try segments.map { segment in
            switch segment {
            case .line(let to):
                return .line(to: motion.apply(to))
            case .curve(let h1, let h2, let to):
                return .curve(motion.apply(h1), motion.apply(h2), to: motion.apply(to))
            case .arc(let through, let to):
                guard motion.evenFactor != nil else { throw ModelerError.wouldBend }
                return .arc(through: motion.apply(through), to: motion.apply(to))
            case .helix(let centre, let axis, let turns, let rise, let leftHanded):
                guard motion.circleFactor(axis: axis) != nil else { throw ModelerError.wouldBend }
                let a = axis.normalized
                let base = motion.apply(centre)
                let risen = (motion.apply(centre + a) - base).length * rise
                return .helix(centre: base, axis: motion.facing(axis), turns: turns, rise: risen,
                              leftHanded: leftHanded)
            }
        }
        return out
    }
}

extension ModelerBlendFacing {
    func moved(_ motion: ModelerMotion) -> ModelerBlendFacing {
        ModelerBlendFacing(across: motion.along(across), up: motion.along(up))
    }
}

extension ModelerSweep {
    /// The sweep carried by `motion`: its path moved and its profile turned
    /// in its own plane so it meets the moved path as it met the old one (a
    /// sweep's frame is worked out from world up, which a tip does not
    /// carry). Refuses a stretch, which would make its shape oval.
    func moved(_ motion: ModelerMotion) throws -> ModelerSweep {
        guard !motion.isNothing else { return self }
        guard let k = motion.evenFactor else { throw ModelerError.wouldBend }
        var out = self
        out.path = try path.moved(motion)
        var square = ModelerProfileMap.scale(k)
        if case .rotate = motion,
           let was = Self.startFrame(of: path, hold: hold),
           let now = Self.startFrame(of: out.path, hold: hold) {
            // Where the old across and up went, read on the new frame.
            let across = motion.along(was.across), up = motion.along(was.up)
            square = ModelerProfileMap(a: across.dot(now.across), b: up.dot(now.across),
                                       c: across.dot(now.up), d: up.dot(now.up))
        }
        let even = ModelerProfileMap.scale(k)
        out.profile = (blend?.startFacing == nil ? square : even)(profile)
        if var b = blend {
            b.startFacing = b.startFacing?.moved(motion)
            b.sections = b.sections.map { section in
                var s = section
                s.profile = (section.facing == nil ? square : even)(section.profile)
                s.facing = section.facing?.moved(motion)
                return s
            }
            out.blend = b
        }
        return out
    }
}

extension ModelerCage {
    func moved(_ motion: ModelerMotion) -> ModelerCage {
        var out = self
        out.points = points.map { motion.apply($0) }
        return out
    }
}

extension ModelerBody {
    /// Every sweep, path and smooth object carried by `motion`, worked out
    /// before anything changes so a refusal leaves the body as it was.
    func curvesMoved(_ motion: ModelerMotion) throws
        -> (sweeps: [Int: ModelerSweep]?, paths: [Int: ModelerSweepPath]?, cages: [Int: ModelerCage]?) {
        (try sweeps?.mapValues { try $0.moved(motion) },
         try paths?.mapValues { try $0.moved(motion) },
         cages?.mapValues { $0.moved(motion) })
    }
}
