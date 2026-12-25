import AppKit
import PhotonzCore
import PhotonzMedia
import PhotonzRender

/// What the video tools do in the running app (`docs/design/agent-mcp.md`,
/// slice 4).
///
/// Each one runs the edit a person makes: File > New Video, Add Media at
/// Playhead over the picked track, the blade, the trim handles, a bar dragged
/// along, the transition picker, Insert Title Page and the words typed into
/// it, Add Zooms from Clicks, and the write the Export sheet ends in. Each lands
/// inside `asOneUndoStep`, so one Command Z takes back one thing the agent did.
@MainActor
enum AgentVideoWork {

    typealias Failure = AgentWork.Failure
    typealias Answer = AgentWork.Answer

    static func answer(_ request: AgentRequest) async throws -> Answer {
        switch request {
        case .newVideo(let spec):
            return try await newVideo(spec)
        case .addClip(let id, let source, let atMS, let track, let untilMS, let lengthMS, let behind):
            let editor = try video(id)
            let url = try file(of: source, allowingSound: true, allowingPicture: true)
            var landed: Placed?
            try await editor.agentStep {
                if MediaFiles.kind(of: url) == .sound {
                    if behind { throw Failure("add_clip: behind is for a still or a background; a sound goes on a sound track.") }
                    if lengthMS != nil { throw Failure("add_clip: a sound's length is set with untilSeconds, where it stops.") }
                    landed = try await addSound(url, to: editor, atMS: atMS, track: track, untilMS: untilMS)
                } else if isStill(url) {
                    if untilMS != nil { throw Failure("add_clip: untilSeconds repeats a sound; a picture stays for lengthSeconds.") }
                    landed = try addStill(.picture(url), to: editor, atMS: atMS, track: track, lengthMS: lengthMS,
                                          behind: behind)
                } else {
                    if behind { throw Failure("add_clip: behind is for a still or a background; a recording goes on a track.") }
                    if untilMS != nil { throw Failure("add_clip: untilSeconds repeats a sound; a recording plays once.") }
                    landed = try await addClip(url, to: editor, atMS: atMS, track: track, lengthMS: lengthMS)
                }
            }
            return .json(landed)
        case .addBackground(let id, let look, let atMS, let lengthMS, let track, let behind):
            let editor = try video(id)
            var landed: Placed?
            try await editor.agentStep {
                landed = try addStill(.background(look), to: editor, atMS: atMS, track: track, lengthMS: lengthMS,
                                      behind: behind)
            }
            return .json(landed)
        case .cut(let id, let atMS, let clip):
            return try cut(video(id), atMS: atMS, clip: clip)
        case .trim(let id, let clip, let from, let to, let ripple):
            return try trim(video(id), clip: clip, fromMS: from, toMS: to, ripple: ripple)
        case .moveClip(let id, let clip, let toMS, let track):
            return try moveClip(video(id), clip: clip, toMS: toMS, track: track)
        case .setTransition(let id, let atMS, let kind, let lengthMS, let direction, let motionBlur, let sound,
                            let match):
            return try setTransition(video(id), atMS: atMS, kind: kind, lengthMS: lengthMS,
                                     direction: direction, motionBlur: motionBlur, sound: sound, match: match)
        case .addTitle(let id, let title):
            return try addTitle(video(id), title)
        case .listTitles(let id):
            // The styles are the app's: with no video open yet (an agent
            // choosing an end card before make_reel) it still answers. Every
            // agent of the reel-cost eval asked it before any document was
            // open and spent a second call on the refusal (2026-12-08).
            if id != nil { _ = try video(id) }
            return .json(["titlePage": EditorState.titlePresetNames(.titlePage),
                          "nameCard": EditorState.titlePresetNames(.nameCard)])
        case .recommendedZooms(let id, let clip):
            return try recommendedZooms(video(id), clip: clip)
        case .applyZooms(let id, let clip):
            return try applyZooms(video(id), clip: clip)
        case .setPlayhead(let id, let atMS):
            let editor = try AgentDocuments.editor(id).get()
            let document = try AgentWork.document(of: editor)
            guard document.hasKeyClock else {
                throw Failure("\(AgentWork.title(of: editor)) is a picture with no keys, so it has no playhead. set_keys gives it one.")
            }
            let length = AgentWork.timedLengthMS(document)
            guard atMS <= length else {
                throw Failure("It is \(AgentContactSheet.label(ms: length)) long; seconds must be inside it.")
            }
            editor.moveDocumentPlayhead(toMS: atMS)
            return .json(["playheadSeconds": Double(editor.documentTimeMS) / 1000])
        case .exportVideo(let id, let path, let size, let quality, let codec, let draft):
            return try await exportVideo(AgentDocuments.editor(id).get(), path: path, size: size, quality: quality, draft: draft,
                                         codec: codec)
        default:
            throw Failure("That is not a video tool.")
        }
    }

