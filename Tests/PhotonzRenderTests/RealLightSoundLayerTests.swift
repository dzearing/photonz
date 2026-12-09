import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// An edit's music is a layer at the bottom of the stack that draws nothing.
/// The real light finds its set (the wall) as the run of layers at the bottom
/// that fill the frame, so a sound layer under the set must not hide it: with
/// music under it, the same edit lights the same way. Found shooting the
/// "Measured in light" reel (task sizzle-reels-that-compete-with-commercial-vfx-or):
/// adding music turned the set into a card standing in front of the wall and
/// hid every mark laid near it.
@Suite("Real light with music under the edit", .serialized)
struct RealLightSoundLayerTests {
    static let card = CGRect(x: 380, y: 170, width: 200, height: 200)

    /// The pale wall and a dark card laid close to it (negative depth), plus
    /// music at the bottom of the stack when `music` is true.
    static func document(music: Bool) -> PhotonzDocument {
        var card = RealLightDocumentTests.rect(Self.card, fill: "#1C1C1C", name: "Card")
        card.turn3D = LayerTurn3D(depth: -40)
        var document = RealLightDocumentTests.document(kind: .spot, angle: 150, altitude: 40,
                                                       piece: card, haze: 0.2)
        if music {
            let sound = SoundRef(durationMS: 4_000)
            var layer = Layer(name: "Music", content: .sound(sound), frame: .zero)
            layer.time = LayerTime(inMS: 0, outMS: 4_000, sourceInMS: 0, sourceLengthMS: sound.durationMS)
            document.layers.insert(layer, at: 0)
        }
        return document
    }

    @Test("Music under the set keeps the card laid near the wall in the shot")
    func musicUnderTheSetKeepsTheCard() throws {
        let canvas = RealLightDocumentTests.canvas
        func card(in shot: LightTransportMeasureTests.Shot) -> (card: Double, wall: Double) {
            let sx = CGFloat(shot.width) / canvas.width, sy = CGFloat(shot.height) / canvas.height
            let middle = CGPoint(x: Self.card.midX * sx, y: Self.card.midY * sy)
            // The wall just left of the card, inside the same pool of light.
            let beside = CGPoint(x: (Self.card.minX - 60) * sx, y: Self.card.midY * sy)
            return (shot.mean(middle, radius: 6), shot.mean(beside, radius: 6))
        }
        let without = card(in: try RealLightDocumentTests.shot(Self.document(music: false)))
        let with = card(in: try RealLightDocumentTests.shot(Self.document(music: true)))
        // The dark card shows against the lit wall in both. Before the fix the
        // set stood in front of it with music under the edit, so the middle
        // read as wall.
        #expect(without.card < without.wall * 0.5, "without music: card \(without.card), wall \(without.wall)")
        #expect(with.card < with.wall * 0.5, "with music: card \(with.card), wall \(with.wall)")
    }
}
