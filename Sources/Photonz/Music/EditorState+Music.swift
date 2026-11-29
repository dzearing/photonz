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
    /// Where its biggest moment lands, seconds from where it starts; nil for
    /// the end card's start, or none.
    var peakSeconds: Double?

    private(set) var making = false
    private(set) var progress: MusicProgress?
    /// When the request went off, and when the take being made began.
    private(set) var startedAt: Date?
    private(set) var takeStartedAt: TimeInterval?
    /// What the last request asked for, for the bar's time left.
    private(set) var askedSeconds: Double = 30
    /// Every take made for this edit, each batch best first, newest batch last.
    private(set) var takes: [MusicTake] = []
    /// Which take is under the edit, and as which clip.
    private(set) var placedTake: Int?
    private(set) var placedClip: UUID?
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
    }

    fileprivate func placed(_ take: Int?, as clip: UUID?) {
        placedTake = take
        placedClip = clip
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
        if !music.making { music.seconds = (musicDefaultSeconds * 10).rounded() / 10 }
        music.isAsking = true
    }

    /// The sheet's Make: a request in the background, the best take placed.
    func makeMusicFromTheSheet() {
        let call = AgentMusicCall(prompt: music.prompt, seconds: music.seconds,
                                  bpm: music.bpm.flatMap { MusicRequest.tempos.contains($0) ? $0 : nil }, peakSeconds: music.peakSeconds,
                                  takes: MusicRequest.defaultTakes, place: true)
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
            guard await placeMusicTake(first) != nil else {
                throw AgentWork.Failure("make_music: the take was made but could not go under the edit.")
            }
        }
        return made
    }

    /// Puts take `index` (from 0) under the edit, in place of the take there
    /// now, on a sound track free for its length (a new one when none is), as
    /// one undo step. Answers the clip it became.
    @discardableResult
    func placeMusicTake(_ index: Int) async -> UUID? {
        guard music.takes.indices.contains(index), let document else { return nil }
        let file = URL(fileURLWithPath: music.takes[index].path)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let start = musicStartMS
        var landed: UUID?
        await asOneUndoStepAwaiting {
            var track: UUID?
            if let old = music.placedClip, document.layer(id: old) != nil {
                track = document.trackID(ofClip: old)
                perform { $0.removeLayers(ids: [old]) }
            }
            let span = start..<max(start + 1, document.documentDurationMS)
            if track == nil { track = self.document?.agentSoundTrack(for: span) }
            landed = await placeTimelineFile(file, atMS: start, onTrack: track)
            if let landed { renameClip(landed, to: Self.musicClipName(index)) }
        }
        guard let landed else { return nil }
        music.placed(index, as: landed)
        selectedTrackIDs = self.document?.trackID(ofClip: landed).map { [$0] } ?? []
        return landed
    }

    /// What a take is called on the timeline: "Music, take 2".
    static func musicClipName(_ index: Int) -> String { "Music, take \(index + 1)" }

    /// Whether the clip a take became is still under the edit (an undo takes it away).
    var placedMusicTake: Int? {
        guard let clip = music.placedClip, document?.layer(id: clip) != nil else { return nil }
        return music.placedTake
    }
}
