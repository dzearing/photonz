import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// **A transition can carry a sound** (`TransitionSoundBars.swift`, task
/// `transitions-that-feel-expensive-a-modern-set-wit`): a whoosh, hit or
/// riser cut from the video's own music, landing with the move. The quick
/// kinds carry one unless somebody turns it off, a dissolve never does, and
/// with no music there is nothing to cut one from, so there is no sound.
@Suite("A transition carries a sound cut from the music")
struct TransitionSoundBarTests {

    /// The recording on V1 from 0 to 8 s, b-roll butted on from 8 s to 12 s
    /// (one edit point at 8 s), and a song under the whole of it.
    static func edit(music: Bool = true) throws -> (doc: PhotonzDocument, broll: UUID, song: UUID?) {
        let (base, _, broll) = try EditPointTransitionTests.edit()
        var doc = base
        guard music else { return (doc, broll, nil) }
        let ref = SoundRef(durationMS: 60_000)
        let song = Layer.sound(ref, name: "Song", time: LayerTime(inMS: 0, outMS: 12_000, sourceInMS: 5_000,
                                                                  sourceLengthMS: 60_000))
        doc.addLayer(song)
        return (doc, broll, song.id)
    }

    static func bars(_ doc: PhotonzDocument) -> [Layer] {
        doc.allLayers.filter { $0.transitionSound != nil }.sorted { ($0.time?.inMS ?? 0) < ($1.time?.inMS ?? 0) }
    }

    // MARK: - Which kinds sound

    @Test("The quick kinds whoosh, a flash hits, a light leak swells, and the old set is silent")
    func defaults() {
        #expect(ClipTransitionKind.whipPan.defaultSound == .whoosh)
        #expect(ClipTransitionKind.zoomThrough.defaultSound == .whoosh)
        #expect(ClipTransitionKind.spin.defaultSound == .whoosh)
        #expect(ClipTransitionKind.lightSweep.defaultSound == .whoosh)
        #expect(ClipTransitionKind.slide.defaultSound == .whoosh)
        #expect(ClipTransitionKind.circleReveal.defaultSound == .whoosh)
        #expect(ClipTransitionKind.flash.defaultSound == .hit)
        #expect(ClipTransitionKind.lightLeak.defaultSound == .riser)
        for kind in ClipTransitionKind.allCases where !kind.isModern {
            #expect(kind.defaultSound == nil, "\(kind) is quiet unless asked")
        }
        #expect(ClipTransition(kind: .whipPan).sound == .whoosh)
        #expect(ClipTransition(kind: .dissolve).sound == nil)
    }

    @Test("A sound nobody changed is not written, one turned off or chosen is, and both read back")
    func coding() throws {
        func roundTrip(_ t: ClipTransition) throws -> (ClipTransition, String) {
            let data = try JSONEncoder().encode(t)
            return (try JSONDecoder().decode(ClipTransition.self, from: data), String(decoding: data, as: UTF8.self))
        }
        let (plain, plainJSON) = try roundTrip(ClipTransition(kind: .whipPan))
        #expect(plain.sound == .whoosh)
        #expect(!plainJSON.contains("sound"))
        var off = ClipTransition(kind: .whipPan)
        off.sound = nil
        let (offBack, offJSON) = try roundTrip(off)
        #expect(offBack.sound == nil)
        #expect(offJSON.contains("\"sound\":\"off\""))
        var dissolve = ClipTransition(kind: .dissolve)
        dissolve.sound = .riser
        let (dissolveBack, _) = try roundTrip(dissolve)
        #expect(dissolveBack.sound == .riser)
        // Written before sounds existed: a dissolve reads back silent.
        let old = #"{"kind":"dissolve","lengthMS":400}"#
        let read = try JSONDecoder().decode(ClipTransition.self, from: Data(old.utf8))
        #expect(read.sound == nil)
    }

