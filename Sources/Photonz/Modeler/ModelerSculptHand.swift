import AppKit
import PhotonzCore

// MARK: - Clay added and stretched by hand
//
// `modeler.html`, "Clay you can push and pull". Push and Pull are brushes and
// go the way every stroke does; Add Clay and Stretch change the whole sculpt
// at once: what the hand is doing is drawn as it goes (`standIns`), and what
// it comes to is worked out off the main thread and lands as one undo step.

extension ModelerSculpting {

    struct Hand {
        /// The ball being put down, where the pointer went down, and whether
        /// it is on the clay.
        var lump: (ball: SculptLump, from: CGPoint)?
        /// Where that was pressed on the clay, the ray it was pressed with,
        /// and what it comes to so far.
        var put: (at: Vec3, ray: ModelerRay, place: SculptLump.Place?)?
        /// A lump that stands by itself, being moved.
        var slide: (id: Int, plane: ModelerPlane, from: Vec3, mesh: SculptMesh, by: Vec3)?
        var stretch: Stretching?
        /// The box round the sculpt, kept until the sculpt changes.
        var box: (id: Int, mesh: SculptMesh, middle: SculptMiddle?, box: SculptStretch?)?
        /// The handle under the pointer.
        var lit: SculptStretch.Handle?
        /// A press off the clay that may yet be a click.
        var off: (ray: ModelerRay, camera: ModelerCamera, at: CGPoint, height: Double)?
        /// The last lump blended in, and what it was put on: its softness can
        /// still be changed.
        var last: (id: Int, before: SculptMesh, after: SculptMesh?, ball: SculptLump, across: SculptMiddle?)?
    }

    struct Stretching {
        let id: Int
        let mesh: SculptMesh
        let box: SculptStretch
        /// The handle taken hold of; nil by the clay itself.
        let handle: SculptStretch.Handle?
        /// Where the clay itself was taken hold of.
        let hit: Vec3?
        let from: CGPoint
        let ray: ModelerRay
        let camera: ModelerCamera
        let size: CGSize
        /// The press has gone far enough to be a drag.
        var isPulled = false
        var about = Vec3.zero
        var factors = Vec3(1, 1, 1)
        var isMoved: Bool { abs(factors.x - 1) + abs(factors.y - 1) + abs(factors.z - 1) > 1e-3 }
    }

    /// How far the pointer goes before a press is a drag, points.
    private static let slop = 4.0
    private static let lumpIDs = [-2, -3]

    /// What the hand was doing is let go of, nothing changed.
    func clearHand() {
        (hand.lump, hand.put, hand.slide, hand.stretch) = (nil, nil, nil, nil)
        if lumpWidth != nil { lumpWidth = nil }
        guard !standIns.isEmpty else { return }
        standIns = [:]
        controller.stage?.redraw()
    }

    /// A step worked out here is in the document.
    func landedByHand(_ step: ModelerSculptStep) {
        clearHand()
        teach(.clayWorked(desk.tool))
        switch step {
        case .joined(let mesh, let id, let taken):
            sculptID = id
            hand.last?.after = mesh
            if taken != nil { controller.say("Joined") } else { _ = sayWhatWasMeant() }
        case .slid: controller.say("Not touching the clay yet")
        case .lump: if (body.sculpts?.count ?? 0) > 1 { controller.say("Drag it to the clay to join") }
        default: break
        }
        controller.stage?.drawSculpting()
    }

    private var body: ModelerBody { controller.session.body }

    /// The sculpt under `ray` is the one worked on from here; false when
    /// there is something under it that is no sculpt.
    private func takeUp(_ ray: ModelerRay) -> Bool {
        if let under = first(ray) {
            if under.id != sculptID {
                finish()
                sculptID = under.id
                openForBrushing()
            }
            return true
        }
        if let part = controller.sculptPartUnder(ray) {
            controller.enter(part)
            return true
        }
        guard controller.anythingUnder(ray) else { return true }
        controller.say("Not a sculpt yet. Make Sculpt first")
        return false
    }

    // MARK: Add Clay

