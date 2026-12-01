import Foundation
import PhotonzCore

// The product-shot pointer in the editor (`PointerRig.swift`).
//
// Add Pointer Click Here, on a video's right-click, puts a click at the
// playhead at the spot right-clicked: on the picked pointer, else the pointer
// already in the video, else a new one that flies in to it. Scrub, right-click
// the next button, again: a pointer that walks through the app's clicks. The
// Sequence menu's Add Pointer Click does the same at the middle of what is
// picked. The Pointer rows in the panel set its look, its size and its ring.
extension EditorState {

    /// Whether this document can take a pointer: a video, with the feature on.
    var canAddPointerClick: Bool {
        Experiments.shared.productPointerEnabled && documentHasTime
    }

    /// The pointer a click lands on: the picked one, else the last in the
    /// video, else none (a new one is made).
    var pointerForNextClick: Layer? {
        guard let document else { return nil }
        if let picked = keyLayer, picked.isPointer { return picked }
        return document.pointerLayers.last
    }

    /// The pointer picked on its own, for the Pointer rows.
    var pickedPointer: Layer? {
        guard Experiments.shared.productPointerEnabled, let layer = keyLayer, layer.isPointer else { return nil }
        return layer
    }

    /// A click at the playhead at `point` (canvas points), or at the middle of
    /// what is picked, or of the frame. One undo step, and the pointer picked.
    func addPointerClick(at point: CGPoint? = nil) {
        guard canAddPointerClick, let document else { return }
        pauseDocument()
        let spot = point ?? pointerSpotFromPick(in: document)
        let earliest = PointerRig.settleMS + 120
        let click = PointerRigClick(atMS: max(documentTimeMS, earliest), point: spot)
        var made: UUID?
        var refusal: String?
        let target = pointerForNextClick?.id
        asOneUndoStep {
            perform { doc in
                if let target {
                    switch doc.addPointerClick(click, to: target) {
                    case .success: made = target
                    case .failure(let error): refusal = error.message
                    }
                } else {
                    switch doc.addPointer(clicks: [click]) {
                    case .success(let id): made = id
                    case .failure(let error): refusal = error.message
                    }
                }
            }
        }
        if let refusal { NSLog("Photonz: Add Pointer Click refused: %@", refusal) }
        guard let made else { return }
        selectLayer(made)
        switchToEditForAnEdit()
        rerender()
    }

    /// The middle of the picked layer that is not a pointer, else the frame's.
    private func pointerSpotFromPick(in document: PhotonzDocument) -> CGPoint {
        if let picked = keyLayer, !picked.isPointer, !picked.frame.isEmpty {
            return CGPoint(x: picked.frame.midX, y: picked.frame.midY)
        }
        return CGPoint(x: document.canvasSize.width / 2, y: document.canvasSize.height / 2)
    }

    /// Changes the picked pointer's look, size or ring, as one undo step.
    func changePointer(_ id: UUID, _ change: @escaping (inout PointerRig) -> Void) {
        asOneUndoStep {
            perform { doc in _ = doc.setPointer(id, change) }
        }
        rerender()
    }

    /// Whether a recording's own clicks can make a pointer.
    func canAddPointerFromClicks(_ clipID: UUID) -> Bool {
        guard canAddPointerClick, let document, document.layer(id: clipID)?.movie != nil else { return false }
        return !document.pointerClicks(fromClip: clipID, recorded: recordedPointerTrack(ofClip: clipID)?.clicks).isEmpty
    }

    /// A pointer that makes the recording's own clicks, over it: Screen
    /// Studio's big cursor, as a product-shot pointer. One undo step, picked.
    func addPointerFromClicks(_ clipID: UUID) {
        guard canAddPointerFromClicks(clipID) else { return }
        pauseDocument()
        let recorded = recordedPointerTrack(ofClip: clipID)?.clicks
        var made: UUID?
        asOneUndoStep {
            perform { doc in made = try? doc.addPointer(followingClip: clipID, recorded: recorded).get() }
        }
        guard let made else { return }
        selectLayer(made)
        switchToEditForAnEdit()
        rerender()
    }

    /// The recording a command call means: the one it names, else the picked
    /// one, else the recording under the playhead.
    func pointerClickClip(_ call: AppCommandCall) -> UUID? {
        guard let document else { return nil }
        if let named = call.layers.compactMap(UUID.init(uuidString:)).first(where: { document.layer(id: $0)?.movie != nil }) {
            return named
        }
        if let picked = keyLayer, picked.movie != nil { return picked.id }
        return document.layers.last { $0.movie != nil && ($0.time?.contains(ms: documentTimeMS) ?? false) }?.id
    }

    /// The right-click row, aimed at the spot clicked.
    func pointerClickMenuRows(at point: CGPoint?) -> [MenuRow] {
        guard canAddPointerClick, let point else { return [] }
        return [.command("Add Pointer Click Here") { self.addPointerClick(at: point) }]
    }
}

/// The three sizes the Pointer rows offer, as shares of the frame's height.
enum PointerSize: String, CaseIterable, Hashable {
    case small, medium, large

    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }

    var share: Double {
        switch self {
        case .small: 0.07
        case .medium: PointerRig.heightShare
        case .large: 0.14
        }
    }

    /// The size nearest a pointer `height` tall in a frame `frameHeight` tall.
    static func nearest(height: Double, frameHeight: Double) -> PointerSize {
        let share = frameHeight > 0 ? height / frameHeight : PointerRig.heightShare
        return allCases.min { abs($0.share - share) < abs($1.share - share) } ?? .medium
    }
}
