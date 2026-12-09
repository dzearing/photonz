import Foundation

// A made take re-cut to an edit of another length (`docs/design/music-model.md`,
// "Stems"): the reel cut to 20, 30 or 45 s from ONE take, its hit on the
// reveal, by playing its own bars again or leaving some out, the way a music
// editor cuts a cue to picture. Nothing is stretched or pitched.
//
// The take already knows its plan: the server answers the bar lines it laid
// the take on and the sections it arranged (open, build, hit, breakdown,
// lift, end). That is everything the presets' bar fit (`MusicPresetFit`)
// needs, so the take is described as a preset and fitted the same way; then
// the fit is moved so its moment lands on the asked second EXACTLY (a preset
// lands it on the nearest bar line, up to half a bar off), and laid on the
// clip as pieces, so the clip stays one clip and every stem follows it.
//
// With stems, the plan's open is played with the drums out: the drum stem's
// level sits at the floor through the open and comes up on the bar line where
// the open ends, so the hit has every stem.

extension MusicTake {

    /// The take as a source to fit by its bars: its bar lines, its plan in
    /// bars, its moment and its final hit. Nil for a take with no plan (no
    /// peak, a soundscape) or one whose plan has no ending to land.
    public func barSource(seconds fileSeconds: Double? = nil) -> MusicPreset? {
        guard let plan, let first = plan.first, let bars = first.bars, bars.count >= 4,
              let end = plan.last, end.kind == "end" else { return nil }
        let length = fileSeconds ?? end.end
        func bar(at t: Double) -> Int {
            var best = 0
            for (i, b) in bars.enumerated() where abs(b - t) < abs(bars[best] - t) { best = i }
            return best
        }
        var sections: [MusicPreset.Section] = []
        for (i, s) in plan.enumerated() {
            let a = i == 0 ? 0 : bar(at: s.start)
            let b = i == plan.count - 1 ? bars.count : bar(at: s.end)
            guard b > a else { continue }
            sections.append(MusicPreset.Section(kind: s.kind, startBar: a, endBar: b))
        }
        let endBar = bar(at: end.start)
        let cueBar = plan.first(where: { $0.cue == true }).map { bar(at: $0.start) }
        guard endBar > 0, endBar < bars.count else { return nil }
        let rings = max(bars[endBar], min(length, ends > bars[endBar] ? ends : length))
        return MusicPreset(id: "take", genre: "", name: "Take", file: path, seconds: length, soundEnds: rings,
                           bpm: bpm, beatsPerBar: 4, bars: bars, sections: sections,
                           cueBar: cueBar.flatMap { $0 > 0 && $0 < endBar ? $0 : nil }, endBar: endBar,
                           joinFade: 0.012)
    }

    /// The take's length as made: where its plan ends.
    public var plannedSeconds: Double? { plan?.last?.end }

    /// Whether the take has to be re-cut to sit under an edit `seconds` long
    /// with its moment at `cueAt`: it was made for another length, or its
    /// moment is somewhere else.
    public func needsRecut(seconds: Double, cueAt: Double?) -> Bool {
        guard let made = plannedSeconds else { return false }
        if abs(made - seconds) > MusicTakeFit.landsWithin { return true }
        switch (peak, cueAt) {
        case let (p?, c?): return abs(p - c) > MusicTakeFit.landsWithin
        case (nil, nil): return false
        default: return true
        }
    }
}

/// A take fitted to an edit, as the clip will play it.
public struct MusicTakeFit: Sendable, Equatable {

    /// How close the moment has to land to the asked second: a frame's half
    /// at 50 fps, well inside the 20 ms an ear hears as on the cut.
    public static let landsWithin = 0.01

    /// The fit, its moment moved to the second asked.
    public let fit: MusicPresetFit
    /// How long after the music's start the first piece plays (silence
    /// before it), where the take has no audio before its first bar to fill.
    public let delayMS: Int
    /// The clip's pieces, laid back to back from `delayMS`.
    public let pieces: [ClipPiece]
    /// The drum stem's level: at the floor through the open, up on the bar
    /// where the open ends. Nil when the fit has no open.
    public let drums: AudioLevel?

