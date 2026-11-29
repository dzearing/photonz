import Foundation
import PhotonzCore
import Testing

/// Where the music's biggest moment goes when nobody says (`MusicPeak.swift`):
/// a marker named Drop, else the start of the end card, else nowhere.
@Suite("Music peak: a Drop marker, else the end card")
struct MusicPeakTests {

    static func edit(seconds: Int = 30) -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080), layers: [])
        doc.durationMS = seconds * 1000
        return doc
    }

    static func title(_ words: String, from: Int, to: Int) -> Layer {
        var layer = Layer(name: words, content: .text(TextContent(string: words, fontSize: 80)),
                          frame: CGRect(x: 100, y: 100, width: 800, height: 120))
        layer.time = LayerTime(inMS: from, outMS: to)
        return layer
    }

    // MARK: Markers carry a name

    @Test("a marker can be named, and an old document's markers read back with no name")
    func markersHaveNames() throws {
        var doc = Self.edit()
        let added = doc.addMarker(atMS: 8_000)
        let id = try #require(added)
        #expect(doc.markers.first?.name == "")
        let named = doc.nameMarker(id, "  Drop ")
        #expect(named)
        #expect(doc.markers.first?.name == "Drop")
        let again = doc.nameMarker(id, "Drop")
        #expect(!again, "nothing changed")
        let stray = doc.nameMarker(UUID(), "Drop")
        #expect(!stray)
        let back = try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(doc))
        #expect(back.markers.first?.name == "Drop")
        // A marker written before markers had names.
        let old = try JSONDecoder().decode(TimelineMarker.self,
                                           from: Data(#"{"id":"\#(UUID().uuidString)","atMS":1200}"#.utf8))
        #expect(old.name == "" && old.atMS == 1_200)
        // An unnamed marker is written as it always was.
        let plain = String(decoding: try JSONEncoder().encode(TimelineMarker(atMS: 5)), as: UTF8.self)
        #expect(!plain.contains("name"))
    }

    @Test("Mark as Drop names one marker Drop, takes the name off any other, and a second time unmarks it")
    func markAsDropToggles() throws {
        var doc = Self.edit()
        let a = try #require(doc.addMarker(atMS: 5_000) as UUID?)
        let b = try #require(doc.addMarker(atMS: 9_000) as UUID?)
        doc.toggleDropMarker(a)
        #expect(doc.markers.map(\.isDrop) == [true, false])
        doc.toggleDropMarker(b)
        #expect(doc.markers.map(\.isDrop) == [false, true])
        doc.toggleDropMarker(b)
        #expect(doc.markers.map(\.name) == ["", ""])
    }

    // MARK: The default peak

    @Test("a marker named Drop inside the music sets its peak, in seconds from where the music starts")
    func dropMarker() throws {
        var doc = Self.edit()
        doc.addMarker(atMS: 4_000)
        let added = doc.addMarker(atMS: 18_500)
        let drop = try #require(added)
        doc.nameMarker(drop, "drop")
        #expect(doc.musicPeakSeconds(startMS: 0, endMS: 30_000) == 18.5)
        #expect(doc.musicPeakSeconds(startMS: 10_000, endMS: 30_000) == 8.5)
        // Outside the music's range it is not this music's drop.
        #expect(doc.musicPeakSeconds(startMS: 0, endMS: 15_000) == nil)
    }

    @Test("with no Drop marker, the peak is the start of the end card: the last title running to the end")
    func endCard() {
        var doc = Self.edit()
        doc.addLayer(Self.title("Intro", from: 0, to: 3_000))
        doc.addLayer(Self.title("Available today", from: 26_000, to: 30_000))
        #expect(doc.musicEndCardStartMS(startMS: 0, endMS: 30_000) == 26_000)
        #expect(doc.musicPeakSeconds(startMS: 0, endMS: 30_000) == 26)
        // A Drop marker wins over the end card.
        let drop = doc.addMarker(atMS: 20_000)
        if let drop { doc.nameMarker(drop, "Drop") }
        #expect(doc.musicPeakSeconds(startMS: 0, endMS: 30_000) == 20)
    }

    @Test("a title that does not run to the end, or holds most of the edit, is not an end card")
    func notAnEndCard() {
        var doc = Self.edit()
        doc.addLayer(Self.title("Middle", from: 10_000, to: 14_000))
        #expect(doc.musicEndCardStartMS(startMS: 0, endMS: 30_000) == nil)
        var whole = Self.edit()
        whole.addLayer(Self.title("Watermark", from: 0, to: 30_000))
        #expect(whole.musicEndCardStartMS(startMS: 0, endMS: 30_000) == nil)
        // No markers, no titles: no peak.
        #expect(Self.edit().musicPeakSeconds(startMS: 0, endMS: 30_000) == nil)
    }

    @Test("a peak with no room either side of it is no peak")
    func roomEitherSide() throws {
        var doc = Self.edit()
        let added = doc.addMarker(atMS: 29_600)
        let drop = try #require(added)
        doc.nameMarker(drop, "Drop")
        #expect(doc.musicPeakSeconds(startMS: 0, endMS: 30_000) == nil)
    }
}
