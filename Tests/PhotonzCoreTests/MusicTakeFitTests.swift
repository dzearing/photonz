import Foundation
import Testing
@testable import PhotonzCore

/// A made take re-cut to an edit of another length by its own bars, its hit
/// landing exactly where the edit asks (`MusicTakeFit.swift`), and the drum
/// stem held out of the open.
@Suite("A take re-cut to the edit")
struct MusicTakeFitTests {

    /// A 30 s take at 120 BPM (a bar every 2 s, from 0), arranged by the
    /// server to a peak at 20 s: open, build, lift on the cue, end. As the
    /// server writes it, extra keys and all.
    static let json = """
    {"path": "/tmp/music-1.wav", "seed": 1, "told": 33.6, "peak": 20.0, "jump": 6.1, "mixedDb": 0,
     "ends": 29.6, "realEnding": true, "endsWithinBeat": true, "bpm": 120, "beats": [0, 0.5, 1],
     "stems": {"drums": "/tmp/music-1-drums.wav"},
     "plan": [
       {"kind": "open", "start": 0.0, "end": 12.0, "bars": [0,2,4,6,8,10,12,14,16,18,20,22,24,26,28],
        "tempo": 120.0, "phrase": {"origin": 0.0, "onCue": true, "skip": 1.2}, "hfRaw": [0.1, null],
        "playedOn": "stems"},
       {"kind": "build", "start": 12.0, "end": 20.0},
       {"kind": "lift", "start": 20.0, "end": 26.0, "cue": true},
       {"kind": "end", "start": 26.0, "end": 30.0}
     ],
     "arranged": true, "coherence": {"oneSong": true}}
    """

    static func take() throws -> MusicTake {
        try JSONDecoder().decode(MusicTake.self, from: Data(json.utf8))
    }

    /// The take's second heard `ms` after the music starts, through the pieces.
    static func source(_ fit: MusicTakeFit, atMS ms: Int) -> Int? {
        var at = fit.delayMS
        for piece in fit.pieces {
            if ms >= at && ms < at + piece.lengthMS { return piece.sourceInMS + (ms - at) }
            at += piece.lengthMS
        }
        return nil
    }

    @Test func thePlanTheServerWritesIsRead() throws {
        let take = try Self.take()
        #expect(take.plan?.count == 4)
        #expect(take.plan?.first?.bars?.count == 15)
        #expect(take.plan?[2].cue == true)
        #expect(take.plannedSeconds == 30)
        let source = try #require(take.barSource())
        #expect(source.cueBar == 10)
        #expect(source.endBar == 13)
        #expect(source.sections.map(\.kind) == ["open", "build", "lift", "end"])
        #expect(source.sections.first?.startBar == 0 && source.sections.last?.endBar == 15)
    }

    @Test func aTakeWithNoPlanIsNotReCut() throws {
        let plain = try JSONDecoder().decode(MusicTake.self, from: Data("""
        {"path": "/tmp/m.wav", "seed": 1, "told": 30, "mixedDb": 0, "ends": 30, "realEnding": true,
         "endsWithinBeat": true, "beats": []}
        """.utf8))
        #expect(plain.barSource() == nil)
        #expect(!plain.needsRecut(seconds: 20, cueAt: 10))
        #expect(MusicTakeFit.make(plain, seconds: 20, cueAt: 10) == nil)
    }

    @Test func atTheLengthAndMomentItWasMadeForItIsPlacedAsItIs() throws {
        let take = try Self.take()
        #expect(!take.needsRecut(seconds: 30, cueAt: 20))
        #expect(take.needsRecut(seconds: 20, cueAt: 15))
        #expect(take.needsRecut(seconds: 30, cueAt: 16))
    }

