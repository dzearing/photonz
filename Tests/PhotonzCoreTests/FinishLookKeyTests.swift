import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// **A look's bloom and fringe, keyed** (task
/// `a-finish-pass-for-the-whole-edit-one-look-with-g`, second slice): a
/// launch film's finish flares at a transition or on a beat, a burst of
/// colour fringing and glow for a few frames. The look's Bloom keys like its
/// grade: a diamond on each of Amount, Halation and Fringe, and set_keys by
/// the same names.
@Suite("Looks: bloom and fringe keyed to a moment")
struct FinishLookKeyTests {

    static func lookedVideo() throws -> (PhotonzDocument, UUID) {
        var document = FinishLookTests.video()
        let added = document.addLook(.cinematicDark)
        return (document, try #require(added))
    }

    @Test("A bloom's three values are keyable properties, named as their rows are")
    func theProperties() {
        #expect(MotionProperty.bloomProperties == [.bloomAmount, .bloomHalation, .bloomFringe])
        #expect(MotionProperty.bloomProperties.map(\.title) == ["Bloom", "Halation", "Fringe"])
        for property in MotionProperty.bloomProperties {
            #expect(property.isBloom)
            #expect(property.keyValueUnit == "%")
            #expect(PropertyPicker.group(.motion(property)) == "Effects")
            #expect(MotionProperty.nestingOrder.contains(property))
        }
    }

    @Test("Only a layer wearing a bloom offers its values; a plain clip is not offered a bloom it has not got")
    func offeredOnlyWithABloom() throws {
        let (document, id) = try Self.lookedVideo()
        let look = try #require(document.layer(id: id))
        let clip = try #require(document.layers.first)
        for property in MotionProperty.bloomProperties {
            #expect(look.keyableProperties.contains(.motion(property)), "\(property)")
            #expect(!clip.keyableProperties.contains(.motion(property)), "\(property)")
        }
        let bloom = try #require(look.style.effects.compactMap(\.bloom).first)
        #expect(look.keyStill(.bloomAmount) == .number(bloom.amount))
        #expect(look.keyStill(.bloomFringe) == .number(bloom.fringe))
    }

    @Test("A fringe keyed up at a transition flares there and settles back after")
    func fringeFlaresAtATransition() throws {
        var (document, id) = try Self.lookedVideo()
        let set = document.agentSetKeys(AgentSetKeys(layer: id.uuidString, property: .bloomFringe, keys: [
            AgentKey(atMS: 1800, value: .number(0)),
            AgentKey(atMS: 2000, value: .number(80)),
            AgentKey(atMS: 2300, value: .number(0)),
        ]))
        _ = try set.get()
        func fringe(at ms: Int) throws -> Double {
            let moved = try #require(document.moved(toMotionTimeMS: ms).layer(id: id))
            return try #require(moved.style.effects.compactMap(\.bloom).first).fringe
        }
        #expect(try fringe(at: 1000) == 0)
        #expect(try fringe(at: 2000) == 80)
        #expect(try fringe(at: 1900) > 0)
        #expect(try fringe(at: 3000) == 0)
        // The bloom's other values are left as the look set them.
        let moved = try #require(document.moved(toMotionTimeMS: 2000).layer(id: id))
        let bloom = try #require(moved.style.effects.compactMap(\.bloom).first)
        #expect(bloom.amount == FinishLook.cinematicDark.effects.compactMap(\.bloom).first?.amount)
    }

    @Test("A keyed value is held in its range, and turns a bloom that was off back on only while it shows")
    func heldAndOn() throws {
        let (document, id) = try Self.lookedVideo()
        let look = try #require(document.layer(id: id))
        let past = MotionProperty.bloomAmount.applied(.number(400), to: look, authored: look)
        #expect(past.style.effects.compactMap(\.bloom).first?.amount == 100)
        // A layer with no bloom gains one when a key lifts it off nought...
        let clip = try #require(document.layers.first)
        let lifted = MotionProperty.bloomFringe.applied(.number(30), to: clip, authored: clip)
        #expect(lifted.style.effects.compactMap(\.bloom).first == BloomEffect(amount: 0, fringe: 30))
        // ...and nothing at nought.
        let still = MotionProperty.bloomFringe.applied(.number(0), to: clip, authored: clip)
        #expect(still.style.effects.allSatisfy { $0.kind != .bloom })
    }

    @Test("set_keys names a bloom's values the way the motion list does")
    func agentNames() throws {
        var (document, id) = try Self.lookedVideo()
        let request = AgentTools.keyRequest("set_keys", [
            "layer": .string(id.uuidString), "property": .string("bloomFringe"),
            "keys": .array([.object(["seconds": .number(2), "value": .number(60)])]),
        ], document: nil)
        guard case .setKeys(_, let call)? = try? request.get() else {
            Issue.record("set_keys bloomFringe was refused: \(request)")
            return
        }
        _ = try document.agentSetKeys(call).get()
        let moved = try #require(document.moved(toMotionTimeMS: 2000).layer(id: id))
        #expect(moved.style.effects.compactMap(\.bloom).first?.fringe == 60)
    }
}
