import CoreGraphics
import Foundation

// Callouts that follow the app (task
// `callouts-and-keycaps-that-follow-the-app-shortcu`).
//
// Product films point at a control with a small label on a thin line, and the
// line keeps pointing at the control while the camera zooms in, drifts or lifts
// the part of the app it is on. A label laid over a recording as a plain layer
// stays where it was put while the picture under it moves, so the line ends up
// pointing at nothing.
//
// A callout here is an ordinary arrow with a label: the label is the arrow's
// caption (so it wears the same ten chip styles, colour and marker as any arrow
// label), the line is the shaft and the tip is a dot on the spot. What makes it
// a callout is a PIN: the spot of the recording its tip is on, written in the
// recording's own pixels like a click. Each time a moment is drawn
// (`PhotonzDocument.drawn(atTimeMS:)`), after the zooms and the motions and
// before the camera, the callout is slid so its tip sits on that spot as the
// clip shows it then (`Layer.canvasPoint(ofClickAt:movie:)`, the one mapping a
// click ring is placed by, so a ring and a callout on the same spot meet). The
// label stays the size it was made, so it reads the same in a zoom.
//
// When a Lift Out has the spot up off the recording, the callout follows the
// lifted piece instead (the topmost picture of the same recording showing the
// spot) and stands at the piece's depth, so the camera sees its tip on the
// piece. It comes in and goes out on the layer's own picture fade, with a small
// pop about its tip on the way in, so its entrance is the handle on its bar.

/// A layer's tip pinned to a spot in a recording.
public struct FootagePin: Codable, Hashable, Sendable {
    /// The clip whose recording the spot is in.
    public var clipID: UUID
    /// The spot, in the recording's own pixels from its top-left.
    public var point: CGPoint

    public init(clipID: UUID, point: CGPoint) {
        self.clipID = clipID
        self.point = point
    }
}

/// The numbers a callout is made with.
public enum Callout {
    /// What the command is called, in every menu and for an agent.
    public static let title = "Add Callout"
    /// What a new callout says until it is given words.
    public static let defaultText = "Label"
    /// How long a new callout stays up, on the document's clock.
    public static let defaultLengthMS = 2500
    /// How long it takes to come in and to go out: inside the 0.15 to 0.3 s
    /// a product film's labels take, quick enough to never hold up the cut.
    public static let inMS = 220
    public static let outMS = 180
    /// How small it starts as it comes in, about its tip.
    public static let popFrom: CGFloat = 0.86
    /// How long the line is, as a share of the canvas's shorter side.
    public static let reachShare: CGFloat = 0.12
    /// The accent, which reads on light and dark recordings alike.
    public static let defaultColorHex = "#0A84FF"
    /// The chip a new callout's label wears: the solid pill product films use.
    public static let defaultChip: ChipStyle = .solid

    /// Which way the label sits from the tip: toward the middle of the clip,
    /// up and to the side, so it stands over the picture rather than off it.
    static func direction(from tip: CGPoint, in box: CGRect) -> CGVector {
        let horizontal: CGFloat = tip.x > box.midX ? -1 : 1
        let vertical: CGFloat = tip.y < box.minY + box.height * 0.3 ? 1 : -1
        let length = (horizontal * horizontal + vertical * vertical).squareRoot()
        return CGVector(dx: horizontal / length, dy: vertical / length)
    }
}

// MARK: - Where the tip is

extension Layer {

    /// The point of this layer that a pin holds: an arrow's or a line's head,
    /// otherwise the middle of its box. Canvas points.
    public var pinTip: CGPoint {
        if case .annotation(let a) = content, a.shape == .arrow || a.shape == .line {
            return CGPoint(x: frame.minX + a.end.x, y: frame.minY + a.end.y)
        }
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Where a canvas point is in this clip's recording, its own pixels, in a
    /// layer drawn by `drawn(atTimeMS:)` (zoom window set): the inverse of
    /// `canvasPoint(ofClickAt:movie:)`. Nil off the picture.
    public func recordingPoint(ofCanvasPoint p: CGPoint, movie: MovieRef) -> CGPoint? {
        let box = frame.standardized
        guard box.width > 0, box.height > 0, box.contains(p) else { return nil }
        let picture = movie.pixelSize
        guard picture.width > 0, picture.height > 0 else { return nil }
        let window = zoomWindow ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let kept = pictureInRecording
        let shown = CGPoint(x: (p.x - box.minX) / box.width, y: (p.y - box.minY) / box.height)
        let inPicture = CGPoint(x: window.minX + shown.x * window.width, y: window.minY + shown.y * window.height)
        return CGPoint(x: (kept.minX + inPicture.x * kept.width) * picture.width,
                       y: (kept.minY + inPicture.y * kept.height) * picture.height)
    }
}

// MARK: - Drawn at a moment

extension PhotonzDocument {

