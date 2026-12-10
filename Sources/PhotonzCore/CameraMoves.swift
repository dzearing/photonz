import CoreGraphics
import Foundation

// Camera moves in one step (`a-camera-for-the-whole-edit-drift-push-in-whip-p`).
//
// Premium reels never sit still: the whole picture drifts on every hold,
// pushes in before a reveal, whips to the next shot, orbits a tilted window,
// and shakes on an impact. Each of those is a handful of keys on the one
// camera (`SceneCamera`, keyed on the timeline's Camera row), so a move is
// nothing but keys written for you: they show on the Camera row as diamonds,
// and dragging, easing or deleting them is the same as for any key.
//
// Every move starts from where the camera already is at its first moment,
// so nothing jumps on the way in. A drift, push, pull or orbit stays where it
// ends; a whip and a shake come back to where they started.

/// A camera move made in one step.
public enum CameraMove: String, CaseIterable, Codable, Sendable {
    case drift
    case pushIn
    case pullOut
    case whipLeft
    case whipRight
    case whipUp
    case whipDown
    case orbit
    case shake
    /// The lens zooms in as the camera pulls back (or out as it pushes in)
    /// so the subject in focus stays one size while everything behind it
    /// looms or falls away: Vertigo's move.
    case dollyZoom

    /// What the menu calls it.
    public var title: String {
        switch self {
        case .drift: "Drift"
        case .pushIn: "Push In"
        case .pullOut: "Pull Out"
        case .whipLeft: "Whip Left"
        case .whipRight: "Whip Right"
        case .whipUp: "Whip Up"
        case .whipDown: "Whip Down"
        case .orbit: "Orbit"
        case .shake: "Shake"
        case .dollyZoom: "Dolly Zoom"
        }
    }

    /// How long it takes when nobody says, in milliseconds.
    public var standardMS: Int {
        switch self {
        case .drift: 4000
        case .pushIn, .pullOut: 1500
        case .whipLeft, .whipRight, .whipUp, .whipDown: 250
        case .orbit: 4000
        case .shake: 400
        case .dollyZoom: 3000
        }
    }

    /// Whether it is centred on its moment rather than starting there: a
    /// whip is laid across a cut, half on either side.
    public var centresOnItsMoment: Bool {
        switch self {
        case .whipLeft, .whipRight, .whipUp, .whipDown: true
        default: false
        }
    }

    /// The menu's order, with a separator between the groups.
    public static let menuGroups: [[CameraMove]] = [
        [.drift, .pushIn, .pullOut],
        [.whipLeft, .whipRight, .whipUp, .whipDown],
        [.orbit, .dollyZoom, .shake],
    ]

    /// How much a drift creeps over its stretch: a share of the frame's
    /// width across, and a share of its size in.
    public static let driftAcross: Double = 0.015
    public static let driftIn: Double = 0.02
    /// How much bigger a push in makes the frame.
    public static let pushGrowth: Double = 1.15
    /// How far round an orbit swings, in degrees.
    public static let orbitDegrees: Double = 20
    /// A shake's largest jolt, as a share of the frame's width.
    public static let shakeShare: Double = 0.004
    /// How far a dolly zoom's lens travels: two and a half times longer, or
    /// shorter from a lens already long.
    public static let dollyZoomFactor: Double = 2.5
}

extension PhotonzDocument {

