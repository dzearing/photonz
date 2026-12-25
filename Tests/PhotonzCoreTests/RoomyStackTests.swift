import CoreGraphics
import Darwin
import Foundation
import Testing
@testable import PhotonzCore

/// Room for the walks down a document's layers (`RoomyStack`).
@Suite("Room for walks down deep groups")
struct RoomyStackTests {

    private static func box() -> Layer {
        Layer(name: "Box", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#FFFFFF",
            start: .zero, end: CGPoint(x: 10, y: 10), fillColorHex: "#FFFFFF")),
            frame: CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    static func nested(_ depth: Int) -> PhotonzDocument {
        var node = box()
        for level in 0..<depth {
            node = Layer(name: "G\(level)", content: .group(GroupContent(children: [box(), node])), frame: .zero)
        }
        return PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [box(), node, box()])
    }

    @Test("The nesting is the deepest layer's", arguments: [0, 1, 3, 40])
    func nesting(depth: Int) {
        #expect(Self.nested(depth).groupNesting == depth)
    }

    /// Runs `body` on a thread with `size` of stack.
    private static func onThread(_ size: Int, _ body: @escaping @Sendable () -> Void) {
        let done = DispatchSemaphore(value: 0)
        let thread = Thread { body(); done.signal() }
        thread.stackSize = size
        thread.start()
        done.wait()
    }

    @Test("Shallow work stays on its own thread; deep work gets a thread with room")
    func movesOnlyWhenItMust() {
        Self.onThread(512 << 10) {
            let me = pthread_self()
            #expect(RoomyStack.run(nesting: 2) { pthread_equal(me, pthread_self()) != 0 })
            #expect(RoomyStack.run(nesting: 40) { pthread_equal(me, pthread_self()) == 0 })
            #expect(RoomyStack.run(nesting: 40) { RoomyStack.bytesLeft } > 5 << 20)
            // Work already given room is not moved again.
            #expect(RoomyStack.run(nesting: 40) {
                let there = pthread_self()
                return RoomyStack.run(nesting: 38) { pthread_equal(there, pthread_self()) != 0 }
            })
        }
        // Enough room for what the main thread would hold.
        Self.onThread(8 << 20) {
            let me = pthread_self()
            #expect(RoomyStack.run(nesting: 40) { pthread_equal(me, pthread_self()) != 0 })
        }
    }

    @Test("An answer, an error and the quality of service all come across")
    func comesBack() throws {
        struct Odd: Error {}
        Self.onThread(512 << 10) {
            #expect(RoomyStack.run(nesting: 100) { "answer" } == "answer")
            #expect(throws: Odd.self) { try RoomyStack.run(nesting: 100) { throw Odd() } }
            let mine = qos_class_self()
            #expect(RoomyStack.run(nesting: 100) { qos_class_self() } == mine)
        }
    }
}
