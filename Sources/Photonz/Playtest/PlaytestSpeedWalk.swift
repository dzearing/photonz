// The speed walk's hands and eyes (task
// `a-speed-walk-measures-the-long-reference-edit-th`): plays, scrubs, edits,
// scrolls and exports the reference edit the way a person does, takes a look
// at every display refresh, and hands the looks to `SpeedWalk` (PhotonzCore)
// to count. Every measure adds to one `SpeedRun`, written as `speed.json`
// beside the walk's pictures after each step, so a walk that stops part way
// still leaves what it measured.
//
// Probe builds only, like the rest of the harness.
#if PHOTONZ_PLAYTEST
import AppKit
import PhotonzCore
import PhotonzMedia
import PhotonzRender
import QuartzCore

@MainActor
final class SpeedWalkProbe {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private let out: URL
    private let scriptURL: URL
    private(set) var run: SpeedRun

    init(out: URL, scriptURL: URL) {
        self.out = out
        self.scriptURL = scriptURL
        let day = ISO8601DateFormatter()
        run = SpeedRun(minutes: nil, form: "short", head: Self.head, date: day.string(from: Date()),
                       machine: Self.machine, frameStepMS: MovieRef.frameStepMS)
    }

    /// Does one measure and says in a line what it found.
    func measure(_ step: PlaytestSpeedMeasure, editor: EditorState) async throws -> String {
        if let form = step.form { run.form = form }
        if run.minutes == nil, editor.documentLengthMS > 0 {
            run.minutes = Int((Double(editor.documentLengthMS) / 60_000).rounded())
        }
        defer { write() }
        switch step.measure {
        case .play:
            let said = try await play(editor, fromMS: step.fromMS ?? 0, seconds: step.seconds ?? 60)
            if let whole = run.plays.first, let short = step.playShortfall(whole) {
                throw Failure(description: short + ". Read: " + said)
            }
            return said
        case .starts: return try await starts(editor, step)
        case .scrub: return try await scrub(editor, speeds: step.speeds)
        case .edits: return try await edits(editor, step.edits, fromMS: step.fromMS)
        case .idleBuilds: return try await idleBuilds(editor, seconds: step.seconds ?? 3, fromMS: step.fromMS)
        case .timeline: return try await timeline(editor, parts: step.parts)
        case .pictures: return try await pictures(editor, fromMS: step.fromMS ?? 0, seconds: step.seconds ?? 6,
                                                  keep: step.keep, when: step.when.first)
        case .memory: return try await memory(editor, step)
        case .export: return try await export(editor, step)
        case .compare: return try compare(step)
        case nil: throw Failure(description: "\(step.rawMeasure) is not a measure")
        }
    }

    // MARK: - Playing

    private func frames(_ editor: EditorState) throws -> DisplayFrames {
        guard let view = editor.hostWindow?.contentView else {
            throw Failure(description: "the editor has no window to take display refreshes from")
        }
        return DisplayFrames(view: view)
    }

    private func play(_ editor: EditorState, fromMS: Int, seconds: Double) async throws -> String {
        guard let document = editor.document, document.hasTime else {
            throw Failure(description: "there is no video in this window to play")
        }
        let frames = try frames(editor)
        defer { frames.invalidate() }
        editor.pauseDocument()
        editor.scrubDocument(toMS: fromMS)
        await settle(editor, frames: frames)
        let picturesBefore = editor.canvasFrameCount
        editor.playDocument(rate: 1)
        let start = CACurrentMediaTime()
        // The longest pass while it plays, whatever ran in it: Space's own
        // answer and every clip, title and transition the minute crosses.
        MainThreadMeter.shared.reset()
        // The moment Space went down is a look too, and so is the moment the
        // stretch ends: on an hour-long edit one tick of the clock held the
        // main thread for over a minute, and a run of one look read as no
        // time at all (2026-11-13).
        var samples: [SpeedWalk.PlaySample] = [
            SpeedWalk.PlaySample(wallMS: 0, playheadMS: editor.documentTimeMS, shownMS: editor.shownMomentMS),
        ]
        var looks = 0, silent = 0
        var nextSoundLook = 1.0
        let audible = editor.audioMix.filter(\.isAudible)
        var firstQuietMS: Int?
        // A half second of what actually comes out, at every whole minute
        // the playhead passes: heard in the room, not just scheduled.
        var heardAtMinute: [Int: Double] = [:]
        var listening: Task<Void, Never>?
        var nextListenMinute = fromMS / 60_000 + (fromMS % 60_000 == 0 ? 0 : 1)
        var worstClockApartMS = 0
        var clockAheadMS: [Int] = []
        var soundBehindMS: [Double] = []
        var outputLatencyMS = 0.0
        while CACurrentMediaTime() - start < seconds, editor.isDocumentPlaying {
            await frames.next()
            let now = CACurrentMediaTime() - start
            samples.append(SpeedWalk.PlaySample(wallMS: now * 1000, playheadMS: editor.documentTimeMS,
                                                shownMS: editor.shownMomentMS))
            if now >= nextSoundLook {
                // Silent when the engine has stopped, or when a piece the
                // plan has sounding at the playhead is not on it: the sound
                // of a long edit going quiet part way while the picture goes
                // on (task `find-out-whether-a-long-edit-goes-quiet-after-it`).
                looks += 1
                let at = editor.documentTimeMS
                let held = Set(editor.audioPlayer.scheduledSegments)
                let missing = audible.filter { $0.contains(ms: at) && !held.contains($0) }
                if !editor.audioPlayer.isPlaying || !missing.isEmpty { silent += 1 }
                if !missing.isEmpty, firstQuietMS == nil { firstQuietMS = at }
                if at >= nextListenMinute * 60_000, listening == nil {
                    let minute = nextListenMinute
                    nextListenMinute = at / 60_000 + 1
                    let player = editor.audioPlayer
                    listening = Task { @MainActor in
                        heardAtMinute[minute] = await player.listenForLevel(seconds: 0.5) ?? 0
                        listening = nil
                    }
                }
                if let clockMS = editor.audioPlayer.engineClockMS {
                    worstClockApartMS = max(worstClockApartMS, abs(clockMS - at))
                    clockAheadMS.append(clockMS - at)
                }
                // The sound against the picture a person sees: the picture
                // handed to the canvas by now goes up at the next refresh,
                // and what the speaker is putting out at that same instant,
                // its own latency counted, is set beside it.
                if let shown = editor.shownMomentMS,
                   let onGlass = frames.refresh(atOrAfter: CACurrentMediaTime()),
                   let heard = editor.audioPlayer.heard(atHostSeconds: onGlass) {
                    soundBehindMS.append(SpeedWalk.SyncTally.soundBehindMS(shownMS: shown, heardMS: heard.ms,
                                                                            frameStepMS: MovieRef.frameStepMS))
                    outputLatencyMS = heard.outputLatencyMS
                }
                nextSoundLook += 1
            }
        }
        samples.append(SpeedWalk.PlaySample(wallMS: (CACurrentMediaTime() - start) * 1000,
                                            playheadMS: editor.documentTimeMS, shownMS: editor.shownMomentMS))
        await listening?.value
        let leftOut = editor.audioPlayer.droppedSegments
        let heard = heardAtMinute.keys.sorted()
            .map { String(format: "%d:%.3f", $0, heardAtMinute[$0] ?? 0) }.joined(separator: " ")
        let lateSkewMS = editor.audioPlayer.worstLateSkewMS
        let reachedMS = editor.documentTimeMS
        let longestPassMS = MainThreadMeter.shared.longestMS
        editor.pauseDocument()
        // The renderer's own account of the pictures it drew meanwhile. It
        // keeps the last few hundred, which a minute of play at the clock's
        // pace can outrun, so it speaks for the end of the stretch.
        let pictures = editor.canvasFrameCount - picturesBefore
        let times = editor.recentCompositeTimes.suffix(max(0, pictures))
        run.composites = SpeedWalk.CompositeTally(pictures: pictures, drawMS: times.map(\.drawMS),
                                                  askedToShownMS: times.map(\.sinceAskedMS))

        let step = MovieRef.frameStepMS
        var whole = SpeedWalk.tally(samples, frameStepMS: step)
        whole.longestPassMS = longestPassMS
        let spans = SpeedWalk.transitionSpans(of: document)
            .filter { $0.range.lowerBound >= fromMS && $0.range.upperBound <= reachedMS }
        let cuts = spans.map { SpeedWalk.tally(samples, over: $0, frameStepMS: step) }
        run.plays.removeAll()
        run.plays = [whole] + cuts
        let sync = soundBehindMS.isEmpty ? nil
            : SpeedWalk.SyncTally(soundBehindMS: soundBehindMS, outputLatencyMS: outputLatencyMS)
        run.sound = SpeedWalk.SoundTally(piecesLeftOut: leftOut, silentLooks: silent, looks: looks, sync: sync)
        let worstCut = cuts.max { $0.worstGapMS < $1.worstGapMS }
        let droppedAt = SpeedWalk.droppedMoments(samples, frameStepMS: step)
        return String(format: "played %.1fs from %@ to %@: %d of %d frames shown, %d dropped, worst gap %.0fms",
                      whole.seconds, SpeedWalk.clock(fromMS), SpeedWalk.clock(reachedMS),
                      whole.framesShown, whole.framesDue, whole.dropped, whole.worstGapMS)
            + (droppedAt.isEmpty ? "" : " (due at " + droppedAt.prefix(8).map(SpeedWalk.clock).joined(separator: ", ")
                + (droppedAt.count > 8 ? ", ..." : "") + ")")
            + (whole.firstPictureMS.map { String(format: ", first new picture %.0fms after Space", $0) } ?? "")
            + String(format: ", longest main thread pass %.0fms", longestPassMS)
            + "; \(cuts.count) transitions crossed, \(cuts.filter { $0.dropped > 0 }.count) of them dropped frames"
            + (worstCut.map { String(format: ", the worst %@ (%d of %d dropped, gap %.0fms)", $0.label,
                                     $0.dropped, $0.framesDue, $0.worstGapMS) } ?? "")
            + "; sound: \(leftOut) piece(s) left out, silent at \(silent) of \(looks) one-second looks"
            + (firstQuietMS.map { " (first at \(SpeedWalk.clock($0)))" } ?? "")
            + (heard.isEmpty ? "" : ", level heard at each minute \(heard)")
            + String(format: ", pieces put on while playing landed within %.0fms of the press's clock, "
                     + "which was within %dms of the playhead (%dms ahead of it at the median)",
                     lateSkewMS, worstClockApartMS, clockAheadMS.sorted().dropFirst(clockAheadMS.count / 2).first ?? 0)
            + (sync.map {
                String(format: "; against the picture on screen the sound came out %.0fms behind it at the median "
                       + "(%.0fms to %.0fms over %d looks, the output's own %.0fms counted): %@",
                       $0.medianBehindMS, $0.earliestBehindMS, $0.latestBehindMS, $0.looks, $0.outputLatencyMS,
                       $0.withinTightLimit ? "in step" : $0.inStep ? "in step, but more than 45ms off" : "OUT OF STEP")
            } ?? "")
            + String(format: "; the renderer handed the canvas %d pictures, drawn in %.0fms (median) to %.0fms, "
                     + "%.0fms (median) to %.0fms from asked to arrived", pictures,
                     run.composites?.drawMedianMS ?? 0, run.composites?.drawWorstMS ?? 0,
                     run.composites?.askedToShownMedianMS ?? 0, run.composites?.askedToShownWorstMS ?? 0)
    }