    /// Where a lump put down off the clay would stand: as deep as the middle
    /// of the clay, or of the view.
    func lumpPlace(_ ray: ModelerRay, _ camera: ModelerCamera) -> SculptHit? {
        guard desk.tool == .addClay, first(ray) == nil, !controller.anythingUnder(ray) else { return nil }
        let at = sculpt?.mesh.bounds.map { ($0.0 + $0.1) * 0.5 } ?? camera.target
        guard let t = ray.hit(ModelerPlane(origin: at, normal: camera.forward)) else { return nil }
        return SculptHit(point: ray.point(at: t), normal: camera.forward * -1, distance: t)
    }

    /// The button went down with Add Clay: on the clay a ball is begun, a lump
    /// that stands by itself is taken hold of, and off them the view turns
    /// unless it is let go of where it was.
    func pressLump(_ ray: ModelerRay, _ camera: ModelerCamera, _ p: CGPoint, _ size: CGSize) -> Bool {
        finish()
        hand.off = nil
        if let under = first(ray), let s = body.sculpts?[under.id], s.isLoose == true, (body.sculpts?.count ?? 0) > 1 {
            hand.slide = (under.id, ModelerPlane(origin: under.hit.point, normal: camera.forward), under.hit.point, s.mesh, .zero)
            drag = .slide
            ring = nil
            controller.stage?.drawSculpting()
            return true
        }
        guard takeUp(ray) else { return true }
        var ray = ray
        let edge = hit(ray) == nil ? besideOutline(ray, camera, Double(size.height)) : nil
        if let edge { ray = ModelerRay(origin: ray.origin + edge.by, direction: ray.direction) }
        guard let hit = edge?.hit ?? hit(ray), let s = sculpt else {
            hand.off = (ray, camera, p, Double(size.height))
            return false
        }
        guard s.mesh.hidden == nil else {
            controller.say("Show All Regions first")
            return true
        }
        guard !s.mesh.isCovered(at: hit.point) else {
            controller.say("Masked here")
            return true
        }
        let scale = camera.metresPerPoint(at: hit.point, height: Double(size.height))
        let radius = desk.settings.size / 2 * scale
        let at = (atOutline(hit, ray, radius) ?? hit).point
        hand.lump = (SculptLump(at: at, size: desk.settings.size, metresPerPoint: scale), p)
        hand.put = (at, ray, nil)
        placeLump()
        drag = .lump
        ring = nil
        showLump()
        return true
    }

    func dragLump(to p: CGPoint) {
        guard let from = hand.lump?.from else { return }
        hand.lump?.ball.drag(to: hypot(p.x - from.x, p.y - from.y))
        lumpWidth = hand.lump?.ball.width
        placeLump()
        showLump()
    }

    /// A nose, a jaw or a neck put on from the side is one lump, not one a
    /// side, and it says which: from there the two look the same.
    private func placeLump() {
        guard let put = hand.put, let ball = hand.lump?.ball else { return }
        let place = ball.place(put.ray, across: middle) { self.hit($0) }
        hand.lump?.ball.at = place == .middle ? middle?.onto(put.at) ?? put.at : put.at
        guard place != put.place else { return }
        hand.put?.place = place
        if let words = place.words { controller.say(words) }
    }

    /// The ball as it would go in, in the clay's own colour and light.
    private func showLump() {
        guard let ball = hand.lump?.ball, let unit = Self.unitBall else { return }
        let middle = middle, centres = ball.centres(across: middle), r = Float(ball.radius)
        let isNew = standIns.count != centres.count
        standIns = [:]
        for (id, c) in zip(Self.lumpIDs, centres) {
            var m = unit
            let at = SIMD3(Float(c.x), Float(c.y), Float(c.z))
            m.positions = unit.positions.map { at + $0 * r }
            standIns[id] = m
        }
        guard let stage = controller.stage else { return }
        if isNew { stage.redraw() } else { for (id, m) in standIns { stage.showSculpt(id, m) } }
        stage.drawSculpting()
    }

    private static let unitBall = try? SculptSkeleton(balls: [SculptBall(center: .zero, radius: 1)], mirror: false).skin(detail: 0.08)

    /// Blended in where it is; shown as it was put until that is done.
    func landLump() {
        drag = nil
        guard let ball = hand.lump?.ball, let id = sculptID, let s = sculpt else { return clearHand() }
        hand.last = (id, s.mesh, nil, ball, middle)
        blendLast(detail: s.detail)
    }