    // MARK: Which document, which clip

    private static func video(_ id: String?) throws -> EditorState {
        let editor = try AgentDocuments.editor(id).get()
        let document = try AgentWork.document(of: editor)
        guard document.hasTime else {
            throw Failure("\(AgentWork.title(of: editor)) is a picture, not a video. new_video makes one.")
        }
        return editor
    }

    private static func clip(_ id: String, in editor: EditorState) throws -> (UUID, Layer) {
        guard let uuid = UUID(uuidString: id), let layer = editor.document?.layer(id: uuid), layer.time != nil else {
            throw Failure("There is no clip \(id). read_document lists each track's clips with their ids.")
        }
        return (uuid, layer)
    }

    private static func track(_ id: String?, in editor: EditorState) throws -> UUID? {
        guard let id else { return nil }
        guard let uuid = UUID(uuidString: id), editor.document?.track(id: uuid) != nil else {
            throw Failure("There is no track \(id). read_document lists the track ids.")
        }
        return uuid
    }

    /// The recording a source names, checked to be one.
    private static func file(of source: AgentClipSource, allowingSound: Bool = false,
                             allowingPicture: Bool = false) throws -> URL {
        let url: URL
        switch source {
        case .path(let path):
            url = URL(fileURLWithPath: path).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { throw Failure("There is no file at \(path).") }
        case .history(let index):
            guard let coordinator = AgentWork.coordinator else {
                throw Failure("Photonz is still starting up. Try again in a moment.")
            }
            let entries = coordinator.capture.store.entries
            guard entries.indices.contains(index) else {
                throw Failure(entries.isEmpty ? "History is empty."
                              : "History has \(entries.count) items; historyIndex goes from 0 to \(entries.count - 1).")
            }
            url = entries[index].url.standardizedFileURL
        }
        if allowingSound, MediaFiles.kind(of: url) == .sound { return url }
        if allowingPicture, isStill(url) { return url }
        guard MediaFiles.kind(of: url) == .recording else {
            if MediaFiles.isPicture(url) {
                throw Failure("\(url.lastPathComponent) is a picture. A new video's clips are recordings; add_clip puts a still on it.")
            }
            throw Failure(allowingSound ? "\(url.lastPathComponent) is not a recording or a sound."
                          : "\(url.lastPathComponent) is not a recording. A clip comes from a video file; add a sound with add_clip.")
        }
        return url
    }

    // MARK: Answers

    struct Placed: Encodable {
        let clip: String
        let name: String
        let track: String
        let inSeconds: Double
        let outSeconds: Double
        let durationSeconds: Double
        /// The track's id, to hand straight back as track.
        var trackID: String?
        /// What landing over the track did to the clips there.
        var replaced: [String]?
        /// A sound laid end to end: how many copies, the last one ending here.
        var copies: Int?
        var lastOutSeconds: Double?
        /// A recording: the first and last moment it plays, on the recording's
        /// own clock, which is what trim's fromSeconds and toSeconds name.
        var sourceInSeconds: Double?
        var sourceOutSeconds: Double?
    }

    private static func placed(_ id: UUID, in editor: EditorState) -> Placed? {
        guard let document = editor.document, let layer = document.layer(id: id), let time = layer.time else { return nil }
        let track = document.trackID(ofClip: id)
        var placed = Placed(clip: id.uuidString, name: layer.name,
                            track: track.flatMap { document.track(id: $0)?.name } ?? "",
                            inSeconds: seconds(time.inMS), outSeconds: seconds(time.outMS),
                            durationSeconds: seconds(document.documentDurationMS), trackID: track?.uuidString)
        if time.sourceLengthMS != nil, let pieces = layer.clipPieces,
           let first = pieces.piece(at: 0), let last = pieces.piece(at: pieces.count - 1) {
            placed.sourceInSeconds = seconds(first.sourceInMS)
            placed.sourceOutSeconds = seconds(last.sourceOutMS)
        }
        return placed
    }

    /// Exact, as read_document gives times, so a time handed back finds what
    /// it was read from.
    private static func seconds(_ ms: Int) -> Double { Double(ms) / 1000 }

    // MARK: A new video

    struct Made: Encodable {
        let video: AgentWork.Listing
        let clips: [Placed]
    }