    /// Waits for the picture at the playhead to come in (at most three
    /// seconds) so a measure starts from a settled window.
    private func settle(_ editor: EditorState, frames: DisplayFrames) async {
        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < 3 {
            await frames.next()
            if editor.shownMomentMS == editor.documentTimeMS, CACurrentMediaTime() - start > 0.5 { break }
        }
    }

    // MARK: - Starting

    /// Puts the playhead on `ms` and waits until Space should go down there
    /// (`PlaytestSpeedMeasure.whens`). It comes from a place a person would
    /// jump from, far enough that nothing of this one is in hand.
    private func arrive(_ editor: EditorState, at ms: Int, when: String, frames: DisplayFrames) async {
        editor.pauseDocument()
        editor.scrubDocument(toMS: ms > editor.documentLengthMS / 2 ? ms / 4 : ms + editor.documentLengthMS / 3)
        await settle(editor, frames: frames)
        let rested = CACurrentMediaTime()
        while CACurrentMediaTime() - rested < 1 { await frames.next() }
        editor.scrubDocument(toMS: ms)
        let start = CACurrentMediaTime()
        switch when {
        case "rested":
            while CACurrentMediaTime() - start < 2 { await frames.next() }
        case "jumped":
            while CACurrentMediaTime() - start < 3, editor.playtestShownExactMomentMS != ms { await frames.next() }
        default:
            break
        }
    }

    /// How long after Space the first moving picture comes, from each place.
    private func starts(_ editor: EditorState, _ step: PlaytestSpeedMeasure) async throws -> String {
        guard editor.document?.hasTime == true else {
            throw Failure(description: "there is no video in this window to play")
        }
        let frames = try frames(editor)
        defer { frames.invalidate() }
        let seconds = step.seconds ?? 3
        var lines: [String] = []
        var tallies: [SpeedWalk.StartTally] = []
        for when in step.when.isEmpty ? PlaytestSpeedMeasure.whens : step.when {
            for place in step.places {
                let label = "\(SpeedWalk.clock(place)) \(when)"
                var worst: SpeedWalk.StartTally?
                var each: [String] = []
                for _ in 0..<step.runs {
                    await arrive(editor, at: place, when: when, frames: frames)
                    editor.playDocument(rate: 1)
                    let start = CACurrentMediaTime()
                    var samples = [SpeedWalk.PlaySample(wallMS: 0, playheadMS: place, shownMS: editor.shownMomentMS)]
                    while CACurrentMediaTime() - start < seconds, editor.isDocumentPlaying {
                        await frames.next()
                        samples.append(SpeedWalk.PlaySample(wallMS: (CACurrentMediaTime() - start) * 1000,
                                                            playheadMS: editor.documentTimeMS,
                                                            shownMS: editor.shownMomentMS))
                    }
                    editor.pauseDocument()
                    guard let one = SpeedWalk.start(samples, label: label, fromMS: place,
                                                    frameStepMS: MovieRef.frameStepMS) else {
                        throw Failure(description: "nothing moved in \(seconds)s from \(label)")
                    }
                    each.append(String(format: "%.0f (%d dropped, gap %.0f)", one.firstPictureMS, one.dropped, one.worstGapMS))
                    worst = worst?.worst(with: one) ?? one
                }
                if let worst { tallies.append(worst) }
                lines.append("\(label): " + each.joined(separator: ", "))
            }
        }
        run.starts = tallies
        return "first moving picture after Space, in ms: " + lines.joined(separator: "; ")
    }

    // MARK: - Scrubbing

