import AppKit
import PhotonzCore

// Closing a window stops everything it was playing, at once, the way
// QuickTime does. Until 2026-11-29 the close gave back the window's pictures
// and caches (`letGoOnClose`) and left its clock and its sound engine running:
// SwiftUI and AppKit keep a closed editor alive a while, so the clock went on
// ticking and the sound went on coming out of a window nobody could see,
// with nothing left on screen to stop it.
extension EditorState {

    /// Stop every player this window started: the play clock (and with it
    /// the document's sound), the scrub's engine, warm or not, a music take
    /// its Library shelf is playing, and the look at the pointer the player
    /// takes five times a second. The playhead stays where it was, so the
    /// recording's place is remembered for the next open.
    func stopEverythingPlayingForClose() {
        playWhenLanded = false
        pauseDocument()
        // `pauseDocument` warms the scrub's engine for the next hunt; there
        // is no next hunt in a closed window.
        scrubAudioStorage?.retire()
        audioPlayerStorage?.stop()
        MusicTakePreview.shared.stop(startedBy: self)
        playerControlsWatch?.invalidate()
        playerControlsWatch = nil
    }

    /// What this window still has going that makes sound or spends time on
    /// playing, in words, empty when nothing is. For a walk that closes a
    /// playing window.
    func playbackStillGoing() async -> [String] {
        var going: [String] = []
        if isDocumentPlaying { going.append("the document still counts itself playing") }
        if documentPlaybackTask != nil { going.append("the play clock is still running") }
        if let player = audioPlayerStorage {
            if player.isPlaying { going.append("the sound engine is still playing") }
            if player.startState.engineRunning { going.append("the sound engine's output is still running") }
        }
        if let scrub = scrubAudioStorage, await scrub.isEngineRunning() {
            going.append("the scrub's sound engine is still running")
        }
        if MusicTakePreview.shared.isPlaying(startedBy: self) {
            going.append("a music take from the Library is still playing")
        }
        if playerControlsWatch != nil { going.append("the player's pointer watch is still ticking") }
        return going
    }
}