    private static func newVideo(_ spec: AgentNewVideo) async throws -> Answer {
        guard let coordinator = AgentWork.coordinator else {
            throw Failure("Photonz is still starting up. Try again in a moment.")
        }
        let urls = try spec.clips.map { try file(of: $0) }
        // New Sequence from Clip: the frame is the first clip's.
        var size = spec.size ?? BlankVideo.defaultPreset.size
        if spec.size == nil, let first = urls.first {
            guard let movie = await MovieLibrary.shared.movie(at: first) else {
                throw Failure("\(first.lastPathComponent) would not open as a recording.")
            }
            size = movie.pixelSize
        }
        // With clips the video is as long as they are: it starts as short as
        // a video can be and grows as each lands.
        let length = urls.isEmpty ? (spec.lengthMS ?? BlankVideo.lengthMS(seconds: BlankVideo.defaultLengthSeconds))
                                  : BlankVideo.shortestLengthMS
        let window = coordinator.newBlankVideoWindow(size: BlankVideo.normalized(size), lengthMS: length)
        guard let editor = try await AgentDocuments.editor(seededFrom: window,
                                                           patience: AgentWork.openPatienceSeconds) else {
            throw Failure("The new video did not open within \(Int(AgentWork.openPatienceSeconds)) seconds.")
        }
        AgentDocuments.took(editor)
        var clips: [Placed] = []
        if !urls.isEmpty {
            try await editor.agentStep {
                for url in urls {
                    if let landed = try await addClip(url, to: editor, atMS: nil, track: nil) { clips.append(landed) }
                }
            }
            editor.moveDocumentPlayhead(toMS: 0)
        }
        return .json(Made(video: AgentWork.listing(editor, front: AgentDocuments.front === editor), clips: clips))
    }

    // MARK: Clips

    /// Add Media at Playhead over the track, with the playhead where the clip
    /// goes and the track picked, which is what the menu row reads.
    private static func addClip(_ url: URL, to editor: EditorState, atMS: Int?, track: String?,
                                lengthMS: Int? = nil) async throws -> Placed? {
        guard let document = editor.document else { throw Failure("That window has no document in it yet.") }
        guard let trackID = try self.track(track, in: editor) ?? document.agentDefaultPictureTrack else {
            throw Failure("This video has no picture track that is not locked.")
        }
        guard document.track(id: trackID)?.kind == .video else {
            throw Failure("That is a sound track; a recording goes on a picture track.")
        }
        let at = atMS ?? document.endOfTrackMS(trackID)
        if at > document.documentDurationMS {
            throw Failure("The video is \(AgentContactSheet.label(ms: document.documentDurationMS)) long; a clip starts inside it or at its end.")
        }
        var keep: Int?
        if let lengthMS {
            guard let movie = await MovieLibrary.shared.movie(at: url) else {
                throw Failure("\(url.lastPathComponent) would not open as a recording.")
            }
            switch AgentClipLength.keep(askedMS: lengthMS, recordingMS: movie.durationMS) {
            case .failure(let error): throw Failure("add_clip: " + error.message)
            case .success(let ms): keep = ms
            }
        }
        editor.selectedTrackIDs = [trackID]
        let before = document.agentClipsBefore(onTrack: trackID)
        guard let landed = await editor.placeTimelineFile(url, atMS: at, onTrack: trackID, keepingMS: keep) else {
            throw Failure("\(url.lastPathComponent) could not go on the timeline there.")
        }
        editor.moveDocumentPlayhead(toMS: at)
        var answer = placed(landed, in: editor)
        let replaced = editor.document?.agentOverwritten(before: before, except: landed) ?? []
        answer?.replaced = replaced.isEmpty ? nil : replaced
        return answer
    }

    /// What an agent lays over the picture that is not a recording.
    enum Still {
        case picture(URL)
        case background(LiveLook)
    }

    /// A PNG, a JPEG, a HEIC or an SVG: what a drop on the timeline takes as
    /// a picture.
    private static func isStill(_ url: URL) -> Bool {
        MediaFiles.isPicture(url) || MediaFiles.isVector(url)
    }

    /// A still or a Library background, landed the way one let go on the
    /// timeline lands (`dropPictureFileOnTimeline`, `dropBackgroundOnTimeline`):
    /// a picture file goes on the Library shelf too, and what lands is picked
    /// with its track. Where `agentStillLanding` says, for `lengthMS` (five
    /// seconds, Premiere's still length, when nil).
    private static func addStill(_ still: Still, to editor: EditorState, atMS: Int?, track: String?,
                                 lengthMS: Int?, behind: Bool = false) throws -> Placed? {
        guard let document = editor.document else { throw Failure("That window has no document in it yet.") }
        let named = try self.track(track, in: editor)
        let length = lengthMS ?? PictureClip.lengthMS
        let start = atMS ?? named.map(document.endOfTrackMS) ?? editor.documentTimeMS
        let landing: ClipLanding
        switch document.agentStillLanding(atMS: start, lengthMS: length, track: named, behind: behind) {
        case .failure(let error): throw Failure("add_clip: " + error.message)
        case .success(let found): landing = found
        }
        let before = named.map(document.agentClipsBefore(onTrack:)) ?? [:]
        editor.pauseDocument()
        var landed: UUID?
        switch still {
        case .picture(let url):
            guard let ref = editor.importedPicture(at: url) else {
                throw Failure("\(url.lastPathComponent) would not read as a picture.")
            }
            let name = PlacedImageNaming.layerName(named: PlacedImageNaming.layerName(fileName: url.lastPathComponent),
                                                   taken: Set(document.allLayers.map(\.name)))
            let source = DocumentMediaSource(media: .picture(ref), name: url.lastPathComponent)
            let structure = editor.keptStructure(besidePicture: url, ref: ref)
            editor.perform {
                $0.bringIntoLibrary([source])
                landed = $0.landPicture(ref, named: name, at: landing, structure: structure)
            }
        case .background(let look):
            editor.perform { landed = $0.landBackground(look, at: landing) }
        }
        guard let landed else { throw Failure("add_clip: it could not land there.") }
        editor.selectLayer(landed)
        if let id = editor.document?.trackID(ofClip: landed) { editor.selectedTrackIDs = [id] }
        editor.documentMomentChanged()
        var answer = placed(landed, in: editor)
        let replaced = editor.document?.agentOverwritten(before: before, except: landed) ?? []
        answer?.replaced = replaced.isEmpty ? nil : replaced
        return answer
    }

