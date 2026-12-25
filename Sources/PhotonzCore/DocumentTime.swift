import CoreGraphics
import Foundation

// Time in the document (`docs/design/video-surface.md` §2).
//
// The whole model is two sentences: **a document may have a duration, and a
// layer may have an in and an out.** Everything a timeline needs follows from
// those and nothing else is invented here — there is no clip object, no track
// object and no media object, because a clip is a layer that happens to occupy
// time and a track is the layers list turned on its side.
//
// What is deliberately NOT here, so the siblings can be built without reopening
// this: transitions, audio lanes, captions and keyframes. Each of them will
// push back on the model, and the model is right when they can be added without
// it changing shape.
//
// Two clocks live in the app now and keeping them apart is the point of this
// file. An ICON repeats: `MotionTiming` is measured from the top of a lap and
// wraps, and the lap has room past it for a bar to overrun into. A DOCUMENT
// finishes: a `LayerTime` is measured from the first frame, nothing wraps, and
// there is nothing past the last frame to draw. `MotionStrip.swift` said the
// two could not share a ruler before either existed, and they still cannot.

/// The stretch of the document's timeline one layer occupies: a point where it
/// starts and a point where it ends, in milliseconds from the first frame.
///
/// **No pixels, ever.** A clip is a layer whose content is a reference and
/// whose time is this, so cutting a recording into pieces copies nothing and
/// throwing a piece away throws away no frames — the same bargain
/// `VideoCutList` already strikes, said in the document's own units.
public struct LayerTime: Hashable, Codable, Sendable {

    /// The shortest stretch there is: one frame. A layer occupying no time is
    /// a bar of no width, which is a bar nobody can take hold of again once
    /// they let go, and one shorter than a frame is never on screen at all.
    /// Until 2026-09-26 this was ten milliseconds, and a rectangle's end
    /// dragged past its start left a bar a pixel wide that read as gone
    /// (`a-shape-s-bar-never-vanishes-from-its-track-and`).
    public static let shortestMS = MovieRef.frameStepMS

    /// When the layer arrives, never before the document's own first frame.
    public private(set) var inMS: Int
    /// When it goes. Always at least `shortestMS` after the in.
    public private(set) var outMS: Int

    /// Where inside the layer's OWN source this stretch reads from.
    ///
    /// Nought for anything that is simply placed in time — a title, a shape, an
    /// adjustment. For a piece of a recording it is where in the file that
    /// piece starts, which is what makes trimming reversible: the media either
    /// side is still there, it is merely not being played.
    public private(set) var sourceInMS: Int

    /// How long that source runs for, where there is a source at all. With it
    /// the strip can draw what a trim left OUTSIDE the clip, which is what
    /// keeps a video trim as non-destructive as everything else in the app.
    public private(set) var sourceLengthMS: Int?

    public init(inMS: Int, outMS: Int, sourceInMS: Int = 0, sourceLengthMS: Int? = nil) {
        let start = max(0, inMS)
        self.inMS = start
        self.outMS = max(outMS, start + Self.shortestMS)
        self.sourceInMS = max(0, sourceInMS)
        self.sourceLengthMS = sourceLengthMS.map { max(0, $0) }
    }

    /// How long the layer is on screen for.
    public var lengthMS: Int { outMS - inMS }

    /// Whether this stretch holds a moment.
    ///
    /// Half open: the out is the first moment the layer is NOT there, so two
    /// clips meeting at the same millisecond never both draw on that frame.
    public func contains(ms: Int) -> Bool { ms >= inMS && ms < outMS }

    /// How much source there is before the in point, which is what a trim from
    /// the left put out of play.
    public var spareBeforeMS: Int { sourceLengthMS == nil ? 0 : sourceInMS }

    /// How much source there is after the out point.
    public var spareAfterMS: Int {
        guard let sourceLengthMS else { return 0 }
        return max(0, sourceLengthMS - (sourceInMS + lengthMS))
    }

    /// The same stretch starting somewhere else: the length and the place it
    /// reads from its source both come along, which is what sliding a clip
    /// along the timeline means.
    public func moved(toInMS ms: Int) -> LayerTime {
        let start = max(0, ms)
        return LayerTime(inMS: start, outMS: start + lengthMS,
                         sourceInMS: sourceInMS, sourceLengthMS: sourceLengthMS)
    }

