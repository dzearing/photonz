import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzRender

/// Rebuild as Pieces, Pull Apart and Put Back Together (Next): a capture of an
/// app's screen becomes clean pieces in one step (boxes as shapes, words as
/// real text, the rest as cut-outs, all in one set with the repaired capture
/// at the bottom), and the set comes apart in depth and goes back together.
///
/// The taking apart is Separate into Layers' own sweep (`EditorState+Separate`)
/// landed through `PhotonzDocument.rebuildAsPieces`; the words are the batch
/// reading Read the Words already does. Pulling apart is
/// `PhotonzDocument.pullApart` (`PullApart.swift`).
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@MainActor
extension EditorState {

    /// Whether Rebuild as Pieces applies: any picture Separate into Layers
    /// takes, the locked Background included.
    func canRebuildAsPieces(id: UUID) -> Bool {
        canSeparateIntoLayers(id: id)
    }

    /// Takes the picture apart and reads every line of words in it, in one
    /// command. The sweep and the reading both run off the main thread.
    func rebuildAsPieces(id: UUID) {
        guard canRebuildAsPieces(id: id), !separationsInFlight.contains(id) else { return }
        rebuildsInFlight.insert(id)
        separateIntoLayers(id: id)
        // Separate refused before starting (nothing in flight): nothing to land.
        if !separationsInFlight.contains(id) { rebuildsInFlight.remove(id) }
    }

    /// Lands a rebuild: the pieces and the repaired capture in one set, then
    /// the words in every run read into real text.
    func landRebuild(id: UUID, patched: ImageRef, pieces: [PhotonzDocument.SeparatedPiece],
                     sourceName: String, structure: ScreenStructure? = nil) {
        let name = String(format: NSLocalizedString("%@ pieces", comment: "name of the group a rebuilt capture lands in"),
                          sourceName)
        var made: (group: UUID, pieces: [UUID])?
        perform { made = $0.rebuildAsPieces(id: id, patched: patched, pieces: pieces, named: name) }
        guard let made, let document else { return }
        readWordsOffRuns()
        multiSelectedLayerIDs = []
        selectedLayerID = made.group
        // The set arrives open one level, so the list shows what it is made
        // of; the cards inside stay shut until somebody opens one.
        expandedGroupIDs.insert(made.group)
        let runs = document.layer(id: made.group)?.selfAndDescendants
            .filter(\.holdsWordsToRead).map(\.id) ?? []
        if !runs.isEmpty { turnIntoTextForLayers(ids: Set(runs), knownWords: knownWords(for: runs, on: id, structure: structure)) }
    }

    /// What the captured window said each run says, when the capture kept its
    /// structure, and what the page reads where it did not (`structure`, the
    /// one the rebuild used): each run's place on the canvas carried into the
    /// capture's own pixels and asked of the structure (`ScreenStructure.words`).
    private func knownWords(for runs: [UUID], on captureID: UUID,
                            structure used: ScreenStructure?) -> [UUID: String] {
        guard let document, let capture = document.layer(id: captureID),
              let structure = used ?? capture.screenStructure, let ref = capture.imageRef,
              structure.fits(pixelSize: ref.pixelSize) else { return [:] }
        guard let bounds = document.canvasBounds(of: captureID), bounds.width > 0, bounds.height > 0
        else { return [:] }
        let sx = ref.pixelSize.width / bounds.width, sy = ref.pixelSize.height / bounds.height
        let rects = runs.map { id -> CGRect in
            guard let b = document.canvasBounds(of: id) else { return .null }
            let x: CGFloat = (b.minX - bounds.minX) * sx
            let y: CGFloat = (b.minY - bounds.minY) * sy
            return CGRect(x: x, y: y, width: b.width * sx, height: b.height * sy)
        }
        var out: [UUID: String] = [:]
        for (id, rect) in zip(runs, rects) {
            if let words = structure.words(forRun: rect, among: rects) { out[id] = words }
        }
        return out
    }

    // MARK: Pull Apart, Put Back Together

    /// The group Pull Apart and Put Back Together act on: the one picked, or
    /// the group holding the one picked.
    var pullApartTarget: UUID? {
        guard Experiments.shared.turnInDepthEnabled, let document, let id = selectedLayerID else { return nil }
        if document.canPullApart(groupID: id) { return id }
        return document.parentID(of: id).flatMap { document.canPullApart(groupID: $0) ? $0 : nil }
    }

