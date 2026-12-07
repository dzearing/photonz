import Foundation
import PhotonzCore

/// Every value in the panel has a key diamond
/// (`every-value-in-the-panel-has-a-key-diamond`, `PropertyKeys.swift`).
///
/// A thin layer over the model, like Motion's: every change goes through
/// `perform`, so one key is one step to undo, and nothing here ever writes a
/// moved layer back into the document.
extension EditorState {

    // MARK: What the list answers for

    /// The layer the Animating list is about: ONE picked, unlocked layer in a
    /// document that runs for a length of time. A key is a value at a moment,
    /// and a document without moments has nowhere to put one.
    var keyLayer: Layer? {
        // The one picked layer the style rows would speak for: they speak for
        // every picked layer that is not locked. Read straight off the picks
        // rather than through the whole style reading, because every row of
        // the Keys section asks this several times per draw, and on a long
        // captioned talk that reading was a scan of every layer each time.
        guard documentHasKeyClock, let document else { return nil }
        var sole: Layer?
        for id in colorStyleTargetIDs {
            guard let layer = document.layer(id: id), !layer.isLocked else { continue }
            guard sole == nil else { return nil }
            sole = layer
        }
        return sole
    }

    /// The values it lists, keyed or not, in the mock's order.
    var keyRows: [KeyedProperty] { addKeyLayer?.keyableProperties ?? [] }

    /// What a value's row is called on the picked layer: "Shadow 3 distance"
    /// on a title with three shadows, so each row says which one it keys.
    func keyTitle(_ property: KeyedProperty) -> String {
        addKeyLayer.map { property.title(on: $0) } ?? property.title
    }

    /// How many of them are keyed, for the header's count.
    var keyedRowCount: Int { animatingRows.count }

    /// The rows the pane lists: only what is animating, in the mock's order.
    /// Everything else waits in the Animate a property picker
    /// (`PropertiesPane.swift`).
    var animatingRows: [KeyedProperty] {
        guard let layer = keyLayer, let document else { return [] }
        return keyRows.filter { document.keyCount(layerID: layer.id, $0) > 0 }
    }

    /// The pane's first line: the picked thing's name, in, out, length and
    /// speed. For a clip, the piece in hand, which is the clip the timeline
    /// draws.
    var keyClipLine: ClipLine? {
        guard let layer = keyLayer else { return nil }
        let piece = clipInHandID == layer.id ? clipPieceInHand : nil
        return ClipLine(layer: layer, piece: piece)
    }

    /// The chip on the pane's header: Clip, Title, Audio, Caption, Instance.
    var keyLayerKind: String? { keyLayer.map(ClipLine.kind(of:)) }

    /// Picked in the Animate a property picker: it starts animating with one
    /// key at the playhead holding the value it has now.
    func startAnimating(_ property: KeyedProperty) {
        guard keyCount(property) == 0 else { return }
        toggleKeying(property)
    }

    /// The row's diamond, as Premiere's: a key at the playhead goes, and where
    /// there is none one is written holding the value it has now. Taking the
    /// last key off stops the value animating, and its row leaves the list.
    func toggleKeyHere(_ property: KeyedProperty) {
        switch keyDiamond(property) {
        case .dormant: startAnimating(property)
        case .betweenKeys: addKeyHere(property)
        case .onKey:
            activeKeyProperty = property
            removeKeyHere(property)
        }
    }

    func keyDiamond(_ property: KeyedProperty) -> KeyDiamond {
        guard let layer = keyLayer, let document else { return .dormant }
        // A value with no keys is dormant wherever the playhead is, so the
        // playhead is not read for it: read, every row that draws a diamond
        // was built again on every tick of a playing video. A look picked
        // over the 6 minute reference edit is sixteen such rows (its grade,
        // bloom and grain), and they took the main thread's longest pass from
        // 4 ms to 13 and dropped 3 to 17 frames a minute, none with the look
        // left unpicked (`a-finish-pass-for-the-whole-edit-one-look-with-g`).
        guard document.keyCount(layerID: layer.id, property) > 0 else { return .dormant }
        return document.keyDiamond(layerID: layer.id, property, atDocumentTimeMS: documentTimeMS)
    }

    func keyCount(_ property: KeyedProperty) -> Int {
        guard let layer = keyLayer, let document else { return 0 }
        return document.keyCount(layerID: layer.id, property)
    }

