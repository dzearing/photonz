import Foundation

/// A music preset arranged to one edit: which stretches of its audio play
/// where, so it starts with the edit, puts its biggest moment where the edit
/// asks, and ends on its own final hit ringing out at the edit's end.
///
/// The arrangement only ever plays the preset's own bars in another order
/// (an editor's music edit, the idea behind Premiere's Remix): it keeps the
/// opening, keeps the build that leads into the moment, shortens or repeats
/// the bars in between on section and phrase lines where it can, and joins
/// every piece on a bar line. Nothing is stretched or pitched.
public struct MusicPresetFit: Sendable, Equatable {
    /// Seconds `from` to `to` of the preset's audio, played from `at` on the
    /// edit's clock.
    public struct Piece: Sendable, Equatable {
        public let from: Double
        public let to: Double
        public let at: Double
        public var length: Double { to - from }

        public init(from: Double, to: Double, at: Double) {
            self.from = from
            self.to = to
            self.at = at
        }
    }

    /// Where a part of the plan begins on the edit's clock.
    public struct Moment: Sendable, Equatable {
        public let kind: String
        public let at: Double
    }

    public let seconds: Double
    public let pieces: [Piece]
    /// Where one piece hands to the next: every one a bar line.
    public let joins: [Double]
    /// How long two pieces cross at a join (the preset's own).
    public let joinFade: Double
    /// The biggest moment, nil for music with none (Ambient).
    public let cueAt: Double?
    /// The final hit.
    public let endAt: Double
    /// A fade over the last seconds of the ring, at most a beat, only when
    /// the ring is longer than the room left for it. When the fit
    /// `fadesDown`, the fade the music falls to silence over instead.
    public let fadeOut: Double
    /// The final hit would not land on the edit's end (its ring would be cut
    /// while still heard, or leave the end silent: `MusicPreset.ringLands`),
    /// so there is no final hit: the music plays on to the edit's end and
    /// fades down over `fadeOut`, evenly to the ear (linear in dB). The user,
    /// 2026-12-08: "a better default for music that doesn't quite end on the
    /// beat is to just fade down the music rather than stop it and reverb out".
    public let fadesDown: Bool
    /// The first downbeat; may be before 0 when the first bar starts part way.
    public let firstDownbeat: Double
    public let barSeconds: Double
    public let beatsPerBar: Int
    /// Each part of the plan as it lands.
    public let sections: [Moment]

    /// The second of the preset's audio heard at `t` on the edit's clock, nil
    /// outside every piece. At a join, the piece that begins there.
    public func source(at t: Double) -> Double? {
        guard let piece = pieces.last(where: { $0.at <= t + 1e-9 && t < $0.at + $0.length + 1e-9 }) else { return nil }
        return piece.from + (t - piece.at)
    }

    public init(seconds: Double, pieces: [Piece], joins: [Double], joinFade: Double, cueAt: Double?, endAt: Double,
                fadeOut: Double, firstDownbeat: Double, barSeconds: Double, beatsPerBar: Int, sections: [Moment],
                fadesDown: Bool = false) {
        self.fadesDown = fadesDown
        self.seconds = seconds
        self.pieces = pieces
        self.joins = joins
        self.joinFade = joinFade
        self.cueAt = cueAt
        self.endAt = endAt
        self.fadeOut = fadeOut
        self.firstDownbeat = firstDownbeat
        self.barSeconds = barSeconds
        self.beatsPerBar = beatsPerBar
        self.sections = sections
    }

    /// How long music that does not land fades down: two bars, held
    /// between two and five seconds (the generator's own, `shape.fade_seconds`).
    public static func fadeSeconds(bar: Double) -> Double { min(5, max(2, 2 * bar)) }

