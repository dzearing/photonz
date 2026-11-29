import AVFoundation
import Foundation
import PhotonzCore

// Hearing the sound under the playhead while you drag it
// (`docs/design/video-audio.md` §5b).
//
// **It works nothing out.** `ScrubAudition.windows(in:movingFromMS:toMS:)`
// says which file, which frames of it, which way round and how loud; this
// reads exactly that out of the file and plays it once. So a scrub is the same
// sound as playing and the same sound as an export, for the same reason those
// two agree: there is one plan and three renderers of it.
//
// Its own engine rather than a second path through `DocumentAudioPlayer`,
// because the two want opposite things. Playing schedules whole pieces against
// one engine start and lets the engine's clock carry them. A scrub has no
// clock: the clock is somebody's hand, so there is nothing to schedule ahead
// and every grain is decided at the moment the hand asks for it.
//
// **Nothing here runs on the main thread except the arithmetic.** Starting an
// audio engine costs tens of milliseconds and seeking a compressed file can
// cost a frame, and either of those on the main thread is the playhead
// visibly stopping to listen. So the engine and the files live in
// `ScrubAudioEngine` below, off the main actor, and the hand only ever hands
// it a list of values and carries on.

/// The hand on the playhead: how often a grain is due, and what has come out
/// so far. The engine itself is somewhere else.
@MainActor
final class ScrubAudioPlayer {

    /// How often a grain is allowed to start, which is exactly how long one
    /// is: they butt up against each other, so a hand moving steadily makes a
    /// continuous sound and a hand that stops goes quiet inside a grain.
    static let grainInterval = Double(ScrubAudition.windowMS) / 1000

    private let engine = ScrubAudioEngine()

    /// Where the playhead was when the last grain was taken, and when that
    /// was. The pair is the whole of the pacing: a grain covers the ground
    /// between them, which is what makes the direction of the drag the
    /// direction of the sound.
    private var lastGrainMS: Int?
    private var lastGrainAt: Date?
    /// Which grain this is, so one that arrives at the engine behind a later
    /// one is dropped rather than played out of order.
    private var grainNumber = 0

    /// How many grains this drag has sent. Nought until the hand has actually
    /// moved for a grain's worth of time, which is what keeps a single CLICK
    /// on the timeline silent: a click is over before the first grain is due.
    private(set) var grainsPlayed = 0

    /// How many of those played back to front, which is the whole of dragging
    /// backwards.
    private(set) var grainsReversed = 0

    /// Which layers have actually been heard during this drag. Two sounds laid
    /// over each other put two ids in here, which is how a walk says they were
    /// both heard rather than only the top one.
    private(set) var layersHeard: Set<UUID> = []

    /// The longest a single grain has cost THE HAND, in milliseconds: the
    /// arithmetic and handing it over, and nothing else. The one number that
    /// says whether the sound is costing the picture.
    private(set) var worstGrainMS: Double = 0

    /// Whether a drag is in hand.
    var isAuditioning: Bool { lastGrainMS != nil }

    /// Whether sound has actually come out of this drag.
    var isMakingSound: Bool { isAuditioning && grainsPlayed > 0 }

    /// The loudest sample this drag has actually put on the engine.
    ///
    /// The difference between "fifteen grains were scheduled" and "something
    /// was audible": fifteen grains of silence schedule exactly as well as
    /// fifteen grains of somebody talking. Nought means nothing came out.
    func loudestSample() async -> Float { await engine.loudestSample }

    // MARK: - The drag

    /// A drag on the playhead started here. Nothing is heard yet: what is
    /// heard is movement, and so far there has been none.
    ///
    /// The files are opened and the engine started from here, off the main
    /// thread, so by the time the first grain is due — a sixteenth of a second
    /// later — there is something to play it on. Usually it is already
    /// running: `getReady(_:)` started it when the pointer came over the ruler
    /// or the clock stopped, and it stays up a while after each drag.
    func begin(_ mix: [AudioMixSegment], atMS ms: Int) {
        lastGrainMS = ms
        lastGrainAt = Date()
        grainNumber = 0
        grainsPlayed = 0
        grainsReversed = 0
        layersHeard = []
        worstGrainMS = 0
        let (opening, layerSounds) = Self.sounds(in: mix)
        Task { [engine] in await engine.warmUp(files: opening, layerSounds: layerSounds) }
    }