    /// The value at the playhead: where it has got to between keys, or the
    /// layer's own where nothing keys it.
    func keyedValue(_ property: KeyedProperty) -> MotionValue? {
        guard let layer = keyLayer, let document else { return nil }
        return document.keyedValue(layerID: layer.id, property, atDocumentTimeMS: documentTimeMS)
    }

    /// What the row's editor shows: the value, or on a recording its Centre,
    /// the point of the recording in the middle of the frame
    /// (`PhotonzDocument.panelValue`).
    func keyRowValue(_ property: KeyedProperty) -> MotionValue? {
        guard let layer = keyLayer, let document else { return nil }
        return document.panelValue(layerID: layer.id, property, atDocumentTimeMS: documentTimeMS)
    }

    /// A value typed in the row, read the way `keyRowValue` shows it.
    func setKeyRowValue(_ value: MotionValue, for property: KeyedProperty) {
        guard let layer = keyLayer else { return }
        let time = documentTimeMS
        let ease = newKeyEaseToWrite
        activeKeyProperty = property
        perform { $0.setPanelValue(value, layerID: layer.id, property, atDocumentTimeMS: time, ease: ease) }
    }

    /// Whether there is a key before (or after) the playhead to step to.
    func canStepToKey(_ property: KeyedProperty, forward: Bool) -> Bool {
        neighbourKey(property, forward: forward) != nil
    }

    private func neighbourKey(_ property: KeyedProperty, forward: Bool) -> Int? {
        guard let layer = keyLayer, let document else { return nil }
        return document.neighbourKeyTime(layerID: layer.id, property,
                                         from: documentTimeMS, forward: forward)
    }

    // MARK: The diamond

    /// The diamond, clicked. Not keyed: start keying, with one key here.
    /// Keyed: stop, keeping the value it has now, and ASK first when that
    /// would lose keys. One key is a constant, so nothing is lost by it.
    func toggleKeying(_ property: KeyedProperty) {
        guard let layer = keyLayer else { return }
        let time = documentTimeMS
        let ease = newKeyEaseToWrite
        activeKeyProperty = property
        switch keyCount(property) {
        case 0:
            perform { $0.startKeying(layerID: layer.id, property, atDocumentTimeMS: time, ease: ease) }
        case 1:
            perform { $0.stopKeying(layerID: layer.id, property, atDocumentTimeMS: time) }
        default:
            keyStopQuestion = property
        }
    }

    /// The question answered yes: every key on it goes.
    func confirmStopKeying() {
        guard let property = keyStopQuestion, let layer = keyLayer else {
            keyStopQuestion = nil
            return
        }
        keyStopQuestion = nil
        let time = documentTimeMS
        perform { $0.stopKeying(layerID: layer.id, property, atDocumentTimeMS: time) }
    }

    func cancelStopKeying() { keyStopQuestion = nil }

    // MARK: Values and keys

    /// A value typed or picked in the row: a key here when it is keyed, the
    /// layer's own value when it is not.
    func setKeyedValue(_ value: MotionValue, for property: KeyedProperty) {
        guard let layer = keyLayer else { return }
        let time = documentTimeMS
        let ease = newKeyEaseToWrite
        activeKeyProperty = property
        perform { $0.setKeyedValue(value, layerID: layer.id, property, atDocumentTimeMS: time, ease: ease) }
    }

    /// Right-click, Add Key Here: a key holding the value it has now, which
    /// changes nothing on screen and gives a move a place to hold from.
    func addKeyHere(_ property: KeyedProperty) {
        guard let layer = keyLayer, keyDiamond(property) != .onKey,
              let value = keyedValue(property) else { return }
        let time = documentTimeMS
        let ease = newKeyEaseToWrite
        activeKeyProperty = property
        perform { document in
            if document.keyCount(layerID: layer.id, property) == 0 {
                document.startKeying(layerID: layer.id, property, atDocumentTimeMS: time, ease: ease)
            } else {
                document.setKeyedValue(value, layerID: layer.id, property, atDocumentTimeMS: time, ease: ease)
            }
        }
    }

    /// Right-click, Remove Key Here.
    func removeKeyHere(_ property: KeyedProperty) {
        guard let layer = keyLayer, keyDiamond(property) == .onKey else { return }
        let time = documentTimeMS
        perform { $0.removeKey(layerID: layer.id, property, atDocumentTimeMS: time) }
    }

    // MARK: Reset to Defaults

    /// Whether the Properties menu's Reset to Defaults has anything to put
    /// back on the picked layer (`PropertiesReset.swift`).
    var canResetProperties: Bool { keyLayer?.hasPropertiesToReset ?? false }

