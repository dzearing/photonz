import Foundation

// MARK: - Strokes laid off the main thread
//
// A dab on a big sculpt costs a millisecond or more and the pointer sends
// moves faster than a frame, so the brush works on a queue of its own: the
// view hands it rays, it finds the surface, lays the dabs and hands back what
// to draw. Moves that arrive while it is busy are taken together, so it never
// falls behind the hand and the view never waits for it.
//
// Every open sculpt has a number (`generation`). An undo opens it again under
// the next, and whatever the old one still sends is let go.

public final class SculptWorker: @unchecked Sendable {

    public struct Progress: Sendable {
        public var generation: Int
        public var change: SculptChange
        /// Where the brush is on the surface now; nil off it.
        public var at: SculptHit?
        /// How long the dabs took, milliseconds.
        public var milliseconds: Double
        /// When the newest move it shows was handed over (uptime,
        /// nanoseconds): how far the mark is behind the hand.
        public var sent: UInt64 = 0
    }

    public enum Event: Sendable {
        case progress(Progress)
        /// The stroke is done and left `mesh`. `mostlyGone`: so much of what
        /// is held is gone that it is worth opening afresh.
        case landed(SculptMesh, generation: Int, mostlyGone: Bool)
        /// The stroke left no mark.
        case nothing(generation: Int)
        /// The stroke cannot be kept, in a few words.
        case refused(String, generation: Int)
    }

    private struct Sample {
        var ray: ModelerRay
        var pressure: Double
        /// The stroke it was made in.
        var stroke: Int
        var sent = DispatchTime.now().uptimeNanoseconds
    }

    private let queue = DispatchQueue(label: "photonz.sculpt", qos: .userInteractive)
    private let report: @Sendable (Event) -> Void
    private let lock = NSLock()
    /// Moves not laid yet, the stroke they are made in, and the last stroke
    /// the queue was told has some. Strokes made faster than they are laid
    /// wait here together, so each move says whose it is.
    private var waiting: [Sample] = []
    private var stroke = 0
    private var told: Int?

    // Only on the queue.
    private var live: SculptLive?
    private var generation = 0
    private var laying = 0
    private var steady = SculptSteady(length: 0)
    private var drags = false
    private var carries = false
    /// Where a brush that drags has what it took hold of.
    private var carry: SculptCarry?
    /// How far the clay it took hold of is from under the pointer.
    private var aside = Vec3.zero
    /// It took hold of the middle of a sculpt worked on both sides, and keeps
    /// to it: two copies side by side would leave a cleft between them.
    /// Or it took hold of a sculpt from the side, right through: it is carried
    /// up, down, forward and back, and never across.
    private var onMiddle: SculptMiddle?
    private var forward = Vec3(0, 0, -1)
    private var radius = 0.0
    private var lastHit: SculptHit?
    private var isOff = false
    /// When the newest move laid was sent.
    private var newest: UInt64 = 0

    /// `report` is called on the worker's own queue.
    public init(report: @escaping @Sendable (Event) -> Void) { self.report = report }

    /// Opens `mesh` to be brushed, in place of what was open.
    public func open(_ mesh: SculptMesh, detail: Double, generation: Int) {
        drop()
        queue.async { [self] in
            live = SculptLive(mesh, detail: detail)
            self.generation = generation
        }
    }

    public func close() {
        drop()
        queue.async { [self] in live = nil }
    }

    /// Puts the brush down where `ray` meets the sculpt. `line` is how long
    /// a line it is towed on; `forward` which way the eye looks; `way` where
    /// one that drags carries the clay;
    /// `outline` how near its outline takes hold of that, metres; `beside` how
    /// far off the clay a stroke may start and still be on it.
    public func begin(_ stroke: SculptStroke, along ray: ModelerRay, forward: Vec3, way: SculptCarry.Way = .across, outline: Double = 0, beside reach: Double = 0, line: Double, pressure: Double) {
        let number = lock.withLock {
            self.stroke += 1
            return self.stroke
        }
        queue.async { [self] in
            laying = number
            guard let live else { return }
            var stroke = stroke, ray = ray
            aside = .zero
            var hit: SculptHit
            if let on = live.hit(ray) { hit = on } else if let edge = SculptOutline.beside(ray, reach: max(outline, reach), cast: { live.hit($0) }) {
                (hit, aside) = edge
                ray = ModelerRay(origin: ray.origin + aside, direction: ray.direction)
                // A brush that marks what is under it follows the pointer in;
                // only one that takes hold keeps its distance.
                if outline == 0 { aside = .zero }
            } else {
                report(.nothing(generation: generation))
                return
            }
            let beside = aside
            if let edge = SculptOutline.near(hit, along: ray, reach: outline, cast: { live.hit($0) }) { (hit, aside) = (edge.hit, beside + edge.by) }
            onMiddle = nil
            let middle = SculptMiddle.all(stroke.symmetry, middle: stroke.middle).first
            if let middle, abs(ray.direction.dot(middle.normal)) > SculptOutline.side {
                let off = middle.distance(hit.point)
                if stroke.brush == .grab, way == .across {
                    if SculptOutline.takesMiddle(ray, middle, radius: stroke.radius, cast: { live.hit($0) }) {
                        stroke.isThrough = true
                        onMiddle = SculptMiddle(normal: middle.normal, offset: middle.offset + off)
                    }
                } else if aside != .zero, abs(off) < stroke.radius * 0.35 {
                    (hit.point, onMiddle) = (middle.onto(hit.point), middle)
                }
            } else if outline > 0, let middle {
                let off = middle.distance(hit.point), to = aside - middle.normal * off
                if abs(off) < stroke.radius * 0.35, let on = live.hit(ModelerRay(origin: ray.origin + to, direction: ray.direction)),
                   abs(middle.distance(on.point)) < stroke.radius * 0.1 { (hit, aside, onMiddle) = (on, to, middle) }
            }
            drags = stroke.brush.drags
            carries = stroke.brush.carries
            carry = SculptCarry(way, at: hit, forward: forward, room: way == .into ? live.room(from: hit.point, along: hit.normal * -1) : nil)
            self.forward = forward
            radius = stroke.radius
            steady = SculptSteady(length: line)
            _ = steady.follow(hit.point)
            (lastHit, isOff) = (hit, false)
            do { try live.begin(stroke, at: hit.point, pressure: pressure) } catch {
                report(.refused("\(error)", generation: generation))
            }
        }
    }