    /// THE TEST: one take, cut to 20, 30 and 45 s with the reveal somewhere
    /// else each time, puts its hit's downbeat on the reveal to the
    /// millisecond, fills the edit, and only ever joins bar line to bar line.
    @Test(arguments: [(20.0, 15.0), (20.0, 12.4), (30.0, 12.0), (30.0, 23.3), (45.0, 33.0), (45.0, 20.7)])
    func theHitLandsOnTheRevealAtEveryLength(seconds: Double, reveal: Double) throws {
        let take = try Self.take()
        let fit = try #require(MusicTakeFit.make(take, seconds: seconds, cueAt: reveal))
        let revealMS = Int((reveal * 1000).rounded())
        // The take's own hit downbeat (20 s) is what plays at the reveal.
        #expect(Self.source(fit, atMS: revealMS) == 20_000)
        #expect(abs((fit.cueAt ?? -1) - reveal) < 0.001)
        // It fills the edit: from its start (no silence first) to within a
        // bar of the end, never past it.
        let total = fit.delayMS + fit.pieces.reduce(0) { $0 + $1.lengthMS }
        #expect(fit.delayMS == 0)
        #expect(total <= Int(seconds * 1000))
        // The music plays to the edit's end, or within a beat of it where
        // the take's final hit has rung out.
        #expect(total >= Int(seconds * 1000) - 500, "the music stops \(Int(seconds * 1000) - total) ms early")
        // Every join reads a bar line of the take on both sides.
        var at = fit.delayMS
        for (i, piece) in fit.pieces.enumerated() {
            if i > 0 {
                #expect(piece.sourceInMS % 2000 == 0, "piece \(i) starts at \(piece.sourceInMS) ms of the take")
                let prev = fit.pieces[i - 1]
                #expect((prev.sourceInMS + prev.lengthMS) % 2000 == 0, "piece \(i - 1) ends off a bar line")
            }
            #expect(piece.sourceInMS + piece.lengthMS <= 30_000)
            at += piece.lengthMS
        }
    }

    @Test func aShorterEditDropsBarsAndALongerOneRepeatsThem() throws {
        let take = try Self.take()
        let short = try #require(MusicTakeFit.make(take, seconds: 20, cueAt: 15))
        let long = try #require(MusicTakeFit.make(take, seconds: 45, cueAt: 33))
        let heardShort = short.pieces.reduce(0) { $0 + $1.lengthMS }
        #expect(heardShort < 30_000)
        // Some bar of the take plays twice in the 45 s cut.
        var played: [Int] = []
        for piece in long.pieces {
            var s = piece.sourceInMS
            while s + 2000 <= piece.sourceInMS + piece.lengthMS {
                if s % 2000 == 0 { played.append(s) }
                s += 2000
            }
        }
        #expect(Set(played).count < played.count)
    }

    /// The open is played with no drums: the drum stem's level is at the
    /// floor until the open ends and full from there, so the hit has every
    /// stem.
    @Test(arguments: [(20.0, 15.0), (30.0, 20.0), (45.0, 33.0)])
    func theOpenHasNoDrumsAndTheHitHasThem(seconds: Double, reveal: Double) throws {
        let take = try Self.take()
        let fit = try #require(MusicTakeFit.make(take, seconds: seconds, cueAt: reveal))
        let drums = try #require(fit.drums)
        let open = try #require(fit.fit.sections.first)
        #expect(open.kind == "open")
        let openEnds = try #require(fit.fit.sections.dropFirst().first).at
        #expect(drums.gain(atLayerMS: 0) == 0)
        #expect(drums.gain(atLayerMS: Int(openEnds * 1000) - 30) == 0)
        #expect(drums.gain(atLayerMS: Int(openEnds * 1000)) == 1)
        #expect(drums.gain(atLayerMS: Int(reveal * 1000)) == 1)
        #expect(drums.gain(atLayerMS: Int(seconds * 1000) - 1) == 1)
    }

    @Test func landingMovesEveryMomentByTheSameAmount() throws {
        let take = try Self.take()
        let source = try #require(take.barSource())
        let near = try #require(source.fit(seconds: 30, cueAt: 21, ending: .ring))
        let landed = near.landing(cueAt: 21, sourceSeconds: 30)
        let d = 21 - (near.cueAt ?? 0)
        #expect(abs((landed.cueAt ?? 0) - 21) < 1e-9)
        #expect(abs(landed.endAt - (near.endAt + d)) < 1e-9)
        #expect(landed.pieces.allSatisfy { $0.at >= 0 && $0.at + $0.length <= 30 + 1e-9 })
    }