    /// The fade down of an edit `seconds` long whose big moment lands at
    /// `cueAt`: two bars, but starting no sooner than a bar after the moment
    /// (never under two seconds), so the moment is heard at full, and never
    /// more than half the edit.
    public static func fadeSeconds(bar: Double, seconds: Double, cueAt: Double?) -> Double {
        var length = fadeSeconds(bar: bar)
        if let cue = cueAt { length = min(length, max(2, seconds - (cue + bar))) }
        return min(length, seconds / 2)
    }

    /// The fit ending at `end` s: the pieces cut there, and what lands after
    /// it left out. For a fade down laid a little longer than the edit, so a
    /// landing could move it either way without leaving the end empty.
    public func cut(at end: Double) -> MusicPresetFit {
        guard end < seconds - 1e-9 else { return self }
        let kept = pieces.compactMap { p -> Piece? in
            guard p.at < end - 1e-6 else { return nil }
            return p.at + p.length > end ? Piece(from: p.from, to: p.from + (end - p.at), at: p.at) : p
        }
        let fade = fadesDown ? Self.fadeSeconds(bar: barSeconds, seconds: end, cueAt: cueAt) : fadeOut
        var moments = sections.filter { $0.at < (fadesDown ? end - fade : end) - 1e-6 && $0.kind != "fade" }
        if fadesDown { moments.append(Moment(kind: "fade", at: end - fade)) }
        return MusicPresetFit(seconds: end, pieces: kept, joins: joins.filter { $0 < end - 1e-6 }, joinFade: joinFade,
                              cueAt: cueAt.flatMap { $0 < end ? $0 : nil }, endAt: fadesDown ? end : min(endAt, end),
                              fadeOut: fade, firstDownbeat: firstDownbeat, barSeconds: barSeconds,
                              beatsPerBar: beatsPerBar, sections: moments, fadesDown: fadesDown)
    }

    /// Every bar line inside the edit.
    public var bars: [Double] { grid(step: barSeconds) }
    /// Every beat inside the edit.
    public var beats: [Double] { grid(step: barSeconds / Double(max(1, beatsPerBar))) }

    private func grid(step: Double) -> [Double] {
        guard step > 0 else { return [] }
        var t = firstDownbeat - (firstDownbeat / step).rounded(.down) * step
        if t < -1e-9 { t += step }
        var out: [Double] = []
        while t < seconds - 1e-9 {
            out.append(t)
            t += step
        }
        return out
    }
}

/// How a fit ends: on its final hit where that lands and fading down where
/// it would not (the default), always on the hit, or always fading down.
public enum MusicEnding: Sendable, Equatable {
    case whicheverLands, ring, fade
}

extension MusicPreset {

    /// How long the final hit rings, from its downbeat to where the sound ends.
    public var ringSeconds: Double {
        bars.indices.contains(endBar) ? max(0, soundEnds - bars[endBar]) : 0
    }

    /// How long after its downbeat the ring has gone 30 dB down (`ringDb`),
    /// or its whole length where that was not measured.
    public var ringHeardSeconds: Double {
        guard let levels = ringDb, let i = levels.firstIndex(where: { $0 <= -30 }) else { return ringSeconds }
        return min(ringSeconds, Double(i) / 10)
    }

    /// Whether the final hit lands when `room` s are left after its downbeat:
    /// its ring is heard to where it has gone quiet and ends with the edit,
    /// give or take a quarter beat. Less room cuts a ring still heard (the
    /// music stops and its reverb is cut); more leaves it ending early.
    public func ringLands(room: Double) -> Bool {
        let q = beatSeconds / 4
        return room >= ringHeardSeconds - q - 1e-6 && room <= ringSeconds + q + 1e-6
    }

