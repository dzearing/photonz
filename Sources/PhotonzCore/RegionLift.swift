import CoreGraphics
import Foundation

// Lift Out: a part of a recording floats forward off it, the way launch films
// isolate one card or one control (task
// `lift-a-part-of-the-app-out-of-the-recording-floa`).
//
// **The spotlight is the pick.** A spotlight already says "this area, over this
// stretch of time" and already dims and softens the rest, which is half of the
// shot. Lift Out turns that pick into the other half, so there is one picking
// gesture for both and nothing new to learn: draw a spotlight with the Lens
// tool, then Lift Out from its right-click menu or the Layer menu.
//
// What one lift adds, all ordinary layers a person can pick, key and delete:
//
// - **The lifted piece**: a copy of the recording under the spotlight, cut to
//   the spotlight's box and corners (`Layer.cropContent`), on a track just over
//   the spotlight and as long as it. It reads the same frame at the same moment
//   as the recording it came from, so it stays on the same place in the
//   footage, and it is silent so the sound is not doubled. It springs forward
//   (scale and depth, Ease out back) with a soft shadow and a thin glow round
//   its edge as it comes up, and settles back flat (Ease in out, which never
//   dips under the surface it lands on) as the spotlight ends.
// - **The hole**: a plain box the colour round the spot, under the spotlight,
//   so what is left on the surface while the piece is up is an empty spot and
//   never a second copy of the piece (the user, 2026-12-02).
// - The spotlight itself fades in and out with the lift, so the rest of the
//   picture dims and softens as the piece comes up.
//
// Two to five spotlights lifted together are an exploded view: each piece
// stands at its own depth, a beat after the one before, and the camera swings
// slowly round the set so the depths read.

/// The numbers a lift is built from.
public enum RegionLift {
    /// What the command is called, in every menu and for an agent.
    public static let title = "Lift Out"

    /// As many spotlights as lift together. Past five an exploded view is a
    /// pile, not a set of parts.
    public static let mostRegions = 5

    /// How much bigger a lifted piece is drawn at its height: enough to read as
    /// nearer, little enough that it still sits over the spot it left.
    public static let scalePercent: Double = 108

    /// How long the piece takes to come up and to settle back. Both are cut
    /// to a third of a short spotlight each, so a lift never stalls half way.
    public static let upMS = 550
    public static let downMS = 650

    /// How far apart, in time, the pieces of an exploded view start to rise.
    public static let staggerMS = 120

    /// How far the camera sways round an exploded view, each way, in degrees.
    public static let swayDegrees: Double = 5

    /// How many steps forward the piece `order` of an exploded view stands:
    /// 0.6, 1, 1.4... Spread from a step and three quarters apart, the third
    /// stood so near the camera at 3456 wide that it filled a quarter of the
    /// frame and went off its corner.
    static func explodedDepth(_ order: Int) -> Double { 0.6 + 0.4 * Double(order) }

    /// How dark the soft shadow under a lifted piece is at its height, and
    /// the glow round its edge, in percent.
    public static let shadowPercent: Double = 55
    public static let glowPercent: Double = 45
    /// The glow is white: a rim of light, not a colour of its own.
    public static let glowHex = "#FFFFFF"

    /// The colour a hole is filled with when nobody says.
    public static let fallbackHoleHex = "#202020"

    /// The shadow's softness and how far it falls, and the glow's width and
    /// softness, for a canvas `canvas` big: a 1080p frame gets 36, 18, 2 and 8.
    static func shadow(for canvas: CGSize) -> ShadowStyle {
        let k = unit(canvas)
        return ShadowStyle(radius: 36 * k, offset: CGSize(width: 0, height: 18 * k), opacity: 0)
    }

    static func glow(for canvas: CGSize) -> GlowEffect {
        let k = unit(canvas)
        return GlowEffect(colorHex: glowHex, radius: 8 * k, size: 2 * k, opacity: 0)
    }

    /// How far forward a lifted piece stands: one step of Pull Apart. Two,
    /// the distance a pulled out piece of a picture stands off its turned
    /// screen, carried a piece low in a flat frame 45 points off its spot at
    /// 1440 wide, so far that it read as moving rather than lifting.
    static func depth(for canvas: CGSize) -> Double {
        PullApart.spacing(for: canvas)
    }