    /// Whether anything in this document is pinned to a recording.
    var hasFootagePins: Bool { treeFacts.footagePins }

    /// Every pinned layer of a drawn moment slid onto its spot. `layers` are
    /// the top-level layers of a document drawn by `drawn(atTimeMS:)`: zooms
    /// shown, motions and fades applied.
    static func withFootagePinsShown(_ layers: [Layer], atDocumentTimeMS ms: Int) -> [Layer] {
        var out = layers
        for index in out.indices {
            out[index] = pinned(out[index], among: layers, atDocumentTimeMS: ms)
        }
        return out
    }

    /// Each top-level pinned layer moved to where `shown` (this document
    /// drawn at a moment) has it: only slid, never resized, so an edit made
    /// on the canvas reads back against the layer as it is stored.
    func withPinsPosed(from shown: PhotonzDocument) -> PhotonzDocument {
        var posed = self
        for index in posed.layers.indices where posed.layers[index].footagePin != nil {
            guard let drawn = shown.layer(id: posed.layers[index].id), drawn.isVisible else { continue }
            let from = posed.layers[index].pinTip
            let to = drawn.pinTip
            posed.layers[index].frame.origin.x += to.x - from.x
            posed.layers[index].frame.origin.y += to.y - from.y
        }
        return posed
    }

    private static func pinned(_ layer: Layer, among top: [Layer], atDocumentTimeMS ms: Int) -> Layer {
        var layer = layer
        if layer.isGroup {
            layer.children = layer.children.map { pinned($0, among: top, atDocumentTimeMS: ms) }
        }
        guard let pin = layer.footagePin, layer.isVisible else { return layer }
        guard let (host, at) = host(of: pin, among: top) else {
            layer.isVisible = false
            return layer
        }
        // The pop: a little smaller about the tip while it fades in, back to
        // full size as the fade finishes. Read off the same fade, so the
        // handle on the bar sets both.
        var shown = layer
        if let fade = layer.pictureFade, let time = layer.time, fade.inMS > 0 {
            let offset = ms - time.inMS
            if offset < fade.inMS {
                let t = Double(max(0, offset)) / Double(fade.inMS)
                let grow = Callout.popFrom + (1 - Callout.popFrom) * CGFloat(EasingCurve.easeOutBack.value(at: t))
                shown = shown.drawnLarger(by: grow, about: shown.pinTip, passing: true)
            }
        }
        let tip = shown.pinTip
        shown.frame.origin.x += at.x - tip.x
        shown.frame.origin.y += at.y - tip.y
        // On a lifted piece it stands where the piece stands, so the camera
        // sees its tip on the piece (`RegionLift.swift`).
        if let depth = host.turn3D?.depth, depth != 0 {
            var turn = shown.turn3D ?? LayerTurn3D()
            turn.depth += depth
            shown.turn3D = turn
        }
        return shown
    }

    /// The picture a pin's spot is on at this moment and where: the topmost
    /// visible picture of the pinned clip's recording showing the spot (a
    /// lifted piece over the clip, or the clip itself). Nil when the clip is
    /// not playing or the spot is out of what is shown (zoomed past it).
    private static func host(of pin: FootagePin, among top: [Layer]) -> (Layer, CGPoint)? {
        var clip: Layer?
        func find(_ layers: [Layer]) {
            for layer in layers where clip == nil {
                if layer.id == pin.clipID { clip = layer; return }
                if layer.isGroup { find(layer.children) }
            }
        }
        find(top)
        guard let clip, clip.isVisible, let movie = clip.movie else { return nil }
        for layer in top.reversed() where layer.isVisible && layer.movie?.id == movie.id {
            guard layer.id == clip.id || layer.style.opacity > 0.01 else { continue }
            if let at = layer.canvasPoint(ofClickAt: pin.point, movie: movie) { return (layer, at) }
            if layer.id == clip.id { return nil }
        }
        return clip.canvasPoint(ofClickAt: pin.point, movie: movie).map { (clip, $0) }
    }
}

// MARK: - Making one

extension PhotonzDocument {