    private func blendLast(detail: Double) {
        guard let last = hand.last else { return }
        let soft = desk.settings(for: .addClay).strength
        land(SliceWork {
            guard let mesh = try last.ball.joined(to: last.before, softness: soft, detail: detail, across: last.across) else {
                throw SculptError("the two could not be joined there")
            }
            return .joined(mesh, on: last.id, taking: nil)
        })
    }

    /// Softness changed with the last lump just put on: that join is made
    /// again as soft as is asked now.
    func softenLastLump() {
        guard isActive, let last = hand.last, let s = sculpt, sculptID == last.id, let after = last.after, s.mesh == after else { return }
        landSlice(waiting: true)
        blendLast(detail: s.detail)
    }

    /// The button came up at `p` after a press off the clay: a click there
    /// puts a lump down by itself.
    func clickedOff(at p: CGPoint) {
        defer { hand.off = nil }
        guard let off = hand.off, hypot(p.x - off.at.x, p.y - off.at.y) <= Self.slop, desk.tool == .addClay,
              let place = lumpPlace(off.ray, off.camera) else { return }
        let ball = SculptLump(at: place.point, size: desk.settings.size, metresPerPoint: off.camera.metresPerPoint(at: place.point, height: off.height))
        let detail = sculpt?.detail ?? ball.radius * 0.03
        let had = sculptID
        guard let mesh = try? ball.mesh(detail: detail) else { return }
        controller.apply([.sculpt(.lump(mesh, detail: detail))])
        if had != nil { sculptID = had }
        landedByHand(.lump(mesh, detail: detail))
    }

    /// A lump that stands by itself goes with the pointer: over other clay it
    /// sits on it, where it would join, since a drag says nothing of how deep.
    func slideLump(_ ray: ModelerRay) {
        guard var s = hand.slide else { return }
        let on = (body.sculpts ?? [:]).keys.filter { $0 != s.id }.compactMap { id in controller.stage?.hit(ray, sculpt: id) }
            .min { $0.distance < $1.distance }
        if let on, let (lo, hi) = s.mesh.bounds {
            s.by = on.point - (lo + hi) * 0.5
        } else {
            guard let t = ray.hit(s.plane) else { return }
            s.by = ray.point(at: t) - s.from
        }
        hand.slide = s
        let by = SIMD3(Float(s.by.x), Float(s.by.y), Float(s.by.z))
        var m = s.mesh
        m.positions = s.mesh.positions.map { $0 + by }
        standIns[s.id] = m
        controller.stage?.showSculpt(s.id, m)
        controller.stage?.drawSculpting()
    }

    /// Let go of: one with what it touches, else it stays where it is.
    func landSlide() {
        drag = nil
        guard let s = hand.slide, let moved = standIns[s.id], s.by.length > 1e-6 else {
            clearHand()
            controller.say("Drag it to the clay to join")
            return
        }
        // The clay in hand first, then whatever else stands there.
        let others = (body.sculpts ?? [:]).filter { $0.key != s.id && $0.value.mesh.hidden == nil }.sorted { a, b in
            (a.key == sculptID ? 0 : 1, a.key) < (b.key == sculptID ? 0 : 1, b.key)
        }.map { (id: $0.key, sculpt: $0.value) }
        let soft = desk.settings(for: .addClay).strength
        land(SliceWork {
            for one in others {
                let across = one.sculpt.isSymmetric ? one.sculpt.ownMiddle : nil
                if let mesh = try one.sculpt.mesh.taking(moved, softness: soft, detail: one.sculpt.detail, across: across) {
                    return .joined(mesh, on: one.id, taking: s.id)
                }
            }
            return .slid(s.id, by: s.by)
        })
    }

    // MARK: Stretch

    /// The box round what can be stretched; nil with nothing, or all of it
    /// masked.
    private var stretchBox: SculptStretch? {
        guard isActive, desk.tool == .stretch, let id = sculptID, let s = sculpt else { return nil }
        let across = middle
        if let kept = hand.box, kept.id == id, kept.middle == across, kept.mesh == s.mesh { return kept.box }
        let box = SculptStretch(s.mesh, middle: across)
        hand.box = (id, s.mesh, across, box)
        return box
    }