    public func move(_ ray: ModelerRay, pressure: Double) {
        let tell = lock.withLock {
            waiting.append(Sample(ray: ray, pressure: pressure, stroke: stroke))
            defer { told = stroke }
            return told != stroke
        }
        if tell { queue.async { [self] in lay() } }
    }

    /// Lifts the brush; what it left comes back as `landed`.
    public func end() {
        queue.async { [self] in
            lay()
            guard let live, live.isStroking else { return }
            do {
                let marked = try live.end()
                let change = live.takeChanges()
                report(.progress(Progress(generation: generation, change: change, at: lastHit, milliseconds: 0)))
                let left = live.mesh
                // Its box is asked for as it lands: worked out here, not there.
                if marked { _ = left.bounds }
                report(marked ? .landed(left, generation: generation, mostlyGone: live.isMostlyGone) : .nothing(generation: generation))
            } catch {
                report(.refused("\(error)", generation: generation))
            }
        }
    }

    /// Waits for everything asked so far (a test's).
    public func wait() { queue.sync {} }

    private func drop() {
        lock.withLock { waiting = [] }
    }

    private func lay() {
        let samples = lock.withLock {
            if told == laying { told = nil }
            let mine = waiting.prefix { $0.stroke <= laying }
            waiting.removeFirst(mine.count)
            return Array(mine)
        }
        guard let live, live.isStroking, !samples.isEmpty else { return }
        var start = DispatchTime.now().uptimeNanoseconds
        // A long way to go on a fine sculpt takes many times a frame: what is
        // done so far is shown each frame's worth, so the surface follows the
        // hand instead of standing still and then jumping.
        func go(to: Vec3, pressure: Double) {
            while true {
                live.move(to: to, pressure: pressure, until: start + Self.slice) { change in
                    self.show(change, since: start)
                    start = DispatchTime.now().uptimeNanoseconds
                }
                guard live.isBehind else { return }
                show(live, since: start)
                start = DispatchTime.now().uptimeNanoseconds
            }
        }
        // What a grab holds goes where the pointer is now, by whatever way: only
        // the newest place counts. A pull draws its way, so each does.
        for sample in carries ? samples.suffix(1) : samples[...] {
            newest = sample.sent
            // Moves that waited are shown as they are caught up with.
            if DispatchTime.now().uptimeNanoseconds >= start + Self.slice {
                show(live, since: start)
                start = DispatchTime.now().uptimeNanoseconds
            }
            if drags {
                guard let carry, let on = carry.to(ModelerRay(origin: sample.ray.origin + aside, direction: sample.ray.direction)) else { continue }
                let at = onMiddle?.onto(on) ?? on
                let to = steady.follow(at)
                go(to: to, pressure: sample.pressure)
                let ring = carry.ring(at: to)
                lastHit = SculptHit(point: ring.point, normal: ring.normal, distance: (ring.point - sample.ray.origin).length)
            } else {
                guard let hit = live.hit(sample.ray) else {
                    // Off the edge: nothing is laid until it is back on.
                    isOff = true
                    continue
                }
                let far = lastHit.map { hit.point - $0.point } ?? .zero
                let across = (far - forward * far.dot(forward)).length
                lastHit = hit
                // Back on after leaving, or onto something standing in front:
                // the brush is set down there, not drawn through the air.
                if isOff || far.length > max(radius, 4 * across) {
                    isOff = false
                    steady = SculptSteady(length: steady.length)
                    live.jump(to: steady.follow(hit.point))
                    continue
                }
                go(to: steady.follow(hit.point), pressure: sample.pressure)
            }
        }
        show(live, since: start)
    }

    /// How long the brush works before what it did is shown.
    private static let slice: UInt64 = 10_000_000

    private func show(_ live: SculptLive, since start: UInt64) {
        show(live.takeChanges(), since: start)
    }

    private func show(_ change: SculptChange, since start: UInt64) {
        report(.progress(Progress(generation: generation, change: change, at: lastHit,
                                  milliseconds: Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6, sent: newest)))
    }
}
