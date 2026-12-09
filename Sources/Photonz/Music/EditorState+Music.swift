import Foundation
import Observation
import PhotonzCore

/// Make Music in one editor window (`docs/design/music-model.md`): what the
/// sheet asks, how far the model is, and the takes it has made for this edit.
@MainActor
@Observable
final class EditorMusic {
    /// Sequence > Make Music's sheet is up.
    var isAsking = false
    var prompt = ""
    /// The length, seconds; the edit's (or its In to Out range) when the sheet opens.
    var seconds: Double = 30
    /// Beats a minute, nil for the model's own (the field reads Auto).
    var bpm: Double?
    /// Where its biggest moment lands, as the sheet's Peak row says: "auto"
    /// (a marker named Drop, else the end card's start, `MusicPeak`), "none",
    /// or "ms:<moment>" for a marker picked by hand.
    var peakChoice = "auto"
    /// The sheet's Place row: a take goes on a sound track of its own as a
    /// layer beside the music under the edit (a piano over a beach), rather
    /// than in place of the music it made last.
    var asLayer = false

    private(set) var making = false
    private(set) var progress: MusicProgress?
    /// When the request went off, and when the take being made began.
    private(set) var startedAt: Date?
    private(set) var takeStartedAt: TimeInterval?
    /// What the last request asked for, for the bar's time left.
    private(set) var askedSeconds: Double = 30
    /// Every take made for this edit, each batch best first, newest batch last.
    private(set) var takes: [MusicTake] = []
    /// The words each take was asked for, beside `takes`, and the length it
    /// was made to: what its tile on the Library's Music shelf says.
    private(set) var takeWords: [String] = []
    private(set) var takeSeconds: [Double] = []
    /// What the request being made asked for.
    @ObservationIgnored private var askedWords = ""
    /// Which take is under the edit, and as which clip.
    private(set) var placedTake: Int?
    private(set) var placedClip: UUID?
    /// Which ready made preset is under the edit, when one is (`MusicPresets`).
    private(set) var placedPresetID: String?
    /// Why the last request came to nothing, in one line.
    var trouble: String?

    @ObservationIgnored fileprivate var work: Task<Void, Never>?

    fileprivate func began(_ request: MusicRequest) {
        making = true
        trouble = nil
        progress = MusicProgress(take: 1, of: request.takes)
        startedAt = Date()
        takeStartedAt = nil
        askedSeconds = request.seconds
        askedWords = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate func heard(_ said: MusicProgress) {
        if said.take != progress?.take, let startedAt { takeStartedAt = Date().timeIntervalSince(startedAt) }
        progress = said
    }

    fileprivate func ended(adding made: [MusicTake]) {
        making = false
        progress = nil
        startedAt = nil
        takes += made
        takeWords += made.map { _ in askedWords }
        takeSeconds += made.map { _ in askedSeconds }
    }

    /// The takes as the Library's Music shelf shows them.
    var shelf: [VideoCatalogMusicTake] {
        takes.indices.map { index in
            VideoCatalogMusicTake(words: takeWords.indices.contains(index) ? takeWords[index] : "Music",
                                  seconds: takeSeconds.indices.contains(index) ? takeSeconds[index] : askedSeconds,
                                  bpm: takes[index].bpm)
        }
    }

    fileprivate func placed(_ take: Int?, as clip: UUID?) {
        placedTake = take
        placedClip = clip
        placedPresetID = nil
    }

    /// A preset went under the edit in place of the music there.
    func placedPreset(_ id: String, as clip: UUID) {
        placedTake = nil
        placedClip = clip
        placedPresetID = id
    }

    /// Seconds still to go, for the sheet's bar.
    func secondsLeft(now: Date) -> Double? {
        guard making, let progress, let startedAt else { return nil }
        return progress.secondsLeft(elapsed: now.timeIntervalSince(startedAt), seconds: askedSeconds,
                                    takeStartedAt: takeStartedAt)
    }

    func fraction(now: Date) -> Double {
        guard making, let progress, let startedAt else { return 0 }
        return progress.fraction(elapsed: now.timeIntervalSince(startedAt), seconds: askedSeconds,
                                 takeStartedAt: takeStartedAt)
    }
}

extension EditorState {

    /// Make Music can run here: a video, with the switch on.
    var canMakeMusic: Bool { Experiments.shared.makeMusicEnabled && documentHasTime }

    /// Where the music starts on the edit's clock: the In mark, else the start.
    var musicStartMS: Int { document?.markInMS ?? 0 }

    /// The length the sheet opens on: In to Out, else the whole edit.
    var musicDefaultSeconds: Double {
        guard let document else { return 30 }
        return MusicRequest.length(documentMS: document.documentDurationMS, inMS: document.markInMS,
                                   outMS: document.markOutMS)
    }