    /// The in dragged, with the out staying put.
    public func withIn(_ ms: Int) -> LayerTime {
        let start = min(max(0, ms), outMS - Self.shortestMS)
        // Pulling the in later reads later into the source by exactly as much,
        // which is how the frames stay where they were rather than sliding.
        return LayerTime(inMS: start, outMS: outMS,
                         sourceInMS: sourceInMS + (start - inMS),
                         sourceLengthMS: sourceLengthMS)
    }

    /// The out dragged, with the in staying put.
    public func withOut(_ ms: Int) -> LayerTime {
        LayerTime(inMS: inMS, outMS: max(ms, inMS + Self.shortestMS),
                  sourceInMS: sourceInMS, sourceLengthMS: sourceLengthMS)
    }

    private enum CodingKeys: String, CodingKey {
        case inMS, outMS, sourceInMS, sourceLengthMS
    }

    /// A stretch that is simply a place in time writes two numbers. The two
    /// about its source are only written where there is one, so a title on a
    /// timeline never carries a recording's bookkeeping.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(inMS, forKey: .inMS)
        try c.encode(outMS, forKey: .outMS)
        if sourceInMS != 0 { try c.encode(sourceInMS, forKey: .sourceInMS) }
        if let sourceLengthMS { try c.encode(sourceLengthMS, forKey: .sourceLengthMS) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(inMS: try c.decode(Int.self, forKey: .inMS),
                  outMS: try c.decode(Int.self, forKey: .outMS),
                  sourceInMS: try c.decodeIfPresent(Int.self, forKey: .sourceInMS) ?? 0,
                  sourceLengthMS: try c.decodeIfPresent(Int.self, forKey: .sourceLengthMS))
    }
}

// MARK: - What a layer says about time

extension Layer {

    /// Whether this layer occupies a stretch of the document's time, which is
    /// the one question that decides whether its row on the strip is a bar or
    /// a heading.
    public var occupiesTime: Bool { time != nil }

    /// Whether this layer or anything inside it occupies time.
    public var occupiesTimeInside: Bool {
        occupiesTime || (group?.children.contains { $0.occupiesTimeInside } ?? false)
    }

    /// Whether this layer is drawn at a moment: inside its own stretch, or at
    /// every moment where it has none. A background has no in and no out and is
    /// on screen the whole way through, which is the case that makes deleting
    /// the layers list impossible (`video-surface.md` §3).
    public func isOnScreen(atTimeMS ms: Int) -> Bool {
        guard let time else { return true }
        return time.contains(ms: ms) && !isPictureHidden(atTimeMS: ms)
    }

    /// Whether the piece playing at this moment has had its picture taken off
    /// (Hide Picture for Section, `RangeSection.swift`). Its sound plays on;
    /// only the drawing, and a click on it, go.
    public func isPictureHidden(atTimeMS ms: Int) -> Bool {
        guard let cuts, cuts.hidesAnyPicture, let time,
              let index = cuts.pieceIndex(atMS: ms - time.inMS) else { return false }
        return cuts.piece(at: index)?.pictureHidden == true
    }
}

// MARK: - What a document says about time

extension PhotonzDocument {

    /// Whether this document has time in it at all: somebody wrote a duration
    /// down, or something in it occupies a stretch.
    ///
    /// False for every document anybody has today, which is what makes the
    /// timeline appear for a recording and for nothing else.
    public var hasTime: Bool {
        durationMS != nil || layers.contains { $0.occupiesTimeInside }
    }

    /// How long the document runs for: the duration written down, else as long
    /// as the last thing in it leaves, else nothing.
    ///
    /// A duration you can write down is not the same as one read off the
    /// layers, and both are needed. Read off the layers, a document could never
    /// hold on a frame after its last clip, because the moment the clip ended
    /// so would the document.
    public var documentDurationMS: Int {
        if let durationMS { return durationMS }
        return allLayers.compactMap { $0.time?.outMS }.max() ?? 0
    }