    /// The preset arranged to an edit `seconds` long with its biggest moment
    /// at `cueAt` (nil: where it falls in the preset, in proportion), ending
    /// on its final hit where the hit's ring lands on the edit's end and
    /// otherwise playing on and fading down (`ending`). Nil when the edit is
    /// too short to hold an opening and an ending.
    public func fit(seconds: Double, cueAt asked: Double?, ending: MusicEnding = .whicheverLands) -> MusicPresetFit? {
        let bar = barSeconds
        let beat = beatSeconds
        guard bar > 0, seconds > 0, bars.indices.contains(endBar), let first = bars.first else { return nil }
        let ring = max(0, soundEnds - bars[endBar])
        let hasCue = cueBar.map { $0 > 0 && $0 < endBar } ?? false

        // Where the music starts in the audio. From its very start, or a few
        // beats into its pickup or first bar, whichever lands the final hit
        // so its ring fills the room left to the edit's end.
        var starts: [(t0: Double, cost: Double)] = [(0, 0)]
        var back = first
        while back > 1e-6 {
            if back < first - 1e-6 { starts.append((back, 0.25 * (back / beat))) }
            back -= beat
        }
        if first > 1e-6 { starts.append((first, 0.25 * (first / beat))) }
        // A few beats into the first bar: the open is the quietest part, so
        // starting on its second beat costs little next to cutting a ring.
        for j in 1..<max(1, beatsPerBar) {
            starts.append((first + Double(j) * beat, 0.25 * (first / beat) + 0.5 * Double(j)))
        }

        let fewest = hasCue ? 2 : 1
        typealias Placing = (lead: Double, t0: Double, count: Int, ring: Double, cost: Double)
        var best: Placing?
        var landing: Placing?
        for start in starts {
            let lead = first - start.t0
            var count = fewest
            while lead + Double(count) * bar < seconds - 1e-9 {
                let room = seconds - (lead + Double(count) * bar)
                if room >= min(ring, 2 * beat) - 1e-9, room <= ring + beat + 1e-9 {
                    let cost = start.cost + cutCost(room: room, ring: ring, beat: beat) + 2 * max(0, room - ring) / beat
                    if cost < (best?.cost ?? .infinity) - 1e-9 {
                        best = (lead, start.t0, count, room, cost)
                    }
                    if ringLands(room: room), cost < (landing?.cost ?? .infinity) - 1e-9 {
                        landing = (lead, start.t0, count, room, cost)
                    }
                }
                count += 1
            }
        }
        guard let any = best else { return nil }
        let rung: Placing?
        switch ending {
        case .ring: rung = any
        case .whicheverLands: rung = landing
        case .fade: rung = nil
        }
        // No final hit that lands: the music from its very start (its pickup
        // too), bars to the edit's end, faded down.
        let fades = rung == nil
        let lead = fades ? first : (rung?.lead ?? first)
        let count = fades ? max(fewest, Int(((seconds - lead) / bar).rounded(.up))) : (rung?.count ?? fewest)
        let endAt = fades ? seconds : lead + Double(count) * bar
        let t0 = fades ? 0 : (rung?.t0 ?? 0)

        // The bars, in order, before the final hit.
        var slots: [Int]
        var cueAt: Double?
        if hasCue, let cue = cueBar {
            // Not asked: where it falls in the preset, in proportion to where
            // the final hit lands, so at its own length it is the preset untouched.
            let wanted = asked ?? endAt * (bars[cue] / max(bar, bars[endBar]))
            let latest = max(1, count - 1)
            let pre = min(latest, max(min(2, latest), Int(((wanted - lead) / bar).rounded())))
            cueAt = lead + Double(pre) * bar
            slots = Self.intoTheMoment(pre, cue: cue, endBar: endBar, sections: sections)
                + Self.fill(count - pre, from: cue, to: endBar, sections: sections, keepStart: true, keepEnd: false)
        } else {
            slots = Self.fill(count, from: 0, to: endBar, sections: sections, keepStart: true, keepEnd: false)
        }

        // Pieces: the pickup, each bar, the ending; joined where they run on.
        var raw: [MusicPresetFit.Piece] = []
        if lead > 1e-9 { raw.append(.init(from: t0, to: first, at: 0)) }
        for (k, source) in slots.enumerated() {
            let at = lead + Double(k) * bar
            let from = bars[source]
            // A fade down's last bar is cut by the edit's end.
            let to = min(from + bar, from + (seconds - at))
            guard to - from > 1e-6 else { continue }
            if at < -1e-9 {
                raw.append(.init(from: from - at, to: to, at: 0))
            } else {
                raw.append(.init(from: from, to: to, at: at))
            }
        }
        let roomToEnd = seconds - endAt
        if !fades {
            let endTo = min(self.seconds, bars[endBar] + roomToEnd)
            raw.append(.init(from: bars[endBar], to: endTo, at: endAt))
        }

        var pieces: [MusicPresetFit.Piece] = []
        var joins: [Double] = []
        for piece in raw {
            if let last = pieces.last, abs(last.to - piece.from) < 1e-3, abs(last.at + last.length - piece.at) < 1e-3 {
                pieces[pieces.count - 1] = .init(from: last.from, to: piece.to, at: last.at)
            } else {
                if !pieces.isEmpty { joins.append(piece.at) }
                pieces.append(piece)
            }
        }

        // A ring still sounding in the edit's last tenth (it fills its room to
        // the hundredth) never reaches quiet before the picture ends: its tail
        // is faded too, by then far down (-37 dB on a 15 s cut, 2026-12-01).
        let fadeOut = fades ? MusicPresetFit.fadeSeconds(bar: bar, seconds: seconds, cueAt: cueAt)
            : roomToEnd < ring + Self.quietAfterRing ? max(0, min(beat, roomToEnd - beat)) : 0

        var moments: [MusicPresetFit.Moment] = []
        for (k, source) in slots.enumerated() {
            let at = max(0, lead + Double(k) * bar)
            guard !fades || at < seconds - fadeOut - 1e-6 else { break }
            let kind = section(ofBar: source)?.kind ?? "groove"
            if moments.last?.kind != kind { moments.append(.init(kind: kind, at: at)) }
        }
        moments.append(.init(kind: fades ? "fade" : "end", at: fades ? seconds - fadeOut : endAt))

        return MusicPresetFit(seconds: seconds, pieces: pieces, joins: joins, joinFade: joinFade, cueAt: cueAt,
                              endAt: endAt, fadeOut: fadeOut, firstDownbeat: lead, barSeconds: bar,
                              beatsPerBar: beatsPerBar, sections: moments, fadesDown: fades)
    }

