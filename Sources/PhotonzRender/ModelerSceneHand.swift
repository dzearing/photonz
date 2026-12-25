import Foundation
import os
import SceneKit

/// Puts a camera's moves into the scene on a thread of its own.
///
/// SceneKit holds its scene locked for the whole of a frame, the wait for the
/// display to hand back a picture included, and a change waits for that lock.
/// Made on the main thread, every move of an orbit held the main thread for
/// up to a refresh, and one in fifty held it past the next (measured
/// 2026-12-24). Handed over here, the main thread goes on at once.
///
/// A change says where everything it touches stands, never how far to move
/// it: when several wait, only the newest is made. A change that also alters
/// the model is made by the main thread itself, after `settle`, so the frame
/// that shows one shows the other.
public final class ModelerSceneHand: Sendable {
    public typealias Change = @Sendable () -> Void

    private let waiting = OSAllocatedUnfairLock<Change?>(initialState: nil)
    private let thread = DispatchQueue(label: "photonz.modeler.scene", qos: .userInteractive)

    public init() {}

    /// Makes `change` in one step, soon, in place of one still waiting.
    public func change(_ change: @escaping Change) {
        let isAlone = waiting.withLock { waiting in
            defer { waiting = change }
            return waiting == nil
        }
        guard isAlone else { return }
        thread.async { [self] in make() }
    }

    /// Returns once everything handed over has been made.
    public func settle() { thread.sync {} }

    private func make() {
        let change = waiting.withLock { waiting in
            defer { waiting = nil }
            return waiting
        }
        guard let change else { return }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        change()
        SCNTransaction.commit()
        // This thread has no run loop to do it.
        SCNTransaction.flush()
    }
}