    /// A sound file on a sound track: the one named, or the first free where
    /// it lands, so loops share a row. With `untilMS` it is laid again end to
    /// end until then, the last copy cut short, all as one step to undo.
    private static func addSound(_ url: URL, to editor: EditorState, atMS: Int?, track: String?,
                                 untilMS: Int?) async throws -> Placed? {
        guard let document = editor.document else { throw Failure("That window has no document in it yet.") }
        let named = try self.track(track, in: editor)
        if let named, document.track(id: named)?.kind != .audio {
            throw Failure("That is a picture track; a sound goes on a sound track (kind audio in read_document), or leave track out.")
        }
        guard let sound = await SoundLibrary.shared.sound(at: url) else {
            throw Failure("\(url.lastPathComponent) would not open as a sound.")
        }
        let length = max(LayerTime.shortestMS, sound.durationMS)
        let end = document.documentDurationMS
        let start = atMS ?? (named ?? document.agentFirstSoundTrack).map(document.endOfTrackMS) ?? 0
        guard start < end else {
            throw Failure("The video is \(AgentContactSheet.label(ms: end)) long; a sound starts inside it.")
        }
        if let untilMS, untilMS > end {
            throw Failure("The video is \(AgentContactSheet.label(ms: end)) long; untilSeconds must be inside it.")
        }
        var target = named ?? document.agentSoundTrack(for: start..<min(end, start + length))
        var before = target.map(document.agentClipsBefore(onTrack:)) ?? [:]
        var first: UUID?
        var last: UUID?
        var copies = 0
        var at = start
        let stop = untilMS ?? start + 1
        while at < stop, copies < 200 {
            editor.selectedTrackIDs = target.map { [$0] } ?? []
            guard let landed = await editor.placeTimelineFile(url, atMS: at, onTrack: target) else {
                throw Failure("\(url.lastPathComponent) could not go on the timeline at \(AgentContactSheet.label(ms: at)).")
            }
            if target == nil, let home = editor.document?.trackID(ofClip: landed) { target = home; before = [:] }
            if first == nil { first = landed }
            last = landed
            copies += 1
            guard let time = editor.document?.layer(id: landed)?.time else { break }
            if let untilMS, time.outMS > untilMS {
                let keep = untilMS - time.inMS + time.sourceInMS
                editor.perform { _ = $0.agentTrim(landed, keepFromMS: nil, keepToMS: keep, ripple: false) }
            }
            guard time.outMS > at else { break }
            at = time.outMS
        }
        guard let first else { return nil }
        editor.moveDocumentPlayhead(toMS: start)
        var answer = placed(first, in: editor)
        let replaced = editor.document?.agentOverwritten(before: before, except: first) ?? []
        answer?.replaced = replaced.isEmpty ? nil : replaced
        if copies > 1, let last, let time = editor.document?.layer(id: last)?.time {
            answer?.copies = copies
            answer?.lastOutSeconds = seconds(time.outMS)
        }
        return answer
    }

    private static func cut(_ editor: EditorState, atMS: Int, clip: String?) throws -> Answer {
        guard let document = editor.document else { throw Failure("That window has no document in it yet.") }
        let id: UUID
        if let clip {
            id = try self.clip(clip, in: editor).0
        } else {
            guard let under = document.agentClipUnder(ms: atMS) else {
                throw Failure("There is no clip at \(AgentContactSheet.label(ms: atMS)) to cut.")
            }
            id = under
        }
        guard let time = document.layer(id: id)?.time, time.inMS < atMS, atMS < time.outMS else {
            throw Failure("seconds must be inside the clip, between its in and out; read_document gives them.")
        }
        editor.moveDocumentPlayhead(toMS: atMS)
        editor.selectLayer(id)
        guard editor.canSplitClipAtPlayhead else {
            throw Failure("The clip cannot be cut there: it is already cut there, or its track is locked.")
        }
        editor.asOneUndoStep { editor.splitClipAtPlayhead() }
        let pieces = editor.document?.layer(id: id)?.clipPieces?.count ?? 1
        return .json(Cut(clip: id.uuidString, pieces: pieces, cutAtSeconds: seconds(atMS)))
    }

