import Foundation
@testable import PhotonzCore
import Testing

/// A music preset is one finished take with its bar lines and sections. Put
/// under an edit of any length it plays its own bars in another order, every
/// join on a bar line, its biggest moment where the edit asks and its real
/// ending on the edit's end (the music presets task, 2026-12-01).
@Suite("Music presets: fit to the edit")
struct MusicPresetFitTests {

    /// Shaped like a 60 s epic source at 110 bpm: a half bar pickup, open,
    /// build, hit, breakdown, rebuild, the lift on the cue at about 40 s,
    /// then the final hit ringing out to the end.
    static func epic() -> MusicPreset {
        let bar = 4 * 60.0 / 110.0
        let first = 0.727
        let bars = (0..<27).map { first + Double($0) * bar }
        let sections: [MusicPreset.Section] = [
            .init(kind: "open", startBar: 0, endBar: 2), .init(kind: "build", startBar: 2, endBar: 6),
            .init(kind: "hit", startBar: 6, endBar: 10), .init(kind: "breakdown", startBar: 10, endBar: 14),
            .init(kind: "rebuild", startBar: 14, endBar: 18), .init(kind: "lift", startBar: 18, endBar: 26),
            .init(kind: "end", startBar: 26, endBar: 27),
        ]
        return MusicPreset(id: "epic", genre: "epic", name: "Epic", file: "epic.m4a", seconds: 60,
                           soundEnds: 59.95, bpm: 110, beatsPerBar: 4, bars: bars, sections: sections,
                           cueBar: 18, endBar: 26, joinFade: 0.012)
    }

    /// Held tones with no beat: four second bars, the last eight seconds its ending.
    static func ambient() -> MusicPreset {
        let bars = (0...15).map { Double($0) * 4 }
        return MusicPreset(id: "ambient", genre: "ambient", name: "Ambient", file: "ambient.m4a", seconds: 60,
                           soundEnds: 59.9, bpm: nil, beatsPerBar: 4, bars: bars,
                           sections: [.init(kind: "groove", startBar: 0, endBar: 13),
                                      .init(kind: "end", startBar: 13, endBar: 16)],
                           cueBar: nil, endBar: 13, joinFade: 1.5)
    }