    /// The length the strip's ruler measures: the document's own duration
    /// where it has one, and one lap of the motion where it does not.
    ///
    /// The two are never added together and never averaged. A document that
    /// finishes is measured by when it finishes; an icon that repeats is
    /// measured by its lap.
    public var timelineLengthMS: Int {
        hasTime ? documentDurationMS : motionCycleLengthMS
    }

    /// The last moment there is a picture at. Asking for the frame AT the
    /// duration is asking for one past the last one there is, and an empty
    /// final frame reads as the video having broken rather than as the video
    /// having ended.
    public var lastDrawableTimeMS: Int { max(0, documentDurationMS - 1) }

    /// **The whole picture as it looks at a moment of the document's own
    /// clock**: everything outside its stretch taken off screen, and everything
    /// that moves sampled there.
    ///
    /// This is what the renderer composites for a frame of video, and it needs
    /// nothing of the renderer's to work out — it hands back an ordinary
    /// document, which the renderer has always known how to draw. The document
    /// itself is untouched, exactly as `moved(toMotionTimeMS:)` leaves it: the
    /// layer you can still drag is the one you drew.
    ///
    /// A document with no time in it is left to the motion path it has always
    /// taken, so nothing about a still picture or an icon changes.
    ///
    /// `framesInHand` is what the window has already read of each recording.
    /// Given, a clip whose frame is still being read shows the newest frame
    /// that has been, rather than nothing (`MovieFramesInHand.swift`). Left
    /// out, every clip points at exactly the frame at the moment, which is
    /// what an export wants: it waits for each frame it writes.
    public func drawn(atTimeMS ms: Int, framesInHand: MovieFramesInHand? = nil) -> PhotonzDocument {
        RoomyStack.run(for: self) {
            drawnWithRoom(atTimeMS: ms, framesInHand: framesInHand)
        }
    }

    /// `drawn`, once it has room for the document's groups (`RoomyStack`).
    private func drawnWithRoom(atTimeMS ms: Int, framesInHand: MovieFramesInHand?) -> PhotonzDocument {
        // ...and, last, the camera keeps every line being read in focus and
        // unsmeared (`WordsInFocus.swift`).
        drawnAsKeyed(atTimeMS: ms, framesInHand: framesInHand).keepingWordsSharp()
    }