    /// Sequence > Make Music…: the sheet, opened on the edit's length.
    func openMakeMusic() {
        guard canMakeMusic else { return }
        pauseDocument()
        if !music.making {
            music.seconds = (musicDefaultSeconds * 10).rounded() / 10
            music.peakChoice = "auto"
        }
        music.isAsking = true
    }

    /// The sheet's Make: a request in the background, the best take placed.
    func makeMusicFromTheSheet() {
        var call = AgentMusicCall(prompt: music.prompt, seconds: music.seconds,
                                  bpm: music.bpm.flatMap { MusicRequest.tempos.contains($0) ? $0 : nil },
                                  takes: MusicRequest.defaultTakes, place: true)
        call.layer = music.asLayer && (placedMusicTake != nil || placedMusicPreset != nil)
        switch music.peakChoice {
        case "none": call.noPeak = true
        case let picked where picked.hasPrefix("ms:"):
            call.peakSeconds = Int(picked.dropFirst(3)).map { Double($0 - musicStartMS) / 1000 }
        default: break
        }
        music.work = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await makeMusic(call)
            } catch {
                music.trouble = Self.musicTroubleWords(error)
            }
        }
    }

    /// Stops the request: the model stops at its next step and nothing lands.
    func cancelMakingMusic() {
        music.work?.cancel()
        music.work = nil
    }

    static func musicTroubleWords(_ error: Error) -> String? {
        switch error {
        case MusicServer.Failure.cancelled, is CancellationError: nil
        case let lost as URLError where lost.code == .cancelled: nil
        case MusicServer.Failure.notSetUp: "Download the music model in Settings first."
        case MusicServer.Failure.wouldNotStart: "The music model did not start. Try again."
        case MusicServer.Failure.said(let words): "The music model stopped: \(words)"
        case let refused as AgentWork.Failure: refused.message
        default: "The music model stopped. Try again."
        }
    }

    /// Makes the takes `call` asks for and, when it says so, puts the best
    /// under the edit as one undo step. What both the sheet and make_music do.
    func makeMusic(_ call: AgentMusicCall) async throws -> MusicMade {
        guard canMakeMusic, document != nil else { throw AgentWork.Failure("make_music: this is not a video.") }
        guard MusicServer.isInstalled else {
            throw AgentWork.Failure("make_music: the music model is not on this Mac yet. Settings > Music downloads it.")
        }
        guard !music.making else { throw AgentWork.Failure("make_music: music is already being made for this video.") }
        var call = call
        if call.peakSeconds == nil, !call.noPeak {
            let seconds = call.seconds ?? max(MusicRequest.shortestSeconds, musicDefaultSeconds)
            call.peakSeconds = musicAutoPeakSeconds(seconds: seconds)
        }
        guard let request = call.request(editSeconds: max(MusicRequest.shortestSeconds, musicDefaultSeconds),
                                         seed: Int.random(in: 1...999_999)) else {
            throw AgentWork.Failure("make_music: say what the music is.")
        }
        music.began(request)
        let made: MusicMade
        do {
            made = try await MusicServer.shared.compose(request) { [weak self] said in self?.music.heard(said) }
        } catch {
            music.ended(adding: [])
            throw error
        }
        let first = music.takes.count
        music.ended(adding: made.takes)
        if call.place, !made.takes.isEmpty {
            // At the length and moment it was made for: placed as made.
            guard await placeMusicTakeFitted(first, seconds: request.seconds,
                                             peakSeconds: made.takes.first?.peak ?? request.peak,
                                             asLayer: call.layer) != nil else {
                throw AgentWork.Failure("make_music: the take was made but could not go under the edit.")
            }
        }
        return made
    }

    /// Puts take `index` (from 0) under the edit, in place of the take there
    /// now, on a sound track free for its length (a new one when none is), as
    /// one undo step. Answers the clip it became.
    ///
    /// Under an edit of another length than it was made for, or with its
    /// moment asked somewhere else, the take is re-cut by its own bars
    /// (`MusicTakeFit`): bars played again or left out, its hit on the
    /// moment to the millisecond, one clip in pieces with every stem in
    /// them. `seconds` and `peakSeconds` default to the edit's, as Make
    /// Music's do. With stems, the drums sit out the plan's open.
    ///
    /// `asLayer` keeps the music there and puts the take on a sound track of
    /// its own beside it (a piano over a beach, a drone under wind): each
    /// clip keeps its own level and its own stems lanes.
    @discardableResult
    func placeMusicTake(_ index: Int, seconds: Double? = nil, peakSeconds: Double? = nil,
                        asLayer: Bool = false) async -> UUID? {
        await placeMusicTakeFitted(index, seconds: seconds, peakSeconds: peakSeconds, asLayer: asLayer)?.clip
    }

    @discardableResult
    func placeMusicTakeFitted(_ index: Int, seconds: Double? = nil, peakSeconds: Double? = nil,
                              asLayer: Bool = false) async -> (clip: UUID, fit: MusicTakeFit?)? {
        guard music.takes.indices.contains(index), let document else { return nil }
        let take = music.takes[index]
        let file = URL(fileURLWithPath: take.path)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let length = seconds ?? max(MusicRequest.shortestSeconds, musicDefaultSeconds)
        let cue = peakSeconds ?? musicAutoPeakSeconds(seconds: length)
        let fit = take.needsRecut(seconds: length, cueAt: cue)
            ? MusicTakeFit.make(take, seconds: length, cueAt: cue) : nil
        let start = musicStartMS + (fit?.delayMS ?? 0)
        var landed: UUID?
        await asOneUndoStepAwaiting {
            var track: UUID?
            if !asLayer, let old = music.placedClip, document.layer(id: old) != nil {
                track = document.trackID(ofClip: old)
                perform { $0.removeLayers(ids: [old]) }
            }
            let span = start..<max(start + 1, document.documentDurationMS)
            if track == nil { track = self.document?.agentSoundTrack(for: span) }
            // Named for its take as it lands, so the line on the canvas says
            // "Music, take 2" rather than the file's name.
            landed = await placeTimelineFile(file, atMS: start, onTrack: track, named: Self.musicClipName(index))
            if let landed {
                await giveStems(of: take, to: landed)
                laidOut(take, fit: fit, on: landed)
            }
        }
        guard let landed else { return nil }
        MusicServer.keep(file.path)
        music.placed(index, as: landed)
        selectedTrackIDs = self.document?.trackID(ofClip: landed).map { [$0] } ?? []
        return (landed, fit)
    }

    /// The take's cut and its stems' plan on the clip, inside the placing's
    /// undo step: the fit's pieces and fade out where it was re-cut, and the
    /// drums out of the open where the clip has stems.
    private func laidOut(_ take: MusicTake, fit: MusicTakeFit?, on clip: UUID) {
        let drums = fit.map { $0.drums } ?? MusicTakeFit.drumsOut(of: take)
        guard fit != nil || drums != nil else { return }
        perform(announcing: false) {
            $0.updateLayer(id: clip) { layer in
                if let fit, !fit.pieces.isEmpty {
                    layer.setClipPieces(ClipPieces(pieces: fit.pieces, sourceLengthMS: layer.time?.sourceLengthMS))
                }
                if let drums, layer.stem(.drums) != nil { layer.setStem(.drums, level: drums) }
                // The fit's fade out on the clip: the fade down of a cut whose
                // final hit would not land, or the last of a ring cut short.
                if let fit, fit.fadeOutMS > 0, let length = layer.clipPieces?.totalLengthMS ?? layer.time?.lengthMS {
                    var level = layer.soundLevel ?? AudioLevel()
                    level.setFadeOut(fit.fadeOutMS, lengthMS: length,
                                     curve: fit.fit.fadesDown ? MusicTakeFit.fadeCurve : nil)
                    layer.soundLevel = level
                }
            }
        }
    }

    /// Hands a placed take's parts to its clip, so it plays as its stems
    /// (`SoundStems.swift`): each file put on record with the sound library
    /// and the document's media. Called inside the placing's undo step.
    /// A take with no stems, or one whose files are gone, stays one sound.
    func giveStems(of take: MusicTake, to clip: UUID) async {
        var stems: [SoundStem] = []
        for (part, path) in take.stemFiles {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path),
                  let sound = await SoundLibrary.shared.sound(at: url) else { return }
            stems.append(SoundStem(part: part, sound: sound))
        }
        guard !stems.isEmpty, document?.layer(id: clip) != nil else { return }
        perform(announcing: false) {
            $0.updateLayer(id: clip) { $0.soundStems = stems }
            for (stem, (_, path)) in zip(stems, take.stemFiles) {
                $0.rememberMedia(.sound(stem.sound), named: (path as NSString).lastPathComponent)
            }
        }
    }

    /// Where the music peaks when nobody says, for music `seconds` long from
    /// the In mark: a marker named Drop, else the end card's start.
    func musicAutoPeakSeconds(seconds: Double) -> Double? {
        let start = musicStartMS
        return document?.musicPeakSeconds(startMS: start, endMS: start + Int((seconds * 1000).rounded()))
    }

    /// The markers the sheet's Peak row offers, inside music `seconds` long.
    func musicPeakMarkers(seconds: Double) -> [TimelineMarker] {
        let start = musicStartMS
        let end = start + Int((seconds * 1000).rounded())
        return (document?.markers ?? []).filter { $0.atMS > start + 999 && $0.atMS < end - 999 }
    }

    /// What a take is called on the timeline: "Music, take 2".
    static func musicClipName(_ index: Int) -> String { "Music, take \(index + 1)" }

    /// Whether the clip a take became is still under the edit (an undo takes it away).
    var placedMusicTake: Int? {
        guard let clip = music.placedClip, document?.layer(id: clip) != nil else { return nil }
        return music.placedTake
    }
}
