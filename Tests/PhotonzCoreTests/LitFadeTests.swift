import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// What fades in a lit room is there in a share of the rooms the frame is
/// blended from (`LitFade`), in proportion to its opacity.
@Suite("Fades in a lit room")
struct LitFadeTests {
    /// The share of the blend `fade` is there in.
    private func seen(_ fade: LitFade, in rooms: [LitFadeRoom]) -> Double {
        rooms.filter { fade.shows(at: $0.at) }.reduce(0) { $0 + $1.share }
    }

    @Test func nothingFadingIsOneRoom() {
        #expect(LitFade.rooms(for: []).map(\.share) == [1])
        #expect(LitFade.rooms(for: [LitFade(opacity: 1), LitFade(opacity: 0)]).map(\.share) == [1])
    }

    @Test func eachFadeIsSeenInProportionToItsOpacity() {
        let fades = [0.25, 0.5, 0.75].map { LitFade(opacity: $0) } + [LitFade(opacity: 0.4, leaves: true)]
        let rooms = LitFade.rooms(for: fades)
        #expect(abs(rooms.reduce(0) { $0 + $1.share } - 1) < 1e-9)
        for fade in fades { #expect(abs(seen(fade, in: rooms) - fade.opacity) < 1e-9) }
    }

    @Test func solidAndGoneAreAlwaysAndNever() {
        for at in [0.0001, 0.5, 0.9999] {
            #expect(LitFade(opacity: 1).shows(at: at) && LitFade(opacity: 1, leaves: true).shows(at: at))
            #expect(!LitFade(opacity: 0).shows(at: at) && !LitFade(opacity: 0, leaves: true).shows(at: at))
        }
    }

    @Test func oneFadingOutAsAnotherFadesInIsACrossDissolve() {
        let coming = LitFade(opacity: 0.3), going = LitFade(opacity: 0.7, leaves: true)
        let rooms = LitFade.rooms(for: [coming, going])
        #expect(rooms.count == 2)
        for room in rooms { #expect(coming.shows(at: room.at) != going.shows(at: room.at)) }
    }

    @Test func tooManyFadesAreMergedIntoTheMostRooms() {
        let fades = (1...12).map { LitFade(opacity: Double($0) / 13) }
        let rooms = LitFade.rooms(for: fades, most: 4)
        #expect(rooms.count == 4)
        #expect(abs(rooms.reduce(0) { $0 + $1.share } - 1) < 1e-9)
        for fade in fades { #expect(abs(seen(fade, in: rooms) - fade.opacity) < 0.26) }
    }

    @Test func aLayerKnowsWhichWayItsKeysFadeIt() {
        var layer = Layer(name: "Pane", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#FFFFFF", start: .zero, end: CGPoint(x: 10, y: 10))),
            frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        func keyed(_ from: Double, _ to: Double) -> Layer {
            layer.motions = [LayerMotion(property: .opacity, from: .number(from), to: .number(to),
                                         timing: MotionTiming(startMS: 0, durationMS: 1000), curve: .linear,
                                         repeats: .once)]
            return layer.moved(toMotionTimeMS: 400, cycleMS: 2000)
        }
        #expect(keyed(100, 0).fadesAway == true)
        #expect(keyed(0, 100).fadesAway == nil)
        #expect(layer.fadesAway == nil)
    }

    /// The mark is the renderer's alone: a saved layer never mentions it, so
    /// one saved before it existed opens.
    @Test func theMarkIsNeverInAFile() throws {
        let layer = Layer(name: "Pane", content: .group(GroupContent(children: [])), frame: .zero)
        let data = try JSONEncoder().encode(layer)
        #expect(!String(decoding: data, as: UTF8.self).contains("fadesAway"))
        #expect(try JSONDecoder().decode(Layer.self, from: data) == layer)
    }

    @Test func aMembersFadeIsItsGroupsAndItsOwnAndItsPictureIsWhole() {
        var child = Layer(name: "Pane", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#FFFFFF", start: .zero, end: CGPoint(x: 10, y: 10))),
            frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        child.turn3D = LayerTurn3D(depth: 40)
        child.style.opacity = 0.5
        var group = Layer(name: "Group", content: .group(GroupContent(children: [child])), frame: .zero)
        group.style.opacity = 0.5
        group.fadesAway = true
        let member = PhotonzDocument.litMembers(of: group)[0]
        #expect(member.fade == LitFade(opacity: 0.25, leaves: true))
        #expect(member.drawn.style.opacity == 1)
        #expect(member.drawn.group?.children.first?.style.opacity == 1)
        #expect(PhotonzDocument.litMembers(of: child)[0].fade == LitFade(opacity: 0.5))
    }
}
