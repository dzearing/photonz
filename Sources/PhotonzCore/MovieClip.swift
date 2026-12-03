import CoreGraphics
import Foundation

// A clip is a layer that points at a recording (`docs/design/video.md`).
//
// `DocumentTime.swift` gave a layer an in and an out. This gives it something
// to PLAY between them, and it does it without breaking the one rule
// `CLAUDE.md` puts above the rest: **pixel data never lives in the document
// model.** A clip carries three numbers about a file — which file, how big its
// picture is, how long it runs — and the frame under the playhead is worked out
// here and fetched by somebody else.
//
// The trick that keeps the renderer out of this entirely: a clip layer is an
// ordinary picture layer whose `ImageRef` is the frame it is showing. Asking
// the document what it looks like at a moment swaps that reference for the one
// belonging to the frame at that moment, and the renderer — which has drawn
// pictures since the first day — draws it without knowing time exists. So a
// clip takes a corner radius, a drop shadow, an effect, a blend mode and a
// place in the stack for free, because it IS a picture layer.

/// The recording a clip plays: which file, how big it is, how long it runs.
///
/// **No pixels and no path.** The id is the recording's identity inside the
/// running app; where the file actually lives is the app's business, the same
/// bargain `ImageRef` already strikes with `ImageStore`.
public struct MovieRef: Hashable, Codable, Sendable {

    /// How many frames a second the grid a clip asks for frames on holds.
    ///
    /// Frames are asked for on a grid rather than at the exact millisecond the
    /// playhead is on, for one reason: a scrub that asked for a new moment
    /// every pixel would decode a frame per pixel and cache none of them.
    /// Thirty a second is finer than anything a screen recording holds and
    /// coarse enough that dragging along a second of timeline asks for thirty
    /// frames rather than a thousand.
    ///
    /// Exactly thirty, so grid frame `k` starts at `k / 30` seconds, where a
    /// 30fps recording's own frame `k` does. It was a step of 33ms until
    /// 2026-11-22, which against 33.33ms frames put every whole second a hair
    /// short of the frame starting there: asked for 10s, the grid asked the
    /// file for 9.999s and the canvas drew frame 299 (`MovieFrameGridTests`,
    /// `WholeSecondFrameTests`).
    public static let framesPerSecond = 30

    /// About one grid frame, in whole milliseconds: what a span counted in
    /// frames, a pause or a lead is measured with. Never the moment of a grid
    /// frame, which `gridMS(ofFrame:)` gives exactly; thirty of these are a
    /// hair short of a second.
    public static let frameStepMS = 33

    /// How far either way a single frame sought on its own may land from the
    /// moment asked for: half a frame, so it is still that frame.
    public static let seekSlopMS = frameStepMS / 2

    /// The grid frame a moment falls in: the frame of a 30fps recording that
    /// is showing at it. A moment before nought is in frame -1 and before.
    public static func gridFrame(atMS ms: Int) -> Int {
        let scaled = ms * framesPerSecond
        return scaled >= 0 ? scaled / 1000 : -((999 - scaled) / 1000)
    }

    /// The first whole millisecond of a grid frame. Never before the frame
    /// starts, so it is that frame and not the one before it whichever way a
    /// reader rounds.
    public static func gridMS(ofFrame frame: Int) -> Int {
        let scaled = frame * 1000
        return scaled >= 0 ? (scaled + framesPerSecond - 1) / framesPerSecond : -(-scaled / framesPerSecond)
    }

    /// The moment `frames` grid frames on from the frame `ms` is in (back,
    /// counted negative), never before nought: what stepping a frame lands on,
    /// so a step always reaches the next frame however far into its own the
    /// playhead was.
    public static func gridMS(steppedFrom ms: Int, byFrames frames: Int) -> Int {
        max(0, gridMS(ofFrame: gridFrame(atMS: ms) + frames))
    }

    public let id: UUID
    /// The recording's own picture size, in pixels.
    public let pixelSize: CGSize
    /// How long the file runs for. This is the whole file, not the part a clip
    /// keeps: a trim moves a clip's in and out and never shortens this, which
    /// is what lets the timeline draw the spare at both ends.
    public let durationMS: Int
    /// Whether the file has a sound track in it at all.
    ///
    /// Not what the sound IS — that is `soundRef`, and it is derived — only
    /// whether asking for it would get anything. A recording with no sound has
    /// nothing to take off it, and the app says so rather than offering it.
    public let hasSound: Bool

    public init(id: UUID = UUID(), pixelSize: CGSize, durationMS: Int, hasSound: Bool = false) {
        self.id = id
        self.pixelSize = pixelSize
        self.durationMS = max(0, durationMS)
        self.hasSound = hasSound
    }

    private enum CodingKeys: String, CodingKey { case id, pixelSize, durationMS, hasSound }

