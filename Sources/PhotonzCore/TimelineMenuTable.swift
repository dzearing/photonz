import Foundation

/// **What a right click on each kind of thing on the timeline offers.** One
/// table, so the app's menus, its tests and the design note
/// (`docs/design/timeline-right-click.md`) say the same thing.
///
/// The user, 2026-10-17: "I right click on a clip, and i get this enormous
/// right click menu which makes nearly no sense to me. It is as if we didn't
/// consider what these things meant in a particular context." A video clip
/// offered 21 rows in five groups, and a gap offered the whole track header.
///
/// So each kind gets its own short menu: about ten rows in at most four
/// groups, what you do at the playhead first, the clipboard and the deletes
/// last, and the long tail one level down under More (on empty space and in a
/// gap, under Track: the header's own menu). A row that cannot act on this
/// thing here is left OUT by the app, never greyed: the table says where a
/// row goes when it applies, not that it always shows.
public enum TimelineMenuThing: String, CaseIterable, Sendable {
    /// A recording or a video: it has a picture, and maybe a sound.
    case videoClip
    /// A video's sound, drawn on the track under it and still linked to it.
    case linkedSound
    /// A sound of its own: music, a voice-over, a detached sound.
    case soundClip
    /// A title page or a name card built from a design.
    case title
    /// A picture, a shape, clip art: something placed in time that is not a title.
    case picture
    /// One line on the Captions track.
    case caption
    /// A zoom's bar on the lane under a recording.
    case zoom
    /// A cut: a join inside one clip, or the edit point between two.
    case join
    /// Empty time between two clips on one track.
    case gap
    /// Track space with nothing in it.
    case emptySpace
}

/// One row a timeline right-click menu can carry. The app draws each one
/// (`EditorState+TimelineMenus`); some open a submenu, and a few stand for a
/// list the app already has (`captionsTrack`, `trackRows`).
public enum TimelineMenuRow: String, CaseIterable, Sendable {
    // At the playhead
    case split, freezeFrame, speed, startAtPlayhead, endAtPlayhead
    // What a clip does
    case transition, detachAudio, audio, duckUnderSpeech, normalize, cleanNoise, resetGain, animateIn, animateOut
    // The clipboard and the deletes
    case cut, copy, delete, rippleDelete
    // One level down
    case more, track
    case showPicture, rippleTrimStart, rippleTrimEnd, fadeInAndOut, fadeIn, fadeOut, punchIn, addZoom, suggestZooms, addClick
    case animate, addKey, pasteKeys, breakApart, replayTitle, saveAsPreset, addCaptions
    /// Keeps a layer at full strength through a transition on a cut it ends
    /// or starts on (`TransitionCarry.swift`). Offered only on such a layer.
    case stayThroughTransitions
    case selectForward, duplicate, rename, revealInFinder
    /// Repeat Piece: the piece played again straight after itself
    /// (`ClipPieces.repeatPiece`), what stretches music by a bar.
    case repeatPiece
    /// Cut on the Music: the clip cut on every beat or bar of the music
    /// Photonz heard (`MusicSnap.swift`). Offered only once music is heard.
    case cutOnMusic
    // A caption
    case editWords, joinWithNextLine, startHere, captionsTrack
    // A zoom
    case followCursor, zoomAmount, deleteZoom
    // A cut
    case applyDefaultTransition, transitionLength, transitionCurve, removeTransition
    case copyTransition, pasteTransition, rollEdit, joinThroughEdit, expandCut
    // Space on a track
    case closeGap, addTitlePage, addNameCard, addText, addRectangle, addColorGrade, putLayerHere, pasteHere
    case zoomToFit, compactTracks, trackRows
}

public enum TimelineMenuTable {

    /// The most rows a kind's top level may offer, More counted.
    public static let mostTopLevelRows = 11
    /// The most groups, separators between them, a kind's top level may have.
    public static let mostGroups = 4

