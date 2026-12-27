import Foundation
import PhotonzCore

/// **What each named command does** (`AppCommandTable`), on whatever is in
/// hand: the one switch the menu bar's rows, the right-click rows and an
/// agent's `run_command` all go through.
///
/// Every case asks the question its menu row's dimming asked and calls the
/// function its menu row called, moved here so the two can never disagree. The
/// switch is exhaustive over `AppCommandID`, so a command added to the table
/// does not build until it does something.
extension EditorState {

    /// The viewport a `modeler_layout` call names, by number or place.
    /// The box a call to modeler_pick_mode draws, when it names one.
    static func pickBox(_ call: AppCommandCall) -> (from: CGPoint, to: CGPoint)? {
        guard let fx = call.amount("fromX"), let fy = call.amount("fromY"), let tx = call.amount("toX"),
              let ty = call.amount("toY") else { return nil }
        return (CGPoint(x: fx, y: fy), CGPoint(x: tx, y: ty))
    }

    /// The cage command a modelling view row runs.
    static func cageCommand(_ id: AppCommandID) -> ModelerCageCommand? {
        switch id {
        case .modelerMakeSmooth: .makeSmooth
        case .modelerExtrude: .extrude
        case .modelerInset: .inset
        case .modelerLoopCut: .loopCut
        case .modelerSlide: .slide
        case .modelerCrease: .crease
        case .modelerMerge: .merge
        case .modelerDissolve: .dissolve
        case .modelerBridge: .bridge
        default: nil
        }
    }

    /// The curve or surface command a modelling view row runs.
    static func skinCommand(_ call: AppCommandCall) -> ModelerSkinCommand? {
        switch call.id {
        case .modelerSurface: .surface
        case .modelerTrim: .trim
        case .modelerJoin: .join
        case .modelerSeparate: .separate
        case .modelerCutPanel: .cutPanel
        case .modelerPutPanelsBack: .putBack
        case .modelerSoftenEdge: .soften
        case .modelerSolidFromSections: .sectionsSolid
        case .modelerKeepSectionHeight: .keepHeight
        case .modelerRemoveTrim: .removeTrim
        case .modelerRemoveCut: .removeCut
        case .modelerKeepOnlyPanel: .keepPanel
        case .modelerMeet:
            switch call.word("how").flatMap(ModelerSkin.Meeting.init(word:)) {
            case .touch?: .meetTouching
            case .tangent?: .meetTangent
            case .curvature?: .meetCurvature
            case nil: nil
            }
        default: nil
        }
    }

    static func modelerPane(_ call: AppCommandCall) -> Int? {
        if let word = call.word("viewport") { return ModelerViewSettings.pane(named: word) }
        return call.integer("viewport").flatMap { ModelerViewSettings.pane(named: String($0)) }
    }

    // MARK: Running

    /// Runs a command on what is in hand, the way its menu row does.
    func run(_ id: AppCommandID, _ options: [String: AgentJSON] = [:]) {
        run(AppCommandCall(id, options: options))
    }

    /// Whether a command can run now on what is in hand: what its menu row's
    /// dimming says.
    func canRun(_ id: AppCommandID, _ options: [String: AgentJSON] = [:]) -> Bool {
        canRun(AppCommandCall(id, options: options))
    }

    /// A toggle's state now, or nil for a command that is not one.
    func isOn(_ id: AppCommandID) -> Bool? {
        switch id {
        case .snapInTimeline: isTimelineSnapping
        case .preview: isPreviewing
        case .timecode: timeDisplay.isTimecode
        case .muteTrack: trackInHand?.isMuted ?? false
        case .hideTrack: trackInHand?.isHidden ?? false
        case .soloTrack: trackInHand?.isSolo ?? false
        case .muteSound: trackInHandID.map(clipSoundIsMuted(onTrack:)) ?? false
        case .soloSound: trackInHandID.map(clipSoundIsSolo(onTrack:)) ?? false
        case .lockTrack: trackInHand?.isLocked ?? false
        case .showClickEffects: clickEffectClip.map { clickEffect(ofClip: $0.id).isOn } ?? false
        case .expandCut: isCutInHandExpanded
        case .fadeInAndOut: fadesInAndOut(pictureFadeTargetsInHand)
        case .normalizeCleansNoise: normalizeCleansNoise
        case .cleanNoise: soundInHandIsCleaned
        case .curveThePath: motionPathShape == .curved
        case .captionSafeAreas: Self.showsSafeAreas
        case .modelerShowGrid: modelerView.showsGrid
        case .modelerShowAxes: modelerView.showsAxes
        case .modelerShowEdges: modelerView.showsEdges
        case .modelerShowGroundShadow: modelerView.showsGroundShadow
        case .modelerShowGuides: modelerView.showsGuides
        case .modelerShowBlueprints: modelerView.showsBlueprints
        case .modelerHideRestOfModel: modelerView.hidesRestOfModel
        case .modelerRoundCorners: modeler?.session.roundsCorners ?? false
        case .modelerSymmetry: modeler.map { $0.sculpting.isActive && $0.sculpting.isSymmetric } ?? false
        case .modelerKeepLevel: modeler?.session.sweepHold == .level
        case .modelerLeaveOutline: modeler?.session.leavesOutline ?? false
        case .modelerLeaveCopy: modeler?.session.leavesACopy ?? false
        case .modelerKeepSectionHeight: modeler?.session.keepsSectionHeight ?? false
        case .modelerLayout: modelerView.layout == .four
        case .followCursor: !pickedZooms.isEmpty && pickedZoomsReading.followsCursor == true
        case .fillTheStack: flowFillCommand.isOn
        case .surfaceBehind: surfaceCommand.isOn
        case .inFrontOfTheRest: surfaceCommand.isFloating
        case .lockLayer: selectedLayerID.flatMap { document?.layer(id: $0)?.isLocked } ?? false
        case .followWithFocus: selectedLayerID.map(focusFollows) ?? false
        case .showColumns: isShowingFrameColumns
        default: nil
        }
    }

    /// Runs `call` and waits for the work it starts in the background (a file
    /// read in or written out, a sound measured, a video copied) before
    /// returning, so an agent's answer comes after the change has landed.
    func runAwaiting(_ call: AppCommandCall) async {
        if let wanted = call.on, let now = isOn(call.id), wanted == now { return }
        let path = call.word("path").map { URL(fileURLWithPath: $0) }
        switch call.id {
        case .importMedia where path != nil:
            if let path { await importMedia([path]) }
        case .addMediaAtPlayhead where path != nil:
            if let path { await addMedia(from: path) }
        case .exportSound where path != nil:
            if let path { await writeMix(to: path) }
        case .normalizePeaks:
            await normalizeSound(layers: soundIDsInHand)
        case .normalizeLoudness:
            if let target = call.word("target").flatMap(AudioNormalize.Target.init(rawValue:)) {
                await normalizeSoundLoudness(layers: soundIDsInHand, to: target)
            }
        case .section where call.word("operation") == SectionOperation.normalizeSection.rawValue:
            await normalizeRangeSection()
        case .liftOut:
            await liftOutAwaiting()
        case .copyVideo, .copyAsGIF:
            run(call)
            await videoExportTask?.value
        default:
            run(call)
        }
    }