    /// The moment exactly as its keys have it, before the camera is told to
    /// keep the words being read sharp: what a step that keys the lens reads
    /// (Focus on This opens from the lens as keyed, not as drawn).
    func drawnAsKeyed(atTimeMS ms: Int, framesInHand: MovieFramesInHand? = nil) -> PhotonzDocument {
        guard hasTime else { return moved(toMotionTimeMS: ms) }
        let moment = min(max(0, ms), lastDrawableTimeMS)
        var shown = self
        // What is off screen then is switched off and otherwise left alone,
        // in the one copy of the list this makes: with a hundred clips ten of
        // which are on, working every one of them out, its title's parts and
        // all, and copying the list again at each step below, was two thirds
        // of what drawing a moment cost the main thread (2026-11-24). Except
        // a clip a transition borrows, whose look is drawn, and any under a
        // mask, which may be cut to one that is off.
        let working = layersWorkedOut(atTimeMS: moment)
        for index in shown.layers.indices {
            if working[index] {
                shown.layers[index] = shown.layers[index].shownTree(atTimeMS: moment, framesInHand: framesInHand)
            } else {
                shown.layers[index].isVisible = false
            }
        }
        // A clip shown on a 3D model's screen plays there even when its own
        // layer is hidden, which is how it is usually set up: the recording
        // is seen only on the laptop (`ModelLayer.swift`).
        shown.playScreenSources(of: self, atTimeMS: moment, framesInHand: framesInHand)
        // A track switched off, or outsoloed, takes its clips off screen the
        // way their own stretch ending does (`DocumentTracks.swift`).
        let offTrack = layersOffScreenByTrack()
        if !offTrack.isEmpty {
            for index in shown.layers.indices where offTrack.contains(shown.layers[index].id) {
                shown.layers[index].isVisible = false
            }
        }
        // In a document that finishes, the lap IS the document: four seconds in
        // is four seconds in, never four seconds modulo something.
        let cycle = max(1, documentDurationMS)
        // A chart with more than one set of numbers is laid out from the
        // numbers of this moment, before its keys are read
        // (`ChartData.swift`).
        if hasChartSets {
            shown.layers = shown.layers.map { chartsShown($0, atDocumentTimeMS: moment) }
        }
        for index in shown.layers.indices where working[index] {
            shown.layers[index] = shown.layers[index].movedTree(atDocumentTimeMS: moment, documentCycleMS: cycle)
        }
        // ...and the camera is where its keys have it, on the same clock
        // (`SceneCamera.shown`).
        shown.camera = camera?.shown(atMS: moment, cycleMS: cycle)
        // ...and the light (`SceneLight.shown`).
        shown.light = light?.shown(atMS: moment, cycleMS: cycle)
        // ...and whatever wears a trail or a burst is told where it has been
        // (`SparksEffect.swift`).
        shown = withSparksShown(shown, atMS: moment) {
            layers[$0].movedTree(atDocumentTimeMS: $1, documentCycleMS: cycle)
        }
        // ...and anything under a motion blur that moved while the shutter was
        // open is told where it went (`MotionSmear.swift`). Straight after the
        // motions, which is what it measures.
        if hasMotionBlur || camera?.motions != nil || camera?.flight != nil {
            shown.layers = withMotionSmears(shown.layers, atMS: moment, cycleMS: cycle)
            shown.camera?.frameSmear = frameSmear(atMS: moment, cycleMS: cycle)
        }
        // ...and the parts a match cut carries between two pages stand in
        // their settled look while it carries them (`MatchCutTransitions.swift`).
        shown.layers = withMatchCutPagesHeld(shown.layers, atMS: moment, cycleMS: cycle)
        // ...and a layer faded at either end of its bar is drawn as far up as
        // the fade is (`PictureFade.swift`). After the motions, so the fade
        // takes down whatever opacity its keys left it at.
        if hasPictureFades {
            for index in shown.layers.indices where working[index]
                && (shown.layers[index].pictureFade != nil || shown.layers[index].isGroup) {
                shown.layers[index] = shown.layers[index].withPictureFadeShown(atDocumentTimeMS: moment)
            }
        }
        // ...and a framed card wears a window's thin rim where its look or a
        // person says so (`RecordingFraming.swift`). Before the zooms, so a
        // card grown to fill the frame can take it off again.
        if shown.layers.contains(where: \.wearsFramingRim) {
            for index in shown.layers.indices where working[index] {
                shown.layers[index] = shown.layers[index].withFramingRimShown()
            }
        }
        // ...and a clip inside a zoom shows the part of its picture the zoom
        // is on (`ClipZoom.swift`): its box stays put, the picture in it moves.
        if hasZooms {
            for index in shown.layers.indices where working[index] {
                shown.layers[index] = shown.layers[index].withZoomShown(atDocumentTimeMS: moment, origin: .zero,
                                                                        canvas: canvasSize)
            }
        }
        // ...and a blurred backdrop draws a soft copy of each framed recording
        // over itself (`RecordingFraming.swift`). After the zooms, which
        // index the layers as they were (the copy never takes the zoom's
        // window, so it is the whole picture), and before the transitions,
        // so a move in depth shows it behind the cards.
        if shown.layers.contains(where: { $0.backdrop?.blursClips == true }) {
            shown.layers = withBlurredBackdropsShown(shown.layers)
        }
        // ...and a clip that shows its clicks draws the effect of each one
        // playing now over itself (`ClickEffect.swift`). After the zoom, so a
        // click lands where it is in the zoomed picture.
        if hasClickEffects {
            shown.layers = shown.layers.flatMap { $0.withClickEffectsDrawn(atDocumentTimeMS: moment) }
        }
        // ...and a pointer draws the ring of a click playing now under itself
        // (`PointerRig.swift`), the same way.
        if hasPointers {
            shown.layers = shown.layers.flatMap { $0.withPointerRingsDrawn(atDocumentTimeMS: moment) }
        }
        // ...and a clip that shows its shortcuts draws the keycaps of each one
        // up now over itself (`Keycaps.swift`), the same way.
        if hasKeycaps {
            shown.layers = shown.layers.flatMap { $0.withKeycapsDrawn(atDocumentTimeMS: moment) }
        }
        // ...and a callout pinned to a spot of a recording is slid onto it as
        // the clip shows it now, zoomed or lifted (`FootagePin.swift`). After
        // the zooms, the motions and the fades, which it reads.
        if hasFootagePins {
            shown.layers = Self.withFootagePinsShown(shown.layers, atDocumentTimeMS: moment)
        }
        // ...and a cut with a transition on it puts a second picture on screen
        // beside the first, or a panel of colour over it
        // (`ClipTransitions.swift`). Last, so a layer told to fade over the
        // shot is faded and THEN dissolved, rather than the dissolve being
        // overwritten by the fade.
        // Only a clip mid-transition, or something holding one, can change.
        if shown.layers.indices.contains(where: { shown.layers[$0].mayDrawATransition(atTimeMS: moment) }) {
            var drawnSoFar: [Layer] = []
            var pictureUnder = false
            for layer in shown.layers {
                drawnSoFar += layer.withTransitionDrawn(atTimeMS: moment, framesInHand: framesInHand,
                                                        projection: projection,
                                                        canvas: pictureUnder ? nil : canvasSize)
                pictureUnder = pictureUnder || layer.drawsAPicture
            }
            shown.layers = drawnSoFar
        }
        // ...and so does a cut between two clips (`EditPointTransitions.swift`),
        // which carries out with it whatever else ends on that cut, and in
        // whatever starts on it (`TransitionCarry.swift`).
        if hasEditPointTransitions {
            shown = withTransitionCarryShown(shown, atMS: moment)
            shown = withEditPointTransitionsDrawn(shown, atMS: moment, framesInHand: framesInHand)
        }
        // ...and clips merged into one show the clips they hold, drawn at the
        // moment of their own clock this one lands on (`MergedClip.swift`).
        // Last, so nothing above samples what they hold on the wrong clock.
        guard hasMergedClips else { return shown }
        func mergedShown(_ layer: Layer) -> Layer {
            // A dissolve draws its two shots in a card of their own
            // (`Layer.crossFaded`), and a merged clip in it is still one.
            if layer.isGroup, layer.isLocked, layer.children.contains(where: { $0.merged != nil }) {
                var card = layer
                card.children = layer.children.map(mergedShown)
                return card
            }
            guard layer.merged != nil, layer.isVisible,
                  let inner = layer.clipMoment(atTimeMS: moment)?.sourceMS else { return layer }
            var drawn = layer
            drawn.content = layer.mergedContent(atInnerMS: inner, canvasSize: canvasSize,
                                                pixelScale: pixelScale, framesInHand: framesInHand)
            return drawn
        }
        shown.layers = shown.layers.map(mergedShown)
        return shown
    }
}