    private func scrub(_ editor: EditorState, speeds: [String]) async throws -> String {
        let frames = try frames(editor)
        defer { frames.invalidate() }
        let length = editor.documentLengthMS
        guard length > 0 else { throw Failure(description: "there is nothing to scrub") }
        var lines: [String] = []
        for speed in speeds {
            let span = PlaytestSpeedMeasure.scrubSpan(speed, lengthMS: length)
            let low = span.lowerBound, high = min(span.upperBound, length)
            let count = PlaytestSpeedMeasure.scrubFrames(speed)
            editor.pauseDocument()
            editor.scrubDocument(toMS: low)
            await settle(editor, frames: frames)
            editor.beginPlayheadDrag()
            var at: [Double] = []
            var needed: [[UUID]] = [], neededAt: [Double] = [], drawn: [Set<UUID>?] = []
            editor.playtestRecordsDrawnFrames = true
            editor.playtestShownFrameIDs = nil
            defer { editor.playtestRecordsDrawnFrames = false }
            // The hand moves by the clock, as a person's does: it takes
            // `count` refreshes of the display to cross, and where it is at
            // each look is where the time says, however long the app took to
            // take the last move. A drag the app cannot keep up with is given
            // up at six times its length (fifteen seconds at least), and how
            // many of the display's refreshes the app answered is recorded.
            let refreshMS = frames.refreshInterval * 1000
            let duration = Double(count) * refreshMS / 1000
            let allowed = max(15, duration * 6)
            // The walk's own look for windows over the person's waits for the
            // window server, which a person's app never does: held while the
            // hand is on the clock (`PlaytestHarness.windowWatchIsHeld`).
            PlaytestHarness.holdWindowWatch()
            defer { PlaytestHarness.letWindowWatchGo() }
            let start = CACurrentMediaTime()
            // The hand moves on its own clock, once a refresh, a millisecond
            // after the display refreshes (`ScrubHand`), never waiting for
            // the look: a person's pointer does not wait for the app's
            // display link, which now and then calls back 5 ms late, and
            // until 2026-11-27 such a call held the hand still for a refresh
            // and a half and read as the picture falling behind.
            let mover = ScrubHand(frames: frames, start: start) { elapsed in
                editor.dragPlayhead(toMS: low + Int(Double(high - low) * min(1, elapsed / duration)))
                return editor.documentTimeMS
            }
            mover.begin()
            defer { mover.stop() }
            var looks = 0
            var linkAt: [Double?] = []
            while true {
                let elapsed = CACurrentMediaTime() - start
                if elapsed > allowed { break }
                let along = min(1, elapsed / duration)
                await frames.next()
                looks += 1
                at.append((CACurrentMediaTime() - start) * 1000)
                linkAt.append(frames.lastRefreshAt > 0 ? (frames.lastRefreshAt - start) * 1000 : nil)
                drawn.append(editor.playtestShownFrameIDs)
                mover.looked()
                // Past the end, it waits for the picture to arrive where the
                // hand stopped.
                if along >= 1, editor.shownMomentMS == editor.documentTimeMS,
                   editor.playtestShownExactMomentMS == editor.documentTimeMS { break }
            }
            mover.stop()
            let hand = mover.hand, handAt = mover.handAt
            editor.endPlayheadDrag()
            PlaytestHarness.letWindowWatchGo()
            let refresh = frames.refreshInterval * 1000
            // Each look is judged at the refresh it stands for, by what had
            // been put up before that refresh: what a person saw then. The
            // link calls back anywhere from 1 to 9 ms after a refresh, and
            // until 2026-11-27 the picture was read at the call, so the same
            // drag read 1 or 2 by when the call happened to come.
            let refreshes = SpeedWalk.refreshes(lookAtMS: at, linkAtMS: linkAt, refreshMS: refresh)
            let putUp = editor.playtestPicturesPutUp.map { (momentMS: $0.momentMS, atMS: ($0.at - start) * 1000) }
            let exactPutUp = editor.playtestPicturesPutUp.filter(\.exact)
                .map { (momentMS: $0.momentMS, atMS: ($0.at - start) * 1000) }
            let lags = SpeedWalk.scrubLags(hand: hand, handAtMS: handAt,
                                           shown: SpeedWalk.onScreen(putUp: putUp, atMS: refreshes),
                                           atMS: refreshes, refreshMS: refresh)
            let stats = SpeedWalk.lagStats(lags)
            let frameStats = SpeedWalk.lagStats(SpeedWalk.scrubLags(
                hand: hand, handAtMS: handAt, shown: SpeedWalk.onScreen(putUp: exactPutUp, atMS: refreshes),
                atMS: refreshes, refreshMS: refresh))
            let times = SpeedWalk.frameTimes(speed, refreshesAtMS: at, refreshMS: refresh)
            run.scrubs.removeAll { $0.speed == speed }
            let made = looks
            let took = (at.last ?? 0) / 1000
            var tally = SpeedWalk.ScrubTally(speed: speed, frames: count, lagMedianFrames: stats.median,
                                             lagWorstFrames: stats.worst, worstFrameMS: times.worstMS,
                                             movesMade: made, seconds: took)
            tally.frameLagMedianFrames = frameStats.median
            tally.frameLagWorstFrames = frameStats.worst
            // Every frame the hand crossed, not only where it was at each
            // look: going fast it crosses a second of film between two
            // refreshes, and a key frame shown from inside that second was
            // under it less than a refresh ago (`MovieKeyFrames`).
            if let document = editor.document {
                for (moment, time) in SpeedWalk.handPath(hand: hand, handAtMS: handAt, stepMS: MovieRef.frameStepMS) {
                    needed.append(document.movieFrames(atTimeMS: moment).map(\.ref.id))
                    neededAt.append(time)
                }
            }
            let sightStats = SpeedWalk.lagStats(SpeedWalk.sightLags(needed: needed, handAtMS: neededAt, drawn: drawn,
                                                                    atMS: at, refreshMS: refresh))
            tally.sightLagMedianFrames = sightStats.median
            tally.sightLagWorstFrames = sightStats.worst
            run.scrubs.append(tally)
            lines.append(String(format: "%@ (%d looks against %d refreshes, %.1fs against %.1fs at the display's pace): the picture "
                                + "trailed the hand by %d display frames in the middle, %d at worst, and the frame under "
                                + "the hand by %d in the middle, %d at worst, and what it shows of the recording by %d "
                                + "in the middle, %d at worst; longest refresh %.0fms",
                                speed, made, count, took, Double(count) * refresh / 1000, stats.median, stats.worst,
                                frameStats.median, frameStats.worst, sightStats.median, sightStats.worst, times.worstMS))
        }
        return "scrubbed end to end: " + lines.joined(separator: "; ")
    }

    // MARK: - Editing while it plays

    private func edits(_ editor: EditorState, _ edits: [String], fromMS: Int?) async throws -> String {
        guard editor.document?.hasTime == true else { throw Failure(description: "there is no video to edit") }
        let frames = try frames(editor)
        defer { frames.invalidate() }
        editor.pauseDocument()
        editor.scrubDocument(toMS: fromMS ?? 20_000)
        await settle(editor, frames: frames)
        editor.playDocument(rate: 1)
        try? await Task.sleep(for: .seconds(1))
        // A profile of each edit's passes, when `pass-profile.sh` asks for one.
        PassSampler.shared.startIfOn()
        defer { PassSampler.label = ""; PassSampler.shared.dump() }
        var lines: [String] = []
        var panelIsFull = false
        for (index, named) in edits.enumerated() {
            // Stopping fills the panel with the picked clip's sections, and
            // playing on leaves them there: how a person who set a clip up
            // and pressed Space has it. Not timed itself.
            if named == "fill" {
                editor.pauseDocument()
                try? await Task.sleep(for: .seconds(2))
                editor.playDocument(rate: 1)
                try? await Task.sleep(for: .seconds(1))
                panelIsFull = true
                continue
            }
            // A blade stops play. Starting it again is not part of the next
            // edit: a person presses Space, watches, then edits, so play has
            // a second to get going before the edit is counted. Until
            // 2026-11-15 the edit after a blade was made in the same turn as
            // the restart, and an undo of a blade was charged for both.
            if !editor.isDocumentPlaying {
                editor.playDocument(rate: 1)
                try? await Task.sleep(for: .seconds(1))
            }
            // B cuts the clip in hand, so a person clicks the clip and then
            // presses B. The click is a pick, timed as one when the walk
            // names it, and never charged to the blade: until 2026-11-21 a
            // blade with nothing picked was timed with the pick that filled
            // the panel, and read 45 ms where the cut itself was 27 to 33.
            if named == "blade", try handTheBladeItsClip(editor) {
                try? await Task.sleep(for: .seconds(1.5))
            }
            // A pick is a click on a clip, and a click never moves the
            // playhead. With no recording under it to pick, a person first
            // parks on the next one and plays on from there, then clicks it:
            // two acts, and only the click is the pick. Until 2026-11-23 the
            // walk parked in the pick's own turn, and the playhead jumping
            // and play starting again were charged to it: 3 to 5 ms more
            // than the same pick made over a recording already playing.
            if named == "pick", parkForThePick(editor) {
                try? await Task.sleep(for: .seconds(1.5))
            }
            // Every edit is counted under the state the window is really in
            // when it is made (`PlaytestSpeedMeasure.tallyName`): with a clip
            // picked the panel's sections answer the edit too and it costs
            // more. Until 2026-11-21 the walk kept its own idea of the pick,
            // and an undo after a blade, made with the blade's piece picked,
            // was counted as an undo with nothing picked: 25 ms where one
            // with nothing picked is 12.
            var began = CACurrentMediaTime()
            let picked = editor.selectedLayerID != nil
            let edit = PlaytestSpeedMeasure.tallyName(named, picked: picked, fromNothing: named == "pick" && !picked,
                                                      panelIsFull: panelIsFull)
            // What the edit acts on is found first, untimed: a person's
            // click or drag carries its clip or cut, and the walk looking one
            // up among an hour of clips (every recording on every track, every
            // cut in the edit) is the walk's work, not the app's. Until
            // 2026-11-25 the lookup was timed with the edit: 1 to 3 ms of it.
            let did: String
            do {
                let act = try aim(named, on: editor)
                MainThreadMeter.shared.reset()
                ViewBuildMeter.shared.reset()
                PassSampler.label = "\(index) \(edit)"
                began = CACurrentMediaTime()
                did = try act()
            } catch let refused as Failure {
                // One edit that finds nothing to act on does not cost the
                // others their numbers: it is written down as not made.
                SpeedWalk.EditTally.keepWorse(SpeedWalk.EditTally(edit: edit, did: "not made: \(refused.description)",
                                                                  callMS: 0, longestPassMS: 0, made: false),
                                              in: &run.edits)
                lines.append("\(edit) not made: \(refused.description)")
                continue
            }
            let call = (CACurrentMediaTime() - began) * 1000
            try? await Task.sleep(for: .seconds(1.5))
            PassSampler.label = ""
            if named == "unpick" { panelIsFull = false }
            let longest = max(MainThreadMeter.shared.longestMS, call)
            let stillPlaying = editor.isDocumentPlaying
            SpeedWalk.EditTally.keepWorse(SpeedWalk.EditTally(edit: edit, did: did, callMS: call, longestPassMS: longest),
                                          in: &run.edits)
            // Which counted views the edit built again, so a slow edit names
            // where its time went rather than leaving it to a profile.
            let built = ViewBuildMeter.shared.countsReport
            // And every long pass after it, in order, so the edit's own pass
            // and the ones that follow it can be told apart.
            lines.append(String(format: "%@ (%@): %.0fms in the call, longest pass %.0fms%@ (%@); passes: %@", edit, did,
                                call, longest, stillPlaying ? "" : ", and it stopped playing", built,
                                MainThreadMeter.shared.longPassesReport))
        }
        editor.pauseDocument()
        return "edited while it played: " + lines.joined(separator: "; ")
    }

