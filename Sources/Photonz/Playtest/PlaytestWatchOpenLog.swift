#if PHOTONZ_PLAYTEST
import Foundation

/// Probe only. A line per video that opened to watch (Finder, the Dock), so a
/// window log taken from outside the app can be set beside the moment it
/// started playing and whether sound was coming out
/// (`opening-a-video-from-finder-goes-straight-into-t`). Wall clock in
/// milliseconds, the same clock the outside watcher prints.
@MainActor
enum PlaytestWatchOpenLog {
    static let path = NSTemporaryDirectory() + "photonz-probe-watch-opens.log"

    static func playStarted(_ editor: EditorState, url: URL) {
        let asked = Date().timeIntervalSince1970 * 1000
        let fromMS = editor.documentTimeMS
        // A beat later the clock has moved and the sound engine has started:
        // read at three moments, so a slow start shows as one.
        for after in [0.3, 0.6, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak editor] in
                guard let editor else { return }
                let ready = editor.shownDocument.map {
                    $0.startReady(atTimeMS: editor.documentTimeMS, inHand: editor.movieFrames.inHand,
                                  speed: editor.documentPlaybackRate)
                }
                let readySaid = ready.map { "\($0.ready)/\($0.clips) landed \($0.landed)" } ?? "none"
                let line = String(format: "{\"file\":\"%@\",\"playAskedAt\":%.0f,\"after\":%.1f,\"fromMS\":%d,"
                    + "\"ready\":\"%@\",\"waiting\":%@,"
                    + "\"playing\":%@,\"sound\":%@,\"atMS\":%d,\"mode\":\"%@\"}\n",
                    url.lastPathComponent, asked, after, fromMS, readySaid,
                    editor.documentClockWaiting ? "true" : "false",
                    editor.isDocumentPlaying ? "true" : "false",
                    editor.audioPlayer.isPlaying ? "true" : "false",
                    editor.documentTimeMS, String(describing: editor.viewEditMode))
                append(line)
            }
        }
    }

    static func mark(_ what: String) {
        append(String(format: "{\"mark\":\"%@\",\"epoch\":%.0f}\n", what, Date().timeIntervalSince1970 * 1000))
    }

    private static func append(_ line: String) {
        let data = Data(line.utf8)
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: data)
        }
    }
}
#endif