    /// What cutting the final hit's ring after `room` seconds costs: nothing
    /// when it has rung out, else how loud it still is there (each 6 dB over
    /// -40 dB costs as much as a beat cut off a ring with no measure), and a
    /// cut where it is still within 20 dB of the music is a last resort.
    func cutCost(room: Double, ring: Double, beat: Double) -> Double {
        guard room < ring - 1e-9 else { return 0 }
        guard let levels = ringDb, !levels.isEmpty else { return (ring - room) / beat }
        let level = levels[min(levels.count - 1, max(0, Int((room * 10).rounded(.down))))]
        return max(0, level + 40) / 6 + (level > -20 ? 20 : 0)
    }

    /// The `count` bars that lead into the moment on bar `cue`. When they are
    /// more than the source has before its moment and the source has no hit
    /// of its own there (a 30 s source under a 45 or 60 s edit), they hit
    /// twice, as an editor would cut it: the source's own open and build, a
    /// first hit borrowed from the moment's own bars, a breakdown, and the
    /// build again into the moment. Otherwise the open is stretched (`fill`).
    static func intoTheMoment(_ count: Int, cue: Int, endBar: Int, sections: [MusicPreset.Section]) -> [Int] {
        let straight = fill(count, from: 0, to: cue, sections: sections, keepStart: true, keepEnd: true)
        let extra = count - cue
        let hitBefore = sections.contains { $0.startBar < cue && $0.startBar > 0 && ["hit", "lift", "drop"].contains($0.kind) }
        guard extra > 0, !hitBefore else { return straight }
        let build = sections.last { $0.endBar == cue && $0.startBar < cue }.map { $0.endBar - $0.startBar } ?? 4
        let liftBars = endBar - cue
        // The first hit: a phrase of the moment's bars, at least two, leaving
        // room for the whole build to come again where there is room, and at
        // least its last two bars where there is not.
        let hit = min(liftBars, 4, max(2, extra - build))
        guard hit >= 2, extra - hit >= 2 else { return straight }
        // The breakdown and second build: from bar 1 on (never the take's
        // onset), the build's own bars kept whole into the moment.
        let again = fill(extra - hit, from: 1, to: cue, sections: sections, keepStart: false, keepEnd: true)
        return Array(0..<cue) + Array(cue..<(cue + hit)) + again
    }

