import Foundation

// MARK: - Regions
//
// A sculpt's surface can be parted into regions, painted with a brush of
// their own: a head, a glove, a horn. One is shown alone or hidden while
// something behind it is worked on, or masked in one go. They are kept a
// number a point beside the points (`SculptMesh.region`, 0 where nothing was
// painted), as the mask is, and change nothing about the shape.
//
// What is hidden is hidden only where it is being sculpted: no brush touches
// it, a ray goes through it, and the picture and every export show it whole.

/// What can be done to a region, or to all of them.
public enum SculptRegionChange: Hashable, Sendable {
    /// The masked area made a region.
    case fromMask
    /// Every other one hidden.
    case only(Int)
    case hide(Int)
    /// One of the hidden ones seen again.
    case show(Int)
    /// Nothing hidden any more.
    case showAll
    /// It covered by the mask, with what is covered already.
    case mask(Int)
    /// No regions, nothing hidden.
    case clear
}

/// The same, as the menu, the panel and an agent name them.
public enum SculptRegionWord: String, CaseIterable, Codable, Hashable, Sendable {
    case only, hide, showAll, mask, fromMask, clear

    public var title: String {
        switch self {
        case .only: "Show Only Region"
        case .hide: "Hide Region"
        case .showAll: "Show All Regions"
        case .mask: "Mask Region"
        case .fromMask: "Region from Mask"
        case .clear: "Clear Regions"
        }
    }

    /// Whether it is done to one region.
    public var needsRegion: Bool { self == .only || self == .hide || self == .mask }

    /// The change it makes to region `r`; nil when it needs one and has none.
    public func change(_ r: Int?) -> SculptRegionChange? {
        switch self {
        case .only: r.map { .only($0) }
        case .hide: r.map { .hide($0) }
        case .mask: r.map { .mask($0) }
        case .showAll: .showAll
        case .fromMask: .fromMask
        case .clear: .clear
        }
    }
}

/// The colour a region is shown in while regions are being painted, a share
/// of the clay's own; 0, in no region, keeps it.
public enum SculptRegionTint {
    public static func rgb(_ r: Int) -> SIMD3<Float> {
        guard r > 0 else { return SIMD3(repeating: 1) }
        // Each a golden angle round the colours from the last, so no two
        // beside each other in number look alike.
        let h = (Float(r - 1) * 0.618_034 + 0.02).truncatingRemainder(dividingBy: 1) * 6
        func part(_ k: Float) -> Float {
            let d = abs((h + k).truncatingRemainder(dividingBy: 6) - 3)
            return 0.4 + 0.6 * min(max(d - 1, 0), 1)
        }
        return SIMD3(part(0), part(4), part(2))
    }
}

extension SculptMesh {

    /// The regions painted, by number.
    public var regions: [Int] {
        guard let region else { return [] }
        var has = [Bool](repeating: false, count: 256)
        for r in region { has[Int(r)] = true }
        return (1..<256).filter { has[$0] }
    }

    /// The number the next one painted takes; nil when there is none left.
    public var nextRegion: Int? {
        let used = Set(regions)
        return (1..<256).first { !used.contains($0) }
    }

    /// The region at `at`, a place on the surface; 0 for none.
    public func region(at: Vec3) -> Int {
        guard let region else { return 0 }
        let q = SIMD3(Float(at.x), Float(at.y), Float(at.z))
        var best = Float.infinity, which = 0
        for i in positions.indices {
            let d = positions[i] - q, far = sculptDot(d, d)
            if far < best { (best, which) = (far, i) }
        }
        return Int(region[which])
    }

    /// Whether region `r` (0 for what is in none) is hidden.
    public func isHidden(_ r: Int) -> Bool { hidden?.contains(UInt8(clamping: r)) ?? false }

    /// How much of the surface region `r` has, 0 to 1.
    public func share(of r: Int) -> Double {
        guard region?.isEmpty == false else { return r == 0 ? 1 : 0 }
        return regionShares.first { $0.id == r }?.share ?? 0
    }