    struct Cut: Encodable {
        let clip: String
        let pieces: Int
        let cutAtSeconds: Double
    }

    private static func trim(_ editor: EditorState, clip: String, fromMS: Int?, toMS: Int?, ripple: Bool) throws -> Answer {
        let (id, _) = try self.clip(clip, in: editor)
        var refusal: String?
        editor.pauseDocument()
        editor.asOneUndoStep {
            editor.perform { refusal = $0.agentTrim(id, keepFromMS: fromMS, keepToMS: toMS, ripple: ripple) }
        }
        if let refusal {
            throw Failure(refusal)
        }
        editor.selectLayer(id)
        editor.documentMomentChanged()
        return .json(placed(id, in: editor))
    }

    private static func moveClip(_ editor: EditorState, clip: String, toMS: Int?, track: String?) throws -> Answer {
        let (id, layer) = try self.clip(clip, in: editor)
        guard let document = editor.document, let time = layer.time else { throw Failure("That clip has no time.") }
        let target = try self.track(track, in: editor) ?? document.trackID(ofClip: id)
        let start = toMS ?? time.inMS
        if let target {
            guard let kind = document.track(id: target)?.kind, kind == layer.clipTrackKind else {
                throw Failure("That track takes \(layer.clipTrackKind == .video ? "sound" : "pictures"), not this clip.")
            }
            if let inTheWay = document.agentClipInTheWay(of: id, span: start..<(start + time.lengthMS), onTrack: target) {
                let name = document.layer(id: inTheWay)?.name ?? "another clip"
                throw Failure("It would land over \(name). Move or trim that first, or pick another time or track.")
            }
        }
        if editor.isClipLocked(id) { throw Failure("\(layer.name) is on a locked track.") }
        editor.pauseDocument()
        editor.asOneUndoStep {
            editor.perform { document in
                if let target, document.trackID(ofClip: id) != target { _ = document.moveClip(id, toTrack: target) }
                _ = document.moveClip(id, toInMS: start)
            }
        }
        editor.selectLayer(id)
        editor.documentMomentChanged()
        return .json(placed(id, in: editor))
    }

    // MARK: Transitions

    struct Transitioned: Encodable {
        let atSeconds: Double
        let kind: String
        let lengthSeconds: Double?
        let direction: String?
        let motionBlur: Bool?
        let sound: String?
        /// What a match cut carries, as read_document says it.
        let carries: AgentDocumentRead.Carried?
    }

    private static func setTransition(_ editor: EditorState, atMS: Int, kind: ClipTransitionKind?,
                                      lengthMS: Int?, direction: TitleDirection? = nil,
                                      motionBlur: Bool? = nil, sound: AgentTransitionSound? = nil,
                                      match: TransitionMatch? = nil) throws -> Answer {
        guard Experiments.shared.transitionsAtACutEnabled else { throw Failure("This release has no transitions at a cut.") }
        guard let document = editor.document, let cut = document.agentCut(nearMS: atMS) else {
            let cuts = editor.document?.transitionCuts().map { seconds($0.atMS) } ?? []
            throw Failure(cuts.isEmpty ? "This video has no cuts: a cut is where two clips meet on a track, or where cut makes one."
                                       : "There is no cut at that time. The cuts are at \(cuts.map { "\($0)" }.joined(separator: ", ")) seconds.")
        }
        if let kind, cut.cut.fitted(kind) == nil {
            let fits = ClipTransitionKind.allCases.filter { cut.cut.fitted($0) != nil }.map(\.rawValue)
            throw Failure("The clips at this cut are too short for \(kind.rawValue). It can take "
                          + (fits.isEmpty ? "no transition." : fits.joined(separator: ", ") + "."))
        }
        editor.asOneUndoStep {
            editor.setTransition(kind, at: cut.place)
            if let lengthMS, let now = editor.document?.documentCut(at: cut.place),
               let existing = now.cut.transition {
                let length = min(max(ClipTransition.shortestMS, lengthMS), now.cut.longestMS(for: existing))
                if length != existing.lengthMS {
                    editor.perform { $0.setTransition(existing.withLength(length), at: cut.place) }
                }
            }
            // Which way, whether it smears and what it sounds like: the
            // panel's Direction, Motion blur and Sound rows, in the same undo
            // step.
            guard direction != nil || motionBlur != nil || sound != nil || match != nil,
                  let now = editor.document?.documentCut(at: cut.place), var shaped = now.cut.transition else { return }
            if let direction, shaped.kind.hasDirection { shaped.direction = direction }
            if let motionBlur { shaped.motionBlur = motionBlur }
            if let sound { shaped.sound = sound.kind }
            if let match { shaped.match = match }
            if shaped != now.cut.transition { editor.perform { $0.setTransition(shaped, at: cut.place) } }
        }
        let landed = editor.document?.documentCut(at: cut.place)?.cut.transition
        return .json(Transitioned(atSeconds: seconds(cut.atMS), kind: landed?.kind.rawValue ?? "none",
                                  lengthSeconds: landed.map { seconds($0.lengthMS) },
                                  direction: landed.flatMap { $0.kind.hasDirection ? $0.direction.rawValue : nil },
                                  motionBlur: landed.flatMap { $0.kind.needsOverlap ? $0.motionBlur : nil },
                                  sound: Self.soundSaid(landed, in: editor),
                                  carries: landed.flatMap(AgentDocumentRead.carried)))
    }