    /// The handles a camera sees: one behind the clay is reached from the
    /// other side.
    private func handles(_ box: SculptStretch, _ camera: ModelerCamera) -> [SculptStretch.Handle] {
        let near = (box.high - box.low).length * 0.03
        return box.shown(camera) { place in
            let to = place - camera.eye, far = to.length
            guard !camera.parallel, let hit = self.hit(ModelerRay(origin: camera.eye, direction: to)) else { return false }
            return hit.distance < far - near
        }
    }

    func hoverStretch(_ p: CGPoint, _ camera: ModelerCamera, _ size: CGSize) {
        let was = hand.lit
        hand.lit = stretchBox.flatMap { $0.handle(at: p, camera: camera, in: size, of: handles($0, camera)) }
        if ring != nil {
            ring = nil
            controller.stage?.drawSculpting()
        }
        if hand.lit != was { controller.stage?.drawOver() }
    }

    func unlightStretch() {
        guard hand.lit != nil else { return }
        hand.lit = nil
        controller.stage?.drawOver()
    }

    /// The box and its handles over viewport `pane`.
    func stretchMarks(pane: Int) -> [ModelerMark] {
        if let s = hand.stretch { return s.box.marks(s.handle.map { [$0] } ?? [], after: s.factors, about: s.about, lit: s.handle) }
        guard let box = stretchBox else { return [] }
        return box.marks(handles(box, controller.camera(of: pane)), lit: hand.lit)
    }

    /// Where those handles are.
    func stretchHandles(pane: Int) -> [Vec3] {
        if let s = hand.stretch { return s.handle.map { [s.box.place($0, after: s.factors, about: s.about)] } ?? [] }
        guard let box = stretchBox else { return [] }
        return handles(box, controller.camera(of: pane)).map { box.place($0) }
    }

    func pressStretch(_ ray: ModelerRay, _ camera: ModelerCamera, _ p: CGPoint, _ size: CGSize) -> Bool {
        finish()
        let onHandle = stretchBox.flatMap { $0.handle(at: p, camera: camera, in: size, of: handles($0, camera)) }
        if onHandle == nil {
            guard takeUp(ray) else { return true }
        }
        let hit = onHandle == nil ? hit(ray) : nil
        guard onHandle != nil || hit != nil, let id = sculptID, let s = sculpt else { return false }
        guard s.mesh.hidden == nil else {
            controller.say("Show All Regions first")
            return true
        }
        guard let box = stretchBox else {
            controller.say("All of it is masked")
            return true
        }
        hand.stretch = Stretching(id: id, mesh: s.mesh, box: box, handle: onHandle, hit: hit?.point, from: p, ray: ray, camera: camera, size: size)
        drag = .stretch
        controller.stage?.drawOver()
        return true
    }

    func dragStretch(_ ray: ModelerRay, _ p: CGPoint, both: Bool) {
        guard var s = hand.stretch else { return }
        if let handle = s.handle {
            (s.about, s.factors) = s.box.scale(handle, from: s.ray, to: ray, both: both)
        } else if let hit = s.hit {
            s.isPulled = s.isPulled || hypot(p.x - s.from.x, p.y - s.from.y) > Self.slop
            guard s.isPulled else { return }
            (s.about, s.factors) = s.box.scale(holding: hit, to: ray, camera: s.camera, both: both)
        }
        hand.stretch = s
        let m = s.box.stretched(s.mesh, about: s.about, factors: s.factors)
        standIns[s.id] = m
        controller.stage?.showSculpt(s.id, m)
        controller.stage?.drawOver()
    }

    func landStretch() {
        drag = nil
        guard let s = hand.stretch, s.isMoved, let detail = sculpt?.detail else {
            let isClick = hand.stretch?.hit != nil
            clearHand()
            controller.stage?.drawOver()
            if isClick { controller.say("Drag the clay, or a handle") }
            return
        }
        let isPart = s.mesh.isMasked
        land(SliceWork {
            let mesh = try s.box.landed(s.mesh, about: s.about, factors: s.factors, detail: detail)
            return isPart ? .brushed(mesh, on: s.id) : .stretched(mesh, on: s.id, by: .scale(centre: s.about, factors: s.factors))
        })
    }
}