    /// The top level of `thing`'s menu, group by group.
    public static func groups(for thing: TimelineMenuThing) -> [[TimelineMenuRow]] {
        switch thing {
        case .videoClip:
            [[.split, .freezeFrame, .speed],
             [.transition, .detachAudio, .audio],
             [.cut, .copy, .delete, .rippleDelete],
             [.more]]
        case .linkedSound:
            [[.split, .speed],
             [.detachAudio, .normalize, .cleanNoise, .resetGain],
             [.cut, .copy, .delete, .rippleDelete],
             [.more]]
        // Music, a voice-over, a detached sound: Duck Under Speech leads what
        // it does, the one-step dip under the captions' speech, and Reset
        // Gain, which only acts once gain was changed, goes one level down to
        // keep the menu at eleven rows.
        case .soundClip:
            [[.split, .speed],
             [.detachAudio, .duckUnderSpeech, .normalize, .cleanNoise],
             [.cut, .copy, .delete, .rippleDelete],
             [.more]]
        // Fade In and Out leads what it does: the user, 2026-10-19, had to
        // pick each arrow, add a fade in, then add a fade out. Add Transition,
        // which only acts where two of them meet, went one level down to make
        // the room. They meet no clip, so their fades are how they come and go.
        case .title, .picture:
            [[.split, .startAtPlayhead, .endAtPlayhead],
             [.fadeInAndOut, .animateIn, .animateOut],
             [.cut, .copy, .delete, .rippleDelete],
             [.more]]
        case .caption:
            [[.editWords, .joinWithNextLine, .startHere],
             [.delete],
             [.more]]
        case .zoom:
            [[.followCursor, .zoomAmount],
             [.deleteZoom]]
        case .join:
            [[.applyDefaultTransition, .transition, .transitionLength, .transitionCurve, .removeTransition,
              .expandCut],
             [.copyTransition, .pasteTransition],
             [.rollEdit, .joinThroughEdit]]
        case .gap:
            [[.closeGap],
             [.pasteHere],
             [.zoomToFit, .compactTracks],
             [.track]]
        case .emptySpace:
            [[.addTitlePage, .addNameCard, .addText, .addRectangle, .addColorGrade, .putLayerHere],
             [.captionsTrack, .pasteHere],
             [.zoomToFit, .compactTracks],
             [.track]]
        }
    }

    /// What is one level down, under `moreRow(for:)`, group by group.
    public static func moreGroups(for thing: TimelineMenuThing) -> [[TimelineMenuRow]] {
        switch thing {
        // No fade rows on a recording: the user, 2026-10-29, "like transition
        // fade out, fade in, black out. these are super redundant and one
        // sided." Where it meets another clip, Transition… opens the tiles at
        // that cut, the dips among them; an end that meets nothing fades by
        // its handle on the bar.
        case .videoClip:
            [[.showPicture, .stayThroughTransitions, .rippleTrimStart, .rippleTrimEnd, .cutOnMusic],
             [.punchIn, .addZoom, .suggestZooms, .addClick],
             [.animate, .addKey, .pasteKeys],
             [.breakApart, .selectForward, .duplicate, .rename, .revealInFinder]]
        case .linkedSound:
            [[.rippleTrimStart, .rippleTrimEnd, .cutOnMusic],
             [.addCaptions],
             [.breakApart, .selectForward, .duplicate, .rename, .revealInFinder]]
        case .soundClip:
            [[.repeatPiece, .rippleTrimStart, .rippleTrimEnd, .cutOnMusic],
             [.resetGain, .addCaptions],
             [.breakApart, .selectForward, .duplicate, .rename, .revealInFinder]]
        case .title, .picture:
            [[.fadeIn, .fadeOut, .transition, .stayThroughTransitions, .animate, .addKey, .pasteKeys],
             [.replayTitle, .saveAsPreset],
             [.selectForward, .duplicate, .rename]]
        case .caption:
            [[.captionsTrack]]
        case .zoom, .join:
            []
        case .gap, .emptySpace:
            [[.trackRows]]
        }
    }

    /// The row the long tail hangs from: More on a thing, Track on the track
    /// itself, whose header menu it is.
    public static func moreRow(for thing: TimelineMenuThing) -> TimelineMenuRow {
        switch thing {
        case .gap, .emptySpace: .track
        default: .more
        }
    }

    /// A row's words where the table decides them: the rows that act at the
    /// playhead say where it is, the way "Add Key at 0:02.00" does
    /// (`TimelinePointing.atPlayhead`). Nil where the app words the row from
    /// what it is acting on.
    public static func title(_ row: TimelineMenuRow, playheadMS ms: Int) -> String? {
        switch row {
        case .split: TimelinePointing.atPlayhead("Split", ms: ms)
        // It asks how long before it freezes, so it ends in an ellipsis.
        case .freezeFrame: TimelinePointing.atPlayhead("Freeze Frame", ms: ms) + "\u{2026}"
        case .startAtPlayhead: TimelinePointing.atPlayhead("Start", ms: ms)
        case .endAtPlayhead: TimelinePointing.atPlayhead("End", ms: ms)
        case .rollEdit: TimelinePointing.atPlayhead("Roll Edit", ms: ms).replacingOccurrences(of: " at ", with: " to ")
        // The mock's own words (`video-transition-wt.html`, "Expand the cut
        // ⌥E"), capitalised as a menu row is (UX-PATTERNS §7). A toggle: its
        // tick says the cut is open.
        case .expandCut: "Expand the Cut"
        // It opens the tiles at the cut, so it ends in an ellipsis.
        case .transition: "Transition\u{2026}"
        case .cut: "Cut"
        case .copy: "Copy"
        case .repeatPiece: "Repeat Piece"
        case .more: "More"
        case .track: "Track"
        default: nil
        }
    }
}