    /// `count` bars from bars `start..<end`, in play order. Shorter than the
    /// span: its first bars (`keepStart`) and its last ones (`keepEnd`, the
    /// build into what follows), cut where a section or a phrase of four bars
    /// begins. Longer: the span with a section that does not lead out of it
    /// repeated, its last bars again, in phrases where it can.
    static func fill(_ count: Int, from start: Int, to end: Int, sections: [MusicPreset.Section],
                     keepStart: Bool, keepEnd: Bool) -> [Int] {
        let span = end - start
        guard count > 0, span > 0 else { return [] }
        if count == span { return Array(start..<end) }
        let inSpan = sections.compactMap { s -> MusicPreset.Section? in
            let a = max(s.startBar, start), b = min(s.endBar, end)
            return a < b ? MusicPreset.Section(kind: s.kind, startBar: a, endBar: b) : nil
        }
        func within(_ bar: Int) -> MusicPreset.Section? { inSpan.first { bar >= $0.startBar && bar < $0.endBar } }
        func cutCost(_ bar: Int) -> Double {
            guard let s = within(bar) else { return 0 }
            if bar == s.startBar { return 0 }
            return (bar - s.startBar) % 4 == 0 ? 0.5 : 1.0
        }

        if count < span {
            let into = inSpan.last.map { $0.endBar - $0.startBar } ?? 0
            var best: (head: Int, cost: Double)?
            for tail in 0...count {
                let head = count - tail
                if keepStart && head == 0 { continue }
                if keepEnd && tail == 0 { continue }
                var cost = 0.0
                if head > 0 { cost += cutCost(start + head) }
                if tail > 0 { cost += cutCost(end - tail) }
                if keepEnd { cost += 0.25 * Double(max(0, min(count - (keepStart ? 1 : 0), into) - tail)) }
                cost += 0.001 * Double(tail)
                if cost < (best?.cost ?? .infinity) - 1e-9 { best = (head, cost) }
            }
            let head = best?.head ?? count
            return Array(start..<(start + head)) + Array((end - (count - head))..<end)
        }

        // Longer than the span: repeat the longest section that does not
        // lead out of it (the last one leads into the moment or the ending).
        var extra = count - span
        let candidates = keepEnd && inSpan.count > 1 ? Array(inSpan.dropLast()) : inSpan
        guard let again = candidates.max(by: { ($0.endBar - $0.startBar) < ($1.endBar - $1.startBar) }) else {
            return Array(start..<end)
        }
        // Never back to the take's first bar: it is the model's onset from
        // silence, with nothing before it to cross from.
        let length = again.endBar - max(again.startBar, 1)
        guard length > 0 else { return Array(start..<end) }
        var out = Array(start..<again.endBar)
        while extra > 0 {
            var chunk = min(extra, length)
            if chunk < length, chunk > 4 { chunk -= chunk % 4 }
            out += Array((again.endBar - chunk)..<again.endBar)
            extra -= chunk
        }
        out += Array(again.endBar..<end)
        return out
    }
}