    /// `move` written onto the camera as keys: from `ms` for `durationMS`
    /// (its standard length when nil), or centred on `ms` for a whip. The
    /// stretch is kept inside the document. Returns the stretch it took, or
    /// nil where the document has no clock or no room.
    @discardableResult
    public mutating func addCameraMove(_ move: CameraMove, atMS ms: Int,
                                       durationMS: Int? = nil) -> ClosedRange<Int>? {
        guard hasKeyClock else { return nil }
        let end = max(documentDurationMS, motionCycleLengthMS)
        let length = max(2, durationMS ?? move.standardMS)
        var start = move.centresOnItsMoment ? ms - length / 2 : ms
        start = min(max(0, start), max(0, end - length))
        let finish = min(end, start + length)
        guard finish - start >= 2 else { return nil }
        let width = Double(canvasSize.width)
        let height = Double(canvasSize.height)
        func now(_ property: MotionProperty) -> Double {
            cameraValue(property, atDocumentTimeMS: start) ?? 0
        }
        func at(_ share: Double) -> Int { start + Int((Double(finish - start) * share).rounded()) }

        switch move {
        case .drift:
            // A slow, steady creep across and in: constant speed, so a hold
            // never sits still and never steps.
            let x = now(.cameraX)
            let zoom = now(.cameraZoom)
            writeCameraKeys(.cameraX, [(start, x, .linear), (finish, x + width * CameraMove.driftAcross, .linear)])
            writeCameraKeys(.cameraZoom, [(start, zoom, .linear), (finish, zoom * (1 + CameraMove.driftIn), .linear)])
        case .pushIn, .pullOut:
            let growth = move == .pushIn ? CameraMove.pushGrowth : 1 / CameraMove.pushGrowth
            let projection = Projection3D(camera: shownCamera, canvas: canvasSize)
            if projection.hasPerspective {
                // Nearer, so things in front come on faster than things
                // behind: a push, not a zoom.
                let depth = now(.cameraDepth)
                let away = projection.eyeDistance - depth
                let to = depth + away * (1 - 1 / growth)
                writeCameraKeys(.cameraDepth, [(start, depth, .easeInAndOut), (finish, to, .easeInAndOut)])
            } else {
                let zoom = now(.cameraZoom)
                writeCameraKeys(.cameraZoom, [(start, zoom, .easeInAndOut), (finish, zoom * growth, .easeInAndOut)])
            }
        case .whipLeft, .whipRight, .whipUp, .whipDown:
            // Out fast one way to half a frame off, a jump at the middle to
            // half a frame off the other side, and in again, so the shot
            // before the middle leaves and the one after arrives the same way.
            // A whip left sends the picture left: the camera goes right.
            // Half a frame as the camera SEES it: pushed in or zoomed, a point
            // of the canvas covers more of the screen, so half the canvas
            // threw everything clean out of the frame and left a frame of
            // bare wall at the cut (The room follows the screen, pass 12).
            //
            // Laid across a cut where the camera changes (a make_reel dive
            // ends slid and pushed in, the next beat starts at rest), each
            // half keeps its own shot's camera: it leaves from the camera
            // before and lands on the camera after, each half a frame as
            // that camera sees it. Coming back to the camera before left the
            // next shot slid off the frame (sizzle eval 4, 2026-12-09).
            func scale(atMS ms: Int) -> Double {
                let seen = Projection3D(camera: camera?.shown(atMS: ms, cycleMS: max(1, end)), canvas: canvasSize)
                let away = seen.eyeDistance - seen.offset.z
                let magnified = (seen.hasPerspective && away > Projection3D.nearest ? seen.eyeDistance / away : 1) * seen.zoom
                return magnified.isFinite && magnified > 0 ? 1 / magnified : 1
            }
            let (property, half): (MotionProperty, Double) = switch move {
            case .whipLeft: (.cameraX, width / 2)
            case .whipRight: (.cameraX, -width / 2)
            case .whipUp: (.cameraY, height / 2)
            default: (.cameraY, -height / 2)
            }
            let base = now(property)
            let landing = cameraValue(property, atDocumentTimeMS: finish) ?? base
            let middle = at(0.5)
            writeCameraKeys(property, [
                (start, base, .easeOut),
                (middle - 1, base + half * scale(atMS: start), .hold),
                (middle, landing - half * scale(atMS: finish), .linear),
                (finish, landing, .easeIn),
            ])
        case .orbit:
            let swing = now(.cameraSwing)
            writeCameraKeys(.cameraSwing, [(start, swing, .easeInAndOut),
                                           (finish, swing + CameraMove.orbitDegrees, .easeInAndOut)])
        case .dollyZoom:
            // The subject is what the lens holds sharp (the canvas where it
            // holds nothing else). Its size on screen is the canvas's eye
            // over its distance, E / (E - push - z); the eye grows straight
            // with the focal length, so holding that share keeps the push
            // straight in the focal length too, and both keys travel together.
            let f0 = now(.cameraFocalLength)
            let f1 = f0 * CameraMove.dollyZoomFactor <= CameraLens.focalLengths.upperBound
                ? f0 * CameraMove.dollyZoomFactor
                : max(f0 / CameraMove.dollyZoomFactor, CameraLens.focalLengths.lowerBound)
            let camera = (self.camera ?? .default).shown(atMS: start, cycleMS: max(1, end))
            let followed = camera.lens?.follow.flatMap { drawn(atTimeMS: start).focusDepth(of: $0) }
            let held = camera.lens?.focusDistance != nil || cameraKeyCount(.cameraFocusDistance) > 0
            let z = followed ?? (held ? camera.depth(ofDistance: now(.cameraFocusDistance), canvas: canvasSize) : 0)
            func eye(_ mm: Double) -> Double { height * CameraLens.clampFocalLength(mm) / CameraLens.sensorHeight }
            let d0 = now(.cameraDepth)
            let share = (eye(f0) - d0 - z) / eye(f0)
            let d1 = eye(f1) * (1 - share) - z
            writeCameraKeys(.cameraFocalLength, [(start, f0, .easeInAndOut), (finish, f1, .easeInAndOut)])
            writeCameraKeys(.cameraDepth, [(start, d0, .easeInAndOut), (finish, d1, .easeInAndOut)])
            // A focus set in metres goes with the subject as the camera moves.
            if held, followed == nil {
                let unit = LitStage.metresPerPoint(canvasSize)
                writeCameraKeys(.cameraFocusDistance, [(start, share * eye(f0) * unit, .easeInAndOut),
                                                       (finish, share * eye(f1) * unit, .easeInAndOut)])
            }
        case .shake:
            // A jolt that dies away: each beat smaller and the other way,
            // through Auto Bezier keys so it shudders rather than ticks.
            let jolt = width * CameraMove.shakeShare
            let across: [Double] = [1, -0.8, 0.6, -0.45, 0.3, -0.18, 0.08]
            let down: [Double] = [-0.6, 0.9, -0.5, 0.4, -0.25, 0.12, -0.05]
            let turns: [Double] = [0.3, -0.25, 0.2, -0.12, 0.08, -0.04, 0.02]
            let beats = across.count + 1
            for (property, pattern, scale) in [(MotionProperty.cameraX, across, jolt),
                                               (.cameraY, down, jolt), (.cameraRoll, turns, 1.0)] {
                let base = now(property)
                var keys: [(Int, Double, KeyEase)] = [(start, base, .easeOut)]
                for (index, share) in pattern.enumerated() {
                    keys.append((at(Double(index + 1) / Double(beats)), base + share * scale, .autoBezier))
                }
                keys.append((finish, base, .easeIn))
                writeCameraKeys(property, keys)
            }
        }
        return start...finish
    }

    /// `keys` written onto one camera value, replacing every key it had
    /// inside their stretch. Values are held inside what the camera allows.
    mutating func writeCameraKeys(_ property: MotionProperty, _ keys: [(ms: Int, value: Double, ease: KeyEase)]) {
        guard property.isCamera, let first = keys.first, let last = keys.last else { return }
        var camera = self.camera ?? .default
        let bounded = keys.map { key -> MotionStop in
            let value = SceneCamera.default.applying(.number(key.value), for: property).current(property)
                ?? .number(key.value)
            return MotionStop(atMS: max(0, key.ms), value: value, ease: key.ease)
        }
        var motions = camera.motions ?? []
        let low = first.ms - PropertyKeys.nearMS
        let high = last.ms + PropertyKeys.nearMS
        if let index = motions.firstIndex(where: { $0.property == property }) {
            let kept = motions[index].keyframes.filter { $0.atMS < low || $0.atMS > high }
            motions[index] = motions[index].rebuilt(from: kept + bounded)
        } else {
            let made = LayerMotion.keyed(property, atMS: max(0, first.ms), value: bounded[0].value)
            motions.append(made.rebuilt(from: bounded))
        }
        camera.motions = motions
        self.camera = camera
    }
}