    /// The transition's sound as an agent reads it back: its kind, or, where
    /// the video has no music to cut it from, that it is waiting for some.
    private static func soundSaid(_ transition: ClipTransition?, in editor: EditorState) -> String? {
        guard let kind = transition?.sound else { return nil }
        return editor.musicForEffects == nil ? "\(kind.rawValue) (silent until the video has music)" : kind.rawValue
    }

    // MARK: Titles

    struct Titled: Encodable {
        let title: String
        let style: String
        /// Where it landed: the track asked for when it was free there, else
        /// a new one over it, since a title never covers what is on a track.
        let track: String
        let inSeconds: Double
        let outSeconds: Double
        let parts: [Part]
        /// Lines of the style's own sample words nobody worded, taken out.
        let sampleLinesTakenOut: [String]?
        let durationSeconds: Double
    }

    struct Part: Encodable {
        let layer: String
        let name: String
        let text: String
    }

    private static func addTitle(_ editor: EditorState, _ spec: AgentTitle) throws -> Answer {
        guard editor.canInsertTitle else { throw Failure("This release has no title pages.") }
        let names = editor.titlePresetNames(spec.kind)
        let wanted = spec.style ?? names.first ?? ""
        guard let preset = titlePreset(spec.kind, named: wanted) else {
            throw Failure("There is no \(spec.kind.name) style called \(wanted). The styles are \(names.joined(separator: ", ")).")
        }
        var beforeClip: UUID?
        if let clip = spec.beforeClip {
            let (id, _) = try self.clip(clip, in: editor)
            guard editor.document?.canInsertTitle(inFrontOf: id) == true else {
                throw Failure("A title page goes in front of a clip or another page on an unlocked picture track, and that is not one.")
            }
            beforeClip = id
        }
        let trackID = try track(spec.track, in: editor)
        let before = Set(editor.document?.layers.map(\.id) ?? [])
        var refusal: String?
        var removed: [String] = []
        editor.agentIsRunning = true
        defer { editor.agentIsRunning = false }
        editor.asOneUndoStep {
            if let beforeClip {
                editor.moveDocumentPlayhead(toMS: editor.document?.layer(id: beforeClip)?.time?.inMS ?? 0)
                if editor.document?.canInsertTitle(beforeClip: beforeClip) == true {
                    // A recording: the person's own Insert Title Page with it picked.
                    editor.selectLayer(beforeClip)
                    guard editor.insertTitleBeforeClip(preset) else {
                        refusal = "That style is not a page that goes in front of a clip."
                        return
                    }
                } else {
                    // Another page: the same insert, in front of it.
                    let join = DefaultTransitionStore.shared.kind
                    let blurs = Experiments.shared.motionBlurEnabled
                    var inserted: InsertedTitle?
                    editor.pauseDocument()
                    editor.perform { inserted = $0.insertTitle(preset, inFrontOf: beforeClip, join: join, motionBlur: blurs) }
                    guard let inserted else {
                        refusal = "That style is not a page that goes in front of a clip."
                        return
                    }
                    editor.selectLayer(inserted.layerID)
                }
            } else {
                if let at = spec.atMS { editor.moveDocumentPlayhead(toMS: at) }
                // Over the picture at the playhead, not in front of a clip
                // starting there: the agent named no clip.
                editor.selectLayer(nil)
                editor.insertTitle(preset, onTrack: trackID)
            }
            guard let title = editor.document?.layers.first(where: { !before.contains($0.id) && $0.isPlacedInTime }) else {
                refusal = "Photonz could not insert that title there."
                return
            }
            editor.typeInOnceShown = nil
            removed = reword(title: title.id, kind: spec.kind, text: spec.text, subtitle: spec.subtitle, in: editor)
        }
        if let refusal { throw Failure(refusal) }
        guard let document = editor.document,
              let title = document.layers.first(where: { !before.contains($0.id) && $0.isPlacedInTime }),
              let time = title.time else {
            throw Failure("Photonz could not insert that title there.")
        }
        let parts = title.selfAndDescendants.compactMap { layer -> Part? in
            layer.text.map { Part(layer: layer.id.uuidString, name: layer.name, text: $0.string) }
        }
        return .json(Titled(title: title.id.uuidString, style: wanted,
                            track: document.trackID(ofClip: title.id).flatMap { document.track(id: $0)?.name } ?? "",
                            inSeconds: seconds(time.inMS),
                            outSeconds: seconds(time.outMS), parts: parts,
                            sampleLinesTakenOut: removed.isEmpty ? nil : removed,
                            durationSeconds: seconds(document.documentDurationMS)))
    }

