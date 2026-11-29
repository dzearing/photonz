import Foundation

/// What the document's sound does when the Mac's output changes under it.
///
/// An audio engine stops itself whenever its output device changes shape:
/// headphones or AirPods connect or go, a display with speakers is plugged in,
/// another app sets the speakers' rate, the Mac wakes from sleep. It stays
/// stopped until it is started again. Until 2026-11-28 nothing started it, so
/// the picture played on in silence until the person happened to pause and
/// play (task `sound-keeps-playing-after-the-mac-s-audio-output`).
///
/// The engine answers a change the same way a press of play is answered, from
/// the picture's own clock: the sound opens on the moment the picture will be
/// showing when it is heard (`SoundStartMoment`), so it comes back in step and
/// the playhead never moves.
public enum SoundOutputChange {

    public enum Response: Equatable, Sendable {
        /// Wire the engine to the new output and start the playthrough again
        /// from where the picture is now.
        case restartFromThePicture
        /// Nothing is playing: wire the engine to the new output, so the next
        /// press of play is heard on it.
        case rewireForTheNextPress
    }

    /// What to do about a change the engine announced.
    ///
    /// Playing, it always starts again, even when the engine says it is still
    /// running: an engine that rode a change out can still be wired at the old
    /// output's rate.
    public static func response(playing: Bool, engineRunning _: Bool) -> Response {
        playing ? .restartFromThePicture : .rewireForTheNextPress
    }

    /// Whether a playthrough has lost its engine without being told: the
    /// engine is stopped while the sound should be playing. Asked on every
    /// top up, which catches a change that arrived with no announcement.
    public static func stoppedUnderneath(playing: Bool, engineRunning: Bool) -> Bool {
        playing && !engineRunning
    }

    /// Seconds to wait before each try at starting again, when the start
    /// fails because the output is still settling: soon at first, so the
    /// sound is back inside half a second when the device is quick, then
    /// less often, and then no more, a little over three seconds in all.
    public static let retryDelays: [Double] = [0.02, 0.05, 0.1, 0.2, 0.4, 0.8, 1.6]

    /// The wait before try number `attempt` (from nought), or nil once every
    /// try is spent.
    public static func delay(beforeRetry attempt: Int) -> Double? {
        retryDelays.indices.contains(attempt) ? retryDelays[attempt] : nil
    }
}