    /// `take` fitted to an edit `seconds` long with its moment `cueAt`
    /// seconds from where the music starts. Nil when the take has no plan to
    /// cut by or the edit is too short for an opening and an ending.
    public static func make(_ take: MusicTake, seconds: Double, cueAt: Double?,
                            fileSeconds: Double? = nil) -> MusicTakeFit? {
        guard let source = take.barSource(seconds: fileSeconds), seconds > 0 else { return nil }
        // A take that already fades down has no final hit to land.
        let ending: MusicEnding = take.endsInFade ? .fade : .whicheverLands
        let asked = source.cueBar == nil ? nil : cueAt
        guard let asked else { return source.fit(seconds: seconds, cueAt: nil, ending: ending).map(MusicTakeFit.init) }
        // The fit lands the moment on the nearest bar line; asked a little
        // late, on time and a little early, it picks the bar line after, the
        // nearest and the one before. Each is moved to land exactly, and the
        // one that best fills the edit is kept: no silence first, the least
        // silence last, the least of the final hit's ring cut. Moving it moves
        // the final hit too, so only the ones whose hit still lands
        // (`MusicPreset.ringLands`) may end on it.
        let bar = source.barSeconds
        let leans = [asked + 0.499 * bar, asked, asked - 0.499 * bar]
        let byCost = { (a: MusicTakeFit, b: MusicTakeFit) in
            a.cost(seconds: seconds, ringsTo: source.soundEnds) < b.cost(seconds: seconds, ringsTo: source.soundEnds)
        }
        let rung = ending == .fade ? [] : leans.compactMap { lean -> MusicTakeFit? in
            source.fit(seconds: seconds, cueAt: lean, ending: .ring).map {
                MusicTakeFit(fit: $0.landing(cueAt: asked, sourceSeconds: source.seconds))
            }
        }
        if let landed = rung.filter({ source.ringLands(room: seconds - $0.fit.endAt) }).min(by: byCost) {
            return landed
        }
        // None lands: the music plays on to the edit's end and fades down.
        // Laid a bar longer and cut at the end, so moving the moment either
        // way never leaves the end empty or reaches the final hit.
        let faded = leans.compactMap { lean -> MusicTakeFit? in
            source.fit(seconds: seconds + bar, cueAt: lean, ending: .fade).map {
                MusicTakeFit(fit: $0.landing(cueAt: asked, sourceSeconds: source.seconds).cut(at: seconds))
            }
        }
        return faded.min(by: byCost) ?? rung.min(by: byCost)
    }

    /// How badly the fit fills an edit `seconds` long, in seconds: a silence
    /// before the music counts five times, a silence after it once, and the
    /// final hit's ring cut short half (a short fade covers it).
    func cost(seconds: Double, ringsTo: Double) -> Double {
        let heard = Double(delayMS + pieces.reduce(0) { $0 + $1.lengthMS }) / 1000
        let ringCut = fit.fadesDown ? 0 : fit.pieces.last.map { max(0, ringsTo - $0.to) } ?? 0
        return (delayMS > 0 ? 5 + Double(delayMS) / 1000 : 0) + max(0, seconds - heard) + 0.5 * ringCut
    }

    /// How long the clip fades out at its end: the fade down of a fit whose
    /// hit would not land, or the last of a ring cut short.
    public var fadeOutMS: Int { Int((fit.fadeOut * 1000).rounded()) }

    /// The curve a fade down falls on: ease out expo, within a dB or two of
    /// a straight line in dB (-6 dB a tenth in, -31 half way), so it is heard
    /// to fall evenly rather than hang and then drop.
    public static let fadeCurve: EasingCurve = .easeOutExpo

    init(fit: MusicPresetFit) {
        self.fit = fit
        // Every edge rounded on the edit's clock, so the lengths add up and
        // the moment lands to the millisecond.
        func ms(_ t: Double) -> Int { Int((t * 1000).rounded()) }
        var laid: [ClipPiece] = []
        for piece in fit.pieces {
            let start = ms(piece.at), end = ms(piece.at + piece.length)
            guard end - start >= ClipPiece.shortestMS else { continue }
            laid.append(ClipPiece(sourceInMS: ms(piece.from), lengthMS: end - start))
        }
        delayMS = fit.pieces.first.map { ms($0.at) } ?? 0
        pieces = laid
        drums = Self.drumsOut(fit.sections, delayMS: delayMS)
    }