    private static func unit(_ canvas: CGSize) -> CGFloat {
        max(0.25, min(canvas.width, canvas.height) / 1080)
    }

    /// How wide a band round a spot is read for the colour of the surface it
    /// sits on, in pixels of the picture read...
    public static let ringPixels = 4
    /// ...and how far out from the spot it starts. A box drawn round a pill or
    /// a card by hand lands on or just inside its edge, and the band read
    /// right against the box read the pill's own lighter rim: the hole came
    /// out a grey bar over a dark surface (lift walk, 2026-12-07).
    public static let ringGapPixels = 3

    /// The colour of the surface round `region` (pixels, top-left origin) in
    /// `rgba` (row-major, `width` by `height`, 8 bits a channel): the middle
    /// value of each channel over a thin band a little way outside it, so a
    /// label or an edge that touches the band does not tint the hole. Nil where the
    /// band falls wholly off the picture.
    public static func surroundingHex(rgba: [UInt8], width: Int, height: Int, region: CGRect) -> String? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        let inner = region.standardized.integral.insetBy(dx: -CGFloat(ringGapPixels), dy: -CGFloat(ringGapPixels))
        let outer = inner.insetBy(dx: -CGFloat(ringPixels), dy: -CGFloat(ringPixels))
        var reds: [UInt8] = [], greens: [UInt8] = [], blues: [UInt8] = []
        let x0 = max(0, Int(outer.minX)), x1 = min(width, Int(outer.maxX))
        let y0 = max(0, Int(outer.minY)), y1 = min(height, Int(outer.maxY))
        guard x0 < x1, y0 < y1 else { return nil }
        for y in y0..<y1 {
            for x in x0..<x1 {
                if x >= Int(inner.minX), x < Int(inner.maxX), y >= Int(inner.minY), y < Int(inner.maxY) { continue }
                let at = (y * width + x) * 4
                reds.append(rgba[at]); greens.append(rgba[at + 1]); blues.append(rgba[at + 2])
            }
        }
        guard !reds.isEmpty else { return nil }
        func middle(_ values: [UInt8]) -> UInt8 { values.sorted()[values.count / 2] }
        return String(format: "#%02X%02X%02X", middle(reds), middle(greens), middle(blues))
    }
}

extension PhotonzDocument {

    /// Why Lift Out does not apply to these spotlights, in words a person or
    /// an agent can act on, or nil when it does.
    public func liftOutRefusal(lensIDs: [UUID]) -> String? {
        guard !lensIDs.isEmpty else { return "pick a spotlight first." }
        guard lensIDs.count <= RegionLift.mostRegions else {
            return "at most \(RegionLift.mostRegions) spotlights lift together."
        }
        guard hasTime else { return "Lift Out works on a video; on a picture, Pull Out a rebuilt piece." }
        for id in lensIDs {
            guard let lens = layer(id: id), let content = lens.lens, content.adjustment == .spotlight else {
                return "Lift Out lifts the area of a spotlight. Draw one with the Lens tool's Spotlight first."
            }
            guard lens.time != nil else { return "\(lens.name) has no stretch of time to lift over." }
            guard let source = liftSource(forLens: id) else {
                return "there is no recording or picture under \(lens.name) to lift."
            }
            if let reason = Self.liftSourceRefusal(source) { return reason }
        }
        return nil
    }

    /// Whether Lift Out applies to these spotlights.
    public func canLiftOut(lensIDs: [UUID]) -> Bool { liftOutRefusal(lensIDs: lensIDs) == nil }

