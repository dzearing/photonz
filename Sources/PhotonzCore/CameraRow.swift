import CoreGraphics
import Foundation

// MARK: - The camera's keys on a thin row at the top of the timeline
//
// `docs/design/mocks/pages/video-depth.html`, "Camera A · a setting of the
// frame": "Keyed camera moves show on a thin row at the top of the timeline."
// The camera is a setting of the frame, not a layer, so it has no track of its
// own; once any of its values is keyed, the row appears and holds its keys.
//
// A diamond is one MOMENT, the way a clip's bar draws its keys
// (`ClipKeys.swift`): a push in that also drifts keys Camera depth and Camera
// X at the same two moments, and that reads as two diamonds, not four.
// Dragging or deleting a diamond carries every camera key at that moment.

/// One diamond on the Camera row.
public struct CameraKeyMoment: Hashable, Sendable {
    /// Where it sits, on the document's own clock.
    public let ms: Int
    /// The camera values keyed here, in the panel's order.
    public let properties: [MotionProperty]
    /// What they hold here, in the panel's words ("Camera depth 400 pt").
    public let reading: String
    /// How they move through here, where every key at the moment agrees;
    /// nil where they differ.
    public let ease: KeyEase?
}

extension PhotonzDocument {

    /// Every motion the frame itself carries: the camera's and the scene
    /// light's. Both are settings of the frame, so their keys share the
    /// Camera row (`SceneLight.motions`).
    public var frameMotions: [LayerMotion] {
        (camera?.motions ?? []) + (light?.motions ?? [])
    }

    /// The keys on the Camera row: the camera's values and the light's.
    private var rowMotions: [LayerMotion] {
        (camera?.motions ?? []).filter(\.property.isCamera) + (light?.motions ?? []).filter(\.property.isLight)
    }

    /// Every motion on the Camera row passed through `change`, each written
    /// back where it lives (camera or light). A motion `change` drops is
    /// handed to `dropped` first, so its value can be kept.
    private mutating func rewriteRowMotions(_ change: (LayerMotion) -> LayerMotion?,
                                            dropped: (LayerMotion) -> Void = { _ in }) {
        if var moved = camera, let motions = moved.motions {
            let kept = motions.compactMap { motion -> LayerMotion? in
                guard motion.property.isCamera else { return motion }
                guard let next = change(motion) else { dropped(motion); return nil }
                return next
            }
            moved.motions = kept.isEmpty ? nil : kept
            camera = moved
        }
        if var lit = light, let motions = lit.motions {
            let kept = motions.compactMap { motion -> LayerMotion? in
                guard motion.property.isLight else { return motion }
                guard let next = change(motion) else { dropped(motion); return nil }
                return next
            }
            lit.motions = kept.isEmpty ? nil : kept
            light = lit
        }
    }

    /// Whether any camera or light value is keyed: what earns the timeline
    /// its Camera row.
    public var hasCameraKeys: Bool {
        rowMotions.contains { !$0.keyframes.isEmpty } || camera?.flight != nil
    }

    /// The Camera row's diamonds, first to last. Keys on different values
    /// within `PropertyKeys.nearMS` of each other are one diamond.
    public var cameraKeyMoments: [CameraKeyMoment] {
        var moments = keyedCameraMoments
        // A flight's stops: a diamond where the camera arrives at each and
        // one where it leaves, sharing a diamond with keys at that moment.
        for flown in flightMoments {
            guard let stop = camera?.flight?.stops[flown.stop] else { continue }
            let what = stop.name ?? "stop \(flown.stop + 1)"
            let reading = flown.leaves ? "Flight leaves \(what)" : "Flight arrives at \(what)"
            if let index = moments.firstIndex(where: { abs($0.ms - flown.ms) <= PropertyKeys.nearMS }) {
                let shared = moments[index]
                let properties = shared.properties + CameraFlight.rowProperties.filter { !shared.properties.contains($0) }
                moments[index] = CameraKeyMoment(ms: shared.ms, properties: properties,
                                                 reading: shared.reading + ", " + reading, ease: shared.ease)
            } else {
                moments.append(CameraKeyMoment(ms: flown.ms, properties: CameraFlight.rowProperties,
                                               reading: reading, ease: nil))
            }
        }
        return moments.sorted { $0.ms < $1.ms }
    }