    /// The drum stem held at the floor until the plan's open ends, in on that
    /// bar line: a ramp of `drumsInMS` ending on it, so the downbeat's attack
    /// is whole. Measured from the clip's start, as stem levels are.
    static func drumsOut(_ sections: [MusicPresetFit.Moment], delayMS: Int) -> AudioLevel? {
        guard let open = sections.first, open.kind == "open",
              let next = sections.dropFirst().first else { return nil }
        let inAt = Int((next.at * 1000).rounded()) - delayMS
        guard inAt > drumsInMS else { return nil }
        return AudioLevel(points: [
            AudioLevelPoint(atMS: 0, gain: 0),
            AudioLevelPoint(atMS: inAt - drumsInMS, gain: 0),
            AudioLevelPoint(atMS: inAt, gain: AudioLevel.unityGain),
        ])
    }

    /// The drums out of the plan's open for a take placed as it was made.
    public static func drumsOut(of take: MusicTake) -> AudioLevel? {
        guard let plan = take.plan, plan.count >= 2 else { return nil }
        let moments = plan.map { MusicPresetFit.Moment(kind: $0.kind, at: $0.start) }
        return drumsOut(moments, delayMS: 0)
    }

    /// How long the drums take to come up, ending on the bar line.
    public static let drumsInMS = 20

    /// Where the moment lands, from the music's start.
    public var cueAt: Double? { fit.cueAt }
    /// Every place one piece hands to another that is not the next bar of the
    /// take, from the music's start.
    public var joins: [Double] { fit.joins }
}

extension MusicPresetFit {

    /// The fit moved so its moment lands on `asked` exactly: everything
    /// slides by the difference (under half a bar), the first piece starting
    /// that much further into the take or reaching that much further back
    /// into it (a silence before it only where the take has nothing before),
    /// and the ending ringing that much longer or shorter, never past the
    /// edit's end or the take's.
    public func landing(cueAt asked: Double, sourceSeconds: Double) -> MusicPresetFit {
        guard let cue = cueAt, abs(asked - cue) > 1e-6 else { return self }
        let d = asked - cue
        var moved: [Piece] = []
        for (i, p) in pieces.enumerated() {
            var from = p.from, to = p.to, at = p.at + d
            if i == 0 {
                if at < 0 {
                    from -= at
                    at = 0
                } else {
                    let back = min(at, from)
                    from -= back
                    at -= back
                }
            }
            if i == pieces.count - 1, !fadesDown {
                // The ending fills the room to the edit's end, as far as the take rings.
                to = min(sourceSeconds, from + (seconds - at))
            }
            if at + (to - from) > seconds { to = from + (seconds - at) }
            guard to - from > 1e-6, at < seconds - 1e-6 else { continue }
            // Nothing in the take before its first piece: the edit's start is
            // filled with the end of that same first bar, a pickup into its
            // downbeat, joined on the bar line rather than a silence first.
            if moved.isEmpty, at > 1e-6, at <= barSeconds + 1e-9, from + barSeconds <= sourceSeconds {
                moved.append(Piece(from: from + barSeconds - at, to: from + barSeconds, at: 0))
            }
            moved.append(Piece(from: from, to: to, at: at))
        }
        let roomToEnd = seconds - (endAt + d)
        let beat = barSeconds / Double(max(1, beatsPerBar))
        let cutShort = moved.last.map { $0.at + $0.length < seconds - 1e-6 } ?? false
        let fade = fadesDown ? fadeOut
            : d > 0 && !cutShort ? max(fadeOut, max(0, min(beat, roomToEnd - beat))) : fadeOut
        return MusicPresetFit(
            seconds: seconds, pieces: moved,
            joins: zip(moved, moved.dropFirst()).compactMap { a, b in
                abs(a.to - b.from) < 1e-3 ? nil : b.at
            },
            joinFade: joinFade, cueAt: asked, endAt: fadesDown ? seconds : endAt + d, fadeOut: fade,
            firstDownbeat: firstDownbeat + d, barSeconds: barSeconds, beatsPerBar: beatsPerBar,
            sections: sections.map { Moment(kind: $0.kind, at: max(0, $0.at + d)) }, fadesDown: fadesDown)
    }
}
