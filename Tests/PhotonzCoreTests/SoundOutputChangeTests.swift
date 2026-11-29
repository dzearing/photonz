import Foundation
@testable import PhotonzCore
import Testing

/// **The sound carries on when the Mac's output changes** (task
/// `sound-keeps-playing-after-the-mac-s-audio-output`).
///
/// The output changing under a running engine (headphones in or out, a
/// display's speakers, the speakers' rate set by another app, sleep and wake)
/// stops the engine, and until 2026-11-28 nothing started it again: the picture
/// played on in silence until the person paused and played.
@Suite("What the sound does when the Mac's output changes")
struct SoundOutputChangeTests {

    @Test("Playing, the sound starts again from where the picture is")
    func playingRestarts() {
        #expect(SoundOutputChange.response(playing: true, engineRunning: false) == .restartFromThePicture)
    }

    @Test("Playing with the engine still running (a change it rode out) it is still started again, on the new output")
    func playingRunningRestarts() {
        #expect(SoundOutputChange.response(playing: true, engineRunning: true) == .restartFromThePicture)
    }

    @Test("Paused, only the wiring is put right, so the next press is heard")
    func pausedRewires() {
        #expect(SoundOutputChange.response(playing: false, engineRunning: false) == .rewireForTheNextPress)
        #expect(SoundOutputChange.response(playing: false, engineRunning: true) == .rewireForTheNextPress)
    }

    @Test("An engine found stopped under a playthrough is a change nobody announced")
    func stoppedUnderAPlaythrough() {
        #expect(SoundOutputChange.stoppedUnderneath(playing: true, engineRunning: false))
        #expect(!SoundOutputChange.stoppedUnderneath(playing: true, engineRunning: true))
        #expect(!SoundOutputChange.stoppedUnderneath(playing: false, engineRunning: false))
    }

    @Test("A start that fails while the output settles is tried again soon, then less often")
    func retriesBackOff() {
        let delays = (0..<SoundOutputChange.retryDelays.count).compactMap(SoundOutputChange.delay(beforeRetry:))
        #expect(delays == SoundOutputChange.retryDelays)
        #expect(delays.first ?? 1 <= 0.05)
        #expect(zip(delays, delays.dropFirst()).allSatisfy { $0 <= $1 })
    }

    @Test("It gives up after a few seconds rather than trying for ever")
    func givesUp() {
        #expect(SoundOutputChange.retryDelays.reduce(0, +) <= 5)
        #expect(SoundOutputChange.delay(beforeRetry: SoundOutputChange.retryDelays.count) == nil)
        #expect(SoundOutputChange.delay(beforeRetry: -1) == nil)
    }

    @Test("The first retries land inside the half second the sound has to come back in")
    func quickEnough() {
        let firstThree = SoundOutputChange.retryDelays.prefix(3).reduce(0, +)
        #expect(firstThree < 0.5)
    }
}
