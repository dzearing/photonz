import Foundation
import PhotonzCore

/// Videos handed to the app from outside it (a double click in Finder, a file
/// dropped on the Dock icon, `open`) that should start PLAYING when they land,
/// the way QuickTime opens one. The user, 2026-11-28: "i want it to jump
/// IMMEDIATELY into the video ... and i want it to autoplay."
///
/// Noted by `AppCoordinator.openFromOutside` before the window is asked for,
/// and taken (once) by the editor when the video's document lands in it
/// (`EditorState.playIfOpenedToWatch`). Everything else that opens a video
/// (File > Open, Open Recent, history, a walk) never notes it, so those still
/// open paused where they were left.
@MainActor
enum OpenedToWatch {
    private static var waiting: Set<String> = []

    static func note(_ url: URL) {
        waiting.insert(key(url))
    }

    /// True once for a noted URL, then forgotten.
    static func take(_ url: URL) -> Bool {
        waiting.remove(key(url)) != nil
    }

    /// Dropped without playing: the file never became a window.
    static func forget(_ url: URL) {
        waiting.remove(key(url))
    }

    private static func key(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