    var canPullApart: Bool {
        guard let id = pullApartTarget, let document else { return false }
        return !document.isPulledApart(groupID: id, atDocumentTimeMS: documentTimeMS)
    }

    var canPutBackTogether: Bool {
        guard let id = pullApartTarget, let document else { return false }
        return document.isPulledApart(groupID: id, atDocumentTimeMS: documentTimeMS)
            || (document.hasTime && document.isPulledApart(groupID: id,
                                                           atDocumentTimeMS: documentTimeMS + PullApart.durationMS))
    }

    /// Layer > Pull Apart: the set turns toward the viewer and every piece
    /// comes forward of what it sits on. In a video, a one second move from
    /// the playhead.
    func pullApart(groupID given: UUID? = nil) {
        guard let id = given ?? pullApartTarget else { return }
        let time = documentTimeMS
        perform { $0.pullApart(groupID: id, atDocumentTimeMS: time) }
    }

    // MARK: Pull Out

    /// The piece Pull Out brings forward: the card, panel or button holding
    /// what is picked.
    var pullOutTarget: UUID? {
        guard Experiments.shared.turnInDepthEnabled, let document, let id = selectedLayerID else { return nil }
        return document.pullOutPiece(for: id)
    }

    var canPullOut: Bool { pullOutTarget != nil }

    /// Layer > Pull Out: one piece of a set comes forward whole, what lies on
    /// it riding along, and the set turns so it reads as standing off the
    /// screen. In a video, a move from the playhead.
    func pullOut(pieceID given: UUID? = nil) {
        guard let id = given ?? selectedLayerID, let document, document.canPullOut(pieceID: id) else { return }
        let time = documentTimeMS
        perform { $0.pullOut(pieceID: id, atDocumentTimeMS: time) }
    }

    // MARK: Lift Out

    /// The spotlights Lift Out lifts: every picked layer that is a spotlight,
    /// back to front, so the nearest of an exploded view is the one on top.
    var liftOutTargets: [UUID] {
        // Several picked at once are all in the multi-pick, with no single
        // layer in hand.
        guard let document else { return [] }
        let picked = multiSelectedLayerIDs.union(selectedLayerID.map { [$0] } ?? [])
        return document.layers.filter { picked.contains($0.id) && $0.lens?.adjustment == .spotlight }.map(\.id)
    }

    var canLiftOut: Bool {
        let ids = liftOutTargets
        return !ids.isEmpty && document?.canLiftOut(lensIDs: ids) == true
    }

    /// Layer > Lift Out: each picked spotlight's area of the recording floats
    /// forward off it for as long as the spotlight lasts, leaving an empty
    /// spot the colour round it, while the rest dims (`RegionLift.swift`).
    func liftOut() {
        Task { @MainActor [weak self] in await self?.liftOutAwaiting() }
    }

    /// Lift Out, returning once it has landed: the colour round each spot is
    /// read off the recording as the spotlight starts, first.
    func liftOutAwaiting() async {
        let ids = liftOutTargets
        guard let document, document.canLiftOut(lensIDs: ids) else { return }
        var holes: [UUID: String] = [:]
        for id in ids {
            if let hex = await liftHoleHex(forLens: id, in: document) { holes[id] = hex }
        }
        guard let now = self.document, now.canLiftOut(lensIDs: ids) else { return }
        var made: [UUID] = []
        perform { made = $0.liftOut(lensIDs: ids, holeHexes: holes) }
        if let first = made.last { selectLayer(first) }
    }

    /// The colour of the surface round a spotlight's spot, read off the
    /// recording under it alone (so the spotlight's own dimming is not in it)
    /// as the spotlight starts.
    private func liftHoleHex(forLens id: UUID, in document: PhotonzDocument) async -> String? {
        guard let lens = document.layer(id: id), let source = document.liftSource(forLens: id) else { return nil }
        var alone = document
        alone.layers = [source]
        // Half size is plenty for a ring a few pixels wide, and half the work.
        let scale: CGFloat = 0.5
        guard let picture = await AgentWork.frame(of: alone, store: store, atMS: lens.time?.inMS ?? 0, scale: scale),
              let rgba = Self.rgbaPixels(picture) else { return nil }
        let region = lens.frame.standardized
        let read = CGRect(x: region.minX * scale, y: region.minY * scale,
                          width: region.width * scale, height: region.height * scale)
        return RegionLift.surroundingHex(rgba: rgba, width: picture.width, height: picture.height, region: read)
    }