extension PhotonzDocument {

    /// Which of the layers a moment has to work out (`drawn(atTimeMS:)`), in
    /// the order they stand: the ones on screen then, any something on screen
    /// is drawn out of, and any whose keys or parts move, since where they
    /// stand is read off the drawn document past their end too.
    private func layersWorkedOut(atTimeMS ms: Int) -> [Bool] {
        if treeFacts.mattes { return Array(repeating: true, count: layers.count) }
        let borrowed = hasEditPointTransitions ? Set(editPointMoments(atMS: ms).map(\.borrowed)) : []
        // What each layer says whatever the moment, kept with the document:
        // asked on every step of the playhead.
        let plan = derived.answer(\.workPlan) {
            layers.indices.map { index -> DocumentDerived.WorkedOut in
                if layers[index].time == nil || layers[index].isGroup || !(layers[index].motions ?? []).isEmpty {
                    return .always
                }
                guard let time = layers[index].time else { return .always }
                return .from(time.inMS, to: time.outMS)
            }
        }
        return plan.indices.map { index in
            switch plan[index] {
            case .always: true
            case .from(let start, let end):
                (ms >= start && ms < end && layers[index].isOnScreen(atTimeMS: ms))
                    || (!borrowed.isEmpty && borrowed.contains(layers[index].id))
            }
        }
    }

