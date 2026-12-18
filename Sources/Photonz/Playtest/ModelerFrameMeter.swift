// The frames a modelling viewport drew while a walk orbited, panned or
// zoomed it, and how long each of the hand's moves took on the main thread
// (`PlaytestModelerGesture.measureFrames`). SceneKit draws on its own
// thread, so each drawn frame is stamped there, under a lock.
//
// Probe builds only; the shipping app carries none of this.
#if PHOTONZ_PLAYTEST
import AppKit
import os
import QuartzCore
import SceneKit

final class ModelerFrameMeter: NSObject, SCNSceneRendererDelegate, Sendable {
    private let stamps = OSAllocatedUnfairLock<[(done: CFTimeInterval, frame: TimeInterval)]>(initialState: [])

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        let now = CACurrentMediaTime()
        stamps.withLock { $0.append((now, time)) }
    }

    /// Every frame drawn since this was made, in seconds on the media clock:
    /// when SceneKit finished it, and the refresh it was drawn for.
    var rendersAt: [CFTimeInterval] { stamps.withLock { $0.map(\.done) } }
    var framesFor: [TimeInterval] { stamps.withLock { $0.map(\.frame) } }
}
#endif