    /// The diamonds a flight puts on the row: each stop's arrival, and its
    /// departure where it holds.
    var flightMoments: [(ms: Int, stop: Int, leaves: Bool)] {
        guard let stops = camera?.flight?.stops else { return [] }
        return stops.enumerated().flatMap { index, stop -> [(ms: Int, stop: Int, leaves: Bool)] in
            stop.holdMS > PropertyKeys.nearMS
                ? [(stop.atMS, index, false), (stop.leaveMS, index, true)] : [(stop.atMS, index, false)]
        }
    }

    /// The flight's diamond near `ms`, if any.
    private func flightMoment(near ms: Int) -> (ms: Int, stop: Int, leaves: Bool)? {
        flightMoments.filter { abs($0.ms - ms) <= PropertyKeys.nearMS }
            .min { abs($0.ms - ms) < abs($1.ms - ms) }
    }

    /// The least time a flight leaves between one stop leaving and the next arriving.
    static let shortestLegMS = 200

    /// A flight's diamond near `from` carried to `to`: an arrival moves its
    /// stop, hold and all, a departure changes the hold; neither passes a
    /// neighbouring stop. Returns where it landed.
    private mutating func moveFlightMoment(near from: Int, to: Int) -> Int? {
        guard var flight = camera?.flight, let hit = flightMoment(near: from) else { return nil }
        let stops = flight.stops
        let stop = stops[hit.stop]
        let end = max(documentDurationMS, motionCycleLengthMS)
        let earliest = hit.stop > 0 ? stops[hit.stop - 1].leaveMS + Self.shortestLegMS : 0
        let latest = hit.stop + 1 < stops.count ? stops[hit.stop + 1].atMS - Self.shortestLegMS : end
        let landed: Int
        if hit.leaves {
            landed = min(max(to, stop.atMS), max(stop.atMS, latest))
            flight.stops[hit.stop].holdMS = landed - stop.atMS
        } else {
            let at = min(max(to, earliest), max(earliest, latest - stop.holdMS))
            flight.stops[hit.stop].atMS = at
            landed = at
        }
        flight.lifts = clearingLifts(for: flight)
        var moved = camera ?? .default
        moved.flight = flight
        camera = moved
        return landed
    }

    /// A flight's diamond near `ms` deleted: an arrival takes its stop out
    /// (a flight left with one stop is gone), a departure leaves the stop
    /// passing straight through. Returns whether there was one.
    private mutating func removeFlightMoment(near ms: Int) -> Bool {
        guard var flight = camera?.flight, let hit = flightMoment(near: ms) else { return false }
        if hit.leaves {
            flight.stops[hit.stop].holdMS = 0
        } else {
            flight.stops.remove(at: hit.stop)
        }
        if flight.stops.count < 2 {
            stopFlying()
            return true
        }
        flight.lifts = clearingLifts(for: flight)
        var moved = camera ?? .default
        moved.flight = flight
        camera = moved
        return true
    }

