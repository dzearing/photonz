import CoreGraphics
import Foundation

// Focus as a way to point (task a-real-camera-lens-focal-length-in-millimetres-a):
// one step holds a chosen piece sharp and opens the lens until what stands
// half a metre in front of it or behind it is plainly soft, so the eye goes
// where the shot wants it. A focus pull from one piece to another is one
// step too, keyed so it can be tuned like any other key, and the focus can
// follow a piece as it moves.

extension PhotonzDocument {

    /// The blur, in pixels across a 1080 picture, that what stands half a
    /// metre off the piece in focus is given by Focus on This: plainly soft,
    /// where a pixel or two reads as a slightly soft picture. Eight pixels
    /// left a card half a metre behind 2.8 times less crisp than the one in
    /// focus (`FocusEmphasisRenderTests`); ten makes it more than three.
    public static let emphasisBlur: Double = 10
    /// How far in front of or behind the piece in focus that blur is reached.
    public static let emphasisReach: Double = 0.5

    /// How far from the camera a layer stands at `ms`, in metres: the depth
    /// it is drawn at (inside a grown group more than its keyed depth), or
    /// the canvas for one drawn flat on it.
    public func cameraDistance(of id: UUID, atMS ms: Int) -> Double? {
        guard layer(id: id) != nil else { return nil }
        let posed = drawnAsKeyed(atTimeMS: ms)
        let depth = posed.isSeenInSpace ? posed.focusDepth(of: id) ?? 0 : 0
        let camera = posed.camera ?? .default
        return camera.distance(ofDepth: depth, canvas: canvasSize)
    }

    /// The f-number Focus on This opens the lens to for a focus `metres`
    /// away at `ms`: what blurs half a metre off by `emphasisBlur` at 1080,
    /// or the lens as it is where it is already open wider.
    public func emphasisAperture(focus metres: Double, atMS ms: Int) -> Double {
        let camera = drawnAsKeyed(atTimeMS: ms).camera ?? .default
        let needed = CameraLens.aperture(blurring: Self.emphasisBlur, at: Self.emphasisReach,
                                         focalLength: camera.focalLength, focus: metres, frameHeight: 1080,
                                         zoom: max(camera.zoom, SceneCamera.narrowestZoom) / 100)
        return min(camera.lens?.aperture ?? CameraLens.apertures.upperBound, needed)
    }

    /// Focus on This: the lens holds the layer `id` sharp at `ms` and opens
    /// until what stands half a metre off it is plainly soft. Keyed where
    /// the focus distance is keyed (or `keyed` asks), the camera's own value
    /// otherwise. Any focus the piece was following stops. Returns the
    /// f-number it opened to, or nil for a layer not in the document.
    @discardableResult
    public mutating func focusLens(on id: UUID, atMS ms: Int, keyed: Bool = false) -> Double? {
        guard let metres = cameraDistance(of: id, atMS: ms) else { return nil }
        let n = emphasisAperture(focus: metres, atMS: ms)
        camera = (camera ?? .default).withLens { $0.follow = nil }
        if keyed || cameraKeyCount(.cameraFocusDistance) > 0 {
            keyCamera(.cameraFocusDistance, metres, atMS: ms)
        } else {
            setCameraValue(.cameraFocusDistance, metres, atDocumentTimeMS: ms)
        }
        setCameraValue(.cameraAperture, n, atDocumentTimeMS: ms)
        return n
    }

    /// A focus pull: the lens holds `from` sharp at `ms` and `to` sharp
    /// `durationMS` later, two keys on the focus distance, opened as Focus
    /// on This would for whichever needs it more. Nil, nothing changed, for
    /// a layer not in the document or a pull of no length.
    @discardableResult
    public mutating func pullFocus(from: UUID, to: UUID, atMS ms: Int, durationMS: Int) -> Double? {
        guard durationMS > 0, let a = cameraDistance(of: from, atMS: ms),
              let b = cameraDistance(of: to, atMS: ms + durationMS) else { return nil }
        let n = min(emphasisAperture(focus: a, atMS: ms), emphasisAperture(focus: b, atMS: ms + durationMS))
        camera = (camera ?? .default).withLens { $0.follow = nil }
        keyCamera(.cameraFocusDistance, a, atMS: ms)
        keyCamera(.cameraFocusDistance, b, atMS: ms + durationMS)
        setCameraValue(.cameraAperture, n, atDocumentTimeMS: ms)
        return n
    }

    /// A focus pull onto the layer `id`: from wherever the lens holds sharp
    /// at `ms` to the layer `durationMS` later, two keys. Nil, nothing
    /// changed, for a layer not in the document or a pull of no length.
    @discardableResult
    public mutating func pullFocus(to id: UUID, atMS ms: Int, durationMS: Int) -> Double? {
        guard durationMS > 0, let start = cameraValue(.cameraFocusDistance, atDocumentTimeMS: ms),
              let end = cameraDistance(of: id, atMS: ms + durationMS) else { return nil }
        let n = min(emphasisAperture(focus: start, atMS: ms), emphasisAperture(focus: end, atMS: ms + durationMS))
        camera = (camera ?? .default).withLens { $0.follow = nil }
        keyCamera(.cameraFocusDistance, start, atMS: ms)
        keyCamera(.cameraFocusDistance, end, atMS: ms + durationMS)
        setCameraValue(.cameraAperture, n, atDocumentTimeMS: ms)
        return n
    }

    /// How long Pull Focus to This takes: a second, a deliberate rack.
    public static let focusPullMS = 1000

    /// The focus follows the layer `id` wherever it moves, its distance read
    /// every frame; nil stops following and leaves the focus where it was.
    /// Opens the lens as Focus on This does.
    public mutating func followFocus(_ id: UUID?, atMS ms: Int) {
        guard let id else {
            if camera?.lens?.follow != nil { camera = camera?.withLens { $0.follow = nil } }
            return
        }
        guard let metres = cameraDistance(of: id, atMS: ms) else { return }
        let n = emphasisAperture(focus: metres, atMS: ms)
        camera = (camera ?? .default).withLens { $0.follow = id }
        setCameraValue(.cameraAperture, n, atDocumentTimeMS: ms)
    }

    /// A key at `ms` on the camera value, the value keyed for the first time
    /// where it has no keys yet.
    mutating func keyCamera(_ property: MotionProperty, _ value: Double, atMS ms: Int) {
        var camera = self.camera ?? .default
        let bounded = SceneCamera.default.applying(.number(value), for: property).current(property) ?? .number(value)
        if let index = camera.motions?.firstIndex(where: { $0.property == property }), let motions = camera.motions {
            camera.motions?[index] = motions[index].settingKey(atMS: max(0, ms), value: bounded)
        } else {
            camera.motions = (camera.motions ?? []) + [.keyed(property, atMS: max(0, ms), value: bounded)]
        }
        self.camera = camera
    }
}