    @Test("Changing the kind brings its sound with it, unless somebody chose one")
    func followsTheKind() throws {
        let (doc, broll, _) = try Self.edit()
        let place = TimelineCutPlace.edit(outgoing: doc.layers.first { $0.name == "take" }?.id ?? UUID(),
                                          incoming: broll)
        let cut = try #require(doc.documentCut(at: place)?.cut)
        #expect(cut.fitted(.flash)?.sound == .hit)
        var doc2 = doc
        var whip = try #require(cut.fitted(.whipPan))
        let ok1 = doc2.setTransition(whip, at: place)
        #expect(ok1)
        #expect(try #require(doc2.documentCut(at: place)).cut.fitted(.dissolve)?.sound == nil)
        whip.sound = .riser
        let ok2 = doc2.setTransition(whip, at: place)
        #expect(ok2)
        #expect(try #require(doc2.documentCut(at: place)).cut.fitted(.flash)?.sound == .riser)
    }

    // MARK: - The bar on the timeline

    @Test("A whip pan over music gets one bar on a Sound Effects track whose moment is the middle of the move")
    func oneBar() throws {
        var (doc, broll, song) = try Self.edit()
        let place = try #require(doc.transitionCuts().first?.place)
        let whip = try #require(doc.documentCut(at: place)?.cut.fitted(.whipPan))
        let ok3 = doc.setTransition(whip, at: place)
        #expect(ok3)
        doc.keepTransitionSoundsInStep(music: song)
        let bars = Self.bars(doc)
        try #require(bars.count == 1)
        let bar = bars[0]
        let link = try #require(bar.transitionSound)
        #expect(link.kind == .whoosh)
        #expect(link.clip == broll)
        #expect(link.join == nil)
        // The move is 0.4 s across the cut at 8 s: its middle is the cut.
        let time = try #require(bar.time)
        #expect(time.inMS + link.anchorMS - time.sourceInMS == 8_000)
        #expect(bar.sound?.durationMS == link.lengthMS)
        // Where in the song: the song starts 5 s into its file at 0.
        #expect(link.sourceMS == 13_000)
        let track = try #require(doc.trackID(ofClip: bar.id).flatMap { doc.track(id: $0) })
        #expect(track.name == MusicEffectLink.trackName)
        // Working it out again changes nothing.
        let before = doc
        doc.keepTransitionSoundsInStep(music: song)
        #expect(doc == before)
    }

    @Test("A whoosh is as long as the move asks: a longer transition, a longer whoosh")
    func whooshFitsTheMove() {
        let short = TransitionSoundLink.layout(.whoosh, spanMS: 300)
        let long = TransitionSoundLink.layout(.whoosh, spanMS: 800)
        #expect((short.whooshMS ?? 0) < (long.whooshMS ?? 0))
        #expect(short.anchorMS < short.lengthMS)
        let riser = TransitionSoundLink.layout(.riser, spanMS: 600)
        #expect(riser.whooshMS == nil)
        #expect(riser.anchorMS >= 2_400)
    }

    @Test("No music, no sound: nothing is synthesised to stand in")
    func noMusic() throws {
        var (doc, _, _) = try Self.edit(music: false)
        let place = try #require(doc.transitionCuts().first?.place)
        let whip = try #require(doc.documentCut(at: place)?.cut.fitted(.whipPan))
        let ok4 = doc.setTransition(whip, at: place)
        #expect(ok4)
        doc.keepTransitionSoundsInStep(music: nil)
        #expect(Self.bars(doc).isEmpty)
    }