    /// The diamonds of the camera's and the light's keys.
    private var keyedCameraMoments: [CameraKeyMoment] {
        let motions = rowMotions
        guard !motions.isEmpty else { return [] }
        let order = MotionProperty.cameraProperties + MotionProperty.lightProperties
        let keys = motions.flatMap { motion in
            let fallback = KeyEase(following: motion.curve)
            return motion.keyframes.map {
                (ms: $0.atMS, property: motion.property, value: $0.value, ease: $0.ease ?? fallback)
            }
        }.sorted { $0.ms < $1.ms }
        var groups: [[(ms: Int, property: MotionProperty, value: MotionValue, ease: KeyEase)]] = []
        for key in keys {
            if let first = groups.last?.first, key.ms - first.ms <= PropertyKeys.nearMS {
                groups[groups.count - 1].append(key)
            } else {
                groups.append([key])
            }
        }
        return groups.compactMap { group in
            guard let first = group.first else { return nil }
            let sorted = group.sorted {
                (order.firstIndex(of: $0.property) ?? order.count) < (order.firstIndex(of: $1.property) ?? order.count)
            }
            let reading = sorted.map { "\($0.property.title) \(Self.cameraReading($0.property, $0.value))" }
                .joined(separator: ", ")
            return CameraKeyMoment(ms: first.ms, properties: sorted.map(\.property), reading: reading,
                                   ease: group.allSatisfy { $0.ease == first.ease } ? first.ease : nil)
        }
    }

    /// A camera value in the panel's words: its lengths say px, as the
    /// Camera section's fields do.
    static func cameraReading(_ property: MotionProperty, _ value: MotionValue) -> String {
        guard property.isCamera, property.isLength, case let .number(points) = value else {
            return property.format(value)
        }
        return "\(MotionNumber.text(points)) px"
    }

    /// Every camera key at the diamond near `from`, carried to `to`: their
    /// values and eases go with them, and a key already where they land on
    /// the same value gives way. The moment stays on the document's clock.
    /// Returns where they landed, or nil when nothing was keyed there.
    @discardableResult
    public mutating func moveCameraKeys(atMS from: Int, toMS to: Int) -> Int? {
        let flown = moveFlightMoment(near: from, to: to)
        guard rowMotions.contains(where: { $0.keyIndex(near: from) != nil }) else { return flown }
        let landing = flown ?? min(max(0, to), max(0, documentDurationMS))
        rewriteRowMotions { motion in
            guard let index = motion.keyIndex(near: from) else { return motion }
            var list = motion.keyframes
            // Every key the diamond stands for goes, keeping its distance
            // from the rest: a whip's two keys a millisecond apart either
            // side of its jump are one diamond and travel as one.
            let anchor = list[index].atMS
            let group = list.filter { abs($0.atMS - from) <= PropertyKeys.nearMS }
            list.removeAll { abs($0.atMS - from) <= PropertyKeys.nearMS }
            let carried = group.map { key -> MotionStop in
                var moved = key
                moved.atMS = max(0, landing + key.atMS - anchor)
                return moved
            }
            let low = (carried.map(\.atMS).min() ?? landing) - PropertyKeys.nearMS
            let high = (carried.map(\.atMS).max() ?? landing) + PropertyKeys.nearMS
            list.removeAll { $0.atMS >= low && $0.atMS <= high }
            return motion.rebuilt(from: list + carried)
        }
        return landing
    }

    /// Every camera key at the diamond near `ms`, deleted. A value losing its
    /// last key keeps what it held there, the way its panel diamond does.
    /// Returns whether anything was keyed there.
    @discardableResult
    public mutating func removeCameraKeys(atMS ms: Int) -> Bool {
        let flown = removeFlightMoment(near: ms)
        guard rowMotions.contains(where: { $0.keyIndex(near: ms) != nil }) else { return flown }
        var held: [(MotionProperty, MotionValue)] = []
        rewriteRowMotions({ motion in
            guard motion.keyIndex(near: ms) != nil else { return motion }
            // Every key the diamond stands for, not just the nearest.
            var left: LayerMotion? = motion
            while let current = left, current.keyIndex(near: ms) != nil, current.keyframes.count > 1 {
                left = current.removingKey(atMS: ms)
            }
            guard let current = left, current.keyIndex(near: ms) == nil else { return nil }
            return current
        }, dropped: { motion in
            if let index = motion.keyIndex(near: ms) { held.append((motion.property, motion.keyframes[index].value)) }
        })
        for (property, value) in held {
            if property.isCamera, let camera {
                self.camera = camera.applying(value, for: property)
            } else if property.isLight, let light {
                self.light = light.applying(value, for: property)
            }
        }
        return true
    }