    /// How long the engine stays up after a drag, or after `getReady(_:)`,
    /// for the next drag to find it running.
    ///
    /// Starting the output is what a drag must never wait for. The engine
    /// starting at the press held the window server up about forty
    /// milliseconds later, for 12 to 22 ms, in six drags out of six on the 6
    /// minute reference edit: the main thread stood in the commit of that
    /// refresh's picture, and the picture trailed the hand by three refreshes
    /// (`scrubbing-a-long-edit-never-trails-the-pointer-b`, pass 4). With the
    /// engine already up, none of six did. Long enough for somebody hunting
    /// to look at a frame and drag again; short enough that a Mac left
    /// paused is not keeping its output awake.
    static let lingerSeconds: Double = 10

    /// A drag looks likely soon: the pointer came over the ruler or the scrub
    /// bar, or the clock stopped. Opens the files and starts the engine now,
    /// silently, so the press finds it running, and gives it all back after
    /// `lingerSeconds` if no drag comes.
    func getReady(_ mix: [AudioMixSegment]) {
        guard !isAuditioning else { return }
        let (opening, layerSounds) = Self.sounds(in: mix)
        guard !layerSounds.isEmpty else { return }
        let linger = Self.lingerSeconds
        Task { [engine] in
            await engine.warmUp(files: opening, layerSounds: layerSounds)
            await engine.quiet(givingBackAfter: linger)
        }
    }

    /// Whether the scrub's engine is putting anything out right now, warm and
    /// silent included: a warm engine still keeps the Mac's output running.
    func isEngineRunning() async -> Bool { await engine.isEngineRunning }

    /// Its window closed: everything stops now, the linger too, and nothing
    /// asked of it after this starts the engine again.
    func retire() {
        lastGrainMS = nil
        lastGrainAt = nil
        Task { [engine] in await engine.retire() }
    }

    /// Every file the mix plays and which file each layer plays from.
    private static func sounds(in mix: [AudioMixSegment]) -> (files: [UUID: URL], layers: [UUID: UUID]) {
        var urls: [UUID: URL] = [:]
        for segment in mix where segment.isAudible && urls[segment.sound.id] == nil {
            urls[segment.sound.id] = SoundLibrary.shared.url(for: segment.sound)
        }
        // Which file each layer plays, because a node has to be wired up at
        // the format of the file it will be handed buffers from: a recording
        // at 48kHz and a piece of music at 44.1kHz cannot share one.
        var layerSounds: [UUID: UUID] = [:]
        for segment in mix where segment.isAudible { layerSounds[segment.layerID] = segment.sound.id }
        return (urls.compactMapValues { $0 }, layerSounds)
    }

    /// The playhead landed on a new moment. Takes a grain if one is due, and
    /// says whether it did.
    @discardableResult
    func moved(_ mix: [AudioMixSegment], toMS ms: Int) -> Bool {
        guard let fromMS = lastGrainMS, let since = lastGrainAt else { return false }
        let now = Date()
        guard now.timeIntervalSince(since) >= Self.grainInterval else { return false }
        lastGrainMS = ms
        lastGrainAt = now
        let windows = ScrubAudition.windows(in: mix, movingFromMS: fromMS, toMS: ms)
        guard !windows.isEmpty else { return false }
        grainNumber += 1
        grainsPlayed += 1
        if windows.contains(where: \.isReversed) { grainsReversed += 1 }
        layersHeard.formUnion(windows.map(\.layerID))
        let number = grainNumber
        Task { [engine] in await engine.play(windows, number: number) }
        worstGrainMS = max(worstGrainMS, Date().timeIntervalSince(now) * 1000)
        return true
    }