    /// The recording or picture a spotlight would lift a piece of: the top one
    /// under the middle of its box, below it in the stack, on screen as the
    /// spotlight starts. Nil where there is none.
    public func liftSource(forLens id: UUID) -> Layer? {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return nil }
        let lens = layers[index]
        let middle = CGPoint(x: lens.frame.midX, y: lens.frame.midY)
        let at = lens.time?.inMS ?? 0
        for below in layers[..<index].reversed() {
            guard below.isVisible, below.imageRef != nil, below.lens == nil, !below.isGroup,
                  below.frame.standardized.contains(middle) else { continue }
            if let time = below.time, !time.contains(ms: at) { continue }
            return below
        }
        return nil
    }

    /// Why a piece cannot be cut out of `source` so that it stays on its spot,
    /// or nil when it can. A recording that moves, turns or is drawn inside a
    /// frame of its own would leave the piece behind.
    static func liftSourceRefusal(_ source: Layer) -> String? {
        let moving: Set<MotionProperty> = [.position, .scale, .rotation, .rotationX, .rotationY, .depth,
                                           .cropLeft, .cropTop, .cropRight, .cropBottom]
        if (source.motions ?? []).contains(where: { moving.contains($0.property) }) {
            return "\(source.name) moves on its own keys, so a piece lifted off it would not stay on its spot."
        }
        if !source.transform.isIdentity || source.turn3D != nil || source.reshape != nil {
            return "\(source.name) is turned or reshaped; Lift Out cuts from a recording lying flat."
        }
        if source.zoomWindow != nil || !(source.zooms ?? []).isEmpty {
            return "\(source.name) zooms in, so a piece lifted off it would not stay on its spot."
        }
        if source.framing != nil || source.device != nil || source.merged != nil {
            return "\(source.name) is drawn inside a frame of its own; Lift Out cuts from a plain recording."
        }
        return nil
    }

    /// Lift Out: every spotlight in `lensIDs` lifts the piece of the recording
    /// under it forward for as long as it lasts, leaving a hole the colour in
    /// `holeHexes` (by spotlight) behind. Several are an exploded view. Returns
    /// the lifted pieces' ids, in the order of `lensIDs`; nothing changes, and
    /// nothing is returned, where `liftOutRefusal` has a reason.
    @discardableResult
    public mutating func liftOut(lensIDs: [UUID], holeHexes: [UUID: String] = [:]) -> [UUID] {
        guard liftOutRefusal(lensIDs: lensIDs) == nil else { return [] }
        materializeTracks()
        var lifted: [UUID] = []
        let exploded = lensIDs.count > 1
        for (order, lensID) in lensIDs.enumerated() {
            guard let made = liftOne(lensID: lensID, holeHex: holeHexes[lensID] ?? RegionLift.fallbackHoleHex,
                                     order: order, exploded: exploded, of: lensIDs.count) else { continue }
            lifted.append(made)
        }
        // An exploded view: the spotlights would dim each other's pieces, so
        // they share the dimming out between them, and the camera swings
        // slowly round the set so the depths read.
        if exploded {
            shareTheDimming(lensIDs)
            if let first = lensIDs.compactMap({ layer(id: $0)?.time }).min(by: { $0.inMS < $1.inMS }) {
                let end = lensIDs.compactMap { layer(id: $0)?.time?.outMS }.max() ?? first.outMS
                swayRound(fromMS: first.inMS, toMS: end)
            }
        }
        return lifted
    }

    private mutating func liftOne(lensID: UUID, holeHex: String, order: Int, exploded: Bool, of count: Int) -> UUID? {
        guard let lens = layer(id: lensID), let span = lens.time, let source = liftSource(forLens: lensID) else { return nil }
        let region = lens.frame.standardized.intersection(source.frame.standardized)
        guard !region.isNull, region.width >= 1, region.height >= 1 else { return nil }

        // The piece: the recording, cut to the spotlight's box, over its stretch.
        guard var piece = Self.liftedPiece(of: source, region: region, span: span) else { return nil }
        piece.style.cornerRadii = lens.style.cornerRadii
        piece.style.shadows = [RegionLift.shadow(for: canvasSize)]
        piece.style.effects.append(.glow(RegionLift.glow(for: canvasSize)))

        // The hole: the colour round the spot, the spotlight's shape.
        var box = AnnotationContent(shape: .rectangle, strokeWidth: 0, start: .zero,
                                    end: CGPoint(x: region.width, y: region.height))
        box.fill = Paint(hex: holeHex)
        box.cornerRadii = lens.style.cornerRadii
        var hole = Layer(name: "Behind \(piece.name)", content: .annotation(box), frame: region)
        hole.time = LayerTime(inMS: span.inMS, outMS: span.outMS)

        // In the stack: the hole right under the spotlight, the piece right
        // over it, each on a track of its own there.
        // The tracks are made first and each layer goes straight onto its
        // own: a layer added with no track is given one by the layout, and
        // moving it off that afterwards left the layout's one behind, empty.
        materializeTracks()
        if let track = trackID(ofClip: lensID), let row = tracks.firstIndex(where: { $0.id == track }) {
            piece.trackID = addTrack(.video, at: row, named: piece.name)
            if let below = tracks.firstIndex(where: { $0.id == track }) {
                hole.trackID = addTrack(.video, at: below + 1, named: hole.name)
            }
        }
        guard let lensIndex = layers.firstIndex(where: { $0.id == lensID }) else { return nil }
        layers.insert(piece, at: lensIndex + 1)
        layers.insert(hole, at: lensIndex)
        restackByTracks()

        // The move: up on a spring, held, and settled back flat.
        let length = span.outMS - span.inMS
        let up = min(RegionLift.upMS, length / 3)
        let down = min(RegionLift.downMS, length / 3)
        let start = span.inMS + min(order * RegionLift.staggerMS, max(0, length / 3 - up))
        let top = start + up
        let leave = max(top, span.outMS - down)
        let end = span.outMS
        let depth = RegionLift.depth(for: canvasSize) * (exploded ? RegionLift.explodedDepth(order) : 1)
        func rise(_ property: MotionProperty, rest: Double, height: Double, on id: UUID) {
            _ = agentSetKeys(AgentSetKeys(layer: id.uuidString, property: property, keys: [
                AgentKey(atMS: start, value: .number(rest), curve: .easeOutBack),
                AgentKey(atMS: top, value: .number(height)),
                AgentKey(atMS: leave, value: .number(height), curve: .easeInOut),
                AgentKey(atMS: end, value: .number(rest)),
            ]))
        }
        rise(.scale, rest: 100, height: RegionLift.scalePercent, on: piece.id)
        rise(.depth, rest: 0, height: depth, on: piece.id)
        // Seen through a camera with perspective, a piece coming forward also
        // drifts away from the middle of the frame, and one near an edge went
        // off it. So it moves toward the middle by exactly as much, on the
        // same curve, and comes up over its own spot.
        let drift = Self.liftDrift(of: region, depth: depth, camera: camera, canvas: canvasSize)
        if drift != .zero {
            let rest = region.origin
            let up = CGPoint(x: rest.x + drift.x, y: rest.y + drift.y)
            _ = agentSetKeys(AgentSetKeys(layer: piece.id.uuidString, property: .position, keys: [
                AgentKey(atMS: start, value: .point(rest), curve: .easeOutBack),
                AgentKey(atMS: top, value: .point(up)),
                AgentKey(atMS: leave, value: .point(up), curve: .easeInOut),
                AgentKey(atMS: end, value: .point(rest)),
            ]))
        }
        rise(.shadowOpacity, rest: 0, height: RegionLift.shadowPercent, on: piece.id)
        rise(.glowOpacity, rest: 0, height: RegionLift.glowPercent, on: piece.id)
        // The rest dims as the piece comes up, unless the spotlight already
        // fades by keys of its own.
        if lens.keyedMotion(.opacity) == nil {
            let full = lens.style.opacity * 100
            _ = agentSetKeys(AgentSetKeys(layer: lensID.uuidString, property: .opacity, keys: [
                AgentKey(atMS: span.inMS, value: .number(0), curve: .easeOut),
                AgentKey(atMS: span.inMS + up, value: .number(full)),
                AgentKey(atMS: leave, value: .number(full), curve: .easeInOut),
                AgentKey(atMS: end, value: .number(0)),
            ]))
        }
        return piece.id
    }

    /// How far a piece over `region` moves on the canvas so that, `depth`
    /// nearer the camera, its middle is seen where it was: toward the middle of
    /// the frame by the share of the way to the eye it came. Nought for a
    /// camera with no perspective, where nearer is not bigger or further out.
    static func liftDrift(of region: CGRect, depth: Double, camera: SceneCamera?, canvas: CGSize) -> CGPoint {
        let projection = Projection3D(camera: camera, canvas: canvas)
        guard projection.hasPerspective else { return .zero }
        let eye = projection.eyeDistance - projection.offset.z
        guard eye.isFinite, eye > depth + Projection3D.nearest else { return .zero }
        let middleX = Double(projection.centre.x) + projection.offset.x
        let middleY = Double(projection.centre.y) + projection.offset.y
        let share = depth / eye
        return CGPoint(x: (middleX - Double(region.midX)) * share, y: (middleY - Double(region.midY)) * share)
    }

    /// A copy of `source` cut to `region` (canvas points) for the stretch
    /// `span`, reading the same frame at every moment of it, silent, with
    /// none of the source's own pointer, clicks or looks on it.
    static func liftedPiece(of source: Layer, region: CGRect, span: LayerTime) -> Layer? {
        var piece = source.duplicated()
        piece.name = "\(source.name) lifted"
        piece.cropContent(to: region)
        guard piece.crop != nil else { return nil }
        // What the recording carries that is not the picture stays on the
        // recording: a second pointer, a second click ring or a second sound
        // would be a copy, not a lift.
        piece.motions = nil
        piece.addedClicks = nil
        piece.clickEffect = nil
        piece.keycaps = nil
        piece.pointer = nil
        piece.pieceMoves = nil
        piece.zooms = nil
        piece.trackID = nil
        piece.soundTrackID = nil
        piece.setSoundLevel(AudioLevel(gain: 0))
        piece.style.effects.removeAll { [.shadow, .glow, .border].contains($0.kind) }
        piece.style.opacity = 1
        // Over the spotlight's stretch only, every moment showing the frame
        // the recording shows then.
        if let time = source.time, source.isClip {
            guard span.inMS >= time.inMS, var session = ClipTrimSession(layer: piece) else { return nil }
            let opened = session.openedInMS
            session.dragIn(toMS: opened + (span.inMS - time.inMS))
            session.dragOut(toMS: opened + (min(span.outMS, time.outMS) - time.inMS))
            if session.isChanged {
                guard var trimmed = session.applied(to: piece), let cut = trimmed.time else { return nil }
                trimmed.time = cut.moved(toInMS: span.inMS)
                piece = trimmed
            }
        } else {
            piece.time = LayerTime(inMS: span.inMS, outMS: span.outMS)
        }
        return piece
    }

    /// The camera sways slowly round the set, `RegionLift.swayDegrees` one
    /// way and back through to the other, and is where it started by the end.
    /// The stock orbit swings twenty degrees one way and stays there, which
    /// carried a piece lifted near the edge out of the frame and left the shot
    /// turned after the pieces had landed.
    private mutating func swayRound(fromMS start: Int, toMS end: Int) {
        guard hasKeyClock, end - start >= 4 else { return }
        let swing = cameraValue(.cameraSwing, atDocumentTimeMS: start) ?? 0
        let third = (end - start) / 3
        writeCameraKeys(.cameraSwing, [
            (start, swing, .easeInAndOut),
            (start + third, swing - RegionLift.swayDegrees, .easeInAndOut),
            (end - third, swing + RegionLift.swayDegrees, .easeInAndOut),
            (end, swing, .easeInAndOut),
        ])
    }

    /// Spotlights stacked dim each other's pieces twice over, so for an
    /// exploded view each takes the share of the first's dimming that makes
    /// them all together dim the rest as much as the first did alone, and only
    /// the first softens.
    private mutating func shareTheDimming(_ ids: [UUID]) {
        guard let first = ids.first.flatMap({ layer(id: $0)?.lens }) else { return }
        let share = 1 - pow(1 - Double(first.spotlightDim), 1 / Double(ids.count))
        for (index, id) in ids.enumerated() {
            updateLayer(id: id) { layer in
                guard var lens = layer.lens else { return }
                lens.setSpotlightDim(CGFloat(share))
                if index > 0 { lens.setSpotlightBlur(0) }
                layer.content = .lens(lens)
            }
        }
    }
}