    // MARK: Easing (`camera-keys-ease-in-and-out-like-every-other-key`)

    /// Every camera value keyed near `ms`, with the index of its key there.
    private func cameraKeys(near ms: Int) -> [(motion: LayerMotion, index: Int)] {
        rowMotions.compactMap { motion in
            guard let index = motion.keyIndex(near: ms) else { return nil }
            return (motion, index)
        }
    }

    /// How the camera keys at the diamond near `ms` move, where they all
    /// agree; nil where they differ or nothing is keyed there. A key nobody
    /// has eased reads as what its motion's curve does there, as a layer's
    /// key does, so the menu ticks what the picture is actually doing.
    public func cameraKeysEase(atMS ms: Int) -> KeyEase? {
        let eases = cameraKeys(near: ms).map { hit in
            hit.motion.keyframes[hit.index].ease ?? KeyEase(following: hit.motion.curve)
        }
        guard let first = eases.first, eases.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    /// Every camera key at the diamond near `ms` takes `ease`: a right click
    /// on the diamond, or the timeline bar's Easing with it picked. Returns
    /// whether anything was keyed there.
    @discardableResult
    public mutating func easeCameraKeys(atMS ms: Int, _ ease: KeyEase) -> Bool {
        let hits = cameraKeys(near: ms)
        guard !hits.isEmpty else { return false }
        rewriteRowMotions { motion in
            guard let hit = hits.first(where: { $0.motion.id == motion.id }) else { return motion }
            return motion.easing(key: hit.index, ease)
        }
        return true
    }

    /// The camera values moving at `ms`, each with the stretch it is in:
    /// those whose keys reach either side of the moment, and where none do
    /// (the playhead before, after or between moves), every value with two
    /// keys, each on its nearest stretch, as a layer's Between the keys reads.
    private func cameraStretches(atDocumentTimeMS ms: Int) -> [(motion: LayerMotion, stretch: Int)] {
        let moving = rowMotions.filter { $0.keyframes.count > 1 }
        let spanning = moving.filter { motion in
            guard let first = motion.keyframes.first, let last = motion.keyframes.last else { return false }
            return first.atMS <= ms && ms <= last.atMS
        }
        return (spanning.isEmpty ? moving : spanning).compactMap { motion in
            motion.stretch(atMS: ms).map { (motion, $0) }
        }
    }

    /// Whether the camera has a stretch at `ms` for the Curve row to shape.
    public func cameraHasStretch(atDocumentTimeMS ms: Int) -> Bool {
        !cameraStretches(atDocumentTimeMS: ms).isEmpty
    }

    /// The curve the camera's stretch at `ms` runs on, where every value
    /// moving there agrees; nil where they differ (Mixed) or nothing moves.
    public func cameraStretchCurve(atDocumentTimeMS ms: Int) -> EasingCurve? {
        let curves = cameraStretches(atDocumentTimeMS: ms).map { $0.motion.stretchCurve($0.stretch) }
        guard let first = curves.first, curves.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    /// The Camera section's Curve row: every camera value moving at `ms`
    /// runs that stretch on `curve`, the way a layer's stretch does
    /// (`LayerMotion.curvingStretch`).
    public mutating func curveCameraStretch(atDocumentTimeMS ms: Int, _ curve: EasingCurve) {
        let hits = cameraStretches(atDocumentTimeMS: ms)
        guard !hits.isEmpty else { return }
        rewriteRowMotions { motion in
            guard let hit = hits.first(where: { $0.motion.id == motion.id }) else { return motion }
            return motion.curvingStretch(hit.stretch, curve)
        }
    }
}