    /// How loud it is heard: the transport's speaker and slider, the same
    /// level a playthrough is heard at.
    func setOutputGain(_ gain: Double) {
        let held = Float(min(max(0, gain), 1))
        Task { [engine] in await engine.setOutputGain(held) }
    }

    /// The hand let go. Every sound stops at once: what is under the playhead
    /// when nobody is dragging is a picture, not a sound. The engine itself
    /// stays up for `lingerSeconds`, for the next drag of a hunt, and then
    /// every node and file goes back.
    func end() {
        lastGrainMS = nil
        lastGrainAt = nil
        let linger = Self.lingerSeconds
        Task { [engine] in await engine.quiet(givingBackAfter: linger) }
    }
}

/// The engine, the open files and the nodes, all off the main actor.
///
/// Everything crossing into it is a value — a window, a file's location, a
/// layer's id — so nothing about audio ever has to be held still for the main
/// thread, and the main thread never waits on a decode.
actor ScrubAudioEngine {

    private let engine = AVAudioEngine()
    /// One node per LAYER, so two sounds under the playhead stay two sounds
    /// and neither cuts the other off.
    private var nodes: [UUID: AVAudioPlayerNode] = [:]
    /// The files this scrub has opened, kept for the length of the drag: a
    /// drag asks for the same file twenty times a second.
    private var files: [UUID: AVAudioFile] = [:]
    private var running = false
    /// Its window closed (`retire`): never started again.
    private var retired = false
    var isEngineRunning: Bool { engine.isRunning }
    /// Counts every warm up and grain, so a give back that was waiting out
    /// the linger can tell a drag came since and leave the engine up.
    private var generation = 0
    /// The last grain actually played, so one that arrives late is dropped
    /// rather than played after the one that should have followed it.
    private var lastPlayed = 0
    /// The loudest sample put on the engine since the last warm up.
    private(set) var loudestSample: Float = 0
    /// Counts the engine's audio cycles: no grain is played until the output
    /// has finished one since the start, because a player started before
    /// that waits five seconds for it and then takes the app down
    /// (`OutputHeartbeat`). A grain dropped while a slow output wakes is a
    /// sliver of sound nobody misses.
    private let heartbeat = OutputHeartbeat()
    private var heartbeatNode: AVAudioSourceNode?
    private var beatsAtStart = 0

    /// Open the files, wire a node per layer, start the engine. Called at the
    /// press, so the first grain a sixteenth of a second later has somewhere
    /// to go.
    func warmUp(files opening: [UUID: URL], layerSounds: [UUID: UUID]) {
        guard !retired else { return }
        generation += 1
        lastPlayed = 0
        loudestSample = 0
        for (id, url) in opening where files[id] == nil {
            files[id] = try? AVAudioFile(forReading: url)
        }
        for (layer, soundID) in layerSounds where nodes[layer] == nil {
            // Each node at ITS OWN file's format: a node handed a buffer in a
            // format it was not connected at is a crash, not a wrong noise.
            guard let format = files[soundID]?.processingFormat else { continue }
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            nodes[layer] = node
        }
        // An engine left up between drags can have been stopped under it (the
        // output changed: headphones in, a display's speakers gone), and a
        // node played on a stopped engine is an exception nothing can catch.
        // So it is asked, not remembered.
        if running, !engine.isRunning {
            startAgainOnTheNewOutput()
            return
        }
        guard !nodes.isEmpty, !running else { return }
        if heartbeatNode == nil { heartbeatNode = heartbeat.attach(to: engine) }
        engine.prepare()
        beatsAtStart = heartbeat.count
        running = (try? engine.start()) != nil
    }

    func setOutputGain(_ gain: Float) {
        engine.mainMixerNode.outputVolume = gain
    }

    /// The main mixer wired to the output as it is now, the heartbeat put on
    /// again at its rate, and the engine started. Every node stays attached at
    /// its own file's format: a mixer takes any rate in.
    private func startAgainOnTheNewOutput() {
        for (_, node) in nodes { node.stop() }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        if let heartbeatNode { engine.detach(heartbeatNode) }
        heartbeatNode = heartbeat.attach(to: engine)
        engine.prepare()
        beatsAtStart = heartbeat.count
        running = (try? engine.start()) != nil
        if running { restartsAfterAChange += 1 }
    }

    /// How many times a drag found the engine stopped under it and started it
    /// again. For a walk.
    private(set) var restartsAfterAChange = 0

    /// Play one tick's worth: a grain per piece of sound under the playhead.
    func play(_ windows: [ScrubWindow], number: Int) {
        guard !retired else { return }
        // The output changed in the middle of a drag (headphones, a rate set
        // by another app): the engine stopped itself, so it is started again
        // here and the grains carry on once its output has turned over,
        // rather than the rest of the drag being silent
        // (`SoundOutputChange`, 2026-11-28).
        if running, SoundOutputChange.stoppedUnderneath(playing: true, engineRunning: engine.isRunning) {
            startAgainOnTheNewOutput()
        }
        guard running, engine.isRunning, number > lastPlayed,
              heartbeat.hasTurnedOver(since: beatsAtStart) else { return }
        generation += 1
        lastPlayed = number
        for window in windows {
            guard let file = files[window.sound.id],
                  let node = nodes[window.layerID],
                  let buffer = grain(from: file, window: window) else { continue }
            node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            if !node.isPlaying { node.play() }
        }
    }

    /// Silent at once, every node stopped with whatever it still had to play,
    /// and everything given back `seconds` from now unless a drag has come
    /// in the meantime.
    func quiet(givingBackAfter seconds: Double) {
        for (_, node) in nodes { node.stop() }
        let mark = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            await self?.stop(ifStill: mark)
        }
    }

    func retire() {
        retired = true
        stop()
    }

    private func stop(ifStill mark: Int) {
        guard generation == mark else { return }
        stop()
    }

    /// Everything back: the nodes stopped and detached, the files closed, the
    /// engine given up, so nothing is left running once nobody is scrubbing.
    func stop() {
        for (_, node) in nodes {
            node.stop()
            engine.detach(node)
        }
        nodes = [:]
        files = [:]
        if running { engine.stop() }
        running = false
    }

    /// The samples themselves: read where the window says, turned round where
    /// the hand is going backwards, and faded at both ends.
    ///
    /// The fade is not decoration. A grain is a waveform cut off wherever it
    /// happened to be, and a waveform cut off mid-cycle is a click; a run of
    /// them is a buzz loud enough to drown what you were listening for.
    private func grain(from file: AVAudioFile, window: ScrubWindow) -> AVAudioPCMBuffer? {
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0 else { return nil }
        let start = AVAudioFramePosition((Double(window.sourceInMS) / 1000 * rate).rounded())
        guard start >= 0, start < file.length else { return nil }
        let wanted = AVAudioFrameCount(max(1, (Double(window.lengthMS) / 1000 * rate).rounded()))
        let count = min(wanted, AVAudioFrameCount(file.length - start))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)
        else { return nil }
        file.framePosition = start
        guard (try? file.read(into: buffer, frameCount: count)) != nil,
              buffer.frameLength > 0, let channels = buffer.floatChannelData else { return nil }

        let frames = Int(buffer.frameLength)
        let fade = max(1, min(Int(Double(ScrubAudition.fadeMS) / 1000 * rate), frames / 2))
        let gain = Float(window.gain)
        for channel in 0..<Int(format.channelCount) {
            let samples = channels[channel]
            if window.isReversed {
                var head = 0, tail = frames - 1
                while head < tail {
                    let keep = samples[head]
                    samples[head] = samples[tail]
                    samples[tail] = keep
                    head += 1
                    tail -= 1
                }
            }
            for index in 0..<frames {
                var level = gain
                if index < fade {
                    level *= Float(index) / Float(fade)
                } else if index >= frames - fade {
                    level *= Float(frames - 1 - index) / Float(fade)
                }
                samples[index] *= level
                loudestSample = max(loudestSample, abs(samples[index]))
            }
        }
        return buffer
    }
}