    /// The document with everything that is not on screen at `ms` hidden and
    /// nothing else changed: what the canvas clicks against, so a caption or
    /// a title still to come never takes a click meant for what is showing.
    public func hidingWhatIsOffScreen(atTimeMS ms: Int) -> PhotonzDocument {
        guard hasTime else { return self }
        let moment = min(max(0, ms), lastDrawableTimeMS)
        // Each layer changed where it stands in one copy of the list: this is
        // asked on every step of the playhead.
        func hide(_ list: inout [Layer]) {
            for index in list.indices {
                if !list[index].isOnScreen(atTimeMS: moment) { list[index].isVisible = false }
                guard list[index].isVisible, list[index].isGroup else { continue }
                var children = list[index].children
                hide(&children)
                list[index].children = children
            }
        }
        var shown = self
        var list = layers
        hide(&list)
        shown.layers = list
        return shown
    }
}

extension Layer {

    /// Whether `withTransitionDrawn` can change this layer at a moment.
    fileprivate func mayDrawATransition(atTimeMS ms: Int) -> Bool {
        guard isVisible else { return false }
        return isGroup || (movie != nil && clipMoment(atTimeMS: ms)?.isMidTransition == true)
    }

    /// This layer and everything inside it, with whatever is not on screen at
    /// this moment hidden. A layer already hidden by hand stays hidden: the
    /// timeline decides when something COULD be on screen, and the eye in the
    /// layers list still decides whether it is.
    /// `parentOriginMS` is the moment the clock of the thing this layer is
    /// inside reads nought, nil at the top: what a part's own stretch is
    /// written on (`LayerPartTime.swift`).
    func shownTree(atTimeMS ms: Int, framesInHand: MovieFramesInHand? = nil,
                   captionLook: CaptionLook? = nil, parentOriginMS: Int? = nil) -> Layer {
        var shown = self
        if !isOnScreen(atTimeMS: ms) { shown.isVisible = false }
        if time == nil, let part = partTime, let origin = parentOriginMS,
           !part.contains(clockMS: ms - origin) {
            shown.isVisible = false
        }
        // ...and whatever IS on screen and plays a recording shows the frame
        // this moment lands on, which is the whole of "what is drawn at a
        // moment is what the renderer composites for that moment"
        // (`MovieClip.swift`).
        if shown.isVisible { shown = shown.playing(atTimeMS: ms, framesInHand: framesInHand) }
        // ...and a caption lights the word being said (`CaptionLook.swift`).
        // A Captions layer's look is what says how its words move.
        if shown.isVisible, shown.isCaption {
            shown = shown.withSpokenWordLit(atTimeMS: ms, look: captionLook)
        }
        if shown.isGroup {
            let look = captionsLook ?? captionLook
            let origin = time.map { $0.inMS - $0.sourceInMS }
                ?? ((parentOriginMS ?? 0) + (partTime?.shiftMS ?? 0))
            shown.children = children.map {
                $0.shownTree(atTimeMS: ms, framesInHand: framesInHand, captionLook: look,
                             parentOriginMS: origin)
            }
        }
        return shown
    }
}

// MARK: - A recording, said in the document's units

extension VideoCutList {

    /// How long the kept pieces run for, in the document's own milliseconds.
    public var documentDurationMS: Int { VideoCutList.ms(timelineDuration) }

    /// The recording's pieces as stretches of a document's timeline: one per
    /// kept piece, laid back to back with no gaps, each remembering where in
    /// the file it came from.
    ///
    /// This is the projection that lets the recording window and a document
    /// made of clip layers agree about time without either owning the other's
    /// arithmetic. It is lossless in the direction that matters: from the
    /// stretches alone, every piece's place in the source file comes back.
    public func layerTimes() -> [LayerTime] {
        let source = VideoCutList.ms(sourceDuration)
        var times: [LayerTime] = []
        var cursor = 0
        for piece in pieces {
            let length = VideoCutList.ms(piece.end) - VideoCutList.ms(piece.start)
            times.append(LayerTime(inMS: cursor, outMS: cursor + length,
                                   sourceInMS: VideoCutList.ms(piece.start),
                                   sourceLengthMS: source))
            cursor += length
        }
        return times
    }

    /// Seconds to whole milliseconds, rounded once and in one place so the
    /// timeline and the source never disagree by a frame's worth of drift.
    static func ms(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite else { return 0 }
        return Int((max(0, seconds) * 1000).rounded())
    }
}

