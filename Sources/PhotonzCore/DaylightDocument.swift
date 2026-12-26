import CoreGraphics
import Foundation

// MARK: - A sun and sky over a document's models
//
// With a sun and sky on, a modelled solid is a place: its layer shows a
// photograph taken from a camera standing in it, with the ground and the sky
// all round, and other layers lie over it as they are laid. The layer is a
// picture like any other, so it is sized, masked, faded and keyed as one.

extension PhotonzDocument {
    /// The layers that show as places under a sun and sky: every solid
    /// modelled here, whose units are metres.
    public var placeLayers: [Layer] { flattenedLayers.filter { $0.model?.modeled != nil } }

    public var hasDaylight: Bool { light?.daylight != nil }

    /// Whether a layer is a 3D model, so its own panel has the scene's light,
    /// on or off: a switch to turn it on by, then its kind or time of day.
    public func showsLight(on id: UUID) -> Bool { layer(id: id)?.model != nil }

    /// The sun and sky switched on, at `day` or the standard one, or off.
    /// A model alone in the document opens to the whole canvas, and goes
    /// back to its box when the sky goes.
    public mutating func setDaylight(on: Bool, day: Daylight = .standard) {
        if on {
            guard light?.daylight == nil else { return }
            var next = light ?? .standard
            // A set's haze and beam have no place outdoors.
            if next.real != nil {
                setLightKind(nil)
                next = light ?? .standard
            }
            next.daylight = day.bounded
            light = next
            layPlacesFlat(true)
            openLonePlace()
        } else {
            guard var next = light, next.daylight != nil else { return }
            next.daylight = nil
            next.photo = nil
            next.motions = next.motions?.filter { $0.property != .lightHour && $0.property != .lightExposure }
            if next.motions?.isEmpty == true { next.motions = nil }
            light = next == .standard ? nil : next
            layPlacesFlat(false)
            let whole = CGRect(origin: .zero, size: canvasSize)
            for layer in placeLayers {
                guard let was = layer.model?.frameBeforeDaylight else { continue }
                updateLayer(id: layer.id) {
                    if $0.frame == whole { $0.frame = was }
                    $0.model?.frameBeforeDaylight = nil
                }
            }
        }
    }

    /// Under a sun and sky a model alone in the document opens to the whole
    /// canvas, keeping the box it goes back to; one opened already stays.
    public mutating func openLonePlace() {
        let places = placeLayers
        guard hasDaylight, places.count == 1, let only = places.first, layers.contains(where: { $0.id == only.id }),
              only.model?.frameBeforeDaylight == nil,
              only.transform.isIdentity, only.motions?.isEmpty != false else { return }
        let whole = CGRect(origin: .zero, size: canvasSize)
        updateLayer(id: only.id) {
            $0.model?.frameBeforeDaylight = $0.frame
            $0.frame = whole
        }
    }

    /// One thing about the day changed, switching it on first. Its time is
    /// keyed like any light value (`setLightValue`, `.lightHour`).
    public mutating func setDaylight(_ change: (inout Daylight) -> Void) {
        if !hasDaylight { setDaylight(on: true) }
        guard var day = light?.daylight else { return }
        change(&day)
        light?.daylight = day.bounded
    }

    /// One thing about the camera's exposure, white or look changed.
    public mutating func setPhoto(_ change: (inout LitPhoto) -> Void) {
        guard light != nil else { return }
        var photo = light?.photo ?? .standard
        change(&photo)
        photo = photo.bounded
        light?.photo = photo == .standard ? nil : photo
    }

    /// The time of day at a moment of the video, its keys read.
    public func daylight(atDocumentTimeMS ms: Int) -> Daylight? {
        guard var day = light?.daylight else { return nil }
        if let hour = lightValue(.lightHour, atDocumentTimeMS: ms) { day.hour = hour }
        return day.bounded
    }
}

extension ModelerCamera {
    /// Where a place is photographed from until someone picks a view: a
    /// building from the corner of the garden at the height of a person's
    /// eyes, anything smaller as the modelling view first shows it.
    public static func place(_ lo: Vec3, _ hi: Vec3) -> ModelerCamera {
        var camera = framing(lo, hi)
        camera.parallel = false
        guard hi.y - max(lo.y, 0) > 2, hi.x - lo.x > 2 || hi.z - lo.z > 2 else { return camera }
        let eye = 1.6
        camera.target.y = max(lo.y, 0) + (hi.y - max(lo.y, 0)) * 0.42
        camera.pitch = asin(min(max((eye - camera.target.y) / max(camera.distance, 0.1), -1), 1))
        return camera
    }

    /// The camera the renderer photographs a place through. A parallel view
    /// is a very long lens from very far off.
    public var photographed: LitCamera {
        guard parallel else { return LitCamera(position: eye, target: target, fieldOfView: fieldOfView) }
        var far = self
        far.fieldOfView = 2
        far.distance = distance * tan(fieldOfView * .pi / 360) / tan(.pi / 180)
        return LitCamera(position: far.eye, target: target, fieldOfView: 2)
    }
}