    /// A recording with no sound writes nothing about sound, so every document
    /// written before sound existed reads back byte for byte the same.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(pixelSize, forKey: .pixelSize)
        try c.encode(durationMS, forKey: .durationMS)
        if hasSound { try c.encode(true, forKey: .hasSound) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  pixelSize: try c.decode(CGSize.self, forKey: .pixelSize),
                  durationMS: try c.decode(Int.self, forKey: .durationMS),
                  hasSound: try c.decodeIfPresent(Bool.self, forKey: .hasSound) ?? false)
    }

    /// Which frame of the grid a moment of the file falls on. A moment at or
    /// past the end is the last frame there is: the one showing a millisecond
    /// before the end, since a 30fps file's own length ends exactly where a
    /// grid frame it does not have would start.
    public func frameIndex(atSourceMS ms: Int) -> Int {
        let inside = min(max(0, ms), max(0, durationMS - 1))
        return Self.gridFrame(atMS: inside)
    }

    /// The moment of the file the frame under `ms` actually starts at. This is
    /// what gets decoded, and two moments inside one frame answer the same
    /// thing, which is what makes the cache worth having.
    public func frameSourceMS(atSourceMS ms: Int) -> Int {
        Self.gridMS(ofFrame: frameIndex(atSourceMS: ms))
    }

    /// The picture reference the frame at a moment is registered under.
    ///
    /// Derived rather than stored, so the same frame of the same recording is
    /// the same reference in every window, every render and every run — which
    /// is what lets a frame be fetched once and drawn by anything.
    public func frameRef(atSourceMS ms: Int) -> ImageRef {
        frameRef(atFrame: frameIndex(atSourceMS: ms))
    }

    /// The picture reference grid frame `frame` is registered under.
    public func frameRef(atFrame frame: Int) -> ImageRef {
        ImageRef(id: MovieRef.frameID(movie: id, frameIndex: frame), pixelSize: pixelSize)
    }

    /// Which frame of this recording a picture reference is, or nil when it is
    /// not one of this recording's frames. The way back from `frameRef`, so
    /// whatever reads a drawn document can say which frame it actually shows.
    public func frameIndex(ofFrameID frame: UUID) -> Int? {
        let mine = withUnsafeBytes(of: id.uuid) { Array($0) }
        let theirs = withUnsafeBytes(of: frame.uuid) { Array($0) }
        guard mine[0..<8] == theirs[0..<8] else { return nil }
        var index: UInt64 = 0
        for offset in (0..<8).reversed() {
            index = (index << 8) | UInt64(mine[15 - offset] ^ theirs[15 - offset])
        }
        let found = Int(Int64(bitPattern: index))
        return found >= 0 ? found : nil
    }

    /// The recording's id with the frame number folded into its tail. Two
    /// frames of one recording differ; two recordings never meet, because the
    /// leading bytes are the recording's own random ones.
    static func frameID(movie: UUID, frameIndex: Int) -> UUID {
        var bytes = withUnsafeBytes(of: movie.uuid) { Array($0) }
        var remaining = UInt64(bitPattern: Int64(frameIndex))
        for offset in 0..<8 {
            bytes[15 - offset] ^= UInt8(truncatingIfNeeded: remaining)
            remaining >>= 8
        }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// One frame somebody has to go and fetch before a moment can be drawn.
///
/// The document says what it needs; the app decodes it and files it under
/// `ref`. Nothing in here is a bitmap and nothing in here is a file path.
public struct MovieFrameRequest: Hashable, Sendable {
    public let layerID: UUID
    public let movie: MovieRef
    /// Where in the recording the frame is, already rounded to the grid.
    public let sourceMS: Int
    /// What to file the decoded frame under.
    public let ref: ImageRef

    public init(layerID: UUID, movie: MovieRef, sourceMS: Int, ref: ImageRef) {
        self.layerID = layerID
        self.movie = movie
        self.sourceMS = sourceMS
        self.ref = ref
    }
}

// MARK: - What a layer says about the recording behind it

extension Layer {

    /// Whether this layer plays a recording.
    public var isClip: Bool { movie != nil }

    /// Which frame of its own file this clip shows at a moment of the
    /// DOCUMENT's clock, or nil at a moment it is not on screen for.
    ///
    /// Everything about where the clip sits, what it was trimmed to, where it
    /// was cut and how fast a piece plays is already answered by `clipPieces`;
    /// this only turns the answer into a moment of the file, rounded to the
    /// grid a frame is actually fetched on.
    public func movieFrameSourceMS(atTimeMS ms: Int) -> Int? {
        guard let movie, let moment = clipMoment(atTimeMS: ms) else { return nil }
        return movie.frameSourceMS(atSourceMS: moment.sourceMS)
    }

    /// The frame coming IN over this one, while a transition that needs an
    /// overlap is running at this moment. Nil the rest of the time, which is
    /// nearly always (`ClipTransitions.swift`).
    public func incomingMovieFrameSourceMS(atTimeMS ms: Int) -> Int? {
        guard let movie, let moment = clipMoment(atTimeMS: ms),
              let incoming = moment.incomingSourceMS else { return nil }
        return movie.frameSourceMS(atSourceMS: incoming)
    }

    /// The frame this clip needs fetched to be drawn at a moment, or nil where
    /// there is nothing to fetch: not a clip, not on screen, or switched off in
    /// the layers list.
    public func movieFrameRequest(atTimeMS ms: Int) -> MovieFrameRequest? {
        guard isVisible, let movie, let sourceMS = movieFrameSourceMS(atTimeMS: ms) else { return nil }
        return MovieFrameRequest(layerID: id, movie: movie, sourceMS: sourceMS,
                                 ref: movie.frameRef(atSourceMS: sourceMS))
    }

    /// Every frame this clip needs at a moment: one ordinarily, and two while a
    /// dissolve is running, because both shots are on screen then and a picture
    /// nobody fetched is a picture nobody draws.
    public func movieFrameRequests(atTimeMS ms: Int) -> [MovieFrameRequest] {
        guard let first = movieFrameRequest(atTimeMS: ms) else { return [] }
        guard let movie, let incoming = incomingMovieFrameSourceMS(atTimeMS: ms) else { return [first] }
        return [first, MovieFrameRequest(layerID: Layer.transitionPartnerID(of: id), movie: movie,
                                         sourceMS: incoming,
                                         ref: movie.frameRef(atSourceMS: incoming))]
    }

    /// This clip showing the frame at a moment: the same layer, with the
    /// picture it points at swapped for that frame's.
    ///
    /// A clip somewhere else in time, or one switched off, comes back
    /// untouched — it is not being drawn, so which frame it would have shown is
    /// nobody's business.
    ///
    /// A frame not yet read is stood in for by the newest one that has been,
    /// when the caller says what has (`MovieFramesInHand.swift`).
    func playing(atTimeMS ms: Int, framesInHand: MovieFramesInHand? = nil) -> Layer {
        guard let request = movieFrameRequest(atTimeMS: ms) else { return self }
        var shown = self
        shown.content = .image(request.movie.frameRef(atSourceMS: request.sourceMS,
                                                      holding: framesInHand, within: playedSourceFrames))
        return shown
    }
}

// MARK: - A recording, opened as a document

extension PhotonzDocument {

    /// A recording opened as an ordinary document: one clip layer, the size of
    /// the picture, running the length of the file.
    ///
    /// This is the whole of "a recording opens the editor you already know".
    /// There is no video document type, no video window and no second model —
    /// what comes back is the same `PhotonzDocument` a screenshot opens as, and
    /// the only thing different about it is that something in it occupies time.
    public static func recording(_ movie: MovieRef, name: String,
                                 cutList: VideoCutList? = nil,
                                 pixelScale: CGFloat = 1) -> PhotonzDocument {
        var clip = Layer(name: name,
                         content: .image(movie.frameRef(atSourceMS: 0)),
                         frame: CGRect(origin: .zero, size: movie.pixelSize))
        clip.movie = movie
        clip.time = LayerTime(inMS: 0, outMS: max(LayerTime.shortestMS, movie.durationMS),
                              sourceInMS: 0, sourceLengthMS: movie.durationMS)
        // A recording already cut in the old window arrives as ONE clip with
        // its pieces on it, never as a row per cut (UX-PATTERNS D18 §3).
        if let cutList { clip.setClipPieces(ClipPieces(cutList: cutList)) }
        var doc = PhotonzDocument(canvasSize: movie.pixelSize, layers: [clip],
                                  pixelScale: pixelScale)
        doc.durationMS = clip.time?.outMS
        return doc
    }

    /// Every frame that has to be fetched before this moment can be drawn.
    ///
    /// Empty for every document anybody has today, which is what makes all of
    /// this free for a screenshot.
    public func movieFrames(atTimeMS ms: Int) -> [MovieFrameRequest] {
        guard hasTime else { return [] }
        let moment = min(max(0, ms), lastDrawableTimeMS)
        var own: [MovieFrameRequest] = []
        // Only the layers that play something, on screen then (`moviePlan`).
        let plan = moviePlan
        for play in plan.plays where play.inMS <= moment && moment <= play.outMS {
            Self.movieFrameRequests(of: layers[play.index], atTimeMS: moment, into: &own)
        }
        // A hidden clip shown on a model's screen still plays there.
        own += screenSourceFrameRequests(atTimeMS: moment)
        // Clips merged into one fetch what the clips they hold need
        // (`MergedClip.swift`).
        for index in plan.merged {
            own += layers[index].mergedFrameRequests(atTimeMS: moment, canvasSize: canvasSize,
                                                     pixelScale: pixelScale)
        }
        guard hasEditPointTransitions else { return own }
        return own + editPointFrameRequests(atMS: moment)
    }

    /// Whether anything in this document plays a recording.
    public var hasMovies: Bool {
        layers.contains { $0.containsSelfOrDescendant(where: \.isClip) }
            || layersInsideMergedClips.contains(where: \.isClip)
    }
}