    /// One edit a person makes while the video plays, on something just
    /// ahead of the playhead so what they are watching is what changes next.
    /// The recordings on each picture track, earliest first, and the main
    /// ones: those on the picture track that holds the most.
    private func recordings(in document: PhotonzDocument) -> (byTrack: [[Layer]], main: [Layer]) {
        let pictureTracks = document.timelineTracks.filter { $0.kind == .video }
        let byTrack = pictureTracks.map { track in
            document.clipIDs(onTrack: track.id).compactMap { document.layer(id: $0) }
                .filter { $0.movie != nil }
                .sorted { ($0.time?.inMS ?? 0) < ($1.time?.inMS ?? 0) }
        }
        return (byTrack, byTrack.max { $0.count < $1.count } ?? [])
    }

    /// Picks the clip a blade will cut, the click a person makes before
    /// pressing B, when it is not already the one picked: the picked clip if
    /// the playhead runs through it with time to spare, else the first
    /// recording under the playhead, else the next main recording, parked in.
    /// True when it picked or parked anything, so the walk lets the window
    /// settle before the blade is timed.
    private func handTheBladeItsClip(_ editor: EditorState) throws -> Bool {
        guard let document = editor.document else { throw Failure(description: "no document") }
        let playhead = editor.documentTimeMS
        let (byTrack, main) = recordings(in: document)
        // Three seconds to spare, so the playhead is still inside it after
        // the window settles.
        func runsUnder(_ layer: Layer) -> Bool {
            (layer.time?.inMS ?? 0) + 100 < playhead && playhead < (layer.time?.outMS ?? 0) - 3000
        }
        let held = editor.selectedLayerID.flatMap { document.layer(id: $0) }.flatMap { runsUnder($0) ? $0 : nil }
        if held != nil { return false }
        var under = (main + byTrack.flatMap { $0 }).first(where: runsUnder)
        // Over a title page or a gap there is nothing to cut: a person
        // parks on the next recording and plays on from there.
        if under == nil, let next = main.first(where: { ($0.time?.inMS ?? 0) > playhead }), let time = next.time {
            editor.moveDocumentPlayhead(toMS: time.inMS + time.lengthMS / 2)
            editor.playDocument(rate: 1)
            under = next
        }
        guard let clip = under else {
            throw Failure(description: "no recording under or after the playhead at \(SpeedWalk.clock(playhead)) to cut")
        }
        if editor.selectedLayerID != clip.id { editor.selectLayer(clip.id) }
        return true
    }

    /// A recording a pick takes while it plays: under the playhead, with
    /// time left in it to be cut and trimmed while it plays on.
    private func pickable(_ layer: Layer, playhead: Int) -> Bool {
        (layer.time?.inMS ?? 0) + 100 < playhead && playhead < (layer.time?.outMS ?? 0) - 6000
    }

    /// Parks the playhead just inside the next main recording and plays on
    /// from there when a pick from nothing has no recording under it to take
    /// (`edits`). True when it parked, so the walk lets the window settle
    /// before the pick is timed.
    private func parkForThePick(_ editor: EditorState) -> Bool {
        guard editor.selectedLayerID == nil, let document = editor.document else { return false }
        let playhead = editor.documentTimeMS
        let main = recordings(in: document).main
        guard !main.contains(where: { pickable($0, playhead: playhead) }),
              let next = main.first(where: { ($0.time?.inMS ?? 0) > playhead }), let time = next.time
        else { return false }
        editor.moveDocumentPlayhead(toMS: time.inMS + 300)
        editor.playDocument(rate: 1)
        return true
    }

    /// What one named edit acts on, found in the document, and the edit
    /// itself handed back to be made and timed (`edits`).
    private func aim(_ edit: String, on editor: EditorState) throws -> () throws -> String {
        guard let document = editor.document else { throw Failure(description: "no document") }
        let playhead = editor.documentTimeMS
        let (byTrack, main) = recordings(in: document)
        switch edit {
        case "nothing":
            return { "nothing done" }
        case "trim":
            guard let clip = main.first(where: { ($0.time?.inMS ?? 0) > playhead + 2000 }),
                  let session = ClipTrimSession(layer: clip) else {
                throw Failure(description: "no clip ahead of the playhead to trim")
            }
            let id = clip.id, name = clip.name, keepTo = session.keepOutMS - 500
            return {
                var refusal: String?
                editor.perform { refusal = $0.agentTrim(id, keepFromMS: nil, keepToMS: keepTo, ripple: false) }
                if let refusal { throw Failure(description: "the trim was refused: \(refusal)") }
                return "half a second off the end of \(name)"
            }
        case "move":
            let broll = byTrack.filter { $0 != main }.flatMap { $0 }
                .filter { ($0.time?.inMS ?? 0) > playhead + 2000 }
            var tries: [(id: UUID, name: String, to: Int, delta: Int)] = []
            for clip in broll + main {
                guard let time = clip.time, let track = document.trackID(ofClip: clip.id) else { continue }
                for delta in [500, -500] {
                    let to = time.inMS + delta
                    guard to > playhead,
                          document.agentClipInTheWay(of: clip.id, span: to..<(to + time.lengthMS), onTrack: track) == nil
                    else { continue }
                    tries.append((clip.id, clip.name, to, delta))
                }
                if tries.count >= 4 { break }
            }
            guard !tries.isEmpty else { throw Failure(description: "no clip ahead of the playhead had room to move") }
            return {
                for one in tries {
                    var moved = false
                    editor.perform { moved = $0.moveClip(one.id, toInMS: one.to) }
                    if moved { return "\(one.name) \(one.delta > 0 ? "later" : "earlier") by half a second" }
                }
                throw Failure(description: "no clip ahead of the playhead had room to move")
            }
        case "pick":
            // The recording under the playhead with time left in it to be
            // cut and trimmed while it plays on, else the next one, parked in.
            var under = main.first(where: { pickable($0, playhead: playhead) })
            // With a clip picked, a pick is a click on ANOTHER clip: the
            // panel moves from one clip to the next. Picking the one already
            // picked changes nothing and read 5 ms, so a walk that happened
            // to land on it timed nothing (2026-11-21).
            if let held = editor.selectedLayerID, under?.id == held || under == nil,
               let other = main.first(where: { $0.id != held && ($0.time?.inMS ?? 0) > playhead }) {
                let said = "\(other.name) picked, from \(document.layer(id: held)?.name ?? "another clip")"
                return { editor.selectLayer(other.id); return said }
            }
            // `parkForThePick` parked on the next one when there was none.
            if under == nil {
                under = main.first(where: { ($0.time?.inMS ?? 0) <= playhead && playhead < ($0.time?.outMS ?? 0) })
                    ?? main.first(where: { ($0.time?.inMS ?? 0) > playhead })
            }
            guard let clip = under else {
                throw Failure(description: "no recording under or after the playhead at \(SpeedWalk.clock(playhead)) to pick")
            }
            return { editor.selectLayer(clip.id); return "\(clip.name) picked" }
        case "blade":
            // B cuts the clip in hand, picked untimed before this
            // (`handTheBladeItsClip`), the way a person clicks it first.
            guard let clip = editor.selectedLayerID.flatMap({ document.layer(id: $0) }) else {
                throw Failure(description: "no clip in hand to cut at \(SpeedWalk.clock(playhead))")
            }
            let name = clip.name
            return {
                guard editor.canSplitClipAtPlayhead else { throw Failure(description: "\(name) cannot be cut there") }
                editor.splitClipAtPlayhead()
                return "\(name) cut at \(SpeedWalk.clock(editor.documentTimeMS))"
            }
        case "addTrack":
            return { editor.addTrack(.video); return "a picture track added" }
        case "addClip":
            guard let like = main.first(where: { ($0.time?.inMS ?? 0) > playhead + 2000 }), let movie = like.movie,
                  let time = like.time else {
                throw Failure(description: "no clip ahead of the playhead to add one like")
            }
            var layer = Layer(name: "Added", content: like.content, frame: like.frame)
            layer.movie = movie
            layer.time = LayerTime(inMS: time.inMS, outMS: time.outMS, sourceInMS: time.sourceInMS,
                                   sourceLengthMS: movie.durationMS)
            let added = layer
            return {
                editor.perform { document in
                    _ = document.land(added, at: ClipLanding(target: .newTrack(at: 0), startMS: time.inMS,
                                                             lengthMS: time.lengthMS, edit: .overwrite,
                                                             trackName: "Added", allowed: true))
                }
                return "a recording on a track of its own at \(SpeedWalk.clock(time.inMS))"
            }
        case "unpick":
            return { editor.selectLayer(nil); return "nothing picked" }
        case "undo":
            return {
                guard editor.canUndo else { throw Failure(description: "there was nothing to undo") }
                editor.undo()
                return "the last edit taken back"
            }
        case "transition":
            let ahead = document.transitionCuts().filter { $0.atMS > playhead + 2000 }
            guard let cut = ahead.first(where: { $0.cut.transition == nil && $0.cut.fitted(.dissolve) != nil })
                    ?? ahead.first(where: { $0.cut.fitted(.wipe) != nil }) else {
                throw Failure(description: "no cut ahead of the playhead takes a transition")
            }
            let kind: ClipTransitionKind = cut.cut.transition == nil ? .dissolve : .wipe
            let place = cut.place, atMS = cut.atMS
            return {
                editor.setTransition(kind, at: place)
                return "\(kind.title.lowercased()) at \(SpeedWalk.clock(atMS))"
            }
        case "title":
            let titles = document.timelineClipLayers
                .filter { $0.group?.titleRecipe != nil && ($0.time?.inMS ?? 0) > playhead }
                .sorted { ($0.time?.inMS ?? 0) < ($1.time?.inMS ?? 0) }
            guard let title = titles.first, let words = title.selfAndDescendants.first(where: { $0.text != nil }) else {
                throw Failure(description: "no title ahead of the playhead to reword")
            }
            let wordsID = words.id, name = title.name
            return {
                AgentVideoWork.reword(wordsID, to: "Speed walk \(Int.random(in: 10...99))", in: editor)
                return "the words of \(name)"
            }
        default:
            throw Failure(description: "\(edit) is not an edit")
        }
    }