    /// The Properties menu's Reset to Defaults: every key gone, no turn, full
    /// opacity and volume, in one step one undo puts back.
    func resetPropertiesToDefaults() {
        guard let layer = keyLayer, layer.hasPropertiesToReset else { return }
        activeKeyProperty = nil
        perform { $0.resetPropertiesToDefaults(layerID: layer.id) }
    }

    /// The arrows: put the playhead on the key before or after it.
    func stepToKey(_ property: KeyedProperty, forward: Bool) {
        guard let moment = neighbourKey(property, forward: forward) else { return }
        activeKeyProperty = property
        if isDocumentPlaying { pauseDocument() }
        scrubDocument(toMS: moment)
    }

    // MARK: A hand on the canvas

    /// Whether a drag on this layer has to be read as keys rather than as a
    /// change to the layer: a document with time, and something on the layer
    /// keyed.
    func dragMakesKeys(_ id: UUID) -> Bool {
        guard documentHasKeyClock, let document else { return false }
        // A hollow moment Add Key left counts: the next change keys there.
        return document.isAnimating(layerID: id)
    }

    /// The document the canvas hit-tests and draws handles on: every layer
    /// whose place, size or angle is keyed wears the ones it has at the
    /// playhead (`PhotonzDocument.posedForCanvas`), so the handles are round
    /// the picture rather than round where the layer was first drawn.
    var canvasGeometryDocument: PhotonzDocument? {
        guard let document else { return nil }
        guard documentHasKeyClock else { return document }
        // Posed at the moment the PICTURE on the canvas was drawn at, which
        // trails the playhead while a composite is being drawn. Posing at the
        // playhead put the outline a frame or two ahead of the very layer it
        // outlines whenever the playhead moved, and a keyed rectangle visibly
        // lagged its own selection (`scrubbing-is-smooth-never-goes-black-and-the-pic`).
        // Handles, outlines and clicks all read this, so they all sit on what
        // you can see.
        let moment = shownMomentMS ?? documentTimeMS
        // Kept for the one moment: the outlines, the handles, the clicks and
        // a picture landing each ask in one pass, and posing copies every
        // clip of the edit.
        if let kept = canvasGeometryMemo, kept.moment == moment,
           kept.document.sharesWorkedOutAnswers(with: document), kept.document == document { return kept.posed }
        let posed = document.posedForCanvas(atTimeMS: moment)
            .hidingWhatIsOffScreen(atTimeMS: moment)
        canvasGeometryMemo = (document, moment, posed)
        return posed
    }

    /// The canvas edit `mutate` makes to layer `id`, with every change to a
    /// keyed value turned into a key at the playhead
    /// (`PhotonzDocument.foldEditIntoKeys`). The hand worked on the layer as
    /// POSED, so the edit is made to the pose and read against it
    /// (`PhotonzDocument.editPosedForCanvas`). Used for the live preview and
    /// the commit alike, so what the hand sees is what lands.
    ///
    /// `onTheCanvas` is a hand on the picture itself. With a row of the layer
    /// picked by its name, what it does to that row moves every key of the
    /// row instead of keying the playhead (`PhotonzDocument.editShiftingRow`,
    /// `video-animate.html`: "Drag on the canvas, a row picked").
    func foldingIntoKeys(_ id: UUID, in document: inout PhotonzDocument, onTheCanvas: Bool = false,
                         _ mutate: (inout PhotonzDocument) -> Void) {
        guard dragMakesKeys(id), document.layer(id: id) != nil else {
            mutate(&document)
            return
        }
        if onTheCanvas, let row = keyRowInHand, row.layerID == id {
            document.editShiftingRow(layerID: id, motionID: row.motionID, atDocumentTimeMS: documentTimeMS,
                                     ease: newKeyEaseToWrite, mutate)
            return
        }
        document.editPosedForCanvas(layerID: id, atDocumentTimeMS: documentTimeMS,
                                    ease: newKeyEaseToWrite, mutate)
    }

    // MARK: The timeline bar

    /// The ease a new key is written with. Ease In and Out is what a key
    /// nobody eased already is (it follows its motion's curve, and the key's
    /// right-click ticks it as Ease In and Out), so the default writes nothing
    /// and every key made before this dropdown plays exactly as it did.
    var newKeyEaseToWrite: KeyEase? { newKeyEase == .easeInAndOut ? nil : newKeyEase }

}
