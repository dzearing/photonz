import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The music drives the cut (2026-12-02): the beats and bars Photonz heard are
/// places a clip's edge, the playhead and a key catch on, and a command cuts
/// the clips on every beat or every bar.
@Suite("Music: edits catch on the beats and bars")
struct MusicSnapTests {

    /// The take, title and music of `ClipLandingTests.edit()`, with the music
    /// heard as `MusicTimeTests.song()`: beats every 500 ms from 0.5 s, bars
    /// every 2 s (0.5, 2.5, 4.5, 6.5, 8.5 ...).
    static func edit() throws -> (doc: PhotonzDocument, take: UUID, title: UUID, music: UUID, grid: MusicGrid) {
        let (doc, take, title, music) = ClipLandingTests.edit()
        let sound = try #require(doc.layer(id: music)?.sound)
        let grid = try #require(doc.musicGrid([sound.id: MusicTimeTests.song()]))
        return (doc, take, title, music, grid)
    }

    @Test("A downbeat is a place called by its bar, any other beat by its bar and beat")
    func edgesAreNamedAsAnEditorSaysThem() throws {
        let (_, _, _, _, grid) = try Self.edit()
        let edges = grid.snapEdges
        #expect(edges.count == grid.beats.count)
        let first = try #require(edges.first)
        #expect(first.ms == 500)
        #expect(first.name == "Bar 1")
        #expect(first.isStart)
        let second = try #require(edges.dropFirst().first)
        #expect(second.ms == 1_000)
        #expect(second.name == "Bar 1 beat 2")
        #expect(edges.first { $0.ms == 2_500 }?.name == "Bar 2")
    }

    @Test("A clip in the hand catches on the music's beats and bars, but the music does not catch on its own")
    func clipEdgesHoldTheMusic() throws {
        let (doc, take, _, music, grid) = try Self.edit()
        let withMusic = doc.clipBarEdges(excluding: [take], playheadMS: nil, music: grid)
        #expect(withMusic.contains { $0.ms == 4_500 && $0.name == "Bar 3" })
        #expect(withMusic.contains { $0.ms == 5_000 && $0.name == "Bar 3 beat 2" })
        let without = doc.clipBarEdges(excluding: [take], playheadMS: nil)
        #expect(!without.contains { $0.name.hasPrefix("Bar ") })
        let musicInHand = doc.clipBarEdges(excluding: [music], playheadMS: nil, music: grid)
        #expect(!musicInHand.contains { $0.name.hasPrefix("Bar ") })
    }

    @Test("The bars or beats strictly inside a stretch, in order")
    func momentsInside() throws {
        let (_, _, _, _, grid) = try Self.edit()
        #expect(grid.moments(every: .bar, fromMS: 500, toMS: 8_500) == [2_500, 4_500, 6_500])
        #expect(grid.moments(every: .beat, fromMS: 500, toMS: 2_500) == [1_000, 1_500, 2_000])
        #expect(grid.moments(every: .bar, fromMS: 100, toMS: 400).isEmpty)
    }

    @Test("The beats a stretch of the timeline shows, found without reading every beat")
    func beatsInAStretch() throws {
        let (_, _, _, _, grid) = try Self.edit()
        let shown = grid.beats(fromMS: 1_900, toMS: 3_100)
        #expect(shown.map(\.ms) == [2_000, 2_500, 3_000])
        #expect(grid.beats(fromMS: 100_000, toMS: 200_000).isEmpty)
    }

    @Test("Cut on Every Bar cuts every clip the bars run through, and leaves the music and titles whole")
    func cutOnEveryBar() throws {
        var (doc, take, title, music, grid) = try Self.edit()
        let cuts = doc.cutOnMusic(grid, every: .bar)
        #expect(cuts == 4)
        let pieces = try #require(doc.layer(id: take)?.clipPieces)
        #expect(pieces.count == 5)
        #expect((1..<pieces.count).map { pieces.startMS(ofPiece: $0) } == [500, 2_500, 4_500, 6_500])
        #expect(doc.layer(id: music)?.clipPieces?.count == 1)
        #expect(doc.layer(id: title)?.clipPieces?.count == 1)
    }

    @Test("Cut on Every Beat inside the marked In and Out cuts only there")
    func cutOnEveryBeatInsideTheMarks() throws {
        var (doc, take, _, _, grid) = try Self.edit()
        doc.markInMS = 2_000
        doc.markOutMS = 4_000
        #expect(doc.canCutOnMusic(grid, every: .beat))
        let cuts = doc.cutOnMusic(grid, every: .beat)
        // 2.5, 3.0 and 3.5 s: the marks themselves are where it starts and stops.
        #expect(cuts == 3)
        let pieces = try #require(doc.layer(id: take)?.clipPieces)
        #expect((1..<pieces.count).map { pieces.startMS(ofPiece: $0) } == [2_500, 3_000, 3_500])
    }

    @Test("Only the picked clips are cut when some are named")
    func onlyThePicked() throws {
        var (doc, take, _, music, grid) = try Self.edit()
        let cuts = doc.cutOnMusic(grid, every: .bar, clips: [music])
        // The music, named on purpose, is cut on its own bars.
        #expect(cuts == 7)
        #expect(doc.layer(id: take)?.clipPieces?.count == 1)
    }

    @Test("Nothing to cut is said before anything is tried")
    func nothingToCut() throws {
        var (doc, _, _, _, grid) = try Self.edit()
        doc.markInMS = 100
        doc.markOutMS = 400
        #expect(!doc.canCutOnMusic(grid, every: .bar))
        #expect(doc.cutOnMusic(grid, every: .bar) == 0)
    }

    @Test("The playhead and keys catch on every beat")
    func playheadMoments() throws {
        let (_, _, _, _, grid) = try Self.edit()
        #expect(KeySnap.snapped(2_430, to: grid.snapMoments, withinMS: 100) == 2_500)
        #expect(KeySnap.snapped(2_250, to: grid.snapMoments, withinMS: 100) == 2_250)
    }
}
