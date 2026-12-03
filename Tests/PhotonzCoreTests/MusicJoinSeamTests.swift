import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// **A bar cut out of a piece of music, or played again, never clicks**
/// (`TransitionSound.swift`, `MusicJoinSeam`).
///
/// Throwing bars away or playing one again butts two stretches of the music
/// together that were never next to each other, and wherever the wave is not
/// at nought on both sides the speaker jumps: a click. So every such join
/// inside a clip that is only sound (music, its stems, an effect) crosses over
/// for a few milliseconds that end at the join: the bar that ends fades over
/// its last moments while the next one comes up from nothing over the music
/// that led into it in the file, so its downbeat lands with its attack whole.
/// Every stem gets the same crossing, so they stay together to the sample.
@Suite("A bar cut out of the music or played again never clicks")
struct MusicJoinSeamTests {

    static let take = SoundRef(durationMS: 6000)

    /// Six seconds of music from 0, cut at 1 s and 2.5 s.
    static func music(stems: [SoundStem]? = nil) -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [])
        let id = doc.addSound(take, name: "Music", atMS: 0, stoppingWithThePicture: false)
        doc.updateLayer(id: id) { $0.soundStems = stems }
        let did1 = doc.splitClip(id, atMS: 1000)
        #expect(did1)
        let did2 = doc.splitClip(id, atMS: 2500)
        #expect(did2)
        return (doc, id)
    }

    @Test("A plain cut that still reads straight on is left exactly as it was")
    func aPlainCutIsUntouched() {
        let (doc, _) = Self.music()
        let mix = doc.audioMix()
        #expect(mix.map(\.startMS) == [0, 1000, 2500])
        #expect(mix.map(\.endMS) == [1000, 2500, 6000])
        #expect(mix.allSatisfy { $0.gain(atMS: $0.startMS) == 1 })
    }

    @Test("Bars thrown away: the next bar comes up over what led into it as the bar before fades, ending at the join")
    func barsThrownAwayCrossOver() throws {
        var (doc, id) = Self.music()
        let did3 = doc.removeClipPiece(id, at: 1)
        #expect(did3)
        let mix = doc.audioMix()
        #expect(mix.count == 2)
        let out = mix[0], into = mix[1]
        let seam = MusicJoinSeam.lengthMS
        // The bar that ends stays inside its own time and fades over its last
        // few milliseconds.
        #expect(out.startMS == 0 && out.endMS == 1000)
        #expect(out.sourceInMS == 0 && out.sourceOutMS == 1000)
        #expect(out.gain(atMS: 1000 - seam) == 1)
        #expect(abs(out.gain(atMS: 1000)) < 0.001)
        // The next starts a moment early, reading what led into it, from
        // nothing, and is whole by the join, where its downbeat is.
        #expect(into.startMS == 1000 - seam && into.sourceInMS == 2500 - seam)
        #expect(into.endMS == 4500)
        #expect(abs(into.gain(atMS: 1000 - seam)) < 0.001)
        #expect(abs(into.gain(atMS: 1000) - 1) < 0.001)
        // Straight lines that add up to one all the way across, each side
        // moving one way only.
        for ms in (1000 - seam)...1000 {
            #expect(abs(out.gain(atMS: ms) + into.gain(atMS: ms) - 1) < 0.001)
            #expect(out.gain(atMS: ms) >= out.gain(atMS: ms + 1) - 1e-9)
            #expect(into.gain(atMS: ms) <= into.gain(atMS: ms + 1) + 1e-9)
        }
        // Two pieces of one clip sounding at once are on two voices.
        #expect(out.voice != into.voice)
    }

    @Test("A bar played again crosses over into its own start")
    func aBarPlayedAgainCrossesOver() throws {
        var (doc, id) = Self.music()
        let did4 = doc.repeatClipPiece(id, at: 1)
        #expect(did4)
        let pieces = try #require(doc.layer(id: id)?.clipPieces)
        #expect(pieces.count == 4)
        #expect(pieces.piece(at: 2)?.sourceInMS == 1000)
        #expect(pieces.totalLengthMS == 7500)
        #expect(doc.layer(id: id)?.time?.outMS == 7500)
        let mix = doc.audioMix()
        // 0-1000 and 1000-2500 still read straight on; the copy at 2500 does not.
        #expect(mix.count == 4)
        let first = mix[1], again = mix[2]
        #expect(first.endMS == 2500)
        #expect(again.startMS == 2500 - MusicJoinSeam.lengthMS && again.sourceInMS == 1000 - MusicJoinSeam.lengthMS)
        // And out of the copy into the rest, which
        // reads straight on from the copy, which ends where the rest begins.
        let rest = mix[3]
        #expect(rest.startMS == 4000)
    }

    @Test("A piece played again moves what comes after it on its own track along, and nothing else")
    func aRepeatMovesItsOwnTrackAlong() throws {
        var (doc, id) = Self.music()
        let next = doc.addSound(SoundRef(durationMS: 2000), name: "Whoosh", atMS: 7000, stoppingWithThePicture: false)
        let track = try #require(doc.trackID(ofClip: id))
        let moved = doc.moveClip(next, toTrack: track)
        #expect(moved)
        let other = doc.addSound(SoundRef(durationMS: 2000), name: "Voice", atMS: 7000, stoppingWithThePicture: false)
        #expect(doc.trackID(ofClip: other) != track)
        let did = doc.repeatClipPiece(id, at: 1)
        #expect(did)
        #expect(doc.layer(id: id)?.time?.outMS == 7500)
        #expect(doc.layer(id: next)?.time?.inMS == 8500)
        #expect(doc.layer(id: other)?.time?.inMS == 7000)
    }

    @Test("Every stem crosses over the same way, so they stay together to the sample")
    func everyStemCrossesTheSame() throws {
        let stems = [SoundStem(part: .drums, sound: SoundRef(durationMS: 6000)),
                     SoundStem(part: .bass, sound: SoundRef(durationMS: 6000)),
                     SoundStem(part: .chords, sound: SoundRef(durationMS: 6000))]
        var (doc, id) = Self.music(stems: stems)
        let did9 = doc.removeClipPiece(id, at: 1)
        #expect(did9)
        let mix = doc.audioMix()
        #expect(mix.count == 6)
        for part in stems.map(\.sound.id) {
            let mine = mix.filter { $0.sound.id == part }.sorted { $0.startMS < $1.startMS }
            #expect(mine.map(\.startMS) == [0, 1000 - MusicJoinSeam.lengthMS])
            #expect(mine.map(\.endMS) == [1000, 4500])
            #expect(mine.map(\.sourceInMS) == [0, 2500 - MusicJoinSeam.lengthMS])
        }
        // Six voices: three stems, two sides each.
        #expect(Set(mix.map(\.voice)).count == 6)
    }

    @Test("A cut somebody put a transition on keeps the transition")
    func aTransitionWins() throws {
        var (doc, id) = Self.music()
        let did10 = doc.removeClipPiece(id, at: 1)
        #expect(did10)
        let did11 = doc.setClipTransition(id, atCut: 1, to: ClipTransition(kind: .dissolve, lengthMS: 400))
        #expect(did11)
        let mix = doc.audioMix()
        #expect(mix[0].endMS == 1200)
        #expect(mix[1].startMS == 800)
    }

    @Test("A recording's own sound is not touched: only a clip that is all sound")
    func aRecordingIsUntouched() throws {
        let movie = MovieRef(pixelSize: CGSize(width: 100, height: 60), durationMS: 6000, hasSound: true)
        var doc = PhotonzDocument.recording(movie, name: "take")
        let id = doc.layers[0].id
        let did12 = doc.splitClip(id, atMS: 1000)
        #expect(did12)
        let did13 = doc.splitClip(id, atMS: 2500)
        #expect(did13)
        let did14 = doc.removeClipPiece(id, at: 1)
        #expect(did14)
        let mix = doc.audioMix()
        #expect(mix.map(\.startMS) == [0, 1000])
        #expect(mix.map(\.endMS) == [1000, 4500])
    }
}