    /// A picture's pixels as 8-bit RGBA, top row first.
    private static func rgbaPixels(_ picture: CGImage) -> [UInt8]? {
        let width = picture.width, height = picture.height
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)
                                              ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }

    // MARK: Click It

    /// The piece Click It presses for what is picked: a piece of a rebuilt
    /// set, in a video, with the product pointer on.
    var clickItTarget: UUID? {
        guard Experiments.shared.turnInDepthEnabled, Experiments.shared.productPointerEnabled,
              let document, let id = selectedLayerID else { return nil }
        return document.clickItPiece(for: id)
    }

    var canClickIt: Bool { clickItTarget != nil }

    /// Layer > Click It: the picked piece clicked as a performance, in one
    /// undo step: from the playhead the camera moves in, the pointer comes in
    /// by its own way and presses it on the beat, the piece pops off its
    /// surface and the pieces like it step back.
    func clickIt(pieceID given: UUID? = nil, neighbours: ClickNeighbours = .vanish) {
        guard let id = given ?? selectedLayerID, let document, document.canClickIt(id) else { return }
        let time = documentTimeMS
        let beats = musicGrid?.beats.map(\.ms) ?? []
        perform { $0.clickIt(id, atDocumentTimeMS: time, neighbours: neighbours, beatsMS: beats) }
    }

    // MARK: Compose Shot

    /// The layer Compose Shot composes about: the piece picked, or the set.
    var composeShotTarget: UUID? {
        guard Experiments.shared.turnInDepthEnabled, let document, let id = selectedLayerID,
              document.shotSet(for: id) != nil else { return nil }
        return id
    }

    func canComposeShot(_ composition: ShotComposition) -> Bool {
        guard let id = composeShotTarget, let document else { return false }
        return document.canComposeShot(composition, for: id)
    }

    var canComposeAnyShot: Bool { ShotComposition.allCases.contains { canComposeShot($0) } }

    /// Layer > Compose Shot: the set re-composed for one shot about the
    /// picked piece, in one undo step. In a video the pieces move into place
    /// from the playhead and the camera moves after them, every value keyed.
    /// `lastingMS` is how long the shot runs before the cut, when an agent
    /// says: the camera moves right up to it.
    func composeShot(_ composition: ShotComposition, for given: UUID? = nil, lastingMS: Int? = nil) {
        guard let id = given ?? composeShotTarget, let document,
              document.canComposeShot(composition, for: id) else { return }
        let time = documentTimeMS
        perform { $0.composeShot(composition, for: id, atDocumentTimeMS: time, lastingMS: lastingMS) }
    }

    // MARK: Simplify

    /// The set Simplify acts on: the outermost group holding what is picked,
    /// or the picked group itself, and the pieces picked inside it.
    var simplifyTarget: (set: UUID, hiding: Set<UUID>)? {
        guard Experiments.shared.separateIntoLayersEnabled, let document,
              let id = selectedLayerID else { return nil }
        var root = id
        while let parent = document.parentID(of: root) { root = parent }
        guard document.canSimplify(groupID: root) else { return nil }
        var picked = multiSelectedLayerIDs
        picked.insert(id)
        picked.remove(root)
        return (root, picked)
    }

    var canSimplifyPieces: Bool { simplifyTarget != nil }

    /// Layer > Simplify: the picked pieces go out of sight and every line of
    /// words left in the set grows a quarter, in one undo step. The set ends
    /// up picked, so pressing it again grows the words again and hides
    /// nothing more.
    func simplifyPieces() {
        guard let target = simplifyTarget else { return }
        // Measured with the face itself, so a grown label is as wide as its
        // words and one that stays on one line is never cut with an ellipsis.
        // And never over words the rebuild left painted on the capture, read
        // off the capture at the bottom of the set.
        let plate = document.flatMap { document -> LumaField? in
            guard let base = document.layer(id: target.set)?.group?.children.first,
                  let ref = base.imageRef else { return nil }
            return edgeMapCache.lumaField(for: ref, store: store)
        }
        perform {
            $0.simplify(groupID: target.set, hiding: target.hiding,
                        measure: { TextRasterizer.naturalSize($0).width }, plate: plate)
        }
        multiSelectedLayerIDs = []
        selectedLayerID = target.set
    }

    /// Layer > Put Back Together: every piece flat again, the set facing the
    /// viewer. In a video, a one second move from the playhead.
    func putBackTogether(groupID given: UUID? = nil) {
        guard let id = given ?? pullApartTarget else { return }
        let time = documentTimeMS
        perform { $0.putBackTogether(groupID: id, atDocumentTimeMS: time) }
    }
}
