import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// **What is on other tracks leaves and arrives with a transition**
/// (`TransitionCarry.swift`, task `a-transition-carries-every-layer-out-smoothly-no`).
///
/// A line of words over a shot, or a framed picture on a track above it, that
/// ends on the very cut a dissolve is on used to stay at full strength right
/// up to the cut and then vanish in one frame, in the middle of a transition
/// that was carrying everything else across gently. It now goes down with
/// the transition, and what starts on the cut comes up with it, unless it is
/// told to stay.
@Suite("What is on other tracks leaves and arrives with a transition")
struct TransitionCarryTests {

    static let take = MovieRef(pixelSize: CGSize(width: 100, height: 60), durationMS: 10_000)
    static let broll = MovieRef(pixelSize: CGSize(width: 100, height: 60), durationMS: 6000)

    /// The recording on V1 from 0 to 8s, b-roll from 8s to 12s, a dissolve
    /// of a second across the cut at 8s, and a track above them for words.
    static func edit(_ kind: ClipTransitionKind = .dissolve,
                     alignment: ClipTransitionAlignment = .across) throws -> (doc: PhotonzDocument, above: UUID) {
        var doc = PhotonzDocument.recording(Self.take, name: "take")
        let take = doc.layers[0].id
        doc.updateLayer(id: take) {
            $0.time = LayerTime(inMS: 0, outMS: 8000, sourceInMS: 0, sourceLengthMS: 10_000)
        }
        let v1 = try #require(doc.timelineTracks.first { $0.name == "V1" }?.id)
        var clip = Layer(name: "b-roll", content: .image(Self.broll.frameRef(atSourceMS: 1500)),
                         frame: CGRect(origin: .zero, size: Self.broll.pixelSize))
        clip.movie = Self.broll
        clip.time = LayerTime(inMS: 0, outMS: 4000, sourceInMS: 1500, sourceLengthMS: 6000)
        let landing = doc.clipLanding(kind: .video, lengthMS: 4000, atMS: 8000,
                                      over: .onto(v1), edit: .overwrite)
        let landed = doc.land(clip, at: landing)
        let broll = try #require(landed)
        let put = doc.setTransition(ClipTransition(kind: kind, lengthMS: 1000, alignment: alignment),
                                    at: .edit(outgoing: take, incoming: broll))
        #expect(put)
        let above = doc.addTrack(.video, at: 0, named: "Words")
        return (doc, above)
    }

    static func words(_ name: String, from inMS: Int, to outMS: Int, on track: UUID) -> Layer {
        var layer = Layer(name: name,
                          content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 0,
                                                                 start: .zero, end: CGPoint(x: 40, y: 10),
                                                                 fillColorHex: "#FFFFFF")),
                          frame: CGRect(x: 10, y: 10, width: 40, height: 10))
        layer.time = LayerTime(inMS: inMS, outMS: outMS)
        layer.trackID = track
        return layer
    }

    static func opacity(_ doc: PhotonzDocument, _ id: UUID, atMS ms: Int) -> Double? {
        doc.drawn(atTimeMS: ms).layers.first { $0.id == id && $0.isVisible }?.style.opacity
    }

    @Test("Words that end on the cut go down over the half of the dissolve before it")
    func wordsLeaveWithIt() throws {
        var (doc, above) = try Self.edit()
        let words = Self.words("A calmer inbox.", from: 5000, to: 8000, on: above)
        doc.layers.append(words)
        // Before the dissolve starts, at full strength.
        #expect(Self.opacity(doc, words.id, atMS: 7400) == 1)
        // Half way through the half before the cut, half way down.
        let half = try #require(Self.opacity(doc, words.id, atMS: 7750))
        #expect(abs(half - 0.5) < 0.01)
        // On the last frame before the cut, nearly gone: never a jump.
        let last = try #require(Self.opacity(doc, words.id, atMS: 7967))
        #expect(last < 0.1)
    }

    @Test("Words that start on the cut come up over the half of the dissolve after it")
    func wordsArriveWithIt() throws {
        var (doc, above) = try Self.edit()
        let words = Self.words("What matters, first.", from: 8000, to: 11_000, on: above)
        doc.layers.append(words)
        let first = try #require(Self.opacity(doc, words.id, atMS: 8000))
        #expect(first < 0.01)
        let half = try #require(Self.opacity(doc, words.id, atMS: 8250))
        #expect(abs(half - 0.5) < 0.01)
        #expect(Self.opacity(doc, words.id, atMS: 8600) == 1)
    }

    @Test("Told to stay, a layer stays at full strength through the transition")
    func keptThrough() throws {
        var (doc, above) = try Self.edit()
        var words = Self.words("Stays", from: 5000, to: 8000, on: above)
        words.keepsThroughTransitions = true
        doc.layers.append(words)
        #expect(Self.opacity(doc, words.id, atMS: 7750) == 1)
    }

    @Test("A layer cut straight to the next one on its own track is a cut, not a fade")
    func aCutOnItsOwnTrackIsLeftAlone() throws {
        var (doc, above) = try Self.edit()
        let first = Self.words("One", from: 5000, to: 8000, on: above)
        let second = Self.words("Two", from: 8000, to: 11_000, on: above)
        doc.layers.append(first)
        doc.layers.append(second)
        #expect(Self.opacity(doc, first.id, atMS: 7750) == 1)
        #expect(Self.opacity(doc, second.id, atMS: 8250) == 1)
    }

    @Test("Words that end on a dip go down with the picture, all the way out on the cut")
    func wordsLeaveWithADip() throws {
        var (doc, above) = try Self.edit(.dipToBlack)
        let words = Self.words("Out", from: 5000, to: 8000, on: above)
        doc.layers.append(words)
        let half = try #require(Self.opacity(doc, words.id, atMS: 7750))
        #expect(abs(half - 0.5) < 0.01)
    }

    @Test("Placed after the cut, the words still have half the transition's length to go down in")
    func afterTheCutStillFades() throws {
        var (doc, above) = try Self.edit(.dissolve, alignment: .after)
        let words = Self.words("Out", from: 5000, to: 8000, on: above)
        doc.layers.append(words)
        let half = try #require(Self.opacity(doc, words.id, atMS: 7750))
        #expect(abs(half - 0.5) < 0.01)
    }

    @Test("Staying through is written down only when it is asked for")
    func savedOnlyWhenSet() throws {
        var layer = Self.words("w", from: 0, to: 1000, on: UUID())
        let plain = String(decoding: try JSONEncoder().encode(layer), as: UTF8.self)
        #expect(!plain.contains("keepsThroughTransitions"))
        layer.keepsThroughTransitions = true
        let data = try JSONEncoder().encode(layer)
        let back = try JSONDecoder().decode(Layer.self, from: data)
        #expect(back.keepsThroughTransitions == true)
        // A copy of it stays too.
        #expect(layer.duplicated().keepsThroughTransitions == true)
    }
}