    /// Runs `call` on what is in hand. A toggle told `on` that is already so
    /// does nothing.
    func run(_ call: AppCommandCall) {
        if let wanted = call.on, let now = isOn(call.id), wanted == now { return }
        switch call.id {
        // Sequence: playing
        case .playPause: if isKeyedPicture { toggleMotionPreview() } else { toggleDocumentPlayback() }
        case .playInToOut: playInToOut()
        case .playBackward: shuttle(.reverse)
        case .stop: shuttle(.stop)
        case .playForward: shuttle(.forward)
        case .playFaster: stepPlaybackSpeed(faster: true)
        case .playSlower: stepPlaybackSpeed(faster: false)
        case .goToPreviousEdit: goToEditPoint(forward: false)
        case .goToNextEdit: goToEditPoint(forward: true)
        // Sequence: marks and markers
        case .addMarker: addMarker(atMS: documentTimeMS)
        case .setIn: setMarkIn(atMS: documentTimeMS)
        case .setOut: setMarkOut(atMS: documentTimeMS)
        case .markClip: markClipAtPlayhead()
        case .goToIn: goToMark(in: true)
        case .goToOut: goToMark(in: false)
        case .clearIn: clearMarkIn()
        case .clearOut: clearMarkOut()
        case .clearInAndOut: clearMarkInOut()
        case .goToNextMarker: goToMarker(forward: true)
        case .goToPreviousMarker: goToMarker(forward: false)
        case .removeMarker: if let marker = markerAtPlayhead { removeMarker(marker) }
        case .markAsDrop: if let marker = markerAtPlayhead { toggleDropMarker(marker) }
        case .clearAllMarkers: removeAllMarkers()
        // Sequence: ranges
        case .extract: extractMarkedStretch()
        case .lift: liftMarkedStretch()
        case .splitAtRangeEdges: if trackRangeHeld != nil { splitTrackRangeEdges() } else { splitAtRangeEdges() }
        case .mergeIntoOneClip: mergeRangeIntoOneClip()
        case .addCaptionsForRange: addCaptionsInRange()
        case .splitEverythingAtPlayhead: splitEverything(atMS: documentTimeMS)
        case .cutOnEveryBeat: cutOnMusic(every: .beat)
        case .cutOnEveryBar: cutOnMusic(every: .bar)
        case .snapInTimeline: toggleTimelineSnapping()
        case .timecode: VideoTimeDisplaySetting.shared.setTimecode(!timeDisplay.isTimecode)
        // On the next turn of the main loop. An agent's call and a walk's step
        // arrive from async work, and called from there the state changed and
        // the canvas and title bar followed but the editor's own view did not:
        // the panel and tool bar stayed up and the pill never drew, measured
        // 2026-11-06 with every claim green. A press lands on a turn of its own.
        case .preview: DispatchQueue.main.async { [weak self] in self?.togglePreview() }
        // Sequence > Track
        case .addVideoTrack: addTrack(.video)
        case .addAudioTrack: addTrack(.audio)
        case .addCaptionsTrack: addTrack(.captions)
        case .addTrackAbove: if let track = trackInHand, let index = trackInHandIndex { addTrack(track.kind, at: index) }
        case .addTrackBelow:
            if let track = trackInHand, let index = trackInHandIndex { addTrack(track.kind, at: index + 1) }
        case .muteSound: if let id = trackInHandID { toggleClipSoundMuted(onTrack: id) }
        case .soloSound: if let id = trackInHandID { toggleClipSoundSolo(onTrack: id) }
        case .deleteSound: if let id = trackInHandID { deleteClipSound(onTrack: id) }
        case .muteTrack: if let track = trackInHand { toggleTrackMuted(track.id) }
        case .hideTrack: if let track = trackInHand { toggleTrackHidden(track.id) }
        case .soloTrack: if let track = trackInHand { toggleTrackSolo(track.id) }
        case .lockTrack: if let track = trackInHand { toggleTrackLocked(track.id) }
        case .groupTrack: if let track = trackInHand { groupTracks(from: track.id) }
        case .ungroupTracks: if let group = trackInHand?.groupID { ungroupTracks(group) }
        case .deleteTrack:
            if !tracksInHand.isEmpty { deleteTracksInHand() } else if let track = trackInHand { deleteTrack(track.id) }
        case .deleteEmptyTracks: deleteEmptyTracks()
        // Sequence: captions, and the recording
        case .addCaptions: writeCaptions()
        case .cancelCaptions: stopWritingCaptions()
        case .captionsLater: nudgeCaptions(byMS: Self.captionNudgeMS)
        case .captionsEarlier: nudgeCaptions(byMS: -Self.captionNudgeMS)
        case .clearCaptions: clearCaptions()
        case .resetCaptions: resetCaptions()
        case .revertToOriginal: revertToOriginal()
        case .exportCaptions:
            let format = call.word("format").flatMap(CaptionFileFormat.init(rawValue:)) ?? .srt
            if let path = call.word("path") { writeCaptionsFile(as: format, to: URL(fileURLWithPath: path)) }
            else { exportCaptions(as: format) }
        case .renameTrack:
            if let name = call.word("name"), let id = trackInHandID { renameTrack(id, to: name) }
            else { renameTrackInHand() }
        case .section: if let operation = call.word("operation").flatMap(SectionOperation.init(rawValue:)) {
            doSection(operation, db: call.integer("db"), percent: call.integer("percent"))
        }
        // Sequence > Caption Word
        case .editCaptionWord:
            if let word = captionWordInHand {
                if let text = call.word("text") { setCaptionWord(word, to: text) }
                else { beginEditingCaptionWord(word, place: .canvas) }
            }
        case .splitCaptionWord: if let word = captionWordInHand { splitCaptionWord(word, atMS: documentTimeMS) }
        case .mergeCaptionWord: if let word = captionWordInHand { mergeCaptionWordWithNext(word) }
        case .deleteCaptionWord: if let word = captionWordInHand { deleteCaptionWord(word) }
        case .moveWordToPreviousLine: if let word = captionWordInHand { moveCaptionWordToPreviousLine(word) }
        case .moveWordToNextLine: if let word = captionWordInHand { moveCaptionWordToNextLine(word) }
        case .joinWithNextLine: if let word = captionWordInHand { joinCaptionWithNextLine(word.cueID) }
        case .playFromWord: if let word = captionWordInHand { playFromCaptionWord(word) }
        case .goToCaptionStart: goToStartOfCaptionInHand()
        // Clip: cutting
        case .splitAtPlayhead: splitClipAtPlayhead()
        case .delete: deleteWhatIsInHand()
        case .rippleDelete: rippleDeleteInHand()
        case .rippleTrimStart: rippleTrimToPlayhead(.start)
        case .rippleTrimEnd: rippleTrimToPlayhead(.end)
        case .nudgeEarlier: nudgeClips(byFrames: -1)
        case .nudgeLater: nudgeClips(byFrames: 1)
        case .breakApart: breakApartInHand()
        case .repeatPiece: repeatPieceInHand()
        // Clip: the clip itself
        case .selectForward: if let clip = clipInHandID { selectClipsForward(from: clip, onItsTrackOnly: false) }
        case .hideClickAtPlayhead:
            if let click = clickAtPlayhead {
                setClickHidden(!click.mark.isHidden, clickID: click.mark.id, onClip: click.clip)
            }
        case .nextClick: if let next = nextClickMS { moveDocumentPlayhead(toMS: next) }
        case .showClickEffects:
            if let clip = clickEffectClip?.id { setClickEffectOn(!clickEffect(ofClip: clip).isOn, onClip: clip) }
        case .addZoom: if let clip = clipToAddZoom(atMS: documentTimeMS) { addZoom(toClip: clip, atMS: documentTimeMS) }
        case .suggestZooms: if let clip = clipToSuggestZooms { suggestZooms(onClip: clip) }
        case .renameClip:
            if let clip = clipInHandID {
                if let name = call.word("name") { renameClip(clip, to: name) } else { beginRenamingClip(clip) }
            }
        case .addClick:
            if let clip = clipToAddClickTo {
                if let x = call.amount("x"), let y = call.amount("y") {
                    addClick(toClip: clip, at: CGPoint(x: x, y: y))
                } else {
                    beginPlacingClick(onClip: clip)
                }
            }
        case .followCursor: setZoomFollowsCursor(pickedZooms, !(isOn(.followCursor) ?? false))
        case .setZoomAmount: if let percent = call.integer("percent") { setZoomScale(pickedZooms, percent: percent) }
        case .deleteZoom: removeZoomInHand()
        case .addMediaAtPlayhead:
            if let path = call.word("path") { Task { await addMedia(from: URL(fileURLWithPath: path)) } }
            else { addMediaFromFile() }
        case .insertTitle:
            if let preset = titlePreset(call) { insertTitle(preset, onTrack: call.track.flatMap(UUID.init(uuidString:))) }
        case .addColorGrade: addColorGrade(onTrack: call.track.flatMap(UUID.init(uuidString:)))
        case .addLook: if let look = call.word("look").flatMap(FinishLook.init(rawValue:)) { addLook(look) }
        case .addPointerFromClicks:
            if let clip = pointerClickClip(call) { addPointerFromClicks(clip) }
        case .addPointerClick:
            if let x = call.amount("x"), let y = call.amount("y") { addPointerClick(at: CGPoint(x: x, y: y)) }
            else { addPointerClick() }
        case .saveTitlePreset:
            if let name = call.word("name") { saveTitlePresetInHand(named: name) } else { beginSavingTitlePreset() }
        case .makeMusic: openMakeMusic()
        case .exportSound:
            if let path = call.word("path") { Task { await writeMix(to: URL(fileURLWithPath: path)) } }
            else { exportSound() }
        // Clip: time
        case .freezeFrame:
            if let ms = call.integer("milliseconds") { freezeFrameInHand(ms: ms, everyTrack: call.flag("everyTrack")) }
            else { openFreezeFrame() }
        case .showPicture:
            if let hidden = hiddenPictureInHand { showPicture(layerID: hidden.layerID, piece: hidden.piece) }
        case .setSpeed: if let percent = call.integer("percent") { setClipSpeedInHand(percent) }
        case .addSpeedStop: addSpeedStopInHand()
        case .deleteSpeedStop: deleteSpeedStopInHand()
        case .resetRamp: resetRampInHand()
        case .punchIn: punchInOnRegion()
        case .pullBackOut: pullReframeBackOut()
        case .resetReframe: resetReframeInHand()
        case .setFade:
            if let end = call.word("end").flatMap(FadeEnd.init(rawValue:)), let ms = call.integer("milliseconds") {
                choosePictureFadeInHand(end, ms: ms)
            }
        case .fadeInAndOut: fadeInAndOut(pictureFadeTargetsInHand)
        // Clip > Transition at Cut
        case .setTransition:
            if let kind = call.word("kind").flatMap(ClipTransitionKind.init(rawValue:)) { setClipTransitionInHand(kind) }
        case .hardCut: setClipTransitionInHand(nil)
        case .resetTransitionLength: resetClipTransitionLength()
        case .setTransitionLength: if let ms = call.integer("milliseconds") { setClipTransitionLength(ms) }
        case .setTransitionCurve: if let curve = transitionCurve(named: call.word("curve")) { setClipTransitionCurve(curve) }
        case .applyTransitionToEveryCut: putTransitionOnEveryCut(transitionKindInHand)
        case .setDefaultTransition: setDefaultTransition(transitionKindInHand)
        case .applyDefaultTransition: applyDefaultTransition()
        case .expandCut: toggleExpandedCut()
        case .rollEditToPlayhead: rollCutInHand()
        case .joinThroughEdit: joinThroughEditInHand()
        // Clip: sound
        case .detachAudio: detachSound()
        case .reattachAudio: reattachSound()
        case .flattenLevel: clearSoundLevelPoints()
        case .duckUnderSpeech: if let id = soundLayerInHand?.id { duckUnderSpeech(layerID: id) }
        case .normalizePeaks:
            let ids = soundIDsInHand
            Task { await normalizeSound(layers: ids) }
        case .normalizeLoudness:
            let ids = soundIDsInHand
            if let target = call.word("target").flatMap(AudioNormalize.Target.init(rawValue:)) {
                Task { await normalizeSoundLoudness(layers: ids, to: target) }
            }
        case .normalizeCleansNoise: normalizeCleansNoise.toggle()
        case .cleanNoise:
            let ids = soundIDsInHand
            if soundInHandIsCleaned { removeNoiseCleaning(layers: ids) }
            else { setSoundNoiseReduction(.standard, layers: ids) }
        case .resetGain: setSoundClipGain(Dictionary(uniqueKeysWithValues: soundIDsInHand.map { ($0, 0.0) }))
        case .replayTitle: replayTitle()
        // Clip > Animate
        case .startAtPlayhead: if let placed = placedLayerInHand { startPlacedLayerHere(placed.id) }
        case .endAtPlayhead: if let placed = placedLayerInHand { endPlacedLayerHere(placed.id) }
        case .animateIn, .animateOut:
            if let placed = placedLayerInHand, let kind = call.word("kind").flatMap(TitleAnimation.init(rawValue:)) {
                animate(kind, isIn: call.id == .animateIn, layerID: placed.id)
            }
        case .goToNextKey: goToKey(forward: true)
        case .goToPreviousKey: goToKey(forward: false)
        case .keyAtPlayhead: keyAtPlayhead()
        case .curveThePath: setMotionPathShape(motionPathShape == .curved ? .straight : .curved)
        case .removeKeyAtPlayhead: removeKeyAtPlayhead()
        case .selectAllKeys: selectAllKeysInHand()
        case .setEasing: if let curve = easingCurve(named: call.word("curve")) { curveBetweenKeys(curve) }
        case .straightenStretch: straightenStretchInHand()
        case .animateProperty:
            if let layer = layerToAnimate, let property = propertyToAnimate(named: call.word("property")) {
                animate(property, layerID: layer.id)
            }
        case .stopAnimating: if let property = propertyAnimating(named: call.word("property")) { toggleKeying(property) }
        // File
        case .save: performSave { _ in }
        // The save box, or the place it would have been answered with: an
        // agent's save_as says where.
        case .saveAs:
            if let path = call.word("path") { saveDocument(to: URL(fileURLWithPath: path)) } else { saveDocumentAs() }
        case .importMedia:
            if let path = call.word("path") { Task { await importMedia([URL(fileURLWithPath: path)]) } }
            else { importMediaFromPanel() }
        case .previewWebPage: previewWebPage(around: pickedLayerID)
        // Image
        case .resizeImage:
            if let width = call.amount("width"), let height = call.amount("height") {
                resizeDocument(to: CGSize(width: width.rounded(), height: height.rounded()))
            } else {
                isResizeDialogPresented = true
            }
        case .canvasSize:
            if let width = call.amount("width"), let height = call.amount("height") {
                setCanvasSize(to: CGSize(width: width.rounded(), height: height.rounded()),
                              anchor: call.word("anchor").flatMap(CanvasAnchor.init(rawValue:)) ?? .center)
            } else {
                isCanvasSizeDialogPresented = true
            }
        // Edit
        case .cut: cutWhatIsInHand()
        case .copy: copyWhatIsInHand()
        case .copyMerged: copyMerged()
        case .copyMergedWithBackground: copyMergedWithBackground()
        case .copySVG: copySVG(around: pickedLayerID)
        case .copyVideo: copyVideo(as: .mp4)
        case .copyAsGIF: copyVideo(as: .gif)
        case .paste:
            if let track = call.track.flatMap(UUID.init(uuidString:)), call.layers.isEmpty { paste(onTrack: track) }
            else { pasteWhatIsOnTheClipboard() }
        case .selectAll: selectAll()
        case .deselect: deselect()
        case .invertSelection: invertSelection()
        case .fillWithForeground: fillSelectedLayer(useBackground: false)
        case .fillWithBackground: fillSelectedLayer(useBackground: true)
        case .swapFillColors: swapFillColors()
        case .flipHorizontal: flipSelection(.horizontal)
        case .flipVertical: flipSelection(.vertical)
        case .skew: askForTransformMode(.reshape, keystone: false)
        case .distort: askForTransformMode(.reshape, keystone: false)
        case .keystone: askForTransformMode(.reshape, keystone: true)
        case .turnIn3D: askForTransformMode(.space, keystone: false)
        case .resetSize: resetTransform(.size)
        case .resetSkewAndDistort: resetTransform(.reshape)
        case .reset3D: resetTransform(.space)
        case .resetAllTransforms: resetTransform(.all)
        // Layer
        case .newLayer: newEmptyLayer()
        case .new3DLayer: startNew3DLayer()
        case .newProp: if let kind = call.word("kind").flatMap(PropKind.init(rawValue:)) { newProp(kind) }
        case .new3DShape:
            if let kind = call.word("kind").flatMap(SolidKind.init(rawValue:)) { addSolid(SolidPrimitive(kind: kind)) }
        case .new3DLayerFromFile:
            if let path = call.word("path") { addModel(from: URL(fileURLWithPath: path)) } else { addModelFromPanel() }
        case .new3DExtrusion: extrudeSelectedLayer()
        case .modelASolid: openModeler()
        case .modelerDisplay:
            if let mode = call.word("mode").flatMap(ModelerDisplay.init(named:)) { setModelerDisplay(mode) }
        case .modelerClay: if let clay = call.word("clay").flatMap(SculptClay.init(named:)) { SculptClays.shared.wear(clay) }
        case .modelerShowGrid: changeModelerView { $0.showsGrid.toggle() }
        case .modelerShowAxes: changeModelerView { $0.showsAxes.toggle() }
        case .modelerShowEdges: changeModelerView { $0.showsEdges.toggle() }
        case .modelerShowGroundShadow: changeModelerView { $0.showsGroundShadow.toggle() }
        case .modelerShowGuides: changeModelerView { $0.showsGuides.toggle() }
        case .modelerShowBlueprints: changeModelerView { $0.showsBlueprints.toggle() }
        case .modelerHideRestOfModel: changeModelerView { $0.hidesRestOfModel.toggle() }
        case .modelerAddBlueprint:
            guard let modeler else { break }
            if let path = call.word("path") {
                let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
                let pane = modeler.activePane
                modeler.dropBlueprint(url, pane: pane, size: modeler.stage?.size(of: pane) ?? CGSize(width: 1000, height: 800))
            } else {
                modeler.chooseBlueprint()
            }
        case .modelerDelete: modeler?.deletePressed()
        case .modelerDeleteGuides: modeler?.deleteAllGuides()
        case .modelerDivide:
            guard let modeler else { break }
            if let n = call.amount("into") {
                modeler.dividePicked(into: Int(n.rounded()))
            } else {
                modeler.change { _ = $0.startDividePicked() }
            }
        case .modelerMakeSharp: modeler?.softenPicked(nil)
        case .modelerUseView: useModelerView()
        case .holdExposure: holdExposure(document?.light?.photo?.ev == nil)
        case .modelerAddShape: if let kind = call.word("kind").flatMap(ModelerStartShape.init(named:)) { modeler?.add(kind) }
        case .modelerAddLamp: if let kind = call.word("kind").flatMap(LampKind.init(named:)) { modeler?.addLamp(kind) }
        case .modelerPositionPattern: modeler.map { $0.setPositioningPattern(!$0.positioningPattern) }
        case .modelerShell: modeler?.shell(call.amount("thickness"))
        case .modelerEditPart:
            if let modeler, let id = modeler.commandPart(call.word("part")) { modeler.enter(id) }
        case .modelerShowOnlyThis:
            if let modeler, let id = modeler.commandPart(call.word("part")), let layerID = modeler.layerID {
                soloModelPart(layerID, id)
            }
        case .modelerSetHinge:
            guard let modeler, let id = modeler.commandPart(call.word("part")) else { break }
            modeler.hingeCommand(id, from: call.word("from"), to: call.word("to"), swing: call.amount("swing"))
        case .modelerCutPanel: modeler?.ask(.cutPanel, call.amount("gap"))
        case .modelerSoftenEdge: modeler?.ask(.soften, call.amount("radius"))
        case .modelerThicken: modeler?.ask(.thicken, call.amount("thickness"))
        case .modelerBrush: 
            guard let sculpting = modeler?.sculpting, let named = call.word("brush").flatMap(SculptTool.named) else { break }
            sculpting.take(named.tool)
            if let texture = named.texture { sculpting.take(.made(texture)) }
        case .modelerMakeSkin: modeler?.sculpting.makeSkin()
        case .modelerSymmetry: modeler?.sculpting.toggleSymmetry()
        case .modelerCopySide: if let side = call.word("from").flatMap(SculptSideWord.init(rawValue:)) { modeler?.sculpting.copySide(side) }
        case .modelerRemesh: modeler?.sculpting.remesh(detail: call.amount("detail"))
        case .modelerMask: if let change = call.word("change").flatMap(SculptMaskChange.init(rawValue:)) { modeler?.sculpting.changeMask(change) }
        case .modelerRegion:
            if let word = call.word("change").flatMap(SculptRegionWord.init(rawValue:)) { modeler?.sculpting.changeRegions(word, call.amount("region").map { Int($0) }) }
        case .modelerExtract: modeler?.sculpting.extract(thickness: call.amount("thickness"))
        case .modelerBlend: modeler?.blendCommand(ease: call.word("ease").flatMap(ModelerBlendEase.init(rawValue:)), turn: call.word("turn"))
        case .modelerLeaveOutline: modeler?.toggleLeaveOutline()
        case .modelerLeaveCopy: modeler?.toggleLeaveCopy()
        case .modelerReverseFaces: if let modeler { modeler.reversibleFace.map(modeler.reverseFaces) }
        case .modelerPickWholeSolid: modeler?.change { _ = $0.pickWholeSolid() }
        case .modelerSurface, .modelerTrim, .modelerJoin, .modelerSeparate, .modelerMeet, .modelerPutPanelsBack,
             .modelerSolidFromSections, .modelerKeepSectionHeight, .modelerRemoveTrim, .modelerRemoveCut, .modelerKeepOnlyPanel:
            if let command = Self.skinCommand(call) { modeler?.runSkin(command) }
        case .modelerMakeSmooth where modeler?.session.suits(.makeSmooth) == true:
            modeler?.runSkin(.makeSmooth)
        case .modelerMakeSmooth, .modelerMerge, .modelerDissolve, .modelerBridge:
            if let command = Self.cageCommand(call.id) { modeler?.runCage(command) }
        case .modelerExtrude: modeler?.runCage(.extrude, amount: call.amount("distance"))
        case .modelerInset: modeler?.runCage(.inset, amount: call.amount("distance"))
        case .modelerSlide: modeler?.runCage(.slide, amount: call.amount("factor"))
        case .modelerCrease: modeler?.runCage(.crease, amount: call.amount("weight"))
        case .modelerLoopCut:
            if let n = call.amount("count") {
                modeler?.loopCut(count: Int(n.rounded()))
            } else {
                modeler?.startLoopCut()
            }
        case .modelerSmoothness:
            modeler?.setSmoothness(view: call.amount("view").map { Int($0.rounded()) },
                                   render: call.amount("render").map { Int($0.rounded()) })
        case .modelerRoundCorners: modeler?.toggleRoundCorners()
        case .modelerKeepLevel: modeler?.toggleSweepHold()
        case .modelerPickMode:
            if let word = call.word("mode") { modeler?.setPickMode(ModelerPickKind(rawValue: word)) }
            if let modeler, let box = Self.pickBox(call) {
                // The box is Select's, as a person's drag is.
                if modeler.session.tool != .select { modeler.setTool(.select) }
                let pane = modeler.activePane
                let size = modeler.stage?.size(of: pane) ?? CGSize(width: 1000, height: 800)
                let change: ModelerPickChange = switch call.word("change") {
                case "add": .add
                case "remove": .remove
                case "toggle": .toggle
                default: .replace
                }
                modeler.dragPickBox(pane: pane, from: box.from, to: box.to, size: size, change)
                modeler.endPickBox()
            }
        case .modelerUnits:
            guard let unit = call.word("unit").flatMap(ModelerUnit.init(rawValue:)) ?? (call.amount("precision") != nil ? modelerView.units.unit : nil) else { break }
            let precision = call.amount("precision").map { Int($0.rounded()) }
            changeModelerView { view in
                let switched = view.units.switched(to: unit)
                view.units = ModelerUnits(unit, precision: precision ?? switched.precision)
            }
        case .modelerView:
            guard let modeler, let name = call.word("view") else { break }
            if let standard = ModelerStandardView(named: name) { modeler.show(standard) } else { modeler.showSaved(named: name) }
        case .modelerProjection:
            guard let modeler else { break }
            if let degrees = call.amount("fieldOfView") { modeler.setFieldOfView(degrees) }
            switch call.word("projection")?.lowercased() {
            case "perspective"?: modeler.setParallel(false)
            case "parallel"?, "orthographic"?: modeler.setParallel(true)
            case nil where call.amount("fieldOfView") == nil: modeler.setParallel(!modeler.isParallel)
            default: break
            }
        case .modelerFrameAll: modeler?.frameAll()
        case .modelerFrameSelection: modeler?.frameSelection()
        case .modelerLayout:
            guard let modeler else { break }
            if let pane = Self.modelerPane(call) { modeler.activate(pane) }
            let layout = call.word("layout").flatMap(ModelerLayout.init(named:))
            if layout != nil || Self.modelerPane(call) == nil {
                changeModelerView { view in
                    if let layout { view.layout = layout } else { view.toggleLayout() }
                }
            }
        case .modelerSaveView:
            // From the menu, no name: the sheet asks for one.
            if let name = call.word("name") { modeler?.saveView(named: name) } else { modeler?.isNamingView = true }
        case .remove3DExtrusion: removeExtrusionFromSelectedLayer()
        case .showInDevice: if let kind = call.word("device").flatMap(DeviceKind.init(rawValue:)) { showSelectedLayerInDevice(kind) }
        case .removeFromDevice: removeSelectedLayerFromDevice()
        case .sitOnFloor: place(.sitOnFloor)
        case .frameToFit: place(.frameToFit)
        case .putOnFace:
            if call.word("face") == "none" { takePickedOffFaces() }
            else if let face = call.word("face").flatMap(SolidFace.init(rawValue:)) { putPickedOnFace(face) }
        case .newLayerViaCopy: newLayerViaCopy()
        case .newLayerViaCut: newLayerViaCut()
        case .blurBehindSelection: blurBehindSelection()
        case .duplicateLayer: duplicateSelectedLayers()
        case .mirrorAcrossCenter: mirrorSelectionAcrossCenter()
        case .centerOnArtboard: centerSelectionOnArtboard()
        case .selectPixels: if let id = selectedLayerID { selectLayerPixels(id: id) }
        case .putOnTimeline: if let id = selectedLayerID { putLayerOnTimeline(id) }
        case .copyLook: copyLook()
        case .pasteLook: pasteLook()
        case .mergeDown: mergeDown()
        case .combineShapes:
            if let operation = call.word("operation").flatMap(PathCombine.Operation.init(rawValue:)) {
                combineSelection(operation)
            }
        case .union: unionSelection()
        case .outlineStroke: outlineSelectionStroke()
        case .separateIntoLayers: if let id = selectedLayerID { separateIntoLayers(id: id) }
        case .rebuildAsPieces: if let id = selectedLayerID { rebuildAsPieces(id: id) }
        case .pullApart: pullApart()
        case .pullOut: pullOut()
        case .liftOut: liftOut()
        case .composeShot:
            if let kind = call.word("composition").flatMap(ShotComposition.init(rawValue:)) {
                composeShot(kind, lastingMS: call.amount("lasting").map { Int(($0 * 1000).rounded()) })
            }
        case .clickIt:
            clickIt(neighbours: call.word("neighbours").flatMap(ClickNeighbours.init(rawValue:)) ?? .vanish)
        case .putBackTogether: putBackTogether()
        case .simplifyPieces: simplifyPieces()
        case .turnIntoText: turnIntoTextForSelection()
        case .arrangeInCollage: arrangeSelectionAsCollage()
        case .newCollageLayer: newEmptyCollageLayer()
        // In the modelling view, SketchUp's Make Group on the model's parts.
        case .group: if let modeler { modeler.makeGroup() } else { groupSelection() }
        case .ungroup: if let modeler { modeler.ungroup() } else { ungroupSelection() }
        case .stackSelection: stackSelection(.stack)
        case .gridSelection: stackSelection(.grid)
        case .frameSelection: frameSelection()
        // In the modelling view, on the model's parts picked whole.
        case .makeComponent: if let modeler { modeler.makeComponent() } else { makeComponent() }
        case .makeUnique: if let modeler { modeler.makeUnique() } else { detachInstance() }
        case .align:
            if let edge = call.word("edge").flatMap(LayerAlignment.init(rawValue:)) { alignSelection(edge) }
        case .spaceEvenly:
            if let axis = call.word("axis").flatMap(LayerDistribution.init(rawValue:)) { distributeSelection(axis) }
        case .bringToFront: restackSelectedLayers(.toFront)
        case .bringForward: restackSelectedLayers(.forward)
        case .sendBackward: restackSelectedLayers(.backward)
        case .sendToBack: restackSelectedLayers(.toBack)
        case .deleteLayer: deleteSelectedLayers()
        case .renameLayer:
            if let name = call.word("name"), let id = selectedLayerID { renameLayer(id: id, to: name) }
            else { renameLayerInHand() }
        case .lockLayer: if let id = selectedLayerID { toggleLayerLock(id: id) }
        case .showColumns: toggleFrameColumns()
        case .addEffect: if let kind = call.word("kind").flatMap(AddableEffect.init(rawValue:)) { addEffect(kind) }
        case .addSavedEffect: if let style = savedEffect(named: call.word("style")) { addEffectStyle(styleID: style.id) }
        case .removeEffect: if let row = effectRow(call.integer("index")) { removeEffect(row: row) }
        case .burstAtPlayhead: toggleBurstAtPlayhead()
        case .setArrowStyle:
            if let style = call.word("style").flatMap(ArrowStyle.init(rawValue:)) { setArrowStyle(ids: pickedArrowIDs, style) }
        case .reshuffleArrows: reshuffleArrows(ids: pickedArrowIDs)
        case .straightenArrows: straightenArrows(ids: pickedArrowIDs)
        case .turnIntoPath: turnSelectionIntoPath()
        case .putTextOnPath: putSelectionTextOnPath()
        case .turnIntoPicture: rasterizeSelection()
        case .bringIntoView: bringSelectionIntoView()
        case .fillTheStack: toggleFillsTheFlow()
        case .surfaceBehind: toggleSurface()
        case .inFrontOfTheRest: toggleFloating()
        case .newFrame:
            if let width = call.amount("width"), let height = call.amount("height") {
                addFrameInView(size: CGSize(width: width.rounded(), height: height.rounded()))
            } else {
                isNewFrameDialogPresented = true
            }
        case .addVariant:
            _ = addComponentVersion()
            // The new variant's name opens for a person to type over; an
            // agent named nothing, and that field would land a step of its own.
            if agentIsRunning { componentVersionAwaitingName = nil }
        case .applyToOtherVersions: applyToOtherComponentVersions()
        case .makeAlternatives: makeChoice()
        case .editOriginal: editPickedOriginal()
        case .doneEditingOriginal: finishEditingOriginal()
        case .reset3DRotation: resetSpaceRotation()
        case .bringNearer: pushDepth(nearer: true)
        case .sendFurther: pushDepth(nearer: false)
        case .focusOnThis: if let id = selectedLayerID { focusOn(layer: id) }
        case .pullFocusToThis: if let id = selectedLayerID { pullFocus(to: id) }
        case .followWithFocus: if let id = selectedLayerID { toggleFollowFocus(id) }
        // Measure
        case .showAllMeasurements: setAllMeasurementsVisible(true)
        case .hideAllMeasurements: setAllMeasurementsVisible(false)
        case .clearMeasurements: clearAllMeasurements()
        case .copySpecList: copyMeasureSpecList()
        case .copyMeasurements: copySelectedMeasurements()
        // View
        case .zoomIn: if let modeler { modeler.zoom(in: true) } else { zoomIn() }
        case .zoomOut: if let modeler { modeler.zoom(in: false) } else { zoomOut() }
        // While modelling, Zoom to Fit's row is Frame All.
        case .zoomToFit: if let modeler { modeler.frameAll() } else { zoomToFit() }
        case .actualSize: zoomToActualSize()
        case .zoomTimelineToFit: fitTimeline()
        case .compactTracks: resetTimelineRows()
        case .captionSafeAreas: toggleSafeAreas()
        case .resetCamera: resetCamera()
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func canRun(_ call: AppCommandCall) -> Bool {
        let hasDocument = document != nil
        let timed = documentHasTime
        let track = trackInHand
        let placed = placedLayerInHand
        let word = captionWordInHand
        switch call.id {
        case .playPause: return timed || isKeyedPicture
        case .playBackward, .playForward: return timed
        case .playFaster: return timed && PlaybackSpeed.faster(than: playbackSpeedNow) != playbackSpeedNow
        case .playSlower: return timed && PlaybackSpeed.slower(than: playbackSpeedNow) != playbackSpeedNow
        case .playInToOut: return canPlayInToOut
        case .stop: return isDocumentPlaying
        case .goToPreviousEdit: return canGoToEditPoint(forward: false)
        case .goToNextEdit: return canGoToEditPoint(forward: true)
        case .addMarker, .setIn, .setOut: return timed
        case .markClip: return canMarkClipAtPlayhead
        case .goToIn, .clearIn: return document?.markInMS != nil
        case .goToOut, .clearOut: return document?.markOutMS != nil
        case .clearInAndOut: return canClearMarkInOut
        case .goToNextMarker: return canGoToMarker(forward: true)
        case .goToPreviousMarker: return canGoToMarker(forward: false)
        case .removeMarker, .markAsDrop: return markerAtPlayhead != nil
        case .clearAllMarkers: return !(document?.markers.isEmpty ?? true)
        case .extract, .lift: return canTakeOutMarkedStretch
        case .splitAtRangeEdges: return trackRangeHeld != nil ? canSplitTrackRangeEdges : canSplitAtRangeEdges
        case .mergeIntoOneClip: return canMergeRange
        case .addCaptionsForRange: return canAddCaptionsInRange
        case .splitEverythingAtPlayhead: return canSplitEverythingAtPlayhead
        case .cutOnEveryBeat: return canCutOnMusic(every: .beat)
        case .cutOnEveryBar: return canCutOnMusic(every: .bar)
        case .preview: return showsPreviewButton
        case .timecode: return documentHasTime
        case .snapInTimeline, .addVideoTrack, .addAudioTrack, .addCaptionsTrack: return timed
        case .addTrackAbove, .addTrackBelow, .soloTrack, .lockTrack, .deleteTrack: return track != nil
        case .muteTrack: return track?.kind == .audio
        case .muteSound, .soloSound, .deleteSound: return track.map { trackHasClipSound($0.id) } ?? false
        case .hideTrack: return track != nil && track?.kind != .audio
        case .groupTrack: return track != nil && track?.groupID == nil
        case .ungroupTracks: return track?.groupID != nil
        case .deleteEmptyTracks: return hasEmptyTracks
        case .addCaptions: return !isWritingCaptions && canWriteCaptions
        case .cancelCaptions: return isWritingCaptions
        case .captionsLater, .captionsEarlier: return canNudgeCaptions
        case .clearCaptions: return canClearCaptions
        case .resetCaptions: return canResetCaptions
        case .revertToOriginal: return canRevertToOriginal
        case .exportCaptions: return canExportCaptions
        case .renameTrack: return track != nil && call.word("name").map { !$0.isEmpty } != false
        case .section:
            guard let operation = call.word("operation").flatMap(SectionOperation.init(rawValue:)) else {
                return rangeSection != nil && call.options.isEmpty
            }
            return canDoSection(operation, db: call.integer("db"), percent: call.integer("percent"))
        case .editCaptionWord: return word != nil
        case .splitCaptionWord: return (word.flatMap { captionWord($0) }?.text.count ?? 0) >= 2
        case .mergeCaptionWord: return word.map { canMergeCaptionWord($0) } ?? false
        case .deleteCaptionWord, .moveWordToNextLine, .playFromWord, .goToCaptionStart: return word != nil
        case .moveWordToPreviousLine: return word.map { canMoveCaptionWordToPreviousLine($0) } ?? false
        case .joinWithNextLine: return word.map { canJoinCaptionWithNextLine($0.cueID) } ?? false
        case .splitAtPlayhead: return canSplitClipAtPlayhead
        case .delete: return canDeleteWhatIsInHand
        case .rippleDelete: return canRippleDeleteInHand
        case .rippleTrimStart: return canRippleTrimToPlayhead(.start)
        case .rippleTrimEnd: return canRippleTrimToPlayhead(.end)
        case .nudgeEarlier, .nudgeLater: return canNudgeClips
        case .breakApart: return canBreakApartInHand
        case .repeatPiece: return pieceToRepeat != nil
        case .selectForward: return clipInHandID != nil
        case .hideClickAtPlayhead: return clickAtPlayhead != nil
        case .nextClick: return nextClickMS != nil
        case .showClickEffects: return clickEffectClip.map { hasClicksToShow(onClip: $0.id) } ?? false
        case .addZoom: return clipToAddZoom(atMS: documentTimeMS) != nil
        case .suggestZooms: return clipToSuggestZooms.map { canSuggestZooms(onClip: $0) } ?? false
        case .renameClip: return clipInHandID != nil && call.word("name").map { !$0.isEmpty } != false
        case .addClick: return clipToAddClickTo != nil
        case .followCursor: return !pickedZooms.isEmpty && canFollowCursor(pickedZooms)
        case .setZoomAmount, .deleteZoom: return !pickedZooms.isEmpty
        case .addMediaAtPlayhead: return timed
        case .insertTitle:
            guard canInsertTitle else { return false }
            return call.options.isEmpty || titlePreset(call) != nil
        case .addColorGrade, .addLook: return canAddColorGrade
        case .addPointerClick: return canAddPointerClick
        case .addPointerFromClicks: return pointerClickClip(call).map(canAddPointerFromClicks) ?? false
        case .saveTitlePreset: return titlePresetLayerInHand != nil && call.word("name").map { !$0.isEmpty } != false
        case .exportSound: return documentHasAudio
        case .makeMusic: return canMakeMusic
        case .freezeFrame:
            return canHoldFrameAtPlayhead || (clipInHandID != nil && clipPieceInHandPiece?.isHeld == true)
        case .showPicture: return hiddenPictureInHand != nil
        case .setSpeed: return call.integer("percent").map { canSetClipSpeed($0) } ?? (clipSpeedInHand != nil)
        case .addSpeedStop: return canAddSpeedStopInHand
        case .deleteSpeedStop: return canDeleteSpeedStopInHand
        case .resetRamp: return canResetRampInHand
        case .punchIn: return canPunchIn
        case .pullBackOut: return canPullBackOut
        case .resetReframe: return canResetReframe
        case .setFade:
            guard let layer = pictureFadeLayerInHand,
                  let end = call.word("end").flatMap(FadeEnd.init(rawValue:)),
                  let ms = call.integer("milliseconds") else { return pictureFadeLayerInHand != nil && call.options.isEmpty }
            return pictureFadeStops(end, layer: layer).contains(ms)
        case .fadeInAndOut: return !pictureFadeTargetsInHand.isEmpty
        case .setTransition:
            guard canWorkWithClipTransitions else { return false }
            guard let kind = call.word("kind").flatMap(ClipTransitionKind.init(rawValue:)) else {
                return call.options.isEmpty && cutInHand != nil
            }
            return cutInHand?.cut.canAfford(kind) ?? false
        case .hardCut: return cutInHand?.cut.transition != nil
        case .resetTransitionLength: return canResetClipTransitionLength
        case .setTransitionLength:
            guard cutInHand?.cut.drawnTransition != nil else { return false }
            return call.integer("milliseconds").map { clipTransitionLengthOffers.contains($0) } ?? call.options.isEmpty
        case .setTransitionCurve:
            guard cutInHand?.cut.drawnTransition != nil else { return false }
            return call.word("curve").map { transitionCurve(named: $0) != nil } ?? true
        case .applyTransitionToEveryCut: return canWorkWithClipTransitions
        case .setDefaultTransition:
            return canWorkWithClipTransitions && defaultTransitionKind != transitionKindInHand
        case .applyDefaultTransition: return canApplyDefaultTransition()
        case .expandCut: return canExpandCut
        case .rollEditToPlayhead: return canRollCutInHand
        case .joinThroughEdit: return canJoinThroughEditInHand
        case .detachAudio: return canDetachSound
        case .reattachAudio: return canReattachSound
        case .flattenLevel: return !soundLevelInHand.points.isEmpty
        case .duckUnderSpeech: return soundLayerInHand.map { canDuckUnderSpeech($0.id) } ?? false
        case .normalizePeaks, .normalizeLoudness, .normalizeCleansNoise, .cleanNoise: return !soundIDsInHand.isEmpty
        case .resetGain:
            return soundIDsInHand.contains { (document?.layer(id: $0)?.soundLevel?.clipGainDB ?? 0) != 0 }
        case .replayTitle: return titleInHandID != nil
        case .startAtPlayhead: return placed.map { canStartPlacedLayerHere($0.id) } ?? false
        case .endAtPlayhead: return placed.map { canEndPlacedLayerHere($0.id) } ?? false
        case .animateIn, .animateOut: return placed.map { !isClipLocked($0.id) } ?? false
        case .goToNextKey: return canGoToKey(forward: true)
        case .goToPreviousKey: return canGoToKey(forward: false)
        case .keyAtPlayhead: return canKeyAtPlayhead
        case .curveThePath: return motionPathShape != nil
        case .removeKeyAtPlayhead: return canRemoveKeyAtPlayhead
        case .selectAllKeys: return canSelectAllKeys
        case .setEasing:
            guard betweenKeysCurve != nil else { return false }
            return call.word("curve").map { easingCurve(named: $0) != nil } ?? true
        case .straightenStretch: return curvedStretchInHand != nil
        case .animateProperty:
            guard let layer = layerToAnimate, !isClipLocked(layer.id), !animateGroups(layerID: layer.id).isEmpty else {
                return false
            }
            return call.word("property").map { propertyToAnimate(named: $0) != nil } ?? true
        case .stopAnimating: return propertyAnimating(named: call.word("property")) != nil
        case .save: return saveAffordance.isSaveEnabled && !saveAsksWhere
        case .saveAs: return document != nil && call.word("path").map(Self.isProjectPath) == true
        case .importMedia: return canImportMedia
        case .resizeImage, .canvasSize, .newFrame: return hasDocument
        case .cut, .copy, .paste: return hasDocument
        case .copyMerged, .copyMergedWithBackground: return hasDocument
        case .copySVG: return canCopySVG(around: pickedLayerID)
        case .previewWebPage: return canPreviewWebPage(around: pickedLayerID)
        case .copyVideo, .copyAsGIF: return canCopyVideo
        case .selectAll, .newLayer, .newCollageLayer, .newProp: return hasDocument
        case .new3DLayerFromFile: return hasDocument && Experiments.shared.droppingMedia
        case .new3DShape: return hasDocument
        case .new3DLayer: return hasDocument && Experiments.shared.modelerEnabled
        case .modelASolid: return hasDocument && Experiments.shared.modelerEnabled && modeler == nil
        case .modelerDisplay:
            return modeler != nil && call.word("mode").flatMap(ModelerDisplay.init(named:)) != nil
        case .modelerClay:
            return (modeler?.hasSculpt ?? false) && call.word("clay").flatMap(SculptClay.init(named:)) != nil
        case .modelerShowGrid, .modelerShowAxes, .modelerShowEdges, .modelerShowGroundShadow, .modelerShowGuides,
             .modelerShowBlueprints, .modelerHideRestOfModel, .modelerAddBlueprint:
            return modeler != nil
        case .modelerDelete: return modeler?.canDelete ?? false
        case .modelerDeleteGuides: return !(modeler?.session.guides.isEmpty ?? true)
        case .modelerDivide: return modeler?.session.pickedEdge != nil
        case .modelerMakeSharp: return modeler?.pickedSoftening != nil
        case .modelerUseView: return modeler?.layerID != nil
        case .modelerAddShape: return modeler != nil && call.word("kind").flatMap(ModelerStartShape.init(named:)) != nil
        case .modelerAddLamp: return modeler != nil && call.word("kind").flatMap(LampKind.init(named:)) != nil
        case .holdExposure: return document?.hasDaylight ?? false
        case .modelerPositionPattern: return modeler?.canPositionPattern ?? false
        case .modelerShell: return modeler?.session.shellFaces != nil
        case .modelerEditPart, .modelerShowOnlyThis, .modelerSetHinge:
            guard let modeler, let id = modeler.commandPart(call.word("part")) else { return false }
            return modeler.partTree.isEditable(id) || call.id == .modelerShowOnlyThis
        case .modelerCutPanel: return modeler?.session.canAsk(.cutPanel) ?? false
        case .modelerSoftenEdge: return modeler?.session.canAsk(.soften) ?? false
        case .modelerThicken: return modeler?.session.canAsk(.thicken) ?? false
        case .modelerBrush: return modeler != nil && (call.options.isEmpty || call.word("brush").flatMap(SculptTool.named) != nil)
        case .modelerMakeSkin: return modeler?.sculpting.canMakeSkin ?? false
        case .modelerSymmetry: return modeler?.sculpting.isActive ?? false
        case .modelerCopySide: return modeler?.sculpting.canCopySide ?? false
        case .modelerRemesh: return modeler?.sculpting.canRemesh ?? false
        case .modelerRegion:
            guard let sculpting = modeler?.sculpting else { return false }
            return call.word("change").flatMap(SculptRegionWord.init(rawValue:)).map(sculpting.can) ?? !sculpting.regionList.isEmpty
        case .modelerMask, .modelerExtract: return modeler?.sculpting.isMasked ?? false
        case .modelerBlend: return modeler?.canBlend(turning: call.word("turn") != nil) ?? false
        case .modelerLeaveCopy, .modelerLeaveOutline: return modeler != nil
        case .modelerReverseFaces: return modeler?.reversibleFace != nil
        case .modelerPickWholeSolid: return modeler?.session.picks.isEmpty == false
        case .modelerSurface, .modelerTrim, .modelerJoin, .modelerSeparate, .modelerMeet, .modelerPutPanelsBack,
             .modelerSolidFromSections, .modelerKeepSectionHeight, .modelerRemoveTrim, .modelerRemoveCut, .modelerKeepOnlyPanel:
            guard let command = Self.skinCommand(call) ?? (call.id == .modelerMeet ? .meetTangent : nil) else { return false }
            return modeler?.session.suits(command) ?? false
        case .modelerMakeSmooth where modeler?.session.suits(.makeSmooth) == true: return true
        case .modelerMakeSmooth, .modelerExtrude, .modelerInset, .modelerMerge, .modelerDissolve, .modelerBridge,
             .modelerCrease, .modelerLoopCut, .modelerSlide:
            guard let command = Self.cageCommand(call.id) else { return false }
            return modeler?.session.cageCommand(command) != nil
        case .modelerSmoothness:
            return modeler?.session.cageLevelsStep(view: 2, render: nil) != nil
        case .modelerRoundCorners: return modeler != nil
        case .modelerKeepLevel: return modeler != nil
        case .modelerUnits:
            guard modeler != nil else { return false }
            if let word = call.word("unit") { return ModelerUnit(rawValue: word) != nil }
            return call.amount("precision") != nil
        case .modelerPickMode:
            guard modeler != nil else { return false }
            let named = ["fromX", "fromY", "toX", "toY"].filter { call.amount($0) != nil }.count
            guard named == 0 || named == 4 else { return false }
            if let word = call.word("change"), !["replace", "add", "remove", "toggle"].contains(word) { return false }
            guard let word = call.word("mode") else { return named == 4 }
            return word == "any" || ModelerPickKind(rawValue: word) != nil
        case .modelerView:
            guard let modeler, let name = call.word("view") else { return false }
            return ModelerStandardView(named: name) != nil
                || modeler.layerID.flatMap { modelerView.savedView(named: name, for: $0, picture: modeler.pictureCamera) } != nil
        case .modelerProjection, .modelerFrameAll: return modeler != nil
        case .modelerLayout:
            guard modeler != nil else { return false }
            let named = call.word("viewport") != nil || call.integer("viewport") != nil
            return (!named || Self.modelerPane(call) != nil)
                && (call.word("layout") == nil || call.word("layout").flatMap(ModelerLayout.init(named:)) != nil)
        case .modelerFrameSelection: return modeler?.hasPick ?? false
        case .modelerSaveView: return modeler?.layerID != nil
        case .new3DExtrusion: return Experiments.shared.droppingMedia && canExtrudeSelectedLayer
        case .remove3DExtrusion: return Experiments.shared.droppingMedia && selectedLayerIsExtruded
        case .showInDevice: return Experiments.shared.droppingMedia && canShowSelectedLayerInDevice
        case .removeFromDevice: return Experiments.shared.droppingMedia && selectedLayerIsInDevice
        case .putOnFace: return canPutPickedOnFace
        case .sitOnFloor, .frameToFit: return !placeableSolids().isEmpty
        case .swapFillColors: return true
        case .flipHorizontal, .flipVertical: return canFlipSelection
        case .skew, .distort, .keystone: return canReshapePicked
        case .turnIn3D: return canTurnPickedIn3D
        case .resetSize: return canResetTransform(.size)
        case .resetSkewAndDistort: return canResetTransform(.reshape)
        case .reset3D: return canResetTransform(.space)
        case .resetAllTransforms: return canResetTransform(.all)
        case .deselect, .invertSelection, .blurBehindSelection: return selection != nil
        case .fillWithForeground, .fillWithBackground: return canFillWithFillColors
        case .newLayerViaCopy: return selection != nil || hasLayerSelection
        case .newLayerViaCut: return canCutSelectionToLayer
        case .duplicateLayer, .bringToFront, .bringForward, .sendBackward, .sendToBack: return hasLayerSelection
        case .mirrorAcrossCenter: return canMirrorSelectionAcrossCenter
        case .centerOnArtboard: return canCenterSelectionOnArtboard
        case .selectPixels: return selectedLayerID != nil
        case .putOnTimeline: return selectedLayerID.map { canPutOnTimeline($0) } ?? false
        case .copyLook: return canCopyLook
        case .pasteLook: return canPasteLook
        case .mergeDown: return canMergeDown
        case .combineShapes: return canCombineSelection
        case .union: return canUnionSelection
        case .outlineStroke: return canOutlineSelectionStroke
        case .separateIntoLayers: return selectedLayerID.map { canSeparateIntoLayers(id: $0) } ?? false
        case .rebuildAsPieces: return selectedLayerID.map { canRebuildAsPieces(id: $0) } ?? false
        case .pullApart: return canPullApart
        case .pullOut: return canPullOut
        case .liftOut: return canLiftOut
        case .composeShot:
            guard let kind = call.word("composition").flatMap(ShotComposition.init(rawValue:)) else {
                return call.options.isEmpty && canComposeAnyShot
            }
            return canComposeShot(kind)
        case .clickIt: return canClickIt
        case .putBackTogether: return canPutBackTogether
        case .simplifyPieces: return canSimplifyPieces
        case .turnIntoText: return canTurnIntoTextSelection
        case .arrangeInCollage: return canArrangeCollage
        case .group: return modeler.map(\.canMakeGroup) ?? canGroupSelection
        case .ungroup: return modeler.map(\.canUngroup) ?? canUngroupSelection
        case .stackSelection, .gridSelection: return canStackSelection
        case .frameSelection: return canFrameSelection
        case .makeComponent: return modeler.map(\.canMakeComponent) ?? canMakeComponent
        case .makeUnique: return modeler.map(\.canMakeUnique) ?? canDetachInstance
        case .align:
            return call.word("edge").flatMap(LayerAlignment.init(rawValue:)).map { canAlignSelection($0) }
                ?? canAlignSelection
        case .spaceEvenly: return canDistributeSelection
        case .deleteLayer: return canDeleteSelectedLayers
        case .renameLayer: return selectedLayerID != nil && call.word("name").map { !$0.isEmpty } != false
        case .lockLayer: return selectedLayerID != nil
        case .showColumns: return columnsTargetFrameID != nil
        case .addEffect:
            guard hasRestylableSelection else { return false }
            guard let kind = call.word("kind").flatMap(AddableEffect.init(rawValue:)) else { return call.options.isEmpty }
            return addableEffects.contains(kind) && canAddEffect(kind)
        case .addSavedEffect:
            guard hasRestylableSelection, !namedEffectStyles.isEmpty else { return false }
            return call.word("style").map { savedEffect(named: $0) != nil } ?? true
        case .removeEffect:
            guard hasRestylableSelection, !layerEffectRows.isEmpty else { return false }
            return call.integer("index").map { effectRow($0) != nil } ?? true
        case .burstAtPlayhead: return canBurstAtPlayhead
        case .setArrowStyle: return !pickedArrowIDs.isEmpty
        case .reshuffleArrows: return !reshufflableArrows(pickedArrowIDs).isEmpty
        case .straightenArrows: return !straightenableArrows(pickedArrowIDs).isEmpty
        case .turnIntoPath: return canTurnSelectionIntoPath
        case .putTextOnPath: return canPutTextOnPath
        case .turnIntoPicture: return canRasterizeSelection
        case .bringIntoView: return canBringSelectionIntoView
        case .fillTheStack: return flowFillCommand.isEnabled
        case .surfaceBehind, .inFrontOfTheRest: return surfaceCommand.isEnabled
        case .addVariant: return canAddComponentVersion
        case .applyToOtherVersions: return canApplyToOtherComponentVersions
        case .makeAlternatives: return canMakeChoice
        case .editOriginal: return canEditPickedOriginal
        case .doneEditingOriginal: return isEditingOriginal
        case .reset3DRotation: return canResetSpaceRotation
        case .bringNearer, .sendFurther: return canPushDepth
        case .focusOnThis: return canFocusOnLayers && selectedLayerID != nil
        case .pullFocusToThis, .followWithFocus: return canFocusOnLayers && documentHasTime && selectedLayerID != nil
        case .showAllMeasurements: return visibleMeasurementCount != measurementCount
        case .hideAllMeasurements: return visibleMeasurementCount > 0
        case .clearMeasurements: return measurementCount > 0
        case .copySpecList: return visibleMeasurementCount > 0
        case .copyMeasurements: return !selectedMeasureLayerIDs.isEmpty
        case .zoomIn, .zoomOut, .zoomToFit, .actualSize: return hasDocument
        case .zoomTimelineToFit: return canFitTimeline
        case .compactTracks: return !timelineRowZoom.isCompact
        case .captionSafeAreas: return hasCaptions
        case .resetCamera: return canResetCamera
        }
    }

    // MARK: What the rows share

    /// The sounds the sound rows act on: the one in hand and the ones it is
    /// picked with.
    var soundIDsInHand: [UUID] {
        soundLayerInHand.map { soundLayers(actingOn: $0.id) } ?? []
    }

    /// Whether noise cleaning is on any of them, which turns Clean Noise into
    /// Remove Noise Cleaning.
    var soundInHandIsCleaned: Bool {
        soundIDsInHand.contains {
            document?.layer(id: $0)?.soundLevel?.noiseReduction != nil
                || document?.layer(id: $0)?.hasSectionNoiseCleaning == true
        }
    }

    /// What Add Zooms from Clicks acts on: the clip in hand, else the recording under
    /// the playhead.
    var clipToSuggestZooms: UUID? { clipInHandID ?? clipToAddZoom(atMS: documentTimeMS) }

    private func transitionCurve(named name: String?) -> EasingCurve? {
        guard let name else { return nil }
        return EasingCurve.named.prefix(EasingCurve.standardCount).first { $0.title == name }
    }

    // MARK: ⌫ on the timeline

    /// What ⌫ takes on the timeline, in the order it looks: keys (or points on
    /// a sound's line) picked on a lane, a transition, a range's section of a
    /// clip, a range on the ruler, a range on some tracks or pieces a box
    /// picked, a gap, else the piece in hand. The Clip menu's ⌫ row is titled
    /// from it.
    enum DeleteInHand {
        case points, keys, transition, section, range, trackRange, pieces, gap, piece
    }

    var deleteInHand: DeleteInHand {
        let keysPicked = canDeletePickedKeys
        let rangeHeld = rulerRangeHeld != nil
        let trackHeld = !rangeHeld && (trackRangeHeld != nil || timelinePicksHeld != nil)
        let gapHeld = !rangeHeld && !trackHeld && timelineGapHeld != nil
        if keysPicked { return canDeletePickedSoundPoints ? .points : .keys }
        if !rangeHeld && !trackHeld && !gapHeld && transitionHeldForDelete != nil { return .transition }
        if sectionTakesTheDelete { return .section }
        if rangeHeld { return .range }
        if trackHeld { return trackRangeHeld != nil ? .trackRange : .pieces }
        if gapHeld { return .gap }
        return .piece
    }

    var canDeleteWhatIsInHand: Bool {
        guard documentHasTime else { return false }
        switch deleteInHand {
        case .points, .keys, .transition, .section: return true
        case .range: return canTakeOutMarkedStretch || canDeleteClipPieceInHand
        case .trackRange, .pieces: return canTakeOutTrackThing || canDeleteClipPieceInHand
        case .gap: return canCloseGapInHand || canDeleteClipPieceInHand
        case .piece: return canDeleteClipPieceInHand
        }
    }

    func deleteWhatIsInHand() {
        switch deleteInHand {
        case .points, .keys: deletePickedKeys()
        case .transition: _ = deleteTransitionInHand()
        case .section: deleteRangeSection()
        case .range: liftMarkedStretch()
        case .trackRange, .pieces: liftTrackThing()
        case .gap: closeGapInHand()
        case .piece: deleteClipPieceInHand()
        }
    }
}