    /// Every promise a fit makes, checked on its own pieces. A fit ends on
    /// its final hit only where the hit's ring lands on the edit's end
    /// (`MusicPreset.ringLands`) unless it was asked for the ring
    /// (`landed: false`); otherwise the music plays on and fades down.
    static func holds(_ fit: MusicPresetFit, of preset: MusicPreset, seconds: Double, landed: Bool = true,
                      sourceLocation: SourceLocation = #_sourceLocation) {
        let bar = preset.barSeconds
        let beat = bar / Double(preset.beatsPerBar)
        // It starts with the edit and plays without a gap or an overlap.
        #expect(fit.pieces.first?.at == 0, sourceLocation: sourceLocation)
        for (a, b) in zip(fit.pieces, fit.pieces.dropFirst()) {
            #expect(abs(a.at + a.length - b.at) < 0.001, "gap at \(b.at)", sourceLocation: sourceLocation)
        }
        // Nothing past the edit's end.
        let last = fit.pieces.last!
        #expect(last.at + last.length <= seconds + 0.001, sourceLocation: sourceLocation)
        // Every join is on one of the output's bar lines.
        for join in fit.joins {
            let bars = (join - fit.firstDownbeat) / bar
            #expect(abs(bars - bars.rounded()) < 0.001, "join at \(join) is off the bar", sourceLocation: sourceLocation)
        }
        // Each piece is whole bars of the source (the first may begin in its
        // pickup, the last may be cut by the edit's end).
        for piece in fit.pieces.dropFirst().dropLast() {
            let bars = piece.length / bar
            #expect(abs(bars - bars.rounded()) < 0.001, sourceLocation: sourceLocation)
        }
        if fit.fadesDown {
            // The music plays to the edit's end and fades down over two bars
            // (2 to 5 s), never reaching the source's final hit.
            #expect(abs(last.at + last.length - seconds) < 0.001, sourceLocation: sourceLocation)
            #expect(fit.pieces.allSatisfy { $0.to <= preset.bars[preset.endBar] + 0.001 },
                    "a piece plays the final hit", sourceLocation: sourceLocation)
            #expect(abs(fit.fadeOut - MusicPresetFit.fadeSeconds(bar: bar, seconds: seconds, cueAt: fit.cueAt)) < 0.001,
                    sourceLocation: sourceLocation)
            // The moment is heard at full for a bar before the fade begins
            // (where there is room for the least fade at all).
            if let cue = fit.cueAt, seconds - cue >= bar + 2 {
                #expect(seconds - fit.fadeOut >= cue + bar - 0.001, sourceLocation: sourceLocation)
            }
            #expect(fit.endAt == seconds, sourceLocation: sourceLocation)
            #expect(fit.sections.last?.kind == "fade", sourceLocation: sourceLocation)
            #expect(abs((fit.sections.last?.at ?? 0) - (seconds - fit.fadeOut)) < 0.001, sourceLocation: sourceLocation)
            return
        }
        // The sound ends within a beat of the edit's end.
        let soundEnds = last.at + min(last.length, preset.soundEnds - last.from)
        #expect(seconds - soundEnds <= beat + 0.001, "sound ends \(soundEnds) of \(seconds)",
                sourceLocation: sourceLocation)
        // The final hit is the source's own ending, played from its downbeat.
        #expect(abs((fit.source(at: fit.endAt) ?? -1) - preset.bars[preset.endBar]) < 0.001,
                sourceLocation: sourceLocation)
        #expect(fit.endAt >= last.at - 0.001, sourceLocation: sourceLocation)
        // No fade longer than a beat, and only over the ring after the hit.
        #expect(fit.fadeOut <= beat + 0.001, sourceLocation: sourceLocation)
        #expect(fit.fadeOut <= max(0, seconds - fit.endAt - beat) + 0.001 || fit.fadeOut == 0,
                sourceLocation: sourceLocation)
        // And it lands: its ring fills the room to the end.
        if landed {
            #expect(preset.ringLands(room: seconds - fit.endAt), "a ring of \(preset.ringSeconds) s in \(seconds - fit.endAt) s",
                    sourceLocation: sourceLocation)
        }
    }

    /// The user, 2026-12-08: "a better default for music that doesn't quite
    /// end on the beat is to just fade down the music rather than stop it
    /// and reverb out". Every length from 15 to 60 s: a ring where the final
    /// hit's ring fills the room, a fade down everywhere else, and both happen.
    @Test func aHitThatLandsRingsOutAndOneThatWouldNotFadesDown() throws {
        let p = Self.epic()
        var rung = 0, faded = 0
        for tenth in stride(from: 150, through: 600, by: 7) {
            let seconds = Double(tenth) / 10
            let fit = try #require(p.fit(seconds: seconds, cueAt: nil), "at \(seconds)")
            Self.holds(fit, of: p, seconds: seconds)
            if fit.fadesDown { faded += 1 } else { rung += 1 }
        }
        #expect(rung > 0 && faded > 0, "\(rung) rang, \(faded) faded")
    }

    @Test func theRingLandsFromWhereItIsQuietToItsEnd() {
        // Epic's ring runs 2.5 s from its downbeat (57.45 to 59.95 s); a
        // quarter beat at 110 is 0.136 s.
        var p = Self.epic()
        let ring = p.ringSeconds
        #expect(abs(ring - (59.95 - p.bars[26])) < 1e-9)
        #expect(p.ringLands(room: ring))
        #expect(p.ringLands(room: ring + 0.13) && !p.ringLands(room: ring + 0.15))
        #expect(p.ringLands(room: ring - 0.13) && !p.ringLands(room: ring - 0.15))
        // Gone 30 dB down a second in: any room from there (less a quarter
        // beat) holds what is heard of it.
        p.ringDb = (0..<25).map { -3.0 * Double($0) }
        #expect(p.ringLands(room: 1.0) && p.ringLands(room: 0.9) && !p.ringLands(room: 0.8))
    }

    @Test(arguments: [15.0, 20.0, 30.0, 45.0, 60.0])
    func askedToFadeItFadesAtEveryLength(seconds: Double) throws {
        let p = Self.epic()
        let fit = try #require(p.fit(seconds: seconds, cueAt: nil, ending: .fade))
        #expect(fit.fadesDown)
        Self.holds(fit, of: p, seconds: seconds)
        // Its moment still lands where it falls in the source, in proportion.
        #expect(fit.cueAt != nil)
    }

    @Test func theFadeIsTwoBarsBetweenTwoAndFiveSeconds() {
        #expect(abs(MusicPresetFit.fadeSeconds(bar: 2.0) - 4.0) < 1e-9)
        #expect(MusicPresetFit.fadeSeconds(bar: 0.5) == 2.0)
        #expect(MusicPresetFit.fadeSeconds(bar: 4.0) == 5.0)
        // A moment 5 s from the end with 2 s bars leaves 3 s; 3 s from it, 2.
        #expect(MusicPresetFit.fadeSeconds(bar: 2.0, seconds: 20, cueAt: 15) == 3.0)
        #expect(MusicPresetFit.fadeSeconds(bar: 2.0, seconds: 20, cueAt: 17) == 2.0)
        #expect(MusicPresetFit.fadeSeconds(bar: 2.0, seconds: 6, cueAt: nil) == 3.0)
    }

    @Test func atItsOwnLengthAndCueItPlaysStraightThrough() throws {
        let p = Self.epic()
        let fit = try #require(p.fit(seconds: 60, cueAt: 40))
        #expect(fit.pieces.count == 1)
        #expect(fit.joins.isEmpty)
        #expect(abs(fit.cueAt! - p.bars[18]) < 0.001)
        Self.holds(fit, of: p, seconds: 60)
    }

    @Test(arguments: [15.0, 20.0, 30.0, 45.0, 60.0])
    func everyReelLengthEndsOnItsEndAndJoinsOnBars(seconds: Double) throws {
        let p = Self.epic()
        let fit = try #require(p.fit(seconds: seconds, cueAt: nil))
        Self.holds(fit, of: p, seconds: seconds)
        // With no moment asked for, the cue sits where it sits in the source,
        // in proportion to where the final hit lands: two thirds in.
        let cue = try #require(fit.cueAt)
        #expect(abs(cue - fit.endAt * p.bars[18] / p.bars[26]) <= p.barSeconds / 2 + 0.001)
        // At the source's own length that is the source itself, untouched.
        if seconds == 60 { #expect(fit.joins.isEmpty) }
    }

    @Test(arguments: [(15.0, 9.0), (30.0, 12.0), (30.0, 24.0), (45.0, 20.0), (60.0, 30.0), (60.0, 50.0)])
    func theBigMomentLandsWhereTheEditAsks(seconds: Double, cue: Double) throws {
        let p = Self.epic()
        let fit = try #require(p.fit(seconds: seconds, cueAt: cue))
        Self.holds(fit, of: p, seconds: seconds)
        let at = try #require(fit.cueAt)
        #expect(abs(at - cue) <= p.barSeconds / 2 + 0.001, "cue at \(at), asked \(cue)")
        // The cue is the source's own lift, built into from the bar before it.
        let into = try #require(fit.source(at: at - 0.01))
        #expect(abs(into - (p.bars[18] - 0.01)) < 0.001, "the bar before the cue is the build's last")
        let on = try #require(fit.source(at: at))
        #expect(abs(on - p.bars[18]) < 0.001)
    }

    @Test func aShortEditKeepsTheOpeningAndTheBuild() throws {
        let p = Self.epic()
        let fit = try #require(p.fit(seconds: 15, cueAt: 9))
        // It opens on the source's own first bar (a beat of it may be left
        // out so the ending lands on the edit's end), never part way into
        // another section.
        #expect(fit.pieces[0].from < p.bars[0] + p.barSeconds - 0.001)
        let kinds = fit.sections.map(\.kind)
        #expect(kinds.first == "open")
        #expect(kinds.contains("rebuild") || kinds.contains("build"))
        #expect(kinds.last == (fit.fadesDown ? "fade" : "end"))
        #expect(kinds.contains("lift"))
    }

    @Test(arguments: [75.0, 90.0, 120.0])
    func aLongerEditThanTheSourceRepeatsWholeBars(seconds: Double) throws {
        let p = Self.epic()
        let fit = try #require(p.fit(seconds: seconds, cueAt: nil))
        Self.holds(fit, of: p, seconds: seconds)
        #expect(fit.pieces.reduce(0) { $0 + $1.length } > 60)
    }

    @Test(arguments: [15.0, 30.0, 45.0, 60.0, 90.0])
    func ambientHasNoCueAndStillEndsOnTheEnd(seconds: Double) throws {
        let p = Self.ambient()
        let fit = try #require(p.fit(seconds: seconds, cueAt: 10))
        #expect(fit.cueAt == nil)
        Self.holds(fit, of: p, seconds: seconds)
        #expect(fit.joinFade == 1.5)
    }

    @Test func beatsAndBarsAreReadOutOnTheEditsClock() throws {
        let p = Self.epic()
        let fit = try #require(p.fit(seconds: 30, cueAt: 20))
        let beats = fit.beats
        #expect(!beats.isEmpty)
        #expect(beats.allSatisfy { $0 >= 0 && $0 < 30 })
        let beat = p.barSeconds / 4
        for (a, b) in zip(beats, beats.dropFirst()) { #expect(abs(b - a - beat) < 0.001) }
        #expect(fit.bars.allSatisfy { bar in beats.contains { abs($0 - bar) < 0.001 } })
    }

    @Test(arguments: [15.0, 20.0, 30.0, 45.0, 60.0])
    func aRingIsOnlyCutWhereItHasGoneQuiet(seconds: Double) throws {
        // A ring that is loud for its first two seconds and gone by its third:
        // a cut, when the fit must make one, falls where it is 20 dB down.
        var p = Self.epic()
        p.ringDb = (0..<25).map { $0 < 20 ? -0.5 * Double($0) : -60 }
        let fit = try #require(p.fit(seconds: seconds, cueAt: nil, ending: .ring))
        Self.holds(fit, of: p, seconds: seconds, landed: false)
        let room = seconds - fit.endAt
        let at = min(p.ringDb!.count - 1, Int((room * 10).rounded(.down)))
        if room < p.soundEnds - p.bars[p.endBar] - 0.01 {
            #expect(p.ringDb![at] <= -20, "cut \(room) s into the ring, at \(p.ringDb![at]) dB")
        }
    }

    @Test(arguments: [45.0, 60.0, 90.0])
    func aRepeatNeverGoesBackToTheTakesFirstBar(seconds: Double) throws {
        // A 30 s source that starts on its first sample (no pickup): its
        // first bar is the model's onset from silence, never a bar to return to.
        let bar = 2.0
        let p = MusicPreset(id: "tense", genre: "tense-epic", name: "Tense epic", file: "t.m4a", seconds: 30,
                            soundEnds: 29.9, bpm: 120, beatsPerBar: 4, bars: (0..<15).map { Double($0) * bar },
                            sections: [.init(kind: "open", startBar: 0, endBar: 6), .init(kind: "build", startBar: 6, endBar: 10),
                                       .init(kind: "lift", startBar: 10, endBar: 13), .init(kind: "end", startBar: 13, endBar: 15)],
                            cueBar: 10, endBar: 13, joinFade: 0.012)
        let fit = try #require(p.fit(seconds: seconds, cueAt: nil))
        Self.holds(fit, of: p, seconds: seconds)
        for join in fit.joins {
            #expect((fit.source(at: join) ?? -1) >= bar - 0.001, "the join at \(join) goes back to the first bar")
        }
    }

    @Test(arguments: [15.0, 45.0])
    func aRingHasABreathOfQuietBeforeTheEditEnds(seconds: Double) throws {
        // Shaped like a 30 s source once shipped at 118 bpm (2026-12-01): a 3.8 s ring, and
        // at 15 and 45 s a slot 3.81 s long for it. Played to the last
        // hundredth the ring never reaches quiet inside the edit (the fit
        // measured -37 dB in its last tenth, a cut to the ear on a hard
        // picture cut). The other placements cut it at -30 dB or end more
        // than a beat early, so the fit fades the ring's tail, already far
        // down, over at most a beat: quiet before the picture ends.
        let bar = 4 * 60.0 / 117.99
        let p = MusicPreset(id: "pop", genre: "dance", name: "Pop", file: "pop.m4a", seconds: 30, soundEnds: 29.9,
                            bpm: 117.99, beatsPerBar: 4, bars: (0..<14).map { 1.695 + Double($0) * bar },
                            sections: [.init(kind: "open", startBar: 0, endBar: 5), .init(kind: "build", startBar: 5, endBar: 9),
                                       .init(kind: "lift", startBar: 9, endBar: 12), .init(kind: "end", startBar: 12, endBar: 14)],
                            cueBar: 9, endBar: 12, joinFade: 0.012)
        let fit = try #require(p.fit(seconds: seconds, cueAt: nil, ending: .ring))
        Self.holds(fit, of: p, seconds: seconds, landed: false)
        let last = try #require(fit.pieces.last)
        let soundEnds = last.at + min(last.length, p.soundEnds - last.from)
        #expect(seconds - soundEnds >= MusicPreset.quietAfterRing - 0.001 || fit.fadeOut > 0,
                "sound ends \(soundEnds) of \(seconds) with no fade")
        if fit.fadeOut > 0 { #expect(fit.fadeOut >= MusicPreset.quietAfterRing) }
    }

    /// Shaped like the shipped 30 s Epic source: open, build, a three bar
    /// lift on the cue, the ending.
    static func epic30() -> MusicPreset {
        let bar = 4 * 60.0 / 110.0
        return MusicPreset(id: "epic", genre: "epic", name: "Epic", file: "epic.m4a", seconds: 30, soundEnds: 29.9,
                           bpm: 110, beatsPerBar: 4, bars: (0..<14).map { 0.363 + Double($0) * bar },
                           sections: [.init(kind: "open", startBar: 0, endBar: 5), .init(kind: "build", startBar: 5, endBar: 9),
                                      .init(kind: "lift", startBar: 9, endBar: 12), .init(kind: "end", startBar: 12, endBar: 14)],
                           cueBar: 9, endBar: 12, joinFade: 0.012)
    }

    @Test(arguments: [45.0, 60.0])
    func aLongEditOfAShortSourceHitsTwiceInsteadOfALongOpen(seconds: Double) throws {
        // A 30 s source under a 45 or 60 s edit with its moment late (the
        // end card, or its own proportion): the bars before the moment are
        // more than its open and build. Repeating the open made a 20 to 35 s
        // quiet start (claims 1 to 4, 2026-12-01); a cue does what an editor
        // does instead: open, build, a first hit, a breakdown, the build
        // again into the moment.
        let p = Self.epic30()
        let fit = try #require(p.fit(seconds: seconds, cueAt: nil))
        Self.holds(fit, of: p, seconds: seconds)
        let cue = try #require(fit.cueAt)
        let kinds = fit.sections.filter { $0.at < cue - 0.001 }.map(\.kind)
        #expect(kinds.contains("lift"), "no first hit before the moment at \(cue): \(kinds)")
        // The first hit is the source's own cue bar, built into from its own build.
        let firstHit = try #require(fit.sections.first { $0.kind == "lift" && $0.at < cue - 0.001 })
        #expect(abs((fit.source(at: firstHit.at) ?? -1) - p.bars[9]) < 0.001)
        #expect(abs((fit.source(at: firstHit.at - 0.01) ?? -1) - (p.bars[9] - 0.01)) < 0.001)
        // The moment is still built into from the build's last bar.
        #expect(abs((fit.source(at: cue - 0.01) ?? -1) - (p.bars[9] - 0.01)) < 0.001)
        // No stretch of open longer than the source's own.
        var run = 0.0, longest = 0.0
        for (k, m) in fit.sections.enumerated() {
            let next = k + 1 < fit.sections.count ? fit.sections[k + 1].at : fit.seconds
            run = m.kind == "open" ? next - m.at : 0
            longest = max(longest, run)
        }
        #expect(longest <= 5 * p.barSeconds + 0.001, "an open \(longest) s long")
    }

    @Test func atItsOwnLengthAShortSourceStillHitsOnce() throws {
        let p = Self.epic30()
        let fit = try #require(p.fit(seconds: 30, cueAt: nil))
        let cue = try #require(fit.cueAt)
        #expect(!fit.sections.contains { $0.kind == "lift" && $0.at < cue - 0.001 })
    }

    @Test func tooShortForAnEndingIsRefused() {
        #expect(Self.epic().fit(seconds: 3, cueAt: nil) == nil)
    }

    @Test func theManifestTheClimbWritesDecodes() throws {
        let json = """
        {"made": "climb", "model": "Stable Audio 3 medium", "presets": [
         {"id": "epic", "genre": "epic", "name": "Epic", "file": "epic.m4a", "seconds": 60.0, "soundEnds": 59.95,
          "bpm": 110.0, "beatsPerBar": 4, "bars": [0.727, 2.909, 5.091], "sections": [
           {"kind": "open", "startBar": 0, "endBar": 1}, {"kind": "end", "startBar": 1, "endBar": 3}],
          "cueBar": null, "endBar": 1, "joinFade": 0.012, "key": "D major",
          "measured": {"lufs": -14.0, "truePeak": -1.2, "jump": 3.4, "keyShare": 0.92, "score": 61.5,
                       "round": 2, "seed": 52031, "passed": true, "failed": []}}]}
        """
        let library = try JSONDecoder().decode(MusicPresetLibrary.self, from: Data(json.utf8))
        #expect(library.presets.count == 1)
        #expect(library.presets[0].key == "D major")
        #expect(library.presets[0].measured?.passed == true)
        #expect(abs(library.presets[0].barSeconds - 2.182) < 0.001)
    }
}
