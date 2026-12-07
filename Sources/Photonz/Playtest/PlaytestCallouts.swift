#if PHOTONZ_PLAYTEST
import AppKit
import PhotonzCore

/// The walk steps for callouts and keycaps (`FootagePin.swift`,
/// `Keycaps.swift`), on the sample recording given its scripted pointer path,
/// clicks and shortcuts (`PlaytestZoom.zoomScriptPointerPath`).
///
/// - `calloutAddAtPointer` adds a callout the way Add Callout on the clip's
///   right-click does, at the playhead, on the spot the scripted pointer is.
/// - `expectCalloutFollows` checks, at every frame of the callout's bar, that
///   its tip is within 4 px of its spot as the clip shows it (zoomed, moved by
///   the camera or lifted), and that the spot itself moved, so the check means
///   something. It reports the same reading for a plain label left where the
///   callout was put, the bar a pinned callout clears and a plain one fails.
/// - `expectKeycapsDrawn` checks each scripted shortcut is drawn as keys with
///   its marks while it is up, and nothing between.
@MainActor
enum PlaytestCallouts {
    struct Failure: Error { let description: String }

    static func clip(_ editor: EditorState) throws -> Layer {
        guard let clip = editor.document?.allLayers.first(where: { $0.movie != nil && $0.time != nil }) else {
            throw Failure(description: "there is no recording in the window")
        }
        return clip
    }

    static func callout(_ editor: EditorState) throws -> Layer {
        guard let callout = editor.document?.allLayers.first(where: { $0.footagePin != nil }) else {
            throw Failure(description: "there is no callout in the window")
        }
        return callout
    }

    static func addAtPointer(_ editor: EditorState) throws -> String {
        let clip = try clip(editor)
        guard let document = editor.document, let movie = clip.movie,
              let time = clip.time, let pieces = clip.clipPieces else {
            throw Failure(description: "no document")
        }
        let ms = editor.documentTimeMS
        guard let source = pieces.sourceMS(atMS: ms - time.inMS) else {
            throw Failure(description: "the playhead at \(ms) ms is not on the recording")
        }
        let p = PlaytestZoom.scriptedPoint(atMS: source)
        let spot = CGPoint(x: p.x * movie.pixelSize.width, y: p.y * movie.pixelSize.height)
        guard let shown = document.drawn(atTimeMS: ms).layer(id: clip.id),
              let at = shown.canvasPoint(ofClickAt: spot, movie: movie) else {
            throw Failure(description: "the pointer's spot is not on the picture at \(ms) ms")
        }
        guard let made = editor.addCallout(toClip: clip.id, at: at) else {
            throw Failure(description: "Add Callout refused the spot at \(fmt(at)) at \(ms) ms")
        }
        return "a callout pinned at \(fmt(at)) at \(ms) ms, picked: \(editor.selectedLayerID == made)"
    }

    /// The worst distance, in canvas points, from a layer's tip to the spot
    /// across every frame it is up, and how far the spot travelled.
    static func tracking(_ document: PhotonzDocument, callout: Layer, clip: Layer,
                         pinned: Bool) -> (worst: CGFloat, travelled: CGFloat, frames: Int) {
        guard let time = callout.time, let pin = callout.footagePin, let movie = clip.movie else { return (0, 0, 0) }
        var doc = document
        if !pinned { doc.setFootagePin(callout.id, nil) }
        var worst: CGFloat = 0
        var travelled: CGFloat = 0
        var first: CGPoint?
        var frames = 0
        for ms in stride(from: time.inMS, to: time.outMS, by: 33) {
            let drawn = doc.drawn(atTimeMS: ms)
            // The picture the spot is on: a lifted piece over the clip, or the clip.
            let host = drawn.layers.reversed().first { layer in
                layer.isVisible && layer.movie?.id == movie.id
                    && layer.canvasPoint(ofClickAt: pin.point, movie: movie) != nil
            }
            guard let host, let spot = host.canvasPoint(ofClickAt: pin.point, movie: movie),
                  let label = drawn.layer(id: callout.id), label.isVisible else { continue }
            frames += 1
            worst = max(worst, hypot(label.pinTip.x - spot.x, label.pinTip.y - spot.y))
            if let first { travelled = max(travelled, hypot(spot.x - first.x, spot.y - first.y)) } else { first = spot }
        }
        return (worst, travelled, frames)
    }

    static func expectFollows(_ editor: EditorState) throws -> String {
        let callout = try callout(editor)
        let clip = try clip(editor)
        guard let document = editor.document else { throw Failure(description: "no document") }
        let pinned = tracking(document, callout: callout, clip: clip, pinned: true)
        let plain = tracking(document, callout: callout, clip: clip, pinned: false)
        // Points to pixels of a written frame the canvas's size.
        let said = "tip within \(fmt1(pinned.worst)) pt of its spot over \(pinned.frames) frames while the spot "
            + "moved \(fmt1(pinned.travelled)) pt; a plain label left there was \(fmt1(plain.worst)) pt off"
        guard pinned.frames > 10 else { throw Failure(description: "the callout was drawn on only \(pinned.frames) frames") }
        guard pinned.travelled > 20 else {
            throw Failure(description: "the spot hardly moved (\(fmt1(pinned.travelled)) pt): nothing to follow. " + said)
        }
        guard pinned.worst <= 4 else { throw Failure(description: said) }
        return said
    }

    static func unpin(_ editor: EditorState) throws -> String {
        let callout = try callout(editor)
        editor.perform { $0.setFootagePin(callout.id, nil) }
        return "the callout is a plain label now, left where it was put"
    }

    static func expectKeycaps(_ editor: EditorState) throws -> String {
        let clip = try clip(editor)
        guard let document = editor.document else { throw Failure(description: "no document") }
        guard clip.keycaps?.isOn == true else { throw Failure(description: "the recording's Keycaps switch is off") }
        var said: [String] = []
        for (ms, keys) in PlaytestZoom.scriptedKeystrokes {
            guard let at = clip.timelineMS(ofClickAtSourceMS: ms) else { continue }
            let drawn = document.drawn(atTimeMS: at + 400)
            let marks = drawn.allLayers.filter { document.layer(id: $0.id) == nil }.compactMap { layer -> String? in
                if case .text(let t) = layer.content, layer.name.hasSuffix("key mark") { return t.string }
                return nil
            }
            guard marks == keys else {
                throw Failure(description: "at \(at + 400) ms the keys read \(marks), not \(keys)")
            }
            said.append("\(keys.joined()) at \(at) ms")
        }
        let between = (clip.timelineMS(ofClickAtSourceMS: 1500) ?? 0) + KeycapEffect.holdMS + 200
        if document.drawn(atTimeMS: between).allLayers.contains(where: { $0.name.hasSuffix("key mark") }) {
            throw Failure(description: "keys are still drawn at \(between) ms, after the first was held")
        }
        return "keycaps drawn: " + said.joined(separator: ", ")
    }

    private static func fmt(_ p: CGPoint) -> String { String(format: "%.0f, %.0f", p.x, p.y) }
    private static func fmt1(_ v: CGFloat) -> String { String(format: "%.2f", v) }
}
#endif