    // MARK: - What a frame builds

    private func idleBuilds(_ editor: EditorState, seconds: Double, fromMS: Int?) async throws -> String {
        let frames = try frames(editor)
        defer { frames.invalidate() }
        editor.pauseDocument()
        editor.scrubDocument(toMS: fromMS ?? 30_000)
        await settle(editor, frames: frames)
        editor.playDocument(rate: 1)
        try? await Task.sleep(for: .seconds(0.5))
        ViewBuildMeter.shared.reset()
        let before = editor.canvasFrameCount
        try? await Task.sleep(for: .seconds(seconds))
        let pictures = max(1, editor.canvasFrameCount - before)
        editor.pauseDocument()
        var perFrame: [String: Double] = [:]
        for subject in ViewBuildMeter.Subject.allCases {
            let count = ViewBuildMeter.shared.count(subject)
            if count > 0 { perFrame[subject.rawValue] = (Double(count) / Double(pictures) * 100).rounded() / 100 }
        }
        run.bodiesPerFrame = perFrame
        let listed = perFrame.sorted { $0.value > $1.value }
            .map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: ", ")
        return "playing with nothing edited, \(pictures) new pictures in \(seconds)s; view bodies built per picture: "
            + (listed.isEmpty ? "none" : listed)
    }

    // MARK: - The timeline

    private func timeline(_ editor: EditorState, parts: [String]) async throws -> String {
        guard editor.canOpenOutTheTimeline else {
            throw Failure(description: "the timeline cannot be zoomed in this window")
        }
        let frames = try frames(editor)
        defer { frames.invalidate() }
        editor.pauseDocument()
        let length = Double(editor.documentLengthMS)
        editor.fitTimeline()
        await settle(editor, frames: frames)
        let viewsAtFit = Self.viewCensus(editor)
        PassSampler.shared.startIfOn()
        PassSampler.keepsEveryPass = true
        defer { PassSampler.label = ""; PassSampler.keepsEveryPass = false; PassSampler.shared.dump() }

        // How many clip bars each frame built, per measure, for the line.
        var barsPerFrame: [String] = []
        // How many track lanes each frame built again, per measure: a lane
        // laid out against a frame that holds still is built only when the
        // frame moves (`TimelineLaneFrame`).
        var lanesPerFrame: [String] = []
        // How many lane paintings each frame laid into a
        // picture (`TimelinePaintedPicture`), per measure.
        var picturesPerFrame: [String] = []
        // A zoom's frames by how far in it was, so a slow stretch says where
        // it is: the median frame at each doubling of the zoom.
        var byZoom: [String] = []
        // The mean frame, beside the median: frames come in whole refreshes,
        // so a median sits on 16.7 ms until a change takes a whole refresh
        // off, and the mean shows a change smaller than that.
        var means: [String] = []
        // Near Fit, frames whose lanes stretched the painting they held
        // against frames whose lanes painted afresh
        // (`EditorState.timelineHeldPainting`), for the line.
        var heldSplit = ""
        // Along it, frames that moved the drawn stretch (every lane painted
        // again) against frames that only slid it (`timelineDrawnMS`).
        var movedSplit = ""
        // The main thread's busy time a frame, per measure: a frame that
        // misses its refresh with the main thread mostly idle is waiting on
        // the drawing after it, not on the app's own work.
        var busyPerFrame: [String] = []
        func film(_ label: String, moves asked: Int, _ move: () -> Bool) async -> SpeedWalk.FrameTimes {
            let part = label.hasPrefix("tracks") ? "tracks" : label == "scroll" ? "along" : "zoom"
            let moves = parts.contains(part) ? asked : 0
            ViewBuildMeter.shared.reset()
            TimelinePaintedPicture.laidMS = 0
            TimelinePaintedPicture.laidLate = 0
            _ = MainThreadMeter.shared.takeBusy()
            var at: [Double] = []
            var octaves: [Int: [Double]] = [:]
            var busy: [Double] = []
            defer {
                let sorted = busy.sorted()
                if !sorted.isEmpty {
                    busyPerFrame.append(String(format: "%@ mean %.2fms p95 %.2fms worst %.1fms (%d of %d over 8.3ms; worst at frame %d)", label,
                                               sorted.reduce(0, +) / Double(sorted.count),
                                               sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))],
                                               sorted.last ?? 0, sorted.count { $0 > 8.34 }, sorted.count,
                                               (busy.indices.max { busy[$0] < busy[$1] } ?? -1) + 1))
                }
                let built = ViewBuildMeter.shared.count(.clipBar)
                barsPerFrame.append(String(format: "%@ %.0f", label, Double(built) / Double(max(1, at.count - 1))))
                lanesPerFrame.append(String(format: "%@ %.2f", label, Double(ViewBuildMeter.shared.count(.trackLane))
                                                / Double(max(1, at.count - 1))))
                let laid = ViewBuildMeter.shared.count(.paintedPicture)
                picturesPerFrame.append(String(format: "%@ %.1f (%.2fms each, %d a frame late)",
                                               label, Double(laid) / Double(max(1, at.count - 1)),
                                               TimelinePaintedPicture.laidMS / Double(max(1, laid)),
                                               TimelinePaintedPicture.laidLate))
                if octaves.count > 1 {
                    byZoom.append(label + " " + octaves.keys.sorted().map { octave in
                        let times = (octaves[octave] ?? []).sorted()
                        return String(format: "%dx %.0fms", 1 << octave, times[times.count / 2])
                    }.joined(separator: " "))
                }
            }
            let census = LayerCensus.isOn ? LayerCensus() : nil
            defer { _ = census?.take(label) }
            let film = label.hasPrefix("zoom") || label == "near fit" ? await LayerCensus.startFilm(editor.hostWindow) : nil
            let start = CACurrentMediaTime()
            await frames.next()
            // The frame that starts the measure is at rest, and not one of
            // its frames: until 2026-11-26 its passes were counted into the
            // first moving frame, which read as one frame of two frames' work.
            _ = MainThreadMeter.shared.takeBusy()
            census?.look(editor.hostWindow)
            census?.noteBodies(0, ViewBuildMeter.shared.counts)
            at.append(0)
            var held: [Double] = []
            var fresh: [Double] = []
            var slid: [Double] = []
            var moved: [Double] = []
            for _ in 0..<moves {
                let drawnBefore = editor.timelineDrawnMS
                // A timeline that cannot keep up is stopped at twenty seconds.
                guard CACurrentMediaTime() - start < 20, move() else { break }
                let stretchMoved = editor.timelineDrawnMS != drawnBefore
                let octave = max(0, Int(log2(max(1, editor.timelineZoom.scale)).rounded(.down)))
                let isHeld = editor.timelineHeldPainting != nil
                // The frame's passes, by what kind of frame it is, when
                // `pass-profile.sh` asks for a profile.
                PassSampler.label = "\(at.count) " + (label == "scroll" ? "scroll " + (stretchMoved ? "moved" : "slid")
                    : label + " " + (isHeld ? "held" : "fresh"))
                await frames.next()
                PassSampler.label = ""
                busy.append(MainThreadMeter.shared.takeBusy() * 1000)
                census?.look(editor.hostWindow)
                if let census, at.count <= 3 { census.noteBodies(at.count, ViewBuildMeter.shared.counts) }
                let now = (CACurrentMediaTime() - start) * 1000
                octaves[octave, default: []].append(now - (at.last ?? 0))
                if isHeld { held.append(now - (at.last ?? 0)) } else { fresh.append(now - (at.last ?? 0)) }
                if stretchMoved { moved.append(now - (at.last ?? 0)) } else { slid.append(now - (at.last ?? 0)) }
                at.append(now)
            }
            await LayerCensus.endFilm(film, label: label)
            func worst(_ v: [Double]) -> Double { v.max() ?? 0 }
            if label == "near fit" {
                func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
                heldSplit = String(format: "; near fit held %d frames mean %.2fms, painted afresh %d mean %.2fms",
                                   held.count, mean(held), fresh.count, mean(fresh))
            }
            if label == "scroll" {
                func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
                movedSplit = String(format: "; scroll slid %d frames mean %.2fms worst %.0fms, stretch moved %d mean %.2fms worst %.0fms",
                                    slid.count, mean(slid), worst(slid), moved.count, mean(moved), worst(moved))
            }
            if at.count > 1, let last = at.last {
                means.append(String(format: "%@ %.2fms", label, last / Double(at.count - 1)))
            }
            return SpeedWalk.frameTimes(label, refreshesAtMS: at, refreshMS: frames.refreshInterval * 1000)
        }
        // In from the whole edit to as close as it goes, and back out.
        let zoomIn = await film("zoom in", moves: 240) {
            guard editor.canZoomTimelineIn else { return false }
            editor.zoomTimeline(by: 1.04, anchorMS: length / 2)
            return true
        }
        let zoomOut = await film("zoom out", moves: max(1, zoomIn.frames)) {
            guard editor.isTimelineOpenedOut else { return false }
            editor.zoomTimeline(by: 1 / 1.04, anchorMS: length / 2)
            return true
        }
        // Near the whole edit, where every clip is on screen at once and the
        // frames are the slowest: Fit to 8x and back, six times over. Said in
        // the line, not kept as a bar of the run (2026-11-17).
        editor.fitTimeline()
        await settle(editor, frames: frames)
        var nearFitIn = true
        let nearFit = await film("near fit", moves: 6 * 2 * 54) {
            let scale = editor.timelineZoom.scale
            if nearFitIn, scale >= 8 { nearFitIn = false }
            if !nearFitIn, scale <= 1.0001 { nearFitIn = true }
            editor.zoomTimeline(by: nearFitIn ? 1.04 : 1 / 1.04, anchorMS: length / 2)
            return true
        }
        // Along it, end to end, half a minute on screen, in three seconds.
        editor.fitTimeline()
        editor.zoomTimeline(by: max(1, length / 30_000), anchorMS: 0)
        editor.centreTimeline(onMS: 0)
        await settle(editor, frames: frames)
        let scrollable = max(1, editor.timelineScrollableMS)
        let moves = 360
        let scroll = await film("scroll", moves: moves) {
            guard editor.canScrollTimeline, editor.timelineWindow.startMS < scrollable - 1 else { return false }
            editor.panTimeline(byMS: scrollable / Double(moves))
            return true
        }
        let viewsZoomed = Self.viewCensus(editor)
        editor.fitTimeline()
        // Down through the tracks and back up, the wheel turned twelve points
        // a refresh, when there are more of them than fit.
        var upAndDown: [SpeedWalk.FrameTimes] = []
        if let scroller = Self.tracksScroller(editor) {
            await settle(editor, frames: frames)
            // A second to look before reaching for the wheel: the far rows
            // catch up with the zooms in it (`TimelineRowChores`).
            try? await Task.sleep(for: .seconds(1))
            let before = editor.timelineTracksScrollGeometry.offsetY
            for (label, by) in [("tracks down", -12.0), ("tracks up", 12.0)] {
                upAndDown.append(await film(label, moves: 360) { Self.turn(scroller, by: by) })
                barsPerFrame.append("\(label) grid \(ViewBuildMeter.shared.count(.timelineGrid)) rows \(ViewBuildMeter.shared.count(.trackRow)) built")
                if label == "tracks down" {
                    barsPerFrame.append(String(format: "%@ went from %.0f to %.0fpt of %.0f", label, before,
                                               editor.timelineTracksScrollGeometry.offsetY,
                                               editor.timelineTracksScrollGeometry.contentHeight))
                }
            }
        }
        run.timeline = ([zoomIn, zoomOut, scroll] + upAndDown).filter { $0.frames > 0 }
        return "views at fit: \(viewsAtFit); views zoomed in: \(viewsZoomed); clip bars built a frame: "
            + barsPerFrame.joined(separator: ", ") + "; lanes built a frame: " + lanesPerFrame.joined(separator: ", ")
            + "; paintings laid a frame: " + picturesPerFrame.joined(separator: ", ")
            + "; by zoom: " + byZoom.joined(separator: "; ") + "; mean frame: " + means.joined(separator: ", ")
            + "; main thread busy a frame: " + busyPerFrame.joined(separator: ", ") + heldSplit + movedSplit + "; "
            + ([zoomIn, zoomOut, nearFit, scroll] + upAndDown).map {
            String(format: "%@: %d frames, median %.1fms, p95 %.1fms, worst %.0fms, %d late against %.1fms",
                   $0.label, $0.frames, $0.medianMS, $0.p95MS, $0.worstMS, $0.late, $0.refreshMS)
        }.joined(separator: "; ")
    }

    /// The scroll view the tracks are in, when they do not all fit.
    static func tracksScroller(_ editor: EditorState) -> NSScrollView? {
        let geometry = editor.timelineTracksScrollGeometry
        guard geometry.contentHeight > geometry.viewportHeight + 1, let root = editor.hostWindow?.contentView else { return nil }
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               abs(document.frame.height - geometry.contentHeight) < 2,
               abs(scroll.frame.height - geometry.viewportHeight) < 2 { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(root)
        return found.first
    }

    /// One turn of a trackpad's wheel over it; false once it can go no further.
    static func turn(_ scroller: NSScrollView, by points: Double) -> Bool {
        let clip = scroller.contentView
        let room = max(0, (scroller.documentView?.frame.height ?? 0) - clip.bounds.height)
        let at = clip.bounds.origin.y
        if points < 0 ? at >= room - 0.5 : at <= 0.5 { return false }
        guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(points), wheel2: 0, wheel3: 0) else { return false }
        wheel.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        guard let event = NSEvent(cgEvent: wheel) else { return false }
        scroller.scrollWheel(with: event)
        return true
    }

    // MARK: - Every picture played

    /// Plays a stretch from rest and holds every picture the canvas is handed
    /// against one of its moment drawn offscreen the way an export draws it:
    /// what each wrong picture got wrong, clip by clip (a frame missing, one
    /// held from before, one from somewhere else), is the line.
    private func pictures(_ editor: EditorState, fromMS: Int, seconds: Double, keep: String?,
                          when: String? = nil) async throws -> String {
        guard let document = editor.document, document.hasTime else {
            throw Failure(description: "there is no video in this window to play")
        }
        struct Look { let moment: Int; let picture: CGImage; let drawn: PhotonzDocument; let present: Set<UUID>; let at: Double }
        let frames = try frames(editor)
        defer { frames.invalidate() }
        if let when {
            await arrive(editor, at: fromMS, when: when, frames: frames)
        } else {
            editor.pauseDocument()
            editor.scrubDocument(toMS: fromMS)
            await settle(editor, frames: frames)
        }
        let width = 480
        // Shrunk off the main thread: on it, shrinking was a quarter of what
        // the main thread did while this watched (2026-11-24). A picture holds
        // its surface until it is let go, so the renderer cannot draw over it.
        final class Shrunk: @unchecked Sendable {
            // Unchecked: every touch of `pictures` is on `queue`.
            let queue = DispatchQueue(label: "photonz.walk.shrink", qos: .utility)
            var pictures: [Int: CGImage] = [:]
        }
        struct Handed: @unchecked Sendable { let image: CGImage }
        let shrunk = Shrunk()
        var told: [(moment: Int, drawn: PhotonzDocument, present: Set<UUID>, at: Double)] = []
        editor.playtestPictureTap = { image, moment, drawn, present in
            let index = told.count, handed = Handed(image: image)
            told.append((moment, drawn, present, CACurrentMediaTime()))
            shrunk.queue.async { shrunk.pictures[index] = Self.small(handed.image, width: width) }
        }
        defer { editor.playtestPictureTap = nil; editor.playtestTapPresent = [:] }
        editor.playDocument(rate: 1)
        let start = CACurrentMediaTime()
        var heldPasses: [String] = []
        var nextLook = 1.0
        while editor.isDocumentPlaying, editor.documentTimeMS < fromMS + Int(seconds * 1000),
              CACurrentMediaTime() - start < seconds + 4 {
            await frames.next()
            // Where every read pass has got to, once a second.
            if CACurrentMediaTime() - start >= nextLook {
                nextLook += 1
                let passes = editor.movieFrames.playtestPasses.values.flatMap { $0 }
                heldPasses.append("\(SpeedWalk.clock(editor.documentTimeMS)): \(passes.count) passes: " + passes.joined(separator: ", "))
            }
        }
        editor.pauseDocument()
        editor.playtestPictureTap = nil
        let all = await withCheckedContinuation { done in
            shrunk.queue.async { done.resume(returning: shrunk.pictures) }
        }
        let looks = told.enumerated().compactMap { index, one in
            all[index].map { Look(moment: one.moment, picture: $0, drawn: one.drawn, present: one.present, at: one.at) }
        }
        guard let first = looks.first else { throw Failure(description: "the canvas was handed no picture") }
        let height = first.picture.height
        let export = DocumentFrames(document: document, store: editor.store,
                                    movieURLs: MovieLibrary.shared.urls(in: document),
                                    size: CGSize(width: width, height: height), streaming: true)
        defer { export.putTheStoreBack() }
        var made: [Int: CGImage] = [:]
        for moment in Set(looks.map(\.moment)).sorted() {
            if let one = await export.frame(atMS: moment) { made[moment] = Self.small(one, width: width) }
        }
        var wrong: [(Look, Double, String)] = []
        var causes: [String: Int] = [:]
        // Which clips were wrong, over what stretch, and by how much at worst.
        var byClip: [String: (count: Int, from: Int, to: Int, worst: Int)] = [:]
        var differences: [Double] = []
        var longestGap = 0.0
        for (index, look) in looks.enumerated() {
            if index > 0 { longestGap = max(longestGap, (look.at - looks[index - 1].at) * 1000) }
            let one: [UInt8] = Self.bytes(of: look.picture)
            let two: [UInt8] = made[look.moment].map { Self.bytes(of: $0) } ?? []
            var sum = 0
            if one.count == two.count {
                var at = 0
                while at + 3 < one.count {
                    for channel in 0..<3 { sum += abs(Int(one[at + channel]) - Int(two[at + channel])) }
                    at += 4
                }
            }
            let difference = one.count == two.count && !one.isEmpty ? Double(sum) / Double(one.count / 4 * 3) : 255
            differences.append(difference)
            let clips = document.movieFramesSeen(atTimeMS: look.moment).map { request -> (String, Int, Int?) in
                let who = document.layer(id: request.layerID)?.name ?? "?"
                let wanted = request.movie.frameIndex(atSourceMS: request.sourceMS)
                guard let layer = look.drawn.allLayers.first(where: { $0.id == request.layerID }), layer.isVisible,
                      case .image(let ref) = layer.content, look.present.contains(ref.id) else { return (who, wanted, nil) }
                return (who, wanted, request.movie.frameIndex(ofFrameID: ref.id))
            }
            let off = clips.filter { $0.1 != $0.2 }
            for clip in off {
                let cause = clip.2.map { $0 < clip.1 ? "a frame held (\($0 == clip.1 - 1 ? "one" : "more") behind)" : "a frame from ahead" } ?? "nothing drawn"
                causes[cause, default: 0] += 1
                let was = byClip[clip.0] ?? (0, look.moment, look.moment, 0)
                byClip[clip.0] = (was.count + 1, was.from, look.moment, max(was.worst, clip.2.map { abs($0 - clip.1) } ?? 999))
            }
            // Within the difference an H.264 read and an 8 bit round trip make.
            if difference > 1.5 {
                wrong.append((look, difference, off.map { "\($0.0) \($0.2.map(String.init) ?? "none") for \($0.1)" }.joined(separator: ", ")))
            }
        }
        if let keep {
            let rows = wrong.prefix(12).map { look, _, _ in (look.picture, made[look.moment]) }
            if !rows.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB),
               let sheet = CGContext(data: nil, width: 2 * width + 8, height: rows.count * (height + 8), bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                for (index, row) in rows.enumerated() {
                    let y = sheet.height - (index + 1) * (height + 8)
                    sheet.draw(row.0, in: CGRect(x: 0, y: y, width: width, height: height))
                    if let export = row.1 { sheet.draw(export, in: CGRect(x: width + 8, y: y, width: width, height: height)) }
                }
                if let image = sheet.makeImage() {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: out.appendingPathComponent(keep))
                }
            }
        }
        let due = Int(Double((looks.last?.moment ?? fromMS) - first.moment) / Double(MovieRef.frameStepMS)) + 1
        return String(format: "played %@ to %@, every picture kept: %d pictures for %d frames due, %d differ from the export by more than 1.5 of 255 (worst %.1f), longest wait between two %.0fms; clips drawn wrong: ",
                      SpeedWalk.clock(fromMS), SpeedWalk.clock(looks.last?.moment ?? fromMS), looks.count, due, wrong.count,
                      differences.max() ?? 0, longestGap)
            + (causes.isEmpty ? "none" : causes.sorted { $0.value > $1.value }.map { "\($0.value) \($0.key)" }.joined(separator: ", "))
            + "; by clip: " + byClip.sorted { $0.value.count > $1.value.count }.prefix(14).map {
                "\($0.key) \($0.value.count) (\(SpeedWalk.clock($0.value.from)) to \(SpeedWalk.clock($0.value.to)), up to \($0.value.worst) off)"
            }.joined(separator: ", ")
            + "; passes: " + heldPasses.joined(separator: " | ")
            + (wrong.isEmpty ? "" : "; " + wrong.prefix(10).map { String(format: "%@ diff %.1f [%@]", SpeedWalk.clock($0.0.moment), $0.1, $0.2) }.joined(separator: "; "))
    }

    /// A picture on black, `width` across.
    private nonisolated static func small(_ image: CGImage, width: Int) -> CGImage? {
        let height = max(1, Int((Double(image.height) * Double(width) / Double(max(1, image.width))).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func bytes(of image: CGImage) -> [UInt8] {
        (image.dataProvider?.data as Data?).map { [UInt8]($0) } ?? []
    }

    /// How many AppKit views the window holds, by class, most first: a
    /// timeline that hangs a view per clip shows here first (2026-11-14).
    static func viewCensus(_ editor: EditorState) -> String {
        guard let root = editor.hostWindow?.contentView else { return "no window" }
        var counts: [String: Int] = [:]
        var total = 0
        func walk(_ v: NSView) {
            total += 1
            counts[String(describing: type(of: v)), default: 0] += 1
            v.subviews.forEach(walk)
        }
        walk(root)
        return "\(total) views: " + counts.sorted { $0.value > $1.value }.prefix(8)
            .map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }

    // MARK: - Memory

    private func memory(_ editor: EditorState, _ step: PlaytestSpeedMeasure) async throws -> String {
        let seconds = step.seconds ?? 600
        let frames = try frames(editor)
        defer { frames.invalidate() }
        let length = editor.documentLengthMS
        var places = SpeedWalk.memoryScrubPlaces(count: Int(seconds / 30) + 1, lengthMS: length)[...]
        editor.pauseDocument()
        editor.scrubDocument(toMS: 0)
        await settle(editor, frames: frames)
        // Read on a timer of its own, off the main thread: reading the
        // footprint needs nothing of the app, and on the hour-long edit the
        // main thread let a reading through once every five minutes
        // (2026-11-13).
        let readings = MemoryReadings()
        readings.start()
        defer { readings.stop() }
        editor.playDocument(rate: 1)
        let start = CACurrentMediaTime()
        var nextScrub = 25.0
        while CACurrentMediaTime() - start < seconds {
            try? await Task.sleep(for: .seconds(1))
            // Every half minute a hand takes the playhead somewhere else
            // across two seconds, and it plays on from there.
            if CACurrentMediaTime() - start >= nextScrub {
                nextScrub += 30
                editor.pauseDocument()
                editor.beginPlayheadDrag()
                let from = editor.documentTimeMS
                let to = places.popFirst() ?? 0
                let scrubStart = CACurrentMediaTime()
                for index in 0...240 where CACurrentMediaTime() - scrubStart < 10 {
                    editor.dragPlayhead(toMS: from + (to - from) * index / 240)
                    await frames.next()
                }
                editor.endPlayheadDrag()
                editor.playDocument(rate: 1)
            }
            if !editor.isDocumentPlaying { editor.playDocument(rate: 1) }
        }
        editor.pauseDocument()
        readings.stop()
        let taken = readings.taken
        let minutes = run.minutes.map { "the \($0) minute edit" } ?? "the edit"
        let tally = SpeedWalk.MemoryTally(during: "playing and scrubbing \(minutes) for \(Int(seconds))s",
                                          footprintMB: taken.map(\.footprint), residentMB: taken.map(\.resident),
                                          atSeconds: taken.map(\.at))
        run.memory = tally
        var said = String(format: "%@: %d readings, footprint from %.0fMB to %.0fMB, peak %.0fMB; resident peak %.0fMB",
                          tally.during, taken.count, taken.first?.footprint ?? 0, taken.last?.footprint ?? 0,
                          tally.peakFootprintMB, tally.peakResidentMB)
        if let grew = tally.growthPercent, let from = tally.levelMB(minute: 2),
           let to = tally.levelMB(minute: tally.wholeMinutes) {
            said += String(format: "; sat at %.0fMB in minute 2 and %.0fMB in minute %d (%+.0f%%)",
                           from, to, tally.wholeMinutes, grew)
        }
        let problems = SpeedWalk.memoryProblems(tally, ceilingMB: step.ceilingMB, growthPercent: step.growthPercent)
        guard problems.isEmpty else {
            write()
            throw Failure(description: said + ". " + problems.joined(separator: "; "))
        }
        if let ceiling = step.ceilingMB { said += String(format: ", under its %.0fMB ceiling", ceiling) }
        return said
    }

    /// Memory read ten times a second on a queue of its own, and kept as one
    /// reading a second: the most that second reached, so a spike that comes
    /// and goes inside a second is still counted.
    private final class MemoryReadings: @unchecked Sendable {
        struct Reading { let at: Double; let footprint: Double; let resident: Double }
        private let lock = NSLock()
        private var kept: [Reading] = []
        private var second: Reading?
        private var ticks = 0
        private var timer: DispatchSourceTimer?
        private let began = CACurrentMediaTime()

        var taken: [Reading] { lock.withLock { kept } }

        func start() {
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let reading = SpeedWalkProbe.memoryReading()
                let now = CACurrentMediaTime() - self.began
                self.lock.withLock {
                    let last = self.second
                    self.second = Reading(at: now, footprint: max(last?.footprint ?? 0, reading.footprint),
                                          resident: max(last?.resident ?? 0, reading.resident))
                    self.ticks += 1
                    if self.ticks % 10 == 0, let full = self.second {
                        self.kept.append(full)
                        self.second = nil
                    }
                }
            }
            timer.resume()
            lock.withLock { self.timer = timer }
        }

        func stop() {
            lock.withLock {
                timer?.cancel()
                timer = nil
            }
        }
    }

    /// The most memory the app has used since it was launched, the way
    /// Activity Monitor counts it: a walk launches the probe afresh, so this
    /// is the walk's own peak, spikes between readings included.
    nonisolated static func lifetimePeakMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS, info.ledger_phys_footprint_peak > 0 else { return nil }
        return Double(info.ledger_phys_footprint_peak) / (1024 * 1024)
    }

    nonisolated static func memoryReading() -> (footprint: Double, resident: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        let mb = 1024.0 * 1024
        return (Double(info.phys_footprint) / mb, Double(info.resident_size) / mb)
    }

    // MARK: - Export

    /// The export sheet's defaults (MP4, Standard, Full) written out and
    /// timed. The whole video, unless `seconds` names a stretch from `fromMS`
    /// (nought when left out): what a short walk times, as the sheet's In to
    /// Out writes it.
    /// `keep` keeps the file in the walk's folder under that name, and
    /// `throughPictures` draws it the way exports did before 2026-11-16, so
    /// the pictures the two make can be compared.
    private func export(_ editor: EditorState, _ step: PlaytestSpeedMeasure) async throws -> String {
        let fromMS = step.fromMS, seconds = step.seconds
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("photonz-speed-walk-export.mp4")
        try? FileManager.default.removeItem(at: url)
        defer {
            if let keep = step.keep {
                let kept = out.appendingPathComponent(keep)
                try? FileManager.default.removeItem(at: kept)
                try? FileManager.default.moveItem(at: url, to: kept)
            }
            try? FileManager.default.removeItem(at: url)
        }
        editor.pauseDocument()
        guard var document = editor.document else { throw Failure(description: "no document to export") }
        if let seconds {
            let start = max(0, fromMS ?? 0)
            document.setMarkIn(atMS: start)
            document.setMarkOut(atMS: min(document.documentDurationMS, start + Int(seconds * 1000)))
        }
        let length = Double(document.exportRangeMS(.marked).count) / 1000
        MainThreadMeter.shared.reset()
        let start = CACurrentMediaTime()
        let route = try await EditorState.writeVideo(of: document, pictures: editor.store, format: .mp4,
                                                     quality: .standard, size: .full, to: url,
                                                     range: seconds == nil ? .whole : .marked,
                                                     throughPictures: step.throughPictures)
        let taken = CACurrentMediaTime() - start
        let longest = MainThreadMeter.shared.longestMS
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        var tally = SpeedWalk.ExportTally(settings: "MP4, Standard, Full", seconds: taken,
                                          megabytes: Double(bytes) / 1_048_576, route: "\(route)",
                                          videoSeconds: length, longestMainPassMS: longest)
        tally.peakFootprintMB = Self.lifetimePeakMB()
        run.export = tally
        return String(format: "exported %.0fs of video at the sheet's defaults in %.1fs (%.2fx real time), %.0fMB, %@, longest main thread pass %.0fms, memory peak %.0fMB",
                      length, taken, taken / max(0.001, length), tally.megabytes, tally.route, longest,
                      tally.peakFootprintMB ?? 0)
    }

    // MARK: - Against a baseline

    private func compare(_ step: PlaytestSpeedMeasure) throws -> String {
        guard let name = step.baseline else { throw Failure(description: "no baseline named") }
        let url = name.hasPrefix("/") ? URL(fileURLWithPath: name)
            : scriptURL.deletingLastPathComponent().appendingPathComponent(name).standardizedFileURL
        guard let data = try? Data(contentsOf: url) else {
            throw Failure(description: "no baseline at \(url.path)")
        }
        let baseline: SpeedRun
        do { baseline = try JSONDecoder().decode(SpeedRun.self, from: data) } catch {
            throw Failure(description: "the baseline at \(url.path) does not read: \(error)")
        }
        if run.export == nil { run.walkPeakFootprintMB = Self.lifetimePeakMB() }
        let worse = SpeedCompare.regressions(baseline: baseline, run: run, marginPercent: step.marginPercent)
        write()
        guard worse.isEmpty else {
            throw Failure(description: "\(worse.count) number(s) worse than the baseline (\(url.lastPathComponent), "
                + "\(baseline.head)) by more than \(Int(step.marginPercent))% and its floor: "
                + worse.joined(separator: "; "))
        }
        let judged = Set(baseline.metrics.map(\.key)).intersection(run.metrics.map(\.key)).count
        return "\(judged) numbers within \(Int(step.marginPercent))% of the baseline (\(url.lastPathComponent), "
            + "\(baseline.head)) and its floor"
    }

    // MARK: - The file

    private func write() {
        // The peak playing and editing is read up to the export; after it the
        // export's own peak is what grew (`ExportTally.peakFootprintMB`).
        if run.export == nil { run.walkPeakFootprintMB = Self.lifetimePeakMB() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(run) else { return }
        try? data.write(to: out.appendingPathComponent("speed.json"))
    }

    /// The commit the probe was built from, when the build said; the speed
    /// walk's command fills it in otherwise.
    private static var head: String {
        (Bundle.main.object(forInfoDictionaryKey: "PhotonzCommit") as? String) ?? "unknown"
    }

    private static var machine: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let name = String(decoding: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let memory = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        return String(format: "%@, %d cores, %.0fGB", name, ProcessInfo.processInfo.activeProcessorCount, memory)
    }
}
/// The speed walk's hand on a scrub: moves the playhead once a refresh, the
/// way a pointer does, whether or not the walk's look has come back. After a
/// look that comes on time it moves at once, as the walk always did; when the
/// display link's call is late (now and then it comes 5 ms after the refresh
/// instead of 1) a timer of its own moves it a millisecond and a half after
/// the refresh, read off the link's own timestamps, so the hand is never held
/// still waiting for the call (`SpeedWalk.scrubLags` matches the moves to the
/// looks by time). With the main thread held up the timer waits like anything
/// else on it, and that is still counted against the app.
@MainActor
final class ScrubHand {
    private let frames: DisplayFrames
    private let start: CFTimeInterval
    private let move: (CFTimeInterval) -> Int
    private var timer: DispatchSourceTimer?
    private var lastMoveAt: CFTimeInterval = 0
    private(set) var hand: [Int] = []
    private(set) var handAt: [Double] = []
    /// How long after a refresh the timer moves the hand when no look has.
    private static let lateAfter: CFTimeInterval = 0.0015

    init(frames: DisplayFrames, start: CFTimeInterval, move: @escaping (CFTimeInterval) -> Int) {
        self.frames = frames
        self.start = start
        self.move = move
    }

    /// The first move now, then one a refresh until `stop()`.
    func begin() {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.fire() }
        }
        self.timer = timer
        step()
        timer.resume()
    }

    /// A look came back: the hand moves now unless it already has since the
    /// refresh the look was for.
    func looked() {
        guard timer != nil else { return }
        if lastMoveAt < frames.lastRefreshAt { step() }
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func fire() {
        guard timer != nil else { return }
        if lastMoveAt < latestRefresh(atOrBefore: CACurrentMediaTime()) {
            step()
        } else {
            schedule()
        }
    }

    private func step() {
        lastMoveAt = CACurrentMediaTime()
        let moment = move(lastMoveAt - start)
        hand.append(moment)
        handAt.append((lastMoveAt - start) * 1000)
        schedule()
    }

    /// The next refresh after this move, plus `lateAfter`, by the link's own
    /// clock; until the link has called once, one interval from now.
    private func schedule() {
        let now = CACurrentMediaTime()
        let interval = max(0.001, frames.refreshInterval)
        var when = now + interval
        if frames.lastRefreshAt > 0 {
            when = latestRefresh(atOrBefore: now) + interval + Self.lateAfter
            while when <= now { when += interval }
        }
        timer?.schedule(deadline: DispatchTime(uptimeNanoseconds: UInt64(max(0, when) * 1_000_000_000)),
                        leeway: .nanoseconds(0))
    }

    private func latestRefresh(atOrBefore moment: CFTimeInterval) -> CFTimeInterval {
        let last = frames.lastRefreshAt
        let interval = max(0.001, frames.refreshInterval)
        guard last > 0, moment > last else { return last }
        return last + ((moment - last) / interval).rounded(.down) * interval
    }
}

#endif