    /// The user, 2026-12-08: music that does not quite end on the beat fades
    /// down instead of stopping and ringing out. Re-cut to a length where
    /// the take's final hit cannot land (its 4 s ring, from 26 s, would be
    /// cut or leave silence), the music plays on to the edit's end and the
    /// clip fades out over two bars; where it lands, the ring stays.
    @Test(arguments: [(20.0, 15.0), (20.0, 12.4), (30.0, 12.0), (30.0, 23.3), (45.0, 33.0), (45.0, 20.7),
                      (17.0, 11.0), (23.0, 15.0), (37.0, 24.0)])
    func aReCutWhoseHitWouldNotLandPlaysOnAndFadesDown(seconds: Double, reveal: Double) throws {
        let take = try Self.take()
        let source = try #require(take.barSource())
        let fit = try #require(MusicTakeFit.make(take, seconds: seconds, cueAt: reveal))
        let total = fit.delayMS + fit.pieces.reduce(0) { $0 + $1.lengthMS }
        #expect(abs((fit.cueAt ?? -1) - reveal) < 0.001)
        if fit.fit.fadesDown {
            #expect(total == Int((seconds * 1000).rounded()), "the music stops at \(total) ms of \(seconds) s")
            // Two bars (4 s), starting no sooner than a bar after the moment.
            let fade = MusicPresetFit.fadeSeconds(bar: 2, seconds: seconds, cueAt: reveal)
            #expect(fit.fadeOutMS == Int((fade * 1000).rounded()))
            #expect(seconds - fade >= min(reveal + 2, seconds - 2) - 0.001)
            // The take's final hit (its downbeat at 26 s) is never played.
            #expect(fit.pieces.allSatisfy { $0.sourceInMS + $0.lengthMS <= 26_000 })
        } else {
            #expect(source.ringLands(room: seconds - fit.fit.endAt), "rings \(seconds - fit.fit.endAt) s")
        }
    }

    @Test func someReCutsFadeAndSomeRing() throws {
        let take = try Self.take()
        var kinds: Set<Bool> = []
        for tenth in stride(from: 160, through: 450, by: 7) {
            let seconds = Double(tenth) / 10
            if let fit = MusicTakeFit.make(take, seconds: seconds, cueAt: 0.6 * seconds) { kinds.insert(fit.fit.fadesDown) }
        }
        #expect(kinds == [true, false])
    }

    /// A take the server already ended with a fade (its plan's end says
    /// "ring": "fade") has no final hit to land: every re-cut fades.
    @Test func aTakeThatFadedIsReCutAsAFade() throws {
        let faded = Self.json.replacingOccurrences(of: #"{"kind": "end", "start": 26.0, "end": 30.0}"#,
                                                   with: #"{"kind": "end", "start": 26.0, "end": 30.0, "ring": "fade", "fade": 4.0}"#)
        let take = try JSONDecoder().decode(MusicTake.self, from: Data(faded.utf8))
        #expect(take.plan?.last?.ring == "fade")
        #expect(take.endsInFade)
        for (seconds, reveal) in [(20.0, 15.0), (30.0, 23.3), (45.0, 33.0)] {
            let fit = try #require(MusicTakeFit.make(take, seconds: seconds, cueAt: reveal))
            #expect(fit.fit.fadesDown, "at \(seconds)")
        }
    }

    /// The fade a re-cut ends on goes on the clip as its fade out, falling
    /// evenly to the ear (linear in dB: -6 dB a tenth in, -30 half way).
    @Test func theClipFadesOutEvenly() {
        var level = AudioLevel()
        level.setFadeOut(4000, lengthMS: 20_000, curve: MusicTakeFit.fadeCurve)
        #expect(level.fadeOutMS(lengthMS: 20_000) == 4000)
        func db(_ ms: Int) -> Double { 20 * log10(max(level.shape(atLayerMS: ms), 1e-9)) }
        #expect(abs(db(16_000)) < 0.01)
        #expect(abs(db(16_400) + 6) < 1.5)
        #expect(abs(db(18_000) + 30) < 2)
        #expect(level.shape(atLayerMS: 20_000) == 0)
        // No 10 ms step of more than 1 dB above -60 dB.
        var last = db(16_000)
        for ms in stride(from: 16_010, through: 20_000, by: 10) {
            let now = db(ms)
            if now > -60 { #expect(last - now <= 1.0, "a step of \(last - now) dB at \(ms)") }
            last = now
        }
    }
}