    private static func titlePreset(_ kind: TitleKind, named name: String) -> TitlePreset? {
        if let own = TitlePresetStore.shared.presets(of: kind).first(where: { $0.name == name }) { return .saved(own) }
        return TitlePreset.builtIn(of: kind, movingBackdrops: Experiments.shared.titleBackgroundsEnabled)
            .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The words typed into a title's lines, measured and laid out the way
    /// typing them does (`commitTextEdit`, then the title laid out again so
    /// its backing follows). The main line takes `text`; the second line (a
    /// subtitle or role, else a kicker over the title) takes `subtitle`. Any
    /// line still holding the style's sample words ("A short line about it",
    /// "Chapter 2") goes, so nothing on screen says what the agent did not.
    private static func reword(title: UUID, kind: TitleKind, text: String, subtitle: String?,
                               in editor: EditorState) -> [String] {
        guard let document = editor.document, let layer = document.layer(id: title) else { return [] }
        let texts = layer.selfAndDescendants.filter { $0.text != nil }
        let roles = Dictionary(
            (document.titleRecipe(layerID: title)?.design.parts ?? []).map {
                (String($0.path.split(separator: "/").last ?? Substring($0.path)), $0.role)
            }, uniquingKeysWith: { first, _ in first })
        func role(_ part: Layer) -> TitlePartRole? {
            roles[part.name] ?? ["Title": .headline, "Name": .headline, "Subtitle": .subtitle, "Role": .subtitle,
                                 "Kicker": .kicker][part.name]
        }
        let main = texts.first { role($0) == .headline } ?? texts.first
        let rest = texts.filter { $0.id != main?.id }
        let second = rest.first { role($0) == .subtitle } ?? rest.first { role($0) == .kicker }
        let words = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let main { reword(main.id, to: text, in: editor) }
        var removed: [String] = []
        for part in rest {
            if part.id == second?.id, !words.isEmpty {
                reword(part.id, to: words, in: editor)
            } else {
                editor.perform { $0.removeLayer(id: part.id) }
                removed.append(part.name)
            }
        }
        editor.perform { _ = $0.relayOutTitle(layerID: title) }
        return removed
    }

    /// One text layer's words changed, its box re-measured the way the inline
    /// editor measures: a box someone made roomier than its words keeps its
    /// room (a centred title line stays centred), one hugging its words
    /// re-hugs them.
    static func reword(_ id: UUID, to string: String, in editor: EditorState) {
        guard let document = editor.document, let layer = document.layer(id: id), var content = layer.text,
              let canvasFrame = document.canvasFrame(of: id) else { return }
        content.string = string
        let room = TextBlockMetrics.roomyBox(for: layer.text ?? content, frame: layer.frame)
        let size = TextBlockMetrics.frameSize(for: content, maxWidth: room.width ?? .greatestFiniteMagnitude,
                                              roomyWidth: room.width, roomyHeight: room.height,
                                              hugsShortWords: Experiments.shared.placementEnabled)
        editor.perform { $0.commitTextEdit(id: id, content: content, canvasFrame: CGRect(origin: canvasFrame.origin, size: size)) }
    }

    // MARK: Zooms

    struct Zoom: Encodable {
        let fromSeconds: Double
        let toSeconds: Double
        let percent: Int
    }

    struct ClipZooms: Encodable {
        let clip: String
        let name: String
        let clicks: Int
        let has: Int
        let recommended: [Zoom]
        let note: String?
    }

    /// The recordings a zoom call is about: the one named, or every one on
    /// the timeline in time order.
    private static func recordings(_ editor: EditorState, clip: String?) throws -> [Layer] {
        guard let document = editor.document else { return [] }
        if let clip {
            let (_, layer) = try self.clip(clip, in: editor)
            guard layer.movie != nil else { throw Failure("\(layer.name) is not a recording; zooms go on recordings.") }
            return [layer]
        }
        return document.timelineClipLayers.filter { $0.movie != nil }
            .sorted { ($0.time?.inMS ?? 0) < ($1.time?.inMS ?? 0) }
    }

    private static func recommendedZooms(_ editor: EditorState, clip: String?) throws -> Answer {
        guard editor.canWorkWithZooms else { throw Failure("This release has no zooms.") }
        guard let document = editor.document else { return .json([ClipZooms]()) }
        let listed = try recordings(editor, clip: clip).map { layer -> ClipZooms in
            let clicks = editor.clicks(ofClip: layer.id)
            var trial = document
            let zooms = trial.addSuggestedZooms(toClip: layer.id, clicks: clicks,
                                                cursorTrack: editor.recordedPointerTrack(ofClip: layer.id))
            let placed = trial.layer(id: layer.id) ?? layer
            let note: String? = clicks.isEmpty ? "No clicks were kept while this was recorded, so nothing is recommended."
                : zooms.isEmpty ? "Every click already has a zoom, or none has room for one." : nil
            return ClipZooms(clip: layer.id.uuidString, name: layer.name, clicks: clicks.count,
                             has: layer.zooms?.count ?? 0,
                             recommended: zooms.map { zoom in
                                 Zoom(fromSeconds: seconds(onTheVideo(zoom.startMS, of: placed)),
                                      toSeconds: seconds(onTheVideo(zoom.endMS, of: placed)),
                                      percent: Int((zoom.scale * 100).rounded()))
                             }, note: note)
        }
        return .json(listed)
    }

    struct Zoomed: Encodable {
        /// Zooms put on, by clip id.
        let added: [String: Int]
        let total: Int
    }

    /// A moment of a clip's recording on the video's clock. A zoom may ease
    /// out past the last frame the clip plays (its recording runs on), which
    /// the clip never shows, so that end is the clip's own end.
    private static func onTheVideo(_ sourceMS: Int, of clip: Layer) -> Int {
        if let played = clip.timelineMS(ofClickAtSourceMS: sourceMS) { return played }
        guard let time = clip.time else { return sourceMS }
        return min(max(time.inMS + sourceMS - time.sourceInMS, time.inMS), time.outMS)
    }

    private static func applyZooms(_ editor: EditorState, clip: String?) throws -> Answer {
        guard editor.canWorkWithZooms else { throw Failure("This release has no zooms.") }
        let targets = try recordings(editor, clip: clip)
        var added: [String: Int] = [:]
        editor.asOneUndoStep {
            for layer in targets where editor.canSuggestZooms(onClip: layer.id) {
                let had = editor.document?.layer(id: layer.id)?.zooms?.count ?? 0
                editor.suggestZooms(onClip: layer.id)
                let now = editor.document?.layer(id: layer.id)?.zooms?.count ?? 0
                if now > had { added[layer.id.uuidString] = now - had }
            }
        }
        guard !added.isEmpty else {
            throw Failure(clip == nil ? "No recording on the timeline has a zoom to recommend: they kept no clicks, or every click has one."
                                      : "That clip has no zoom to recommend: it kept no clicks, or every click has one.")
        }
        return .json(Zoomed(added: added, total: added.values.reduce(0, +)))
    }

    // MARK: Export

    struct Exported: Encodable {
        let path: String
        let format: String
        let bytes: Int
        let width: Int
        let height: Int
        let seconds: Double
    }

    private static func exportVideo(_ editor: EditorState, path: String, size: VideoExportSize,
                                    quality: VideoExportQuality, draft: Bool = false,
                                    codec: VideoCodec) async throws -> Answer {
        let document = try AgentWork.document(of: editor)
        guard document.hasTime else {
            throw Failure("\(AgentWork.title(of: editor)) is a picture; export it as png or svg.")
        }
        let url = URL(fileURLWithPath: path)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path, isDirectory: &isFolder),
              isFolder.boolValue else {
            throw Failure("There is no folder at \(url.deletingLastPathComponent().path) to write into.")
        }
        guard editor.videoExport == nil else { throw Failure("This video is already being exported. Try again when it is done.") }
        editor.pauseDocument()
        try await editor.writeVideo(format: .mp4, quality: quality, size: size, codec: codec, to: url, draft: draft)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        let plan = DocumentVideoExport.plan(range: document.exportRangeMS(.whole), canvasSize: document.canvasSize,
                                            format: .mp4, quality: quality, size: size)
        return .json(Exported(path: url.path, format: "mp4", bytes: bytes,
                              width: Int(plan.size.width), height: Int(plan.size.height),
                              seconds: seconds(document.documentDurationMS)))
    }
}

extension EditorState {
    /// An agent's call that awaits work in the middle, folded into one undo
    /// step, its refusal carried out of the fold.
    func agentStep(_ body: () async throws -> Void) async throws {
        var thrown: Error?
        await asOneUndoStepAwaiting {
            do { try await body() } catch { thrown = error }
        }
        if let thrown { throw thrown }
    }
}