    /// What is in no region, then each region: how much of the surface it has
    /// and whether it is hidden. Counted by area, a third of each triangle to
    /// each of its corners: a region painted fine has more points than its
    /// size. Empty with none painted.
    public var regionShares: [(id: Int, share: Double, hidden: Bool)] {
        guard let region, !region.isEmpty else { return [] }
        var areas = [Double](repeating: 0, count: 256), has = [Bool](repeating: false, count: 256), all = 0.0
        for r in region { has[Int(r)] = true }
        for t in triangles {
            let a = positions[Int(t.x)]
            let area = Double(sculptLength(sculptCross(positions[Int(t.y)] - a, positions[Int(t.z)] - a)))
            all += area
            areas[Int(region[Int(t.x)])] += area / 3
            areas[Int(region[Int(t.y)])] += area / 3
            areas[Int(region[Int(t.z)])] += area / 3
        }
        return areas.indices.filter { has[$0] }.map { ($0, all > 0 ? areas[$0] / all : 0, isHidden($0)) }
    }

    /// Each triangle, and whether it is out of sight: every corner of it in
    /// a hidden region. Empty when nothing is hidden.
    public var outOfSight: [Bool] { hiddenTriangles }
    var hiddenTriangles: [Bool] {
        guard let hides = SculptHiding(self) else { return [] }
        return triangles.map(hides.isOut)
    }

    /// The mesh with its regions changed as a whole.
    public func parted(_ change: SculptRegionChange) throws -> SculptMesh {
        var out = self
        func known(_ r: Int) throws -> UInt8 {
            guard r == 0 || regions.contains(r) else {
                throw SculptError(region == nil ? "nothing is painted as a region yet; stroke region first" : "there is no region \(r); there are \(regions.map(String.init).joined(separator: ", "))")
            }
            return UInt8(r)
        }
        switch change {
        case .fromMask:
            guard let mask, mask.contains(where: { $0 >= 128 }) else { throw SculptError("nothing is masked; paint a mask over what is to be a region first") }
            guard let next = nextRegion else { throw SculptError("a sculpt takes 255 regions") }
            var all = region ?? [UInt8](repeating: 0, count: positions.count)
            for i in all.indices where mask[i] >= 128 { all[i] = UInt8(next) }
            out.region = all
        case .only(let r):
            let keep = try known(r)
            out.hidden = ([0] + regions.map { UInt8($0) }).filter { $0 != keep }
        case .hide(let r):
            let gone = try known(r), now = Set(hidden ?? []).union([gone])
            guard !Set([0] + regions.map { UInt8($0) }).filter({ share(of: Int($0)) > 0 }).isSubset(of: now) else {
                throw SculptError("that would hide the whole sculpt")
            }
            out.hidden = now.sorted()
        case .show(let r):
            let back = try known(r)
            out.hidden = hidden?.filter { $0 != back }
        case .showAll: out.hidden = nil
        case .mask(let r):
            let one = try known(r)
            guard let region else { throw SculptError("nothing is painted as a region yet; stroke region first") }
            var all = mask ?? [UInt8](repeating: 0, count: positions.count)
            for i in all.indices where region[i] == one { all[i] = 255 }
            out.mask = all
        case .clear: (out.region, out.hidden) = (nil, nil)
        }
        if out.hidden?.isEmpty == true { out.hidden = nil }
        return out
    }
}

/// Which of a mesh's points and triangles are out of sight; nil when all are
/// seen.
struct SculptHiding {
    private let region: [UInt8]
    private let hides: [Bool]

    init?(_ m: SculptMesh) {
        guard let region = m.region, let hidden = m.hidden, !hidden.isEmpty else { return nil }
        self.region = region
        var hides = [Bool](repeating: false, count: 256)
        for r in hidden { hides[Int(r)] = true }
        self.hides = hides
    }

    /// Every corner in a hidden region: the row of triangles across a
    /// region's edge stays with what is seen.
    func isOut(_ t: SIMD3<UInt32>) -> Bool {
        hides[Int(region[Int(t.x)])] && hides[Int(region[Int(t.y)])] && hides[Int(region[Int(t.z)])]
    }
}

extension SculptBrushRun {
    /// One dab of the region brush: what is under it goes into the stroke's
    /// region, its edge as fine as the mask's.
    mutating func part(_ edit: inout SculptEditMesh) {
        edit.minds = false
        defer { edit.minds = true }
        refineRim(&edit)
        let to = stroke.invert ? 0 : UInt8(clamping: stroke.shape.region ?? 0)
        for (p, _, w) in regions(edit) where w >= 0.5 { edit.setRegion(p, to) }
    }
}
