import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Putting copies back in step walks groups inside groups, and it runs after
/// every edit, wherever that edit was made. A pool thread has 512 KB of stack, and
/// optimised, five groups deep once overran it.
struct ComponentSyncStackTests {

    @Test("A copy twelve groups deep is followed on a pool thread's stack")
    func deepGroupsFitAPoolThread() throws {
        var document = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        let id = document.insertStarterComponent(.button, at: CGPoint(x: 400, y: 300))
        _ = try #require(id)
        var nested = document.layers
        for depth in 0..<12 {
            var group = Layer(name: "Group \(depth)", content: .group(GroupContent()),
                              frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            group.children = nested
            nested = [group]
        }
        document.layers = nested
        let input = document
        final class Box: @unchecked Sendable { var done = false }
        let box = Box(), finished = DispatchSemaphore(value: 0)
        let thread = Thread {
            var copy = input
            copy.syncComponentInstances()
            box.done = copy.holdsComponentInstance
            finished.signal()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        finished.wait()
        #expect(box.done)
    }
}