    @Test("A dissolve is silent, and turning a whip pan's sound off takes its bar away")
    func silentAndOff() throws {
        var (doc, _, song) = try Self.edit()
        let place = try #require(doc.transitionCuts().first?.place)
        let cut = try #require(doc.documentCut(at: place)?.cut)
        let ok5 = doc.setTransition(try #require(cut.fitted(.dissolve)), at: place)
        #expect(ok5)
        doc.keepTransitionSoundsInStep(music: song)
        #expect(Self.bars(doc).isEmpty)
        var whip = try #require(cut.fitted(.whipPan))
        let ok6 = doc.setTransition(whip, at: place)
        #expect(ok6)
        doc.keepTransitionSoundsInStep(music: song)
        #expect(Self.bars(doc).count == 1)
        whip.sound = nil
        let ok7 = doc.setTransition(whip, at: place)
        #expect(ok7)
        doc.keepTransitionSoundsInStep(music: song)
        #expect(Self.bars(doc).isEmpty)
    }

    @Test("Changing the sound or the kind swaps the bar for the new one, on the same step")
    func swaps() throws {
        var (doc, _, song) = try Self.edit()
        let place = try #require(doc.transitionCuts().first?.place)
        let cut = try #require(doc.documentCut(at: place)?.cut)
        let ok8 = doc.setTransition(try #require(cut.fitted(.whipPan)), at: place)
        #expect(ok8)
        doc.keepTransitionSoundsInStep(music: song)
        let first = try #require(Self.bars(doc).first?.sound?.id)
        let ok9 = doc.setTransition(try #require(cut.fitted(.flash)), at: place)
        #expect(ok9)
        doc.keepTransitionSoundsInStep(music: song)
        let bars = Self.bars(doc)
        #expect(bars.count == 1)
        #expect(bars.first?.transitionSound?.kind == .hit)
        #expect(bars.first?.sound?.id != first)
        // A hit starts on its moment: the flash's white peak on the cut.
        let bar = try #require(bars.first)
        let link = try #require(bar.transitionSound)
        #expect((bar.time?.inMS ?? 0) + link.anchorMS == 8_000)
    }

    @Test("A bar somebody deleted turns that transition's sound off rather than coming back")
    func deletedByHand() throws {
        var (doc, _, song) = try Self.edit()
        let place = try #require(doc.transitionCuts().first?.place)
        let ok10 = doc.setTransition(try #require(doc.documentCut(at: place)?.cut.fitted(.whipPan)), at: place)
        #expect(ok10)
        doc.keepTransitionSoundsInStep(music: song)
        let bar = try #require(Self.bars(doc).first)
        let was = doc
        doc.removeLayers(ids: [bar.id])
        doc.keepTransitionSoundsInStep(music: song, since: was)
        #expect(Self.bars(doc).isEmpty)
        #expect(doc.documentCut(at: place)?.cut.transition?.kind == .whipPan)
        #expect(doc.documentCut(at: place)?.cut.transition?.sound == nil)
    }

    @Test("Taking the transition off takes its sound with it, and a trimmed cut carries its sound along")
    func followsTheCut() throws {
        var (doc, broll, song) = try Self.edit()
        let place = try #require(doc.transitionCuts().first?.place)
        let ok11 = doc.setTransition(try #require(doc.documentCut(at: place)?.cut.fitted(.whipPan)), at: place)
        #expect(ok11)
        doc.keepTransitionSoundsInStep(music: song)
        #expect(Self.bars(doc).count == 1)
        let ok12 = doc.setTransition(nil, at: place)
        #expect(ok12)
        doc.keepTransitionSoundsInStep(music: song)
        #expect(Self.bars(doc).isEmpty)
        _ = broll
    }

    @Test("Two whooshes in one video are cut as different variants")
    func variants() throws {
        var (doc, broll, song) = try Self.edit()
        // A join inside the b-roll at 10 s gives a second cut.
        let ok13 = doc.splitClip(broll, atMS: 10_000)
        #expect(ok13)
        let cuts = doc.transitionCuts()
        try #require(cuts.count == 2)
        for cut in cuts {
            let ok14 = doc.setTransition(try #require(cut.cut.fitted(.whipPan)), at: cut.place)
            #expect(ok14)
        }
        doc.keepTransitionSoundsInStep(music: song)
        let links = Self.bars(doc).compactMap(\.transitionSound)
        #expect(links.map(\.variant) == [0, 1])
        #expect(Set(Self.bars(doc).compactMap { $0.sound?.id }).count == 2)
    }

    @Test("A sound's tail never makes the video longer")
    func neverLonger() throws {
        var (doc, _, song) = try Self.edit()
        let end = doc.documentDurationMS
        let place = try #require(doc.transitionCuts().first?.place)
        let ok15 = doc.setTransition(try #require(doc.documentCut(at: place)?.cut.fitted(.lightLeak)), at: place)
        #expect(ok15)
        doc.keepTransitionSoundsInStep(music: song)
        #expect(Self.bars(doc).count == 1)
        #expect(doc.documentDurationMS == end)
    }
}