    /// Add a callout pointing at a spot of a recording: an arrow with a label
    /// on its tail and a dot at its tip, pinned to the spot under
    /// `canvasPoint` at the moment `ms`, up for `lengthMS` (kept inside the
    /// clip), on a track of its own over everything. Answers its id, or nil
    /// where there is no clip playing there or the point is off its picture.
    @discardableResult
    public mutating func addCallout(toClip id: UUID, atMS ms: Int, canvasPoint: CGPoint,
                                    text: String = Callout.defaultText,
                                    lengthMS: Int = Callout.defaultLengthMS,
                                    colorHex: String = Callout.defaultColorHex,
                                    chip: ChipStyle = Callout.defaultChip) -> UUID? {
        guard let clip = layer(id: id), let movie = clip.movie, let time = clip.time,
              time.contains(ms: ms) else { return nil }
        let seen = drawn(atTimeMS: ms)
        guard let shown = seen.layer(id: id),
              let point = shown.recordingPoint(ofCanvasPoint: canvasPoint, movie: movie) else { return nil }
        return addCallout(toClip: id, recordingPoint: point, atMS: ms, text: text, lengthMS: lengthMS,
                          colorHex: colorHex, chip: chip)
    }

    /// The same, for a spot already in the recording's own pixels.
    @discardableResult
    public mutating func addCallout(toClip id: UUID, recordingPoint point: CGPoint, atMS ms: Int,
                                    text: String = Callout.defaultText,
                                    lengthMS: Int = Callout.defaultLengthMS,
                                    colorHex: String = Callout.defaultColorHex,
                                    chip: ChipStyle = Callout.defaultChip) -> UUID? {
        guard let clip = layer(id: id), let movie = clip.movie, let time = clip.time,
              time.contains(ms: ms), movie.pixelSize.width > 0, movie.pixelSize.height > 0,
              point.x >= 0, point.y >= 0, point.x <= movie.pixelSize.width, point.y <= movie.pixelSize.height
        else { return nil }
        let start = ms
        let end = min(time.outMS, start + max(Callout.inMS + Callout.outMS + 100, lengthMS))
        guard end > start else { return nil }
        // Where the tip is at its first moment, to lay the label out from;
        // drawing slides it onto the spot every frame after.
        let seen = drawn(atTimeMS: start)
        let shownClip = seen.layer(id: id) ?? clip
        let tip = shownClip.canvasPoint(ofClickAt: point, movie: movie)
            ?? CGPoint(x: shownClip.frame.midX, y: shownClip.frame.midY)
        let reach = Callout.reachShare * min(canvasSize.width, canvasSize.height)
        let way = Callout.direction(from: tip, in: shownClip.frame.standardized)
        let tail = CGPoint(x: tip.x + way.dx * reach, y: tip.y + way.dy * reach)

        let unit = min(canvasSize.width, canvasSize.height) / 1080
        var arrow = AnnotationContent(shape: .arrow, strokeWidth: max(2, 3 * unit), colorHex: colorHex,
                                      captionFontSize: max(12, 26 * unit))
        arrow.arrowheadStyle = .dot
        arrow.arrowheadScale = 0.8
        arrow.chipStyle = chip
        arrow.caption = text
        var callout = AnnotationBuilder.layer(content: arrow, from: tail, to: tip)
        callout.name = text.isEmpty ? "Callout" : text
        callout.time = LayerTime(inMS: start, outMS: end)
        var fade = PictureFade(inMS: Callout.inMS, outMS: Callout.outMS)
        fade.curve = .easeOut
        callout.pictureFade = fade
        callout.footagePin = FootagePin(clipID: id, point: point)

        materializeTracks()
        callout.trackID = addTrack(.video, at: 0, named: callout.name)
        layers.append(callout)
        restackByTracks()
        return callout.id
    }

    /// Pin a layer's tip to a spot of a recording, or let it go with nil.
    public mutating func setFootagePin(_ id: UUID, _ pin: FootagePin?) {
        updateLayer(id: id) { $0.footagePin = pin }
    }
}