// MARK: - A move on a clip belongs to the clip's own clock

extension Layer {

    /// The moment this layer's own motions are read at, given a moment of the
    /// DOCUMENT's clock.
    ///
    /// For anything simply placed on a canvas the two are the same clock and
    /// nothing changes. For a layer that occupies a stretch of time they are
    /// not, and the difference is the whole of "a punch-in survives a trim": a
    /// clip's frames SLIDE along the timeline when the clip is trimmed, split
    /// or re-ordered, because the pieces are laid back to back from the clip's
    /// in point (`ClipPieces.swift`). A move written against the document's
    /// clock would stay where it was while the frame it was pointing at moved
    /// out from under it. Written against the clip's own source clock it goes
    /// where the frames go, because it is nailed to a FRAME rather than to a
    /// moment of the finished cut.
    public func motionClockMS(atDocumentTimeMS ms: Int) -> Int {
        guard let time else { return ms }
        let offset = ms - time.inMS
        if let pieces = clipPieces, let source = pieces.sourceMS(atMS: offset) { return source }
        return max(0, offset + time.sourceInMS)
    }

    /// The lap this layer's motions are measured against. A clip's is its whole
    /// recording, so nothing inside it ever wraps; everything else takes the
    /// document's.
    func motionCycleMS(documentCycleMS: Int) -> Int {
        guard let time else { return documentCycleMS }
        if let whole = movie?.durationMS, whole > 0 { return whole }
        if let source = time.sourceLengthMS, source > 0 { return source }
        return max(1, time.sourceInMS + time.lengthMS)
    }

    /// This layer and everything inside it moved for a moment of the document's
    /// own clock, with anything that occupies time read on its own clock.
    ///
    /// A layer INSIDE a clip inherits that clip's clock, which is what makes a
    /// label stuck to a moment of a recording travel with it. A layer inside it
    /// that has a stretch of its own answers for itself instead.
    func movedTree(atDocumentTimeMS ms: Int, documentCycleMS: Int,
                   inheritedClockMS: Int? = nil, inheritedCycleMS: Int? = nil,
                   magnification: CGFloat = 1, drawn: Layer? = nil) -> Layer {
        // A part with a stretch of its own runs its clock behind its parent's
        // by as far as its bar was slid (`LayerPartTime.shiftMS`).
        let clock = time == nil
            ? (inheritedClockMS ?? ms) - (inheritedClockMS == nil ? 0 : partTime?.shiftMS ?? 0)
            : motionClockMS(atDocumentTimeMS: ms)
        let cycle = time == nil
            ? (inheritedCycleMS ?? documentCycleMS)
            : motionCycleMS(documentCycleMS: documentCycleMS)
        // This calls itself once a level, so it holds the layer it hands back
        // and the child lists and no other Layer: the rest is done in
        // functions that have returned before the next level starts
        // (`Layer.childList(of:)`, `MotionSmearStackTests`).
        var moved = movedOwn(toMotionTimeMS: clock, cycleMS: cycle, magnification: magnification, drawn: drawn)
        guard moved.isGroup else { return moved }
        let inside = magnification * motionMagnification(atMS: clock, cycleMS: cycle)
        // Each child's position keys are measured from where it was drawn,
        // not from where this group's growth has already put it.
        let asDrawn = Self.childList(of: drawn ?? self)
        var kids = Self.childList(of: moved)
        for index in kids.indices {
            kids[index] = kids[index].movedTree(atDocumentTimeMS: ms, documentCycleMS: documentCycleMS,
                                                inheritedClockMS: clock, inheritedCycleMS: cycle,
                                                magnification: inside,
                                                drawn: Layer.drawnChild(index, kids[index], in: asDrawn))
        }
        Self.setChildList(kids, of: &moved)
        return moved
    }

    /// This layer on its own moved, its contents as they were.
    @inline(never)
    private func movedOwn(toMotionTimeMS clock: Int, cycleMS cycle: Int, magnification: CGFloat,
                          drawn: Layer?) -> Layer {
        moved(toMotionTimeMS: clock, cycleMS: cycle, magnification: magnification, home: drawn?.frame.origin)
    }
}
