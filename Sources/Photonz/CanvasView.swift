import AppKit
import PhotonzCore
import PhotonzRender
import SwiftUI

/// Pre-rendered pieces for a cheap drag preview: the canvas composites
/// `sprite` over `underlay` in Core Animation, so per-mouse-move cost is pure
/// layer geometry — no Core Image.
struct DragPreview {
    let layerID: UUID
    /// The document composited with the dragged layer hidden.
    let underlay: CGImage
    /// The dragged layer rendered alone, padded by `padding` on every side.
    let sprite: CGImage
    /// What is drawn OVER the dragged layer, alone on a clear canvas the size
    /// of `underlay`, floated over the sprite so a layer that sits under
    /// another stays under it for the whole drag (`DragStackSplit`). Nil when
    /// nothing is drawn over it.
    var overlay: CGImage? = nil
    /// Document points of shadow/blur padding baked into the sprite.
    let padding: CGFloat
    let blendMode: PhotonzCore.BlendMode
}

/// The document canvas: a layer-backed NSView that draws the rendered composite
/// positioned by `Viewport`. All geometry decisions live in `Viewport`
/// (PhotonzCore, tested); this view only mirrors them into Core Animation.
struct CanvasView: NSViewRepresentable {
    let image: CGImage?
    /// What you can see, redrawn at the zoom you are seeing it through, so
    /// placed words stay as sharp as the ones being typed. Nil at or below 1:1,
    /// where the composite already has a pixel for every pixel.
    var crispTile: CrispTile?
    /// The camera `crispTile` was drawn for; it only shows while that is still
    /// where the camera is.
    var crispTileViewport: Viewport?
    let viewport: Viewport?
    let document: PhotonzDocument?
    let selection: SelectionRegion?
    /// True when the region came from a region tool (pixel semantics: ⌫
    /// erases the region); false for the arrow marquee (layer semantics).
    let selectionTargetsPixels: Bool
    /// Pending crop rect + aspect lock while the crop tool is active.
    let cropRect: CGRect?
    let cropAspect: CropAspect
    /// What the crop rect is confined to (canvas, or a layer's frame).
    let cropBounds: CGRect?
    /// The background fill, for the preview of space a canvas drag is adding.
    let backgroundFillHex: String
    let selectedLayerID: UUID?
    let selectedLayerFrame: CGRect?
    /// The group the pointer is inside, echoed from EditorState. Nil = the
    /// canvas. See `CanvasGroups.swift`.
    let groupContext: UUID?
    /// The marquee's multi-selection, echoed from EditorState.
    let multiSelectedLayerIDs: Set<UUID>
    /// The ring a clip pushed in past the frame wears instead of its box and
    /// handles when picked, echoed from EditorState (`EditorState.frameRings`).
    let frameRings: [UUID: CGRect]
    let dragPreview: DragPreview?
    let tool: Tool
    /// View mode (`ViewEditMode`): the canvas is a player's picture, so a
    /// press picks nothing and a double click goes full screen.
    var isWatching: Bool = false
    /// Preview (`ComponentPreview`): the page is being tried, so every press,
    /// move and key goes to `onPreview` and to nothing else.
    var isPreviewing: Bool = false
    var onPreview: (CanvasPreviewEvent) -> Void = { _ in }
    /// See `EditorState.captionCloseRequest`: each bump closes an open caption
    /// field with the tool kept.
    let captionCloseRequest: Int
    /// See `EditorState.typeInLayer`: each new token opens the inline field
    /// over that layer, for a caret asked for from outside a canvas click.
    let typeInLayer: EditorState.TypeInLayerRequest?
    /// See `EditorState.transformModeRequest`: each new token switches the
    /// picked layer's grips to that mode (Edit ▸ Transform ▸ Skew and friends).
    var transformModeRequest: EditorState.TransformModeRequest? = nil
    /// See `EditorState.transformResetSaid`: each new token puts its words on
    /// the tag under the selection for a moment.
    var transformResetSaid: EditorState.TransformResetSaid? = nil
    /// A reset row of the chip's right-click menu, on the layer it was opened
    /// over (`EditorState+TransformReset`).
    var onTransformReset: (TransformReset, UUID) -> Void = { _, _ in }
    /// Sit on Floor or Frame to Fit, off a 3D model's chip.
    var onPlaceSolid: (PlacementAction, UUID) -> Void = { _, _ in }
    /// Styled content the active tool draws (color/width from the style
    /// popover), so the drag preview matches what commit will rasterize.
    let annotationContent: AnnotationContent?
    /// What the Zoom Callout tool is set to draw (`next-callout-shape`), so the
    /// box you drag out previews and flies in the shape that lands.
    let calloutShape: ZoomCalloutShape
    let calloutMagnification: CGFloat
    /// How strongly the next magnifier tints the band between its leader
    /// lines, so the band fades in with the lines as it flies.
    let calloutFillOpacity: CGFloat
    /// Whether the Lens tool in hand is set to Magnify (Next, `LensKind`).
    let lensMagnifies: Bool
    /// The non-destructive style a freshly drawn shape inherits (border, corner
    /// radius…). The live preview needs it because a shape's visible outline can
    /// live in the LAYER border (rectangles) instead of the annotation's own
    /// stroke — without it, an outline-only rectangle draft looks empty.
    let annotationStyle: LayerStyle?
    /// Current text style (string empty); the inline editor mirrors it so the
    /// draft matches what commit will rasterize.
    let textContent: TextContent?
    /// The active measure tool's style, mirrored into the in-flight preview.
    let measureContent: MeasureContent?
    /// What the Measure tool does when you click (Next): the two-point caliper,
    /// the element under the pointer, the gap under the pointer, or an
    /// alignment guide. Only Size and Gap draw anything before you click.
    let measureToolMode: MeasureToolMode
    /// Which rung of the detected element ladder Size mode shows, moved by
    /// `[` and `]`.
    let measureCandidateLevel: Int
    /// The Measure tool's Snap option (Next flag `next-measure-center-snap`):
    /// measure points also magnetize to element/gap centers, not just edges.
    let measureSnapsToCenters: Bool
    /// Detected UI edges for snapping measure corners (empty unless a measure is
    /// active/selected).
    let edgeMap: EdgeMap
    /// The same analysis's brightness field: element detection walks it to find
    /// how far each boundary runs, which is what tells a settings row from the
    /// card around it. Empty until the sweep lands.
    let lumaField: LumaField
    let onViewSizeChange: (CGSize) -> Void
    let onViewportChange: (Viewport) -> Void
    /// (region, captureLayers): capture is true for the arrow tool's marquee
    /// (which doubles as rubber-band layer selection), false for the region
    /// selection tools.
    let onSelectionChange: (SelectionRegion?, Bool, UUID?, String?) -> Void
    /// Magic-wand click: (document point, combine mode). Flood fill runs
    /// app-side (off-main) and lands via the `selection` prop.
    let onWandAt: (CGPoint, SelectionRegion.Mode) -> Void
    /// ⌫ with a pixel region: erase it (app-side decides erase vs BG-fill).
    let onDeleteRegion: () -> Void
    /// Select-tool drag inside a pixel region: lift and float the region's
    /// content (arg = ⌥, move a copy). Returns the floating content's doc
    /// frame, or nil when nothing under the region can be baked.
    let onRegionMoveBegin: (Bool) -> CGRect?
    /// Mouse-up: bake the floated content at start + delta (doc coords).
    let onRegionMoveCommit: (CGPoint) -> Void
    /// Esc / no movement: drop the float without touching the document.
    let onRegionMoveCancel: () -> Void
    let onCropRectChange: (CGRect) -> Void
    let onCropCommit: () -> Void
    let onSelectLayer: (UUID?) -> Void
    /// A click that resolved through the group walk: the layer it picked and
    /// the group it picked it inside.
    let onSelectLayerInGroup: (UUID?, UUID?) -> Void
    /// A double click on a separated label: read its words, then open them for
    /// typing. See `EditorState.readTheWordsThenType`.
    let onReadTheWordsThenType: (UUID) -> Void
    /// A double click on a modelled solid: step into the modelling view on it
    /// (`ModelerDoor`). True where it did.
    var onStepIntoModel: (UUID) -> Bool = { _ in false }
    /// A double click on the picture that may be on one word of a caption:
    /// true where it opened that word for typing (`EditorState+CaptionWords`).
    var onEditCaptionWord: (CGPoint) -> Bool = { _ in false }
    let onExtendSelection: (UUID) -> Void
    let onAddSweptLayers: (SelectionRegion, UUID?) -> Void
    /// A name typed on the canvas: the layer and what it is now called.
    let onRenameLayer: (UUID, String) -> Void
    /// A component's name typed on the canvas: the component and what it is now
    /// called. Separate from `onRenameLayer` because renaming a component is
    /// its own act, the one the Library tile and every copy read from.
    var onRenameComponent: (UUID, String) -> Void = { _, _ in }
    /// A version's name typed on the canvas: the component, the version, and
    /// what it is now called. A drawing that is one of several versions wears
    /// the version above it rather than the component's name, and the word on
    /// the canvas is always the word a double click opens.
    var onRenameComponentVersion: (UUID, UUID, String) -> Void = { _, _, _ in }
    /// Escape while inside a group: step out one level, leaving that group
    /// selected. Returns false at the top level, where Escape means what it
    /// always meant.
    let onExitGroup: () -> Bool
    var onLeaveOriginalSpace: () -> Bool = { false }
    /// A right click asking for a menu: told the layer it landed on (nil for
    /// bare picture) and the group it resolved inside, it hands back the rows
    /// the menu should carry. One call, because the aim and the rows have to be
    /// worked out in the same breath — the menu opens in this very event, and a
    /// menu built from an older aim is a menu about the wrong thing.
    /// The layer a right click was over, the group it was inside, and the
    /// document point it landed on.
    var canvasMenu: (UUID?, UUID?, CGPoint) -> [MenuRow] = { _, _, _ in [] }
    /// A click that landed on nothing. The Library needs it: a tile stays
    /// picked until something else is, and clicking past every layer is a
    /// person saying they are done with it, even though the canvas selection
    /// itself did not change (there was nothing selected to change).
    let onClickedNothing: () -> Void
    /// The icon frame the pointer came to rest in, or nil for a screen and for
    /// bare canvas. Sent only when the answer CHANGES, so a pointer crossing
    /// the canvas costs nothing above the hover work already being done.
    /// Read by the tool bar's Width row (`EditorState.pointerIconFrameID`).
    var onPointerIconFrameChange: (UUID?) -> Void = { _ in }
    let onDragBegin: (UUID) -> Void
    let onFramePreview: (UUID, CGRect) -> Void
    let onFrameCommit: (UUID, CGRect) -> Void
    /// A resize whose handle went past the side opposite: the frame, and the
    /// ways the layer is mirrored inside it.
    let onFlippedFramePreview: (UUID, CGRect, Set<FlipAxis>) -> Void
    let onFlippedFrameCommit: (UUID, CGRect, Set<FlipAxis>) -> Void
    /// A layer let go of at the end of a DRAG, as opposed to resized or nudged:
    /// the only move that can also change which screen holds it.
    var onDropCommit: (UUID, CGRect) -> Void = { _, _ in }
    /// A multi-selection dragged on the picture: where every layer it carries
    /// sits right now, and where they all land. Canvas coordinates. `dropped`
    /// is true for a real drag and false for an arrow-key nudge or an Esc, so
    /// only a drag can change which screen holds what it carried.
    var onMoveSelectionPreview: ([UUID: CGPoint]) -> Void = { _ in }
    var onMoveSelectionCommit: ([UUID: CGPoint], Bool) -> Void = { _, _ in }
    /// ⌥-drag: the originals stay and copies travel to these canvas origins.
    var onCopyDragPreview: ([UUID: CGPoint]) -> Void = { _ in }
    var onCopyDragCommit: ([UUID: CGPoint]) -> Void = { _ in }
    var onCopyDragCancel: () -> Void = { }
    let onTransformPreview: (UUID, LayerTransform) -> Void
    let onTransformCommit: (UUID, LayerTransform) -> Void
    let onAnnotationCommit: (CGPoint, CGPoint) -> Layer?
    let onAnnotationEndpointsCommit: (UUID, CGPoint, CGPoint) -> Void
    /// A bend handle let go: the arrow, the handle in document coordinates,
    /// and how near the straight line counts as straight.
    var onArrowBendCommit: (UUID, CGPoint, CGFloat) -> Void = { _, _, _ in }
    let onZoomCalloutCommit: (CGPoint, CGPoint) -> Void
    /// The frame tool's drag, in document coordinates. A drag that is really a
    /// click arrives with both points equal, and drops the last size used.
    let onFrameCreate: (CGPoint, CGPoint) -> Void
    /// A finished lens drag (Next, `next-lens`): the box a lens lands in.
    let onLensCreate: (CGPoint, CGPoint) -> Void
    /// The ink the Pen is armed with on the tool bar, echoed from EditorState
    /// so the path under your hand is drawn in the colour the one that lands
    /// will wear (`EditorState.armedPenPaint`).
    var penPaint: Paint = Paint(hex: PathContent.defaultColorHex)
    /// The weight the Pen is armed with, echoed from EditorState for the same
    /// reason as the ink: the draft under your hand is the weight that lands
    /// (`EditorState.armedPenStrokeWidth`).
    var penStrokeWidth: CGFloat = PathContent.defaultStrokeWidth
    /// Whether the Width and the ink were set by hand on the tool bar since
    /// the last path landed (`EditorState.penKeepsOwnWidth`).
    var penKeepsOwnWidth = false
    var penKeepsOwnInk = false
    /// Whether the weight the tool in hand is armed with is one somebody asked
    /// for, echoed from EditorState. A weight nobody chose is the one an icon
    /// frame is allowed to thin (`IconStrokeWeight`), and the draft under your
    /// hand has to be decided the same way the landing shape will be, or it
    /// jumps on release.
    var armedStrokeWidthIsChosen: Bool = false
    /// The brush the Brush is armed with and its colour, echoed from
    /// EditorState so the stroke under your hand is painted the way the one
    /// that lands will be (`EditorState.armedBrush`).
    var brushSettings = BrushSettings(medium: .charcoal)
    var brushColorHex = AnnotationStyles.defaultBrushColorHex
    /// A stroke finished with the Brush (Next, `next-brush`), in canvas
    /// points: one undo step.
    var onBrushStroke: (BrushStroke) -> Void = { _ in }
    /// A path finished with the Pen (Next, `next-pen`), in document
    /// coordinates: one layer, one undo step.
    let onPathCommit: (PathContent, IconLine?) -> Void
    /// What the Pen's chip under the canvas should say now, which changes as
    /// the path grows.
    let onPenHintChange: (String) -> Void
    /// A click on the first point that closing would have left flat, refused.
    /// Next reports it after the click (`next-notices-say-what-happened`),
    /// where the chip used to warn about it before.
    var onPenCloseRefused: () -> Void = {}
    /// A path being reshaped (Next, `next-reshape-a-path`): live while a point
    /// or a lever is under the hand, then once more on release, which is the
    /// one that becomes an undo step.
    let onPathPreview: (UUID, PathContent) -> Void
    let onPathEditCommit: (UUID, PathContent) -> Void
    /// What the chip should say while a path's points are showing, and nil
    /// when it should not be up at all.
    let onPathEditHintChange: (String?) -> Void
    /// The turn's pivot, and the four moments of dragging it.
    let motionPivot: MotionPivotHandle?
    let onMotionPivotBegin: () -> Void
    /// Hands the pointer over and answers where the pivot landed, which is
    /// the pointer itself unless a middle pulled it in.
    let onMotionPivotMove: (CGPoint) -> CGPoint
    let onMotionPivotCommit: () -> Void
    let onMotionPivotCancel: () -> Void
    /// The picked layer's path, and the moments of bending one stretch of it
    /// and of putting one back on its line (`CanvasMotionPath.swift`).
    let motionPath: MotionPathOnCanvas?
    let onMotionPathBendPreview: (UUID, Int, CGPoint) -> Void
    let onMotionPathBendCommit: () -> Void
    let onMotionPathBendCancel: () -> Void
    let onMotionPathStraighten: (UUID, Int) -> Void
    /// A key's circle clicked (Shift or Command adding it), and dragged.
    let onMotionPathKeyPick: (UUID, KeyRef, Bool) -> Void
    let onMotionPathKeyMovePreview: (UUID, Int, CGPoint) -> Void
    /// Space: watch it loop, or stop watching. Answered by the canvas rather
    /// than by a menu because the only other Space in the app belongs to the
    /// video transport, in a window this one never shares.
    let onMotionPlayToggle: () -> Void
    /// Whether there is anything to play, so Space is left alone in a still
    /// document rather than swallowed by a preview that cannot start.
    let canPlayMotion: Bool
    /// Space, ← and → in a document that HAS time: play or pause, and step a
    /// frame either way. It is the same Space the loop preview uses, answered
    /// first, because a document that finishes has a transport and a document
    /// that repeats has a loop and no document has both.
    let onDocumentPlayToggle: () -> Void
    let onDocumentStepFrames: (Int) -> Void
    /// A press on the picture: the canvas takes the keyboard back from the
    /// timeline (`EditorState+TimelineKeys`).
    let onCanvasPressed: () -> Void
    let documentHasTime: Bool
    /// Where the playhead is, in a document that has time. The chrome reads it
    /// to know whether the picked layer is on screen at all right now
    /// (`TitleTime.swift`).
    ///
    /// Asked for when the canvas needs it rather than handed in: handed in,
    /// every step of a playing clock built the canvas again, all of it, for a
    /// number its chrome reads only when it redraws, which every new picture
    /// makes it do anyway (`EditorState+PanelPlayhead`).
    let documentTimeMS: () -> Int
    /// Takes the canvas's way of putting a playing frame straight up, so a
    /// video playing goes past SwiftUI frame by frame
    /// (`EditorState.showPlayingPicture`).
    var registerPlayingPictures: ((@escaping (CGImage, IOSurfaceRef?, PhotonzDocument?) -> Bool) -> Void)?
    let onMeasureCommit: (CGPoint, CGPoint, MeasureMode, CGFloat?) -> Void
    let onMeasureEndpointPreview: (UUID, CGPoint, CGPoint, CGFloat, MeasureReadoutPlacement?) -> Void
    let onMeasureEndpointCommit: (UUID, CGPoint, CGPoint, CGFloat, MeasureReadoutPlacement?) -> Void
    let onMeasureEndpointCancel: () -> Void
    /// A corner dot pulled on the canvas: live while it moves, one undo step
    /// on release (`next-corner-handles`).
    let onCornerRadiiPreview: (UUID, CornerRadii) -> Void
    let onCornerRadiiCommit: (UUID, CornerRadii) -> Void
    var onSpaceTurnPreview: (UUID, LayerTurn3D) -> Void = { _, _ in }
    var onSpaceTurnCommit: (UUID, LayerTurn3D) -> Void = { _, _ in }
    /// Skew & distort in the hand: live while it moves, one undo step on release.
    var onReshapePreview: (UUID, LayerReshape?) -> Void = { _, _ in }
    var onReshapeCommit: (UUID, LayerReshape?) -> Void = { _, _ in }
    /// The camera's perspective scrubbed from the selection in 3D: live while
    /// it moves, one undo step on release (from, to). And the perspective
    /// pill's popover: asked open under the pill (its frame in view points)
    /// or closed (nil), and whether it is open (`PerspectivePopover`).
    var onPerspectivePreview: (Double) -> Void = { _ in }
    var onPerspectiveCommit: (Double, Double) -> Void = { _, _ in }
    var onPerspectivePopover: (CGRect?) -> Void = { _ in }
    var perspectivePopoverAnchor: CGRect? = nil
    var perspectivePreview: Double? = nil
    /// A transform starting on the canvas, or nil when the hand lets go;
    /// Escape asking the transform values to close; and whether they are open
    /// (`EditorState+TransformBar`).
    var onTransformGesture: (TransformBar.Gesture?) -> Void = { _ in }
    var onTransformBarEscape: () -> Bool = { false }
    var isTransformValuesOpen: () -> Bool = { false }
    /// A selected arrow's caption pill dragged to a spot: live, drop, Esc.
    let onCaptionPlacePreview: (UUID, CGPoint) -> Void
    let onCaptionPlaceCommit: (UUID, CGPoint) -> Void
    let onCaptionPlaceCancel: () -> Void
    /// Completed alignment-guide drag: (guide axis, cross-axis position,
    /// along-axis span), all in document coordinates.
    let onAlignmentCommit: (MeasureMode, CGFloat, ClosedRange<CGFloat>) -> Void
    /// Size mode's click: the element rect to turn into width + height
    /// calipers, plus the elements touching it, which the two readouts steer
    /// around so neither number reads as the neighbour's.
    let onElementSizeCommit: (CGRect, [CGRect]) -> Void
    /// Size mode's box found nothing wholly inside it and was measured as
    /// drawn: the app says so.
    let onSizeBoxKept: () -> Void
    /// Gap mode's click: the whitespace reading to turn into one caliper.
    let onGapCommit: (GapMeasurement) -> Void
    /// `[` / `]` moved Size mode's pick to a different rung.
    let onCandidateLevelChange: (Int) -> Void
    let onToolChange: (Tool) -> Void
    let onTextEditBegin: (UUID?) -> Void
    /// The shadows the words being typed will wear once placed (none unless
    /// they are a title), so the draft looks like what lands.
    let textDraftShadows: (UUID?, TextContent) -> [PhotonzCore.ShadowStyle]
    /// Typing over a piece of a copy went nowhere, and why. Nothing on screen
    /// would say so otherwise: the field simply would not open.
    let onWordingRefused: (ComponentPieceRefusal) -> Void
    let onTextCommit: (UUID?, CGPoint, String, CGFloat) -> Void
    let onTextCancel: () -> Void
    let onCaptionEditBegin: (UUID) -> Void
    /// (layer, draft, keepTool): keepTool is the press that starts the next arrow.
    let onCaptionCommit: (UUID, String, CaptionPlacement, Bool) -> Void
    let onCaptionCancel: () -> Void
    let onDeleteLayer: (UUID) -> Void
    let onDeleteLayers: ([UUID]) -> Void
    let onDropImageURL: (URL, CGPoint) -> Void
    /// A sound or a recording let go on the picture (`next-dropping-a-sound-or-
    /// a-video`), and what holding one over it would do.
    let onDropMediaURL: (URL, CGPoint?) -> Void
    let mediaDropAnswer: (URL) -> MediaDrop.Answer?
    let onDropComponent: (UUID, UUID?, CGPoint) -> Void
    /// A picture dragged off the Library's Media shelf, let go at a document
    /// point: the same picture again, never a second copy of it.
    let onDropDocumentImage: (UUID, CGPoint) -> Void
    /// A component drag moving across the canvas, so the row it is over can
    /// hold the room it would take open while the button is still down.
    let onComponentDragMoved: (UUID, UUID?, CGPoint) -> Void
    /// That drag left or landed: the room closes back up.
    let onComponentDragEnded: () -> Void
    /// The drawing a component off the shared shelf would arrive as, nil for
    /// one this document already holds (Next, `next-shared-library`). The
    /// outline in the air has to be the size of a thing that is not in the
    /// document yet.
    let arrivingComponentDrawing: (UUID) -> Layer?
    /// What a component let go at a document point would do in Edit
    /// Original's space, nil while the document itself is showing: the space
    /// takes a drop only on a drawing, so the air has to say so too.
    let originalSpaceDrop: (UUID, CGPoint) -> EditingSpaceDrop?
    /// The name of the component Edit Original's space is open on.
    let originalSpaceName: () -> String?
    /// A saved text style let go of on a piece of text (Next, `next-styles`).
    let onDropTextStyle: (UUID, [UUID]) -> Void
    let onDropImageURLIntoCollage: (URL, UUID, Int) -> Void
    let onAbsorbLayerIntoCollage: (UUID, UUID, Int) -> Void
    let onSwapCollageSlots: (UUID, Int, Int) -> Void
    let isCanvasSelected: Bool
    /// The canvas grid to draw, or nil for the canvas exactly as it was.
    let canvasGrid: CanvasGridSettings?
    /// Whether an icon frame draws the space an icon has to live inside
    /// (Next, `next-icon-frames`).
    let iconKeylines: Bool
    /// Whether a point in an icon lands on whole units (View ▸ Snap in Icons ▸
    /// Grid), which is what the dots on a ruled artboard's crossings say.
    let iconSnapsToUnits: Bool
    /// Where the grid counts from, in document points. It comes from the
    /// DOCUMENT, or from the marker being held while the grid is adjusted.
    let canvasGridOrigin: CGPoint
    /// The guides pinned onto this picture, drawn above everything and out of
    /// every export. They stay on screen when the grid is switched off.
    let canvasGuides: [CanvasGuide]
    /// Non-nil while the grid is being adjusted, and then the canvas belongs to
    /// the zero point and the guides: see `CanvasNSView.mouseDown`.
    let gridAdjust: CGPoint?
    /// The guide the mode is holding, drawn brighter than the rest.
    let selectedGuideID: UUID?
    let onGridOriginChange: (CGPoint) -> Void
    let onGridAdjustCommit: () -> Void
    let onGridAdjustCancel: () -> Void
    /// A click on a grid line while adjusting: pin a guide there.
    let onGuidePin: (CanvasGuideLine) -> Void
    /// A click on an existing guide: pick it up.
    let onGuideSelect: (UUID?) -> Void
    /// The held guide dragged onto another line.
    let onGuideMove: (CanvasGuideLine) -> Void
    /// Backspace with a guide held.
    let onGuideDelete: () -> Void
    let onCanvasResize: (CGSize, CanvasAnchor) -> Void
    let onFillAt: (CGPoint, UUID?, Bool) -> Void
    /// A click with the Component insert tool, at a document point.
    let onComponentPlace: (CGPoint) -> Void
    let onFillSelected: (Bool) -> Void
    let onClearBackground: () -> Void
    let onWindowChange: (NSWindow?) -> Void
    /// True between Add Click at Playhead and the click on the picture that
    /// says where it happened: the next press places it.
    var placingClick: Bool = false
    var onPlaceClick: (CGPoint) -> Void = { _ in }
    /// True between Somewhere else (or Y) and the press that puts the pivot
    /// down: the next press takes the pivot wherever it lands.
    var placingMotionPivot: Bool = false
    /// A picked zoom owns the picture (`EditorState+Zoom`): a press on its
    /// clip goes to the zoom first, to its box when the box is up.
    var zoomOwnsPicture: Bool = false
    var zoomBoxHit: (CGPoint) -> ZoomBoxHit? = { _ in nil }
    var zoomBoxInDocument: () -> CGRect? = { nil }
    var zoomFramesOnPress: (CGPoint) -> Bool = { _ in false }
    var onZoomBoxDown: (CGPoint) -> Bool = { _ in false }
    var onZoomBoxDrag: (CGPoint) -> Void = { _ in }
    var onZoomCornerLit: (ResizeHandle?) -> Void = { _ in }
    var onZoomBoxRelease: (CGPoint) -> Void = { _ in }
    var onZoomBoxEscape: () -> Bool = { false }

    func makeNSView(context: Context) -> CanvasNSView {
        let view = CanvasNSView()
        update(view)
        return view
    }

    func updateNSView(_ view: CanvasNSView, context: Context) {
        update(view)
        view.apply(image: image, viewport: viewport, document: document,
                   selection: selection, selectionTargetsPixels: selectionTargetsPixels,
                   cropRect: cropRect, cropAspect: cropAspect,
                   cropBounds: cropBounds, backgroundFillHex: backgroundFillHex,
                   selectedLayerID: selectedLayerID,
                   selectedLayerFrame: selectedLayerFrame, groupContext: groupContext,
                   multiSelectedLayerIDs: multiSelectedLayerIDs, frameRings: frameRings,
                   dragPreview: dragPreview,
                   tool: tool, captionCloseRequest: captionCloseRequest,
                   typeInLayer: typeInLayer,
                   annotationContent: annotationContent,
                   calloutShape: calloutShape,
                   calloutMagnification: calloutMagnification,
                   calloutFillOpacity: calloutFillOpacity,
                   lensMagnifies: lensMagnifies,
                   annotationStyle: annotationStyle, textContent: textContent,
                   measureContent: measureContent,
                   measureToolMode: measureToolMode,
                   measureCandidateLevel: measureCandidateLevel,
                   measureSnapsToCenters: measureSnapsToCenters, edgeMap: edgeMap,
                   lumaField: lumaField, isCanvasSelected: isCanvasSelected,
                   canvasGrid: canvasGrid, iconKeylines: iconKeylines,
                   iconSnapsToUnits: iconSnapsToUnits,
                   canvasGridOrigin: canvasGridOrigin,
                   canvasGuides: canvasGuides, selectedGuideID: selectedGuideID,
                   gridAdjust: gridAdjust,
                   motionPivot: motionPivot, motionPath: motionPath)
        view.applyCrispTile(crispTile, viewport: crispTileViewport)
        view.applyTransformModeRequest(transformModeRequest)
        view.applyTransformResetSaid(transformResetSaid)
        view.applyPerspective(preview: perspectivePreview, popover: perspectivePopoverAnchor)
    }

    private func update(_ view: CanvasNSView) {
        view.isWatching = isWatching
        view.onPreview = onPreview
        view.setPreviewing(isPreviewing)
        view.penPaint = penPaint
        view.penStrokeWidth = penStrokeWidth
        view.penKeepsOwnWidth = penKeepsOwnWidth
        view.penKeepsOwnInk = penKeepsOwnInk
        view.armedStrokeWidthIsChosen = armedStrokeWidthIsChosen
        view.brushSettings = brushSettings
        view.brushColorHex = brushColorHex
        view.onBrushStroke = onBrushStroke
        view.onViewSizeChange = onViewSizeChange
        view.onViewportChange = onViewportChange
        view.onSelectionChange = onSelectionChange
        view.onWandAt = onWandAt
        view.onDeleteRegion = onDeleteRegion
        view.onRegionMoveBegin = onRegionMoveBegin
        view.onRegionMoveCommit = onRegionMoveCommit
        view.onRegionMoveCancel = onRegionMoveCancel
        view.onCropRectChange = onCropRectChange
        view.onCropCommit = onCropCommit
        view.onSelectLayer = onSelectLayer
        view.onSelectLayerInGroup = onSelectLayerInGroup
        view.onReadTheWordsThenType = onReadTheWordsThenType
        view.onStepIntoModel = onStepIntoModel
        view.onEditCaptionWord = onEditCaptionWord
        view.onExtendSelection = onExtendSelection
        view.onAddSweptLayers = onAddSweptLayers
        view.onRenameLayer = onRenameLayer
        view.onRenameComponent = onRenameComponent
        view.onRenameComponentVersion = onRenameComponentVersion
        view.onClickedNothing = onClickedNothing
        view.onExitGroup = onExitGroup
        view.onLeaveOriginalSpace = onLeaveOriginalSpace
        view.canvasMenu = canvasMenu
        view.onTransformResetRow = onTransformReset
        view.onPlaceSolid = onPlaceSolid
        view.onDragBegin = onDragBegin
        view.onFramePreview = onFramePreview
        view.onFrameCommit = onFrameCommit
        view.onFlippedFramePreview = onFlippedFramePreview
        view.onFlippedFrameCommit = onFlippedFrameCommit
        view.onDropCommit = onDropCommit
        view.onMoveSelectionPreview = onMoveSelectionPreview
        view.onMoveSelectionCommit = onMoveSelectionCommit
        view.onCopyDragPreview = onCopyDragPreview
        view.onCopyDragCommit = onCopyDragCommit
        view.onCopyDragCancel = onCopyDragCancel
        view.onTransformPreview = onTransformPreview
        view.onTransformCommit = onTransformCommit
        view.onAnnotationCommit = onAnnotationCommit
        view.onAnnotationEndpointsCommit = onAnnotationEndpointsCommit
        view.onArrowBendCommit = onArrowBendCommit
        view.onZoomCalloutCommit = onZoomCalloutCommit
        view.onFrameCreate = onFrameCreate
        view.onLensCreate = onLensCreate
        view.onPathCommit = onPathCommit
        view.onPointerIconFrameChange = onPointerIconFrameChange
        view.onPenHintChange = onPenHintChange
        view.onPenCloseRefused = onPenCloseRefused
        view.onPathPreview = onPathPreview
        view.onPathEditCommit = onPathEditCommit
        view.onMotionPivotBegin = onMotionPivotBegin
        view.onMotionPivotMove = onMotionPivotMove
        view.onMotionPivotCommit = onMotionPivotCommit
        view.onMotionPivotCancel = onMotionPivotCancel
        view.onMotionPathBendPreview = onMotionPathBendPreview
        view.onMotionPathBendCommit = onMotionPathBendCommit
        view.onMotionPathBendCancel = onMotionPathBendCancel
        view.onMotionPathStraighten = onMotionPathStraighten
        view.onMotionPathKeyPick = onMotionPathKeyPick
        view.onMotionPathKeyMovePreview = onMotionPathKeyMovePreview
        view.onMotionPlayToggle = onMotionPlayToggle
        view.canPlayMotion = canPlayMotion
        view.onDocumentPlayToggle = onDocumentPlayToggle
        view.onDocumentStepFrames = onDocumentStepFrames
        view.onCanvasPressed = onCanvasPressed
        view.documentHasTime = documentHasTime
        view.documentTimeNow = documentTimeMS
        view.registerPlayingPictures = registerPlayingPictures
        view.onPathEditHintChange = onPathEditHintChange
        view.onMeasureCommit = onMeasureCommit
        view.onAlignmentCommit = onAlignmentCommit
        view.onElementSizeCommit = onElementSizeCommit
        view.onSizeBoxKept = onSizeBoxKept
        view.onGapCommit = onGapCommit
        view.onCandidateLevelChange = onCandidateLevelChange
        view.onMeasureEndpointPreview = onMeasureEndpointPreview
        view.onMeasureEndpointCommit = onMeasureEndpointCommit
        view.onMeasureEndpointCancel = onMeasureEndpointCancel
        view.onCornerRadiiPreview = onCornerRadiiPreview
        view.onCornerRadiiCommit = onCornerRadiiCommit
        view.onSpaceTurnPreview = onSpaceTurnPreview
        view.onSpaceTurnCommit = onSpaceTurnCommit
        view.onReshapePreview = onReshapePreview
        view.onReshapeCommit = onReshapeCommit
        view.onPerspectivePreview = onPerspectivePreview
        view.onPerspectiveCommit = onPerspectiveCommit
        view.onPerspectivePopover = onPerspectivePopover
        view.onTransformGesture = onTransformGesture
        view.onTransformBarEscape = onTransformBarEscape
        view.isTransformValuesOpen = isTransformValuesOpen
        view.onCaptionPlacePreview = onCaptionPlacePreview
        view.onCaptionPlaceCommit = onCaptionPlaceCommit
        view.onCaptionPlaceCancel = onCaptionPlaceCancel
        view.onToolChange = onToolChange
        view.onTextEditBegin = onTextEditBegin
        view.textDraftShadows = textDraftShadows
        view.onWordingRefused = onWordingRefused
        view.onTextCommit = onTextCommit
        view.onTextCancel = onTextCancel
        view.onCaptionEditBegin = onCaptionEditBegin
        view.onCaptionCommit = onCaptionCommit
        view.onCaptionCancel = onCaptionCancel
        view.onDeleteLayer = onDeleteLayer
        view.onDeleteLayers = onDeleteLayers
        view.onDropImageURL = onDropImageURL
        view.onDropMediaURL = onDropMediaURL
        view.mediaDropAnswer = mediaDropAnswer
        view.onDropImageURLIntoCollage = onDropImageURLIntoCollage
        view.onDropComponent = onDropComponent
        view.onDropDocumentImage = onDropDocumentImage
        view.onComponentDragMoved = onComponentDragMoved
        view.onComponentDragEnded = onComponentDragEnded
        view.arrivingComponentDrawing = arrivingComponentDrawing
        view.originalSpaceDrop = originalSpaceDrop
        view.originalSpaceName = originalSpaceName
        view.onDropTextStyle = onDropTextStyle
        view.onAbsorbLayerIntoCollage = onAbsorbLayerIntoCollage
        view.onSwapCollageSlots = onSwapCollageSlots
        view.onCanvasResize = onCanvasResize
        view.onFillAt = onFillAt
        view.onComponentPlace = onComponentPlace
        view.onFillSelected = onFillSelected
        view.onClearBackground = onClearBackground
        view.onWindowChange = onWindowChange
        view.placingClick = placingClick
        view.onPlaceClick = onPlaceClick
        view.placingMotionPivot = placingMotionPivot
        view.zoomOwnsPicture = zoomOwnsPicture
        view.zoomBoxHit = zoomBoxHit
        view.zoomBoxInDocument = zoomBoxInDocument
        view.zoomFramesOnPress = zoomFramesOnPress
        view.onZoomBoxDown = onZoomBoxDown
        view.onZoomBoxDrag = onZoomBoxDrag
        view.onZoomCornerLit = onZoomCornerLit
        view.onZoomBoxRelease = onZoomBoxRelease
        view.onZoomBoxEscape = onZoomBoxEscape
        view.onGridOriginChange = onGridOriginChange
        view.onGridAdjustCommit = onGridAdjustCommit
        view.onGridAdjustCancel = onGridAdjustCancel
        view.onGuidePin = onGuidePin
        view.onGuideSelect = onGuideSelect
        view.onGuideMove = onGuideMove
        view.onGuideDelete = onGuideDelete
    }
}

// This class is spread over the files below, one job each. THIS file holds
// every stored property, because a Swift extension cannot declare one, plus
// init and the few members that belong to no single job. Everything a member
// here carries beyond `private` is for those files, not for the rest of the
// app: nothing outside a Canvas*.swift file should touch it.
//
//   CanvasDisplay.swift             draws it: composite, selection, handles,
//                                   crop chrome, marquee, drag sprite, snap guides
//   CanvasPointerDrags.swift        press, drag, release, for every tool
//   CanvasPointerCue.swift          what the pointer says before you press
//   CanvasKeys.swift                keys the canvas itself answers
//   CanvasZoom.swift                pan, pinch, double-tap
//   CanvasDrop.swift                dropping a file or a component onto it
//   CanvasAnnotationPreview.swift   the shape under the pointer while drawing
//   CanvasTextEditing.swift         the inline text and caption editors
//   CanvasMeasure.swift             the Measure tool: Size and Gap hover
//                                   previews, caliper placement, handle geometry
//   CanvasGroups.swift, CanvasFrames.swift, CanvasComponents.swift,
//   CanvasNames.swift, CanvasGridChrome.swift, CanvasColumnChrome.swift
final class CanvasNSView: NSView {
    var onViewSizeChange: ((CGSize) -> Void) = { _ in }
    var onViewportChange: ((Viewport) -> Void) = { _ in }
    /// The fourth value names a RUN of changes that should undo as one act —
    /// a held arrow key walking the outline — and is nil for a change that
    /// stands alone (`History.recordSelectionChange`).
    var onSelectionChange: ((SelectionRegion?, Bool, UUID?, String?) -> Void) = { _, _, _, _ in }
    var onWandAt: ((CGPoint, SelectionRegion.Mode) -> Void) = { _, _ in }
    var onDeleteRegion: () -> Void = {}
    var onRegionMoveBegin: ((Bool) -> CGRect?) = { _ in nil }
    var onRegionMoveCommit: ((CGPoint) -> Void) = { _ in }
    var onRegionMoveCancel: () -> Void = {}
    var onCropRectChange: ((CGRect) -> Void) = { _ in }
    var onCropCommit: (() -> Void) = {}
    var onSelectLayer: ((UUID?) -> Void) = { _ in }
    var onSelectLayerInGroup: ((UUID?, UUID?) -> Void) = { _, _ in }
    var onReadTheWordsThenType: ((UUID) -> Void) = { _ in }
    var onStepIntoModel: ((UUID) -> Bool) = { _ in false }
    var onEditCaptionWord: ((CGPoint) -> Bool) = { _ in false }
    var onExtendSelection: ((UUID) -> Void) = { _ in }
    var onAddSweptLayers: ((SelectionRegion, UUID?) -> Void) = { _, _ in }
    var onRenameLayer: ((UUID, String) -> Void) = { _, _ in }
    var onRenameComponent: ((UUID, String) -> Void) = { _, _ in }
    var onRenameComponentVersion: ((UUID, UUID, String) -> Void) = { _, _, _ in }
    var onClickedNothing: (() -> Void) = {}
    var onPointerIconFrameChange: ((UUID?) -> Void) = { _ in }
    /// The last answer sent up, so a pointer wandering inside one icon frame
    /// sends nothing at all.
    var pointerIconFrameID: UUID?
    var onExitGroup: (() -> Bool) = { false }
    var onLeaveOriginalSpace: (() -> Bool) = { false }
    var canvasMenu: ((UUID?, UUID?, CGPoint) -> [MenuRow]) = { _, _, _ in [] }
    var onDragBegin: ((UUID) -> Void) = { _ in }
    var onFramePreview: ((UUID, CGRect) -> Void) = { _, _ in }
    var onFrameCommit: ((UUID, CGRect) -> Void) = { _, _ in }
    var onFlippedFramePreview: ((UUID, CGRect, Set<FlipAxis>) -> Void) = { _, _, _ in }
    var onFlippedFrameCommit: ((UUID, CGRect, Set<FlipAxis>) -> Void) = { _, _, _ in }
    var onDropCommit: ((UUID, CGRect) -> Void) = { _, _ in }
    var onMoveSelectionPreview: (([UUID: CGPoint]) -> Void) = { _ in }
    var onMoveSelectionCommit: (([UUID: CGPoint], Bool) -> Void) = { _, _ in }
    var onCopyDragPreview: (([UUID: CGPoint]) -> Void) = { _ in }
    var onCopyDragCommit: (([UUID: CGPoint]) -> Void) = { _ in }
    var onCopyDragCancel: (() -> Void) = { }
    var onTransformPreview: ((UUID, LayerTransform) -> Void) = { _, _ in }
    var onTransformCommit: ((UUID, LayerTransform) -> Void) = { _, _ in }
    var onAnnotationCommit: ((CGPoint, CGPoint) -> Layer?) = { _, _ in nil }
    var onAnnotationEndpointsCommit: ((UUID, CGPoint, CGPoint) -> Void) = { _, _, _ in }
    var onArrowBendCommit: ((UUID, CGPoint, CGFloat) -> Void) = { _, _, _ in }
    var onZoomCalloutCommit: ((CGPoint, CGPoint) -> Void) = { _, _ in }
    var onFrameCreate: ((CGPoint, CGPoint) -> Void) = { _, _ in }
    var onLensCreate: ((CGPoint, CGPoint) -> Void) = { _, _ in }
    var onPathCommit: ((PathContent, IconLine?) -> Void) = { _, _ in }
    var onBrushStroke: ((BrushStroke) -> Void) = { _ in }
    var onPenHintChange: ((String) -> Void) = { _ in }
    var onPenCloseRefused: (() -> Void) = {}
    var onPathPreview: ((UUID, PathContent) -> Void) = { _, _ in }
    var onPathEditCommit: ((UUID, PathContent) -> Void) = { _, _ in }
    var onPathEditHintChange: ((String?) -> Void) = { _ in }
    /// The pivot being grabbed, moved, let go, and let go without moving.
    /// Live while it is held (no history), then one undo step on release.
    var onMotionPivotBegin: (() -> Void) = {}
    var onMotionPivotMove: ((CGPoint) -> CGPoint) = { $0 }
    var onMotionPivotCommit: (() -> Void) = {}
    var onMotionPivotCancel: (() -> Void) = {}
    /// A path handle under the hand, let go, let go without moving, and
    /// double-clicked.
    var onMotionPathBendPreview: ((UUID, Int, CGPoint) -> Void) = { _, _, _ in }
    var onMotionPathBendCommit: (() -> Void) = {}
    var onMotionPathBendCancel: (() -> Void) = {}
    var onMotionPathStraighten: ((UUID, Int) -> Void) = { _, _ in }
    var onMotionPathKeyPick: ((UUID, KeyRef, Bool) -> Void) = { _, _, _ in }
    var onMotionPathKeyMovePreview: ((UUID, Int, CGPoint) -> Void) = { _, _, _ in }
    var onMotionPlayToggle: (() -> Void) = {}
    var canPlayMotion = false
    var onDocumentPlayToggle: (() -> Void) = {}
    var onDocumentStepFrames: ((Int) -> Void) = { _ in }
    var onCanvasPressed: (() -> Void) = {}
    var documentHasTime = false
    /// Where the playhead is right now (`CanvasView.documentTimeMS`).
    var documentTimeNow: () -> Int = { 0 }
    var documentTimeMS: Int { documentTimeNow() }
    /// Hands the editor a way to put a playing frame straight up
    /// (`showPlayingPicture`), once, when the view is first given one.
    var registerPlayingPictures: ((@escaping (CGImage, IOSurfaceRef?, PhotonzDocument?) -> Bool) -> Void)? {
        didSet {
            guard oldValue == nil, let registerPlayingPictures else { return }
            registerPlayingPictures { [weak self] picture, surface, posed in
                self?.showPlayingPicture(picture, surface: surface, posed: posed) ?? false
            }
        }
    }
    var onMeasureCommit: ((CGPoint, CGPoint, MeasureMode, CGFloat?) -> Void) = { _, _, _, _ in }
    var onAlignmentCommit: ((MeasureMode, CGFloat, ClosedRange<CGFloat>) -> Void) = { _, _, _ in }
    var onElementSizeCommit: ((CGRect, [CGRect]) -> Void) = { _, _ in }
    var onSizeBoxKept: (() -> Void) = {}
    var onGapCommit: ((GapMeasurement) -> Void) = { _ in }
    var onCandidateLevelChange: ((Int) -> Void) = { _ in }
    var onMeasureEndpointPreview: ((UUID, CGPoint, CGPoint, CGFloat, MeasureReadoutPlacement?) -> Void) = { _, _, _, _, _ in }
    var onMeasureEndpointCommit: ((UUID, CGPoint, CGPoint, CGFloat, MeasureReadoutPlacement?) -> Void) = { _, _, _, _, _ in }
    var onMeasureEndpointCancel: (() -> Void) = {}
    /// A corner dot being pulled: live (no history), then the release (one
    /// undo step).
    var onCornerRadiiPreview: ((UUID, CornerRadii) -> Void) = { _, _ in }
    var onCornerRadiiCommit: ((UUID, CornerRadii) -> Void) = { _, _ in }
    /// A layer tipped, swung or pushed in depth by a 3D handle: live while the
    /// hand is down, then once when it lets go.
    var onSpaceTurnPreview: ((UUID, LayerTurn3D) -> Void) = { _, _ in }
    var onSpaceTurnCommit: ((UUID, LayerTurn3D) -> Void) = { _, _ in }
    var onReshapePreview: ((UUID, LayerReshape?) -> Void) = { _, _ in }
    var onReshapeCommit: ((UUID, LayerReshape?) -> Void) = { _, _ in }
    var onPerspectivePreview: ((Double) -> Void) = { _ in }
    var onPerspectiveCommit: ((Double, Double) -> Void) = { _, _ in }
    var onPerspectivePopover: ((CGRect?) -> Void) = { _ in }
    /// Where the perspective popover hangs from while it is open: the pill's
    /// frame as last reported (nil closed).
    var perspectivePopoverAnchor: CGRect?
    /// The perspective the slider in a popover is showing while it is held.
    var perspectivePreviewFromPopover: Double?
    /// The camera's perspective in the hand: from the pill (a click that never
    /// moves opens its popover instead) or from Option on an edge pill.
    struct PerspectiveScrub {
        let start: Double
        let press: CGPoint
        var value: Double
        var moved: Bool
        let fromEdge: Bool
    }
    var perspectiveScrub: PerspectiveScrub?
    /// The transform values: a transform starting (nil when the hand lets
    /// go), Escape asking them to close, and whether they are open.
    var onTransformGesture: ((TransformBar.Gesture?) -> Void) = { _ in }
    var onTransformBarEscape: (() -> Bool) = { false }
    var isTransformValuesOpen: (() -> Bool) = { false }
    /// Whether a transform the values were told about is still in hand.
    var transformGestureLive = false

    /// Tells the transform values a transform started on the picked layer.
    func announceTransform(_ gesture: TransformBar.Gesture) {
        transformGestureLive = true
        onTransformGesture(gesture)
    }

    /// An arrow key moved the picked layers: open transform values outline
    /// X and Y, then let go at once.
    func announceNudge() {
        onTransformGesture(.nudge)
        onTransformGesture(nil)
    }
    /// A selected arrow's caption pill being dragged: live (no history), the
    /// drop (one undo step), and Esc (restores the render).
    var onCaptionPlacePreview: ((UUID, CGPoint) -> Void) = { _, _ in }
    var onCaptionPlaceCommit: ((UUID, CGPoint) -> Void) = { _, _ in }
    var onCaptionPlaceCancel: (() -> Void) = {}
    var onToolChange: ((Tool) -> Void) = { _ in }
    var onTextEditBegin: ((UUID?) -> Void) = { _ in }
    var textDraftShadows: ((UUID?, TextContent) -> [PhotonzCore.ShadowStyle]) = { _, _ in [] }
    var onWordingRefused: ((ComponentPieceRefusal) -> Void) = { _ in }
    var onTextCommit: ((UUID?, CGPoint, String, CGFloat) -> Void) = { _, _, _, _ in }
    var onTextCancel: (() -> Void) = {}
    var onCaptionEditBegin: ((UUID) -> Void) = { _ in }
    var onCaptionCommit: ((UUID, String, CaptionPlacement, Bool) -> Void) = { _, _, _, _ in }
    var onCaptionCancel: (() -> Void) = {}
    var onDeleteLayer: ((UUID) -> Void) = { _ in }
    var onDeleteLayers: (([UUID]) -> Void) = { _ in }
    /// A file (image) dropped onto the canvas — e.g. a history-overlay thumbnail
    /// or a Finder file. Handled here on the canvas NSView (which covers the
    /// document) rather than a SwiftUI `.dropDestination`, which doesn't reliably
    /// receive drops layered over an NSViewRepresentable.
    /// The point is where the drop landed, in document coordinates, so a file
    /// let go over a frame can join that frame.
    var onDropImageURL: ((URL, CGPoint) -> Void) = { _, _ in }
    /// A file dropped straight into a collage slot: (url, collage layer, slot).
    var onDropImageURLIntoCollage: ((URL, UUID, Int) -> Void) = { _, _, _ in }
    /// A sound or a recording let go on the picture, at a document point
    /// (`next-dropping-a-sound-or-a-video`). What it becomes is the editor's
    /// call, out of the same answer this view drew its sentence from.
    var onDropMediaURL: ((URL, CGPoint?) -> Void) = { _, _ in }
    /// What a sound or a recording held over this picture would do, asked of
    /// the editor because the answer depends on the document. Nil means this is
    /// not one of those files, which leaves every other drag as it was.
    var mediaDropAnswer: ((URL) -> MediaDrop.Answer?) = { _ in nil }
    /// A component dragged off the Library shelf, dropped at a document point
    /// (Next, `next-components`).
    var onDropComponent: ((UUID, UUID?, CGPoint) -> Void) = { _, _, _ in }
    /// A picture off the Library's Media shelf, dropped at a document point
    /// (`DocumentImageDrag`).
    var onDropDocumentImage: ((UUID, CGPoint) -> Void) = { _, _ in }
    /// A saved text style dragged off the Library shelf and let go on text:
    /// (style, the text it reached). Next, `next-styles`.
    var onDropTextStyle: ((UUID, [UUID]) -> Void) = { _, _ in }
    var onComponentDragMoved: ((UUID, UUID?, CGPoint) -> Void) = { _, _, _ in }
    var arrivingComponentDrawing: ((UUID) -> Layer?) = { _ in nil }
    var originalSpaceDrop: ((UUID, CGPoint) -> EditingSpaceDrop?) = { _, _ in nil }
    var originalSpaceName: (() -> String?) = { nil }
    var onComponentDragEnded: (() -> Void) = { }
    /// A photo layer dropped onto a collage slot: (photo layer, collage, slot).
    var onAbsorbLayerIntoCollage: ((UUID, UUID, Int) -> Void) = { _, _, _ in }
    /// Two slots of one collage swapped by dragging: (collage, from, to).
    var onSwapCollageSlots: ((UUID, Int, Int) -> Void) = { _, _, _ in }
    /// A canvas-boundary handle drag ended: (new size, anchor of the pinned side).
    var onCanvasResize: ((CGSize, CanvasAnchor) -> Void) = { _, _ in }
    /// Bucket click: (document point, hit layer if any, ⌥ = background color).
    var onFillAt: ((CGPoint, UUID?, Bool) -> Void) = { _, _, _ in }
    /// Component insert click: the document point the copy is centred on.
    var onComponentPlace: ((CGPoint) -> Void) = { _ in }
    /// ⌥⌫ — fill the selected layer (false = foreground color).
    var onFillSelected: ((Bool) -> Void) = { _ in }
    /// ⌫ with the locked Background selected — reset it to the bg fill color.
    var onClearBackground: (() -> Void) = {}
    /// The canvas landed in (or left) a window — the reliable moment to size the
    /// window to a just-opened image (mirrors the video preview's hook).
    var onWindowChange: ((NSWindow?) -> Void) = { _ in }
    /// The next press places a click on a recording rather than doing what
    /// the tool would (`EditorState+Clicks`). A crosshair says so.
    var placingClick = false {
        didSet { if placingClick != oldValue { window?.invalidateCursorRects(for: self) } }
    }
    var onPlaceClick: ((CGPoint) -> Void) = { _ in }
    /// The next press puts the turn's pivot down where it lands, rather than
    /// doing what Select would (`EditorState+Motion`, Somewhere else). A
    /// crosshair says so.
    var placingMotionPivot = false {
        didSet { if placingMotionPivot != oldValue { window?.invalidateCursorRects(for: self) } }
    }
    /// A zoom is picked: a press on its clip is the zoom's from down to up,
    /// the box's while its box is up (`ZoomBoxOverlay`, `EditorState+Zoom`),
    /// and otherwise a press that puts the box up. While it is, the clip's own
    /// outline, handles and knob step aside, so there is one thing a press
    /// can be about.
    var zoomOwnsPicture = false {
        didSet {
            guard zoomOwnsPicture != oldValue else { return }
            refreshOverlays()
            refreshGrabCursor()
        }
    }
    /// What a press at a document point would take on the box, read by the
    /// pointer so it says what the press will do.
    var zoomBoxHit: ((CGPoint) -> ZoomBoxHit?) = { _ in nil }
    /// Where the picked zoom's box is, in document points, so its corners
    /// light under the pointer like every other handle (`CanvasHandleHover`).
    var zoomBoxInDocument: (() -> CGRect?) = { nil }
    /// Whether a press at a document point puts the picked zoom's box up,
    /// read by the pointer so it says a click there frames the zoom.
    var zoomFramesOnPress: ((CGPoint) -> Bool) = { _ in false }
    var zoomBoxPressing = false
    var onZoomBoxDown: ((CGPoint) -> Bool) = { _ in false }
    var onZoomBoxDrag: ((CGPoint) -> Void) = { _ in }
    /// The zoom box corner the pointer lights, told only when it changes.
    var onZoomCornerLit: ((ResizeHandle?) -> Void) = { _ in }
    var onZoomBoxRelease: ((CGPoint) -> Void) = { _ in }
    /// ⎋ while the box is up: a drag on it is put back, otherwise the zoom
    /// is let go. True when it did either.
    var onZoomBoxEscape: (() -> Bool) = { false }
    /// The zero point moved to here (live, while placing the grid).
    var onGridOriginChange: ((CGPoint) -> Void) = { _ in }
    /// ⏎ / ⎋ while the grid is being adjusted.
    var onGridAdjustCommit: (() -> Void) = { }
    var onGridAdjustCancel: (() -> Void) = { }
    var onGuidePin: ((CanvasGuideLine) -> Void) = { _ in }
    var onGuideSelect: ((UUID?) -> Void) = { _ in }
    var onGuideMove: ((CanvasGuideLine) -> Void) = { _ in }
    var onGuideDelete: (() -> Void) = { }

    let contentLayer = CALayer()
    /// The visible part of the document redrawn at the zoom, laid exactly over
    /// the stretched composite underneath it. Same picture, more pixels.
    let crispLayer = CALayer()
    var crispTile: CrispTile?
    var crispTileViewport: Viewport?
    /// Floats the dragged layer's pre-rendered sprite over the underlay during
    /// drags — positioned in pure Core Animation, no per-move rendering.
    let previewSpriteLayer = CALayer()
    /// What is drawn over the dragged layer (`DragPreview.overlay`), laid over
    /// the sprite exactly where the composite sits.
    let previewOverlayLayer = CALayer()
    /// The grid you build against (Next, `next-canvas-grid`): one shape layer
    /// per rung of the level-of-detail ladder, coarsest last, each carrying its
    /// own strength. Chrome, so it is out of every export, and on whichever
    /// side of the picture the grid is switched to. See `CanvasGridChrome.swift`
    /// and `placeCanvasGrid(overPicture:)`.
    let canvasGridLayers = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    /// The three rungs together, so the whole grid changes sides of the picture
    /// in one move. See `placeCanvasGrid(overPicture:)`.
    let canvasGridContainer = CALayer()
    /// The two markers, one across and one down, that say where the grid
    /// starts while the zero point is being placed. Chrome above everything,
    /// so they are never lost in the grid they are moving.
    let gridOriginLayer = CAShapeLayer()
    /// The grid line a drag is standing on, lit up while it holds. It is one of
    /// the lines already on screen drawn again at full strength, not a rule
    /// laid over them, so the answer to "what did it snap to" is a line you
    /// were already looking at. See `refreshGridSnapLines(in:)`.
    let gridSnapLayer = CAShapeLayer()
    /// The guides pinned onto this picture: a steady half strength yellow line
    /// each, running right across the view. Half strength on purpose — the
    /// FULL strength yellow is the transient snap guide that lights on top of
    /// one when a drag catches it, so a pinned line reads as a rule laid on the
    /// paper and a snap reads as news.
    let pinnedGuideLayer = CAShapeLayer()
    /// The guide being held while the grid is adjusted, and the line under the
    /// pointer waiting to be pinned: full strength yellow, thicker.
    let guideHighlightLayer = CAShapeLayer()
    /// A dot at the crossing of the two zero-point markers. It is the handle:
    /// inside the mode a press anywhere else pins or picks up a guide, so the
    /// zero point needs something to aim at.
    let gridOriginKnobLayer = CAShapeLayer()
    /// A dot on the guide that is SELECTED, which is the one \u{232B} takes off the
    /// picture. Without it a selected guide wore the same bright yellow as the
    /// line under the pointer and there was no way to tell them apart.
    let selectedGuideKnobLayer = CAShapeLayer()
    /// Whether the pointer is somewhere the zero point would answer a press:
    /// its knob, or anywhere along either of its two markers. While it is, no
    /// grid line lights up, because a click there moves the zero point rather
    /// than pinning a guide.
    var gridOriginHot = false
    /// The zero point being adjusted, in document points, or nil when the
    /// canvas is not in that mode. Set by `apply`, read by the grid chrome, the
    /// mouse and the keyboard.
    var gridAdjust: CGPoint?
    /// Where the grid counts from, in document points, echoed from the
    /// document (or from the marker being held). See `EditorState.canvasGridOrigin`.
    var canvasGridOrigin: CGPoint = .zero
    /// The guides pinned onto this picture, echoed from the document.
    var canvasGuides: [CanvasGuide] = []
    /// The guide the mode is holding.
    var selectedGuideID: UUID?
    /// The grid line under the pointer while the grid is being adjusted: what a
    /// click would pin. Purely a hover state, so it lives here and nowhere else.
    var guideHighlight: CanvasGuideLine?
    /// True while a press is dragging the held guide about.
    var guideDragging = false
    /// Which side of the picture the grid is currently on, or nil before it has
    /// been placed at all.
    private var canvasGridOverPicture: Bool?
    /// What the grid should be, echoed from `EditorState`; nil when the
    /// feature is off, and then nothing is drawn. The grid being switched OFF
    /// is not nothing: the surround still carries it.
    var canvasGrid: CanvasGridSettings?
    /// Marching ants: a solid white stroke underneath…
    let selectionBaseLayer = CAShapeLayer()
    /// …and animated black dashes on top, giving the classic alternating crawl.
    let selectionAntsLayer = CAShapeLayer()
    /// Accent outline around the selected layer (`PickedRing`).
    let layerOutlineLayer = CasedRingLayer()
    /// Which look the rings were last dressed in; nil until the first time.
    var pickedRingIsSolid: Bool?
    /// The space a canvas-boundary drag is about to ADD, painted in the colour
    /// it will be painted in. Solid, not a wash: the point is to show the
    /// actual colour, since with Select in hand the tool bar carries no
    /// swatches to say what it is.
    let canvasGrowthLayer = CAShapeLayer()
    /// The background fill, echoed from `EditorState`. Read only by the growth
    /// preview above.
    var backgroundFillHex = "#FFFFFF"
    /// Outlines around every layer the marquee fully contains (rubber-band
    /// multi-selection) — live during the drag, standing once committed, so
    /// it's obvious what ⌫ will delete.
    let multiSelectOutlineLayer = CasedRingLayer()
    /// The eight resize handles on the selected layer's outline.
    let handlesLayer = CAShapeLayer()
    /// The four dots just inside a picked shape's corners, each rounding the
    /// corner it sits in (`next-corner-handles`). Round rather than square, so
    /// the thing that makes a corner round does not look like the thing that
    /// resizes it.
    let cornerRadiusHandlesLayer = CAShapeLayer()
    /// Rotate knob: a circle floated off the layer's top edge plus its stem.
    let rotateKnobLayer = CAShapeLayer()
    /// The 3D handles: a dark rim under all of them, the two knob arcs, the
    /// depth arrow, and the pivot crosshair of a layer turned in space.
    let spaceHandleRimLayer = CAShapeLayer()
    let spaceSwingLayer = CAShapeLayer()
    let spaceTipLayer = CAShapeLayer()
    let spaceDepthLayer = CAShapeLayer()
    let spaceCrosshairLayer = CAShapeLayer()
    /// The faint box around the group you are currently INSIDE, so descending
    /// into one is visible rather than a mode you have to remember.
    let groupContextLayer = CAShapeLayer()
    /// The columns a screen is designed to (Next, `next-frames`): one filled
    /// path holding every band of every screen showing them. See
    /// `CanvasColumnChrome.swift`.
    let columnChromeLayer = CAShapeLayer()
    /// The space an icon has to live inside (Next, `next-icon-frames`): one
    /// dashed sublayer per icon frame showing its live area and center lines.
    /// See `CanvasIconKeylines.swift`.
    let iconKeylineLayerGroup = CALayer()
    /// An icon's artboard ruled into units: every unit, then every fourth unit
    /// drawn again on top. See `CanvasIconUnits.swift`.
    let iconUnitLayers = [CAShapeLayer(), CAShapeLayer()]
    /// A dot on every crossing of those lines the Pen and the shapes land on,
    /// while the units pull. See `CanvasIconUnits.swift`.
    let iconUnitDotLayer = CAShapeLayer()
    /// How many dots that layer last drew, for a scripted walk to read.
    var drawnIconUnitDots = 0
    /// What those two were last drawn with, for a scripted walk to read.
    var drawnIconUnits: [IconUnitRuling] = []
    /// Whether icon frames draw their guides, echoed from `EditorState`. A
    /// view preference rather than anything a document carries, so one switch
    /// covers every frame in every window.
    var iconKeylines = false
    /// Echoed from `EditorState`, as the keylines are.
    var iconSnapsToUnits = true
    /// A frame's name, above its top left corner: one text sublayer per frame.
    let frameChromeLayer = CALayer()
    /// The hairline at every frame's edge, so a screen has a visible boundary
    /// even where its surface matches the canvas behind it.
    let frameEdgeLayer = CAShapeLayer()
    /// The same hairline, at the box a self-arranging container is being
    /// dragged to, for as long as the button is down (`CanvasResizeBox`). A
    /// stack does not move its rows when its box changes and has no edge of its
    /// own, so without this a drag on one changes nothing on screen at all.
    let resizeBoxLayer = CAShapeLayer()
    /// A main component's mark and name, above its top left corner: one glyph
    /// and one text sublayer per component.
    let componentChromeLayer = CALayer()
    /// The soft panel a component's variant grid sits in on its Edit Original
    /// page, UNDER the picture so the drawings are on it rather than behind
    /// it (`CanvasComponents.swift`, `drawVariantGridPanels`).
    let variantGridPanelLayer = CALayer()
    /// The look each gridded component's live copy shows, by component: the
    /// drawing last picked in its grid, kept when the pick moves off the grid
    /// so one cell is always lit, the way the mock keeps one `.pmcell.on`.
    var liveCopyPicks: [UUID: UUID] = [:]
    /// Snap guides shown while a move drag is captured by an edge/center.
    let snapGuideLayer = CAShapeLayer()
    /// Hover snap dot: while the measure tool is active and idle, a dot follows
    /// the cursor and magnetizes to the nearest detected edge (⌘ bypasses),
    /// marking where a drag will begin.
    let snapDotLayer = CAShapeLayer()
    /// Hover-to-measure readout (`next-measure-hover`, Next release): while the
    /// Measure tool idles over the image, the element rect under the pointer
    /// gets a tinted outline plus two transient size calipers (width along the
    /// bottom edge, height along the right), rasterized exactly like committed
    /// calipers. Canvas chrome only — nothing here touches the document, makes
    /// history entries, or triggers a composite re-render.
    let hoverBoundsLayer = CAShapeLayer()
    let hoverWidthCaliperLayer = CALayer()
    let hoverHeightCaliperLayer = CALayer()
    /// A rasterized transient caliper, cached so resting on one element (or
    /// gliding within it) never re-renders text per mouse move.
    struct HoverCaliperSprite {
        let key: String
        let image: CGImage
        /// Document-space frame of the rasterized caliper layer.
        let frame: CGRect
    }
    var hoverWidthSprite: HoverCaliperSprite?
    var hoverHeightSprite: HoverCaliperSprite?
    /// Latest pointer location in view space, for the hover snap dot.
    var hoverPoint: CGPoint?
    /// Dashed wells + a plus glyph over every EMPTY collage slot — editor
    /// chrome only; empty slots render transparent in the composite.
    let collageWellsLayer = CAShapeLayer()
    /// The collage slot a drag (file drop / photo layer / slot swap) is
    /// currently over — filled accent highlight.
    let slotHighlightLayer = CAShapeLayer()
    /// The screen a drag holding these boxes would join, nil when it would
    /// change nothing. Asked once per mouse move, so it is skipped outright in
    /// a document that has no screens in it — which is every screenshot
    /// anybody has taken.
    func adoptionHost(moving boxes: [UUID: CGRect]) -> UUID? {
        guard framesEnabled, !boxes.isEmpty, let document, document.hasFrames else { return nil }
        return document.frameAdoptionHost(moving: boxes)
    }

    /// What the canvas is currently promising a move drag, for a playtest to
    /// read back.
    var adoptionHostDescription: UUID? { adoptionHost }

    /// Where whatever is being dragged over the canvas would land: an outline
    /// the exact size of the thing, in the exact spot letting go would put it.
    let dropLandingLayer = CAShapeLayer()
    /// The frame it would join, lit up so joining a screen is visible before
    /// the button comes up rather than discovered afterwards.
    let dropHostFrameLayer = CAShapeLayer()
    /// What the canvas is promising the drag in the air: the box it would fill
    /// and the frame it would join. Nil whenever no drag is over this canvas.
    /// A component off the Library shelf and a picture from the Finder both
    /// write here, because a person letting go wants the same answer either
    /// way: where does this land, and how big is it.
    var dropLanding: (rect: CGRect, host: UUID?)?
    /// The box the host group will have once it has taken the piece, for the
    /// dashed outline round it. A row grows to take a control, so outlining
    /// the size it is RIGHT NOW leaves the dashes short of the picture the
    /// canvas is already drawing. Nil where the host does not change size.
    var dropHostBox: CGRect?
    /// The file the drag in flight is carrying and what the canvas can make of
    /// it, kept for the life of that one drag session. See `draggedFile`.
    var draggedImage: (sequence: Int, url: URL, drop: CanvasFileDrop)?
    /// The pill the canvas says a drag in the air into, and the words on it. A
    /// ring can only ever say yes; half of what somebody carrying a saved style
    /// needs to hear is a no with a reason, and a tip cannot show while a drag
    /// is in flight. See `CanvasTextStyleDrop.swift`.
    let dropNoteLayer = CAShapeLayer()
    let dropNoteTextLayer = CATextLayer()
    /// The pill that rides under a drag in flight saying where it is going or
    /// how big it is becoming, and the words on it. A scripted walk reads them
    /// back through `liveDragReadout`. See `CanvasDragReadout.swift`.
    let dragReadoutLayer = CAShapeLayer()
    let dragReadoutTextLayer = CATextLayer()
    /// What that pill says RIGHT NOW, or nil when no drag is being described.
    var dragReadoutShown: String?
    /// What that pill currently says, for a playtest to read back. Nil whenever
    /// nothing that speaks is over this canvas. A saved style says one, and so
    /// does a sound or a recording (`MediaDrop`), which is the only way either
    /// of those can answer: neither has a box to draw.
    var dropSentence: String?
    /// Every box a saved style let go of here would set. Empty whenever no
    /// style is over this canvas, or the drop would do nothing. It is a LIST
    /// rather than one box because a drop aimed at picked text reaches all of
    /// it, and the outline has to promise exactly what the line under the
    /// pointer says.
    var textStyleDropBoxes: [CGRect] = []

    /// The screen a move drag in flight would drop what it carries INTO,
    /// outlined while the pointer is still down. Without it the drop changes
    /// what holds a layer with nothing on screen having said so. It is the same
    /// dashed box a component dragged off the Library shelf draws, because it
    /// is the same promise. See `FrameAdoption.swift`.
    var adoptionHost: UUID?
    /// Crop mode chrome: dimmed surround (even-odd fill), thirds grid,
    /// border, and handles.
    let cropDimLayer = CAShapeLayer()
    let cropGridLayer = CAShapeLayer()
    let cropBorderLayer = CAShapeLayer()
    let cropHandlesLayer = CAShapeLayer()
    /// Live preview of an in-progress drag-to-create annotation.
    let annotationPreviewLayer = CAShapeLayer()
    /// Arrowheads are filled but never stroked (matching the rasterizer), so
    /// they need their own shape layer under the stroked shaft.
    let annotationPreviewHeadLayer = CAShapeLayer()
    /// A captioned arrow's pill, held over the same preview. It is a picture
    /// rather than a shape because a pill is mostly type, and the vector
    /// preview has no way to set type. Dragging an end used to hide the label
    /// for the whole drag, so you could not see where it would land until you
    /// let go (reported 2026-09-05).
    let captionPreviewLayer = CALayer()
    /// What `captionPreviewLayer.contents` was baked from, so the pill is
    /// rasterized once per drag instead of once per mouse move: the words and
    /// their size do not change while an endpoint moves, only where they land.
    var captionPreviewKey: String?
    /// The baked pill bitmap's size in document points (the pill plus room for
    /// its shadow), so it can be scaled to the zoom it is shown at.
    var captionPreviewSize: CGSize?
    /// The readout held over a caliper being placed. A Distance caliper's last
    /// click parks the number, and the vector preview under it draws the
    /// squared U but has no way to draw type — so where the number would land
    /// was something you found out by landing it. Same trick as
    /// `captionPreviewLayer`: a bitmap, baked once per placement, moved.
    let measureReadoutPreviewLayer = CALayer()
    /// What `measureReadoutPreviewLayer.contents` was baked from: the words,
    /// the ink and the resolution, none of which change while the head moves.
    var measureReadoutPreviewKey: String?
    /// The baked bitmap's size, and the pill's own size inside it, both in
    /// document points — one scales the layer, the other places it.
    var measureReadoutPreviewSize: (bitmap: CGSize, chip: CGSize)?
    /// What the caliper being placed has its feet ON, read once per placement:
    /// the readout steers off those elements, and the pointer wanders for a
    /// hundred events without the answer being able to change.
    var measurePlacementSubjectCache: (foot1: CGPoint, foot2: CGPoint,
                                       mode: MeasureMode, subjects: [CGRect])?
    /// A just-created zoom callout flying from its source box to its placed
    /// frame: the magnified sprite, plus the source outline and leader lines
    /// fading in underneath it.
    let calloutFlightLayer = CALayer()
    let calloutFlightOutlineLayer = CAShapeLayer()
    let calloutFlightLeaderLayer = CAShapeLayer()
    /// The tinted band between the leader lines, inside the leader layer so it
    /// fades in with them, and masked so it stops at both shapes the way the
    /// renderer's band does.
    let calloutFlightBandLayer = CAShapeLayer()
    let calloutFlightBandMask = CAShapeLayer()
    /// The pre-commit composite, held on screen for the flight's duration so
    /// the baked-in callout doesn't show at its destination mid-flight.
    var calloutHoldImage: CGImage?
    /// Invalidates a flight's completion cleanup when a newer flight starts.
    var calloutFlightGeneration = 0
    private var lastReportedSize: CGSize = .zero
    /// The viewport currently on screen. Gesture handlers mutate from this and
    /// apply locally before notifying, so panning/zooming never waits a runloop
    /// tick for SwiftUI to echo the state back.
    var viewport: Viewport?
    var image: CGImage?
    /// Committed document (hit-testing source). Previews never land here.
    var document: PhotonzDocument?
    /// Committed selection region in document coordinates.
    var selection: SelectionRegion?
    /// Whether the committed region has pixel semantics (region tools) —
    /// routes ⌫/⌥⌫ to region ops instead of layer ops.
    var selectionTargetsPixels = false
    /// Pending crop rect (document coordinates), echoed from EditorState.
    var cropRect: CGRect?
    /// Crop aspect lock, echoed from EditorState; drags constrain through it.
    var cropAspect: CropAspect = .free
    /// Crop confinement (canvas, or the target layer's frame), echoed from
    /// EditorState. Nil falls back to the full document.
    var cropBounds: CGRect?

    /// In-progress crop-rect drag. `startRect` restores on Esc and on
    /// click-without-drag.
    struct CropDrag {
        enum Kind {
            case resize(ResizeHandle)
            case move
            /// Drawing a new box from `anchor`. Space held part way slides
            /// the anchor with the box (`Crop.slidDraw`), so it can change.
            case define(anchor: CGPoint)
        }
        var kind: Kind
        let startRect: CGRect?
        var lastPoint: CGPoint
        /// Where the press landed, in view points, and whether the pointer
        /// has since travelled past the click tolerance. A click that never
        /// does is a click, so it keeps the box it found.
        var pressView: CGPoint = .zero
        var moved = false
    }
    var cropDrag: CropDrag?
    /// Space is down with the Crop tool in hand: the pointer is an open hand
    /// and a press carries the box, and a box being drawn slides instead of
    /// growing. Set and cleared by the key itself (`keyDown`/`keyUp`).
    var cropSpaceHeld = false
    /// Selected layer (committed state, echoed from EditorState). Only
    /// `apply` writes this and the two below; it lives in CanvasDisplay.swift,
    /// and an extension in another file cannot reach a private setter.
    var selectedLayerID: UUID? {
        didSet {
            // The points picked inside a path belong to THAT path: its numbers
            // mean nothing once something else is picked, and a stale one would
            // aim the next Delete at a point of a shape nobody is looking at.
            guard selectedLayerID != oldValue else { return }
            pathAnchorSelection = []
            pathAnchorDrag = nil
            pathPointSweep = nil
        }
    }
    /// Selected layer's frame in document coordinates (committed state).
    var selectedLayerFrame: CGRect?
    /// The group the pointer is inside, echoed from EditorState (`CanvasGroups.swift`).
    var groupContext: UUID?
    /// The marquee's multi-selection, echoed from EditorState (committed).
    /// Read by the frame chrome too, so every picked screen's name tints.
    var multiSelectedLayerIDs: Set<UUID> = []
    /// The ring each clip pushed in past the frame wears when picked, in
    /// document points, echoed from EditorState (`PhotonzDocument.frameRings`).
    /// The canvas cannot work it out itself: the document it holds is posed,
    /// and the ring is read against the clip's own box. A click past a ring
    /// passes that clip by (`clickable(at:)`).
    var frameRings: [UUID: CGRect] = [:]
    /// Every layer currently picked, however it got there: the multi-selection
    /// plus the single primary selection. What a ⇧-sweep adds to.
    var pickedLayerIDs: Set<UUID> {
        multiSelectedLayerIDs.union(selectedLayerID.map { [$0] } ?? [])
    }
    /// Pre-rendered drag preview from EditorState; arrives async after drag start
    /// and outlives the drag until the post-commit render lands.
    var dragPreview: DragPreview?
    /// In-progress marquee (document coordinates). While set, it is what the
    /// ants display — same zero-latency-echo pattern as pan/zoom.
    var marquee: MarqueeDrag?
    /// What the press that started `marquee` meant for the selection, latched
    /// at gesture start: plain replaces it, ⇧ spares it (a ⇧-click that missed
    /// the layer it was aimed at).
    var marqueePress: BareCanvasPress = .replaces
    /// The group the press that started `marquee` was standing inside, latched
    /// at gesture start. It has to be latched: a plain press on bare canvas
    /// lets go of the selection, and letting go of the selection is what puts
    /// you back at the top level, so by the time the band is released the
    /// level it was swept at is already gone.
    var marqueeContext: UUID?
    /// The box a band that never travels picks instead of picking nothing,
    /// latched at gesture start. It is the screen a sweep started on: a drag
    /// across a screen's empty surface sweeps what is on it, but a CLICK on
    /// that same surface has always picked the screen, and still does. Nil for
    /// every band started out on bare canvas, where a click means nothing.
    var marqueeClickTarget: UUID?
    /// In-progress region-select drag (rect/ellipse tools). The combine mode
    /// is latched from the modifiers at gesture start (⇧ add, ⌥ subtract,
    /// ⇧⌥ intersect); the ants preview the live boolean combination.
    var regionDrag: (drag: MarqueeDrag, mode: SelectionRegion.Mode, isEllipse: Bool)?
    /// Live modifier state, for the selection cursor's +/−/× badge.
    var pointerModifiers: NSEvent.ModifierFlags = []
    /// In-flight region CONTENT move (select tool dragging inside a pixel
    /// region — Photoshop Move-tool semantics). EditorState holds the lifted
    /// bitmaps; `frame` is the content's doc frame at drag start.
    var regionContentDrag: (start: CGPoint, current: CGPoint, frame: CGRect)?
    /// Post-commit sprite hold for a region move: the content frame isn't the
    /// layer frame, so the standard selectedLayerFrame hold can't cover it.
    var regionMoveHoldFrame: CGRect?
    /// In-flight outline-only move (marquee tool plain-drag starting inside
    /// the region): moves the ants, never pixels (Photoshop).
    var regionOutlineDrag: (start: CGPoint, current: CGPoint, base: SelectionRegion)?

    /// Whole-pixel drag delta so moved content/outlines stay pixel-aligned.
    func roundedDelta(from start: CGPoint, to current: CGPoint) -> CGPoint {
        CGPoint(x: (current.x - start.x).rounded(), y: (current.y - start.y).rounded())
    }
    /// The active tool, echoed from EditorState. Annotation tools reroute the
    /// pointer from hit-test/marquee into drag-to-create.
    var tool: Tool = .select {
        // The paper the dry media catch on is worked out once per launch;
        // picking the Brush up starts it off the main thread, so the first
        // stroke never waits for it.
        didSet { if tool == .brush, oldValue != .brush { PaperGrain.prepare() } }
    }
    /// A drag with the Hand in flight: the view follows the pointer and the
    /// document is never touched (`HandPan`).
    var handPan: HandPan?
    /// View mode: presses pick nothing (`CanvasView.isWatching`).
    var isWatching = false
    /// Preview: the page is being tried (`CanvasView.isPreviewing`).
    var isPreviewing = false
    var onPreview: (CanvasPreviewEvent) -> Void = { _ in }
    var captionCloseRequest = 0
    var typeInLayerToken = 0
    /// In-progress drag-to-create (document coordinates).
    var annotationDrag: AnnotationDrag?
    /// The path being laid down with the Pen (Next, `next-pen`). The one tool
    /// that draws over several clicks, so its state outlives a single press;
    /// every decision it makes lives in `PenSession` and is tested there.
    var penSession = PenSession()
    /// The stroke being painted with the Brush (Next, `next-brush`), nil
    /// between strokes (`CanvasBrush`).
    var brushStroke: BrushLiveStroke?
    /// The paint drawn ahead of the next brush press, the one wanted next, and
    /// whether one is being drawn now (`warmBrushPaint`).
    var brushPreparedPaint: BrushPreparedPaint?
    var brushPaintWanted: BrushPaintRequest?
    var brushPaintDrawing = false
    /// Holds the live stroke's overlay over the composite, and the overlays
    /// of strokes handed over whose picture is not on screen yet.
    let brushLayer = CALayer()
    /// Strokes handed over, each overlay up until the picture holding it is
    /// (`settleBrushLandings`).
    var brushLandings: [BrushOverlay] = []
    /// Keeps a held airbrush spraying: while the button is down and the
    /// pointer still, it hands the stroke another sample where the pointer is
    /// (`CanvasBrush`, `BrushPlacement.dwellInterval`).
    var brushDwellTimer: Timer?
    /// The ring cursor for the tip at the last size it was drawn for.
    var brushCursorCache: (diameter: CGFloat, cursor: NSCursor)?
    /// The last line handed to the chip under the canvas. The line is worked
    /// out on every mouse move now that it answers what is under the pointer,
    /// and handing SwiftUI the same sentence sixty times a second would redraw
    /// the editor for nothing.
    var lastPenHint: String?
    /// The run of the path already placed, plus the run to the pointer, drawn
    /// the way the finished shape will be drawn (filled once it would close).
    let penPathLayer = CAShapeLayer()
    /// The anchors placed so far, as small dots.
    let penAnchorsLayer = CAShapeLayer()
    /// The handles being pulled out of the anchor under the hand: the two arms
    /// and their ends.
    let penHandlesLayer = CAShapeLayer()
    /// The ring round the anchor a click would land ON: the first one when it
    /// would close, the last one when it would finish.
    let penTargetLayer = CAShapeLayer()
    /// The mark that says where a press would put the FIRST point of a shape,
    /// drawn while you are still hovering (`CanvasDrawLanding`). An open ring
    /// in the system accent, so it sits on the crossing it is pointing at
    /// without covering it, with a white hairline just outside so it reads over
    /// a photograph.
    let drawLandingLayer = CAShapeLayer()
    let drawLandingEdgeLayer = CAShapeLayer()
    /// The pill beside that ring inside an icon frame, naming the place in
    /// the icon's own units ("15, 13"), and the words on it
    /// (`CanvasDrawLanding`, the icon mock's snap readout).
    let iconSnapReadoutLayer = CAShapeLayer()
    let iconSnapReadoutTextLayer = CATextLayer()
    /// What that pill says right now, nil when none is showing. A scripted
    /// walk reads it through `liveIconSnapReadout`.
    var iconSnapReadoutShown: String?
    /// The document point that ring is on right now, nil when none is showing.
    /// A scripted walk reads it through `liveDrawLanding`.
    var drawLandingShown: CGPoint?
    /// Which points of the picked path are picked within it (Next,
    /// `next-reshape-a-path`). Canvas state, never in the document: what is
    /// picked is a fact about this window, like a marquee.
    var pathAnchorSelection: Set<Int> = []
    /// A point or a lever being dragged right now.
    var pathAnchorDrag: PathAnchorDrag?
    /// A box being swept over the points of the picked path right now.
    var pathPointSweep: PathPointSweepDrag?
    /// A knob inside one of the picked path's corners being pulled right now
    /// (`CanvasPathCorners.swift`).
    var pathCornerDrag: PathCornerDrag?
    /// Whether the pointer is over the picked path, which is when the knobs
    /// inside its corners show.
    var pathCornerKnobsHovered = false
    /// Those knobs.
    let pathCornerKnobsLayer = CAShapeLayer()
    /// Every point of the picked path, as a dot each: round for a smooth bend,
    /// square for a hard corner.
    let pathAnchorsLayer = CAShapeLayer()
    /// The points picked within it, filled rather than hollow.
    let pathPickedAnchorsLayer = CAShapeLayer()
    /// The levers of the picked points: the arms and the dot on each end.
    let pathLeversLayer = CAShapeLayer()
    /// The curve picked words are set along, drawn as a thin dashed line under
    /// its points: the curve itself draws nothing, so without this its points
    /// would float over the words with no line between them.
    let pathGuideLayer = CAShapeLayer()
    /// The point the picked layer's TURN turns around (Next, `next-motion`),
    /// echoed from the editor: nil whenever nothing picked is turning.
    var motionPivot: MotionPivotHandle?
    /// That point, while it is under the hand.
    var motionPivotDrag: MotionPivotDrag?
    /// Escape called the pivot drag off while the button was still down. The
    /// rest of that gesture belongs to nobody: without this it would fall
    /// through to the shape underneath and start moving the layer the pivot
    /// was sitting on.
    var motionPivotCancelled = false
    /// The crosshair in its ring, its white rim, and the word for what it is.
    let motionPivotLayer = CAShapeLayer()
    let motionPivotHaloLayer = CAShapeLayer()
    let motionPivotLabelLayer = CATextLayer()
    /// The picked layer's path (`CanvasMotionPath.swift`), echoed from the
    /// editor: nil whenever the picked layer does not travel.
    var motionPath: MotionPathOnCanvas?
    /// A handle on it, while it is under the hand.
    var motionPathDrag: MotionPathDrag?
    /// Escape called the bend off with the button still down: the rest of
    /// that gesture belongs to nobody, as with the pivot.
    var motionPathCancelled = false
    /// The dashed route and its rim, the rings on the keys, the squares on
    /// the middles.
    let motionPathLineLayer = CAShapeLayer()
    let motionPathHaloLayer = CAShapeLayer()
    let motionPathKeysLayer = CAShapeLayer()
    let motionPathPickedKeysLayer = CAShapeLayer()
    let motionPathHandlesLayer = CAShapeLayer()
    /// The shape the points on screen were last drawn FROM, and the space they
    /// were mapped out through. Kept so a walk can ask, while the button is
    /// still down, whether the chrome is on the shape the canvas is drawing
    /// (`pathChromeDrift`).
    var pathChromeShowing: PathContent?
    var pathChromeSpace = PathEditSpace(frame: .zero, transform: .identity, pivot: nil)
    /// The last line handed to the chip, so the same words are not published
    /// again on every overlay pass.
    var pathEditHintShowing: String?
    /// The worst that drift got over the drag that is running, or the last one
    /// that ran. Reset by the press that starts a drag.
    var pathChromeDriftPeak: CGFloat = 0
    /// Set by a press that committed the fresh arrow's caption field with the
    /// Arrow tool still in hand; mouse-up decides whether it was a click (hand
    /// back to Select) or a drag (the next arrow).
    var pressClosedCaptionField = false
    /// What the Pen is armed with, echoed from EditorState. Read as the first
    /// anchor goes down; see `PenSession.startingPaint`.
    var penPaint: Paint = Paint(hex: PathContent.defaultColorHex)
    /// How thick, echoed the same way and read at the same moment; see
    /// `PenSession.startingStrokeWidth`.
    var penStrokeWidth: CGFloat = PathContent.defaultStrokeWidth
    /// Whether the Width and the ink were set by hand on the tool bar since
    /// the last path landed (`EditorState.penKeepsOwnWidth`).
    var penKeepsOwnWidth = false
    var penKeepsOwnInk = false
    /// Whether that weight is one somebody asked for, echoed the same way. Only
    /// a weight nobody chose is an icon frame's to thin (`IconStrokeWeight`).
    var armedStrokeWidthIsChosen: Bool = false
    /// What the Brush is armed with, echoed from EditorState and read as each
    /// stroke begins. A new size redraws the ring under the pointer at once,
    /// so a press of [ or ] shows what the next stroke will cover without
    /// waiting for the mouse to move.
    var brushSettings = BrushSettings(medium: .charcoal) {
        didSet {
            guard brushSettings.size != oldValue.size, tool == .brush, let window else { return }
            window.invalidateCursorRects(for: self)
            let local = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if grabCursor == nil, bounds.contains(local) { brushCursor.set() }
        }
    }
    var brushColorHex = AnnotationStyles.defaultBrushColorHex

    /// Styled content for the active tool, echoed from EditorState; the in-flight
    /// preview strokes with this so it matches the committed rasterization.
    var annotationContent: AnnotationContent?
    /// What the Zoom Callout tool is set to draw, echoed from EditorState. The
    /// drag box previews in it and the creation flight lands in it, so choosing
    /// Circle is visible from the first drag rather than after it.
    var calloutShape: ZoomCalloutShape = .rectangle
    /// How much the next magnifier magnifies, echoed from EditorState so the
    /// box that flies out of the drag is the size the one that lands will be.
    var calloutMagnification: CGFloat = ZoomCalloutBuilder.defaultMagnification
    /// The band tint the next magnifier lands with, echoed from EditorState.
    var calloutFillOpacity: CGFloat = ZoomCalloutContent.defaultFillOpacity
    /// Whether the Lens tool in hand is set to Magnify (Next, `LensKind`). It
    /// is the one lens kind whose drag marks a region somewhere ELSE on the
    /// picture, so the draft, the flight and the commit are the callout's.
    var lensMagnifies: Bool = false
    /// The draft layer style for the active shape tool (border/corner radius);
    /// the create preview draws its border so outline-only rectangles show.
    var annotationStyle: LayerStyle?
    var measureContent: MeasureContent?
    /// Live label-size preview for the selected caliper during a slider drag.
    /// In-progress 3-click caliper placement: click foot A → move → click foot B →
    /// move → click sets the head (depth + direction). Nil = idle (hover only).
    enum MeasurePlacement {
        case firstPlaced(foot1: CGPoint)                                   // seeking foot B
        case secondPlaced(foot1: CGPoint, foot2: CGPoint, mode: MeasureMode) // seeking head
    }
    var measurePlacement: MeasurePlacement?
    /// The direction ⇧ is holding the caliper being PLACED in: latched the
    /// moment the key goes down and dropped the moment it comes up, so the
    /// pointer can travel into the other direction without the measurement
    /// changing its mind. Lives beside `measurePlacement` rather than inside it
    /// because it is the pointer's business, not the placement's, and it dies
    /// with the placement it belongs to.
    var measurePlacementHold: MeasureLineHold?
    /// What the Measure tool does when you click (Next). Distance is the only
    /// mode that draws nothing under an idle pointer.
    /// A new mode, or a `[` / `]`, is the person asking for a different
    /// preview, so either one wakes a preview resting after a landed click.
    var measureToolMode: MeasureToolMode = .distance {
        didSet { if oldValue != measureToolMode { measurePreviewRestsAt = nil } }
    }
    /// Which rung of the element ladder Size mode shows (`[` / `]`), counted
    /// from the rung the ladder starts on.
    var measureCandidateLevel = 0 {
        didSet { if oldValue != measureCandidateLevel { measurePreviewRestsAt = nil } }
    }
    /// How many rungs the ladder under the pointer has below the one it starts
    /// on (a button's own label is one below the button), so `[` stops there.
    var measureLadderBelowStart = 0
    /// The rect Size mode is previewing right now — exactly what a click
    /// commits, so what you see and what you get can never disagree.
    var measureElementPreview: CGRect?
    /// The elements touching that rect, read off the capture. Detection costs
    /// real milliseconds and the pick only changes when the pointer crosses
    /// into another element, so the answer is kept until it does.
    var measureElementNeighbors: [CGRect] = []
    var measureNeighborCache: (rect: CGRect, reach: CGFloat, neighbors: [CGRect])?
    /// The two elements bounding the gap under the pointer, kept until the gap
    /// itself changes so a mouse move inside one gap costs no detection.
    var measureGapSubjectCache: (gap: GapMeasurement, subjects: [CGRect])?
    /// The gap Gap mode is previewing right now, same contract.
    var measureGapPreview: GapMeasurement?
    /// Where (view space) a Size or Gap click just landed. The Measure tool
    /// stays in hand after one (2026-10-11), and the preview under a pointer
    /// that has not moved would draw the very numbers that just landed a
    /// second time beside them, so it rests until the pointer moves away.
    var measurePreviewRestsAt: CGPoint?
    /// Alignment mode (Next `next-measure-align`): whether Measure drags draw a
    /// checking guide, and the in-flight guide drag (document coordinates).
    var measureChecksAlignment: Bool { measureToolMode == .alignment }
    /// Snap option (Next `next-measure-center-snap`): measure snapping also
    /// offers element/gap centers, echoed from EditorState via the wrapper.
    var measureSnapsToCenters = false
    var alignmentDrag: (anchor: CGPoint, current: CGPoint)?
    /// Size mode's box: a press-drag draws a rough box round something and
    /// release measures what it snaps to (the user, 2026-10-11). Document
    /// coordinates; nil until the press has really moved.
    var sizeBoxDrag: (anchor: CGPoint, current: CGPoint)?
    /// What the box in hand snaps to right now, nil when nothing is wholly
    /// inside it.
    var sizeBoxSnap: CGRect?
    /// Dashed live preview of the guide being dragged.
    let alignmentPreviewLayer = CAShapeLayer()
    /// The mouse-down location (view space) of the current measure press, to tell
    /// a click from a press-drag on release.
    var measurePressDownView: CGPoint?
    /// True between the mouse-down that first placed foot A and its mouse-up, so a
    /// no-drag release stays in click/click mode while a dragged release completes
    /// the measuring line (down/drag/release).
    var measureFirstFootPress = false
    /// In-flight drag of one of a placed caliper's three handles (a foot or head).
    var measureHandleDrag: MeasureHandleDrag?
    /// Dragging a selected arrow's caption pill to the spot you want (Next
    /// `next-arrow-captions`). The grip is kept, like the caliper's readout
    /// grab: a pill taken hold of near its edge stays under the pointer.
    struct CaptionDrag {
        let layerID: UUID
        /// Pointer minus pill center at the grab, document space.
        let grip: CGSize
        let startCenter: CGPoint
        var current: CGPoint
        /// Where the pill centers with this drag applied.
        var center: CGPoint { CGPoint(x: current.x - grip.width, y: current.y - grip.height) }
    }
    var captionDrag: CaptionDrag?
    /// Detected UI edges, mirrored from EditorState; measure corners magnetize to
    /// these (and the pixel grid) while dragging.
    var edgeMap = EdgeMap.empty
    var lumaField = LumaField.empty
    /// Document-space x/y of the edge(s) a measure corner is currently snapped to,
    /// drawn as a highlight while the corner is held. Cleared on mouse-up.
    var snapGuide: (x: CGFloat?, y: CGFloat?)?
    /// Which axes this drag is still allowed to catch lines on, from the
    /// direction the hand is actually travelling: dragging a leg up and down
    /// shouldn't flash vertical guides past it. The gate keeps its decision
    /// while the travel is ambiguous, so it cannot toggle under a wobble.
    private var dragGate = DragAxisGate()
    /// The lines THIS drag is standing on, and whether ⌘ has freed it. Every
    /// snapping drag on the canvas — a measure foot, a layer edge, a corner, a
    /// whole layer, a region — reads and writes this one piece of state, which
    /// is what makes all of them behave the same way: a line that is showing
    /// keeps the drag until the pointer is clearly away from it.
    var snapHold = SnapHold()
    /// In-flight swap drag: a filled slot of the SELECTED collage picked up.
    var slotDrag: (collageID: UUID, from: Int)?
    /// The slot any eligible drag is currently hovering (drop/absorb/swap target).
    var hoverSlot: (collageID: UUID, index: Int)?
    /// The Canvas pseudo-selection, echoed from EditorState: boundary handles
    /// on the document rect; drags resize the canvas itself.
    var isCanvasSelected = false
    /// In-flight canvas-boundary resize: the proposed rect may grow in any
    /// direction (negative origin = space added on the left/top); commit maps
    /// it to setCanvasSize + the anchor opposite the dragged handle — or
    /// `.center` when ⇧ made the drag symmetric (content stays centered).
    var canvasResizeDrag: (handle: ResizeHandle, rect: CGRect, centered: Bool)?

    /// Suppresses edge captures on the axis the drag is not travelling along.
    /// The suppressed axis falls back to the pixel grid, and drops whatever it
    /// was holding: a line nobody may catch is not a line anyone is standing on.
    func axisGated(_ snap: EdgeSnapping.Snap, raw p: CGPoint) -> EdgeSnapping.Snap {
        var snap = snap
        if !dragGate.capturesX, snap.guideX != nil {
            snap.point.x = p.x.rounded()
            snap.guideX = nil
        }
        if !dragGate.capturesY, snap.guideY != nil {
            snap.point.y = p.y.rounded()
            snap.guideY = nil
        }
        return snap
    }

    /// The document point an annotation end should take this event: magnetized
    /// onto the picture's own edges, or left exactly under the pointer when the
    /// magnet is refused. Sets the yellow guide as a side effect, so drawing an
    /// arrow says what it caught the same way a caliper does.
    ///
    /// Two keys refuse the magnet and they refuse it differently. ⌘ is the
    /// deliberate one and it LATCHES, the same as everywhere else on the
    /// canvas: a magnet that came back when the key came up would move the
    /// thing you had just placed by hand. ⇧ refuses it only while it is held —
    /// a constrained drag pins the mark to 45 degrees around its other end, so
    /// the angle owns the point and a magnet could only fight it, but ⇧ is a
    /// live constraint a hand presses and lets go of mid-drag.
    func snappedAnnotationPoint(_ p: CGPoint, shape: AnnotationShape?,
                                        opposite: CGPoint?, event: NSEvent) -> CGPoint {
        guard let viewport else {
            snapGuide = nil
            annotationGridSnap = (nil, nil)
            return p
        }
        let held = snapHold(freeing: event.modifierFlags.contains(.command))
        let refused = held.isFree || event.modifierFlags.contains(.shift)
        if held.isFree { drawGridHold.free() }
        // Inside an icon frame a shape drawn there lands on the icon's own
        // units, keylines and the shapes already on it, exactly as the Pen's
        // points do (`IconSnap`), and the picture's borders and the canvas grid
        // have no say. ⌘ still frees it. ⇧ does not: a square from a whole
        // corner to a whole corner is still whole. The icon is the one under
        // the end that stays put, so a box dragged past the edge keeps its
        // units. Reshaping a line already drawn keeps the magnets it had.
        if !held.isFree, endpointDrag == nil, let icon = iconSnap(at: opposite ?? p) {
            snapGuide = nil
            annotationGridSnap = (nil, nil)
            return icon.point(nearest: p, zoom: viewport.zoom)
        }
        let pull = canvasGridPull(at: opposite ?? p)
        let snap = AnnotationSnapping.snap(p, shape: shape, opposite: opposite,
                                           edges: edgeMap, zoom: viewport.zoom,
                                           free: refused, holding: held,
                                           gridHolding: drawGridHold,
                                           gridSpacing: pull.spacing,
                                           gridOrigin: pull.origin,
                                           gridAxes: pull.axes,
                                           guides: canvasSnapGuides)
        snapGuide = (snap.guideX, snap.guideY)
        annotationGridSnap = (snap.gridX, snap.gridY)
        snapHold.caught(x: snap.guideX, y: snap.guideY)
        drawGridHold.caught(x: snap.gridX, y: snap.gridY)
        return snap.point
    }

    /// The document point a click with the Text tool should drop its block at.
    ///
    /// With the grid on, a shape you draw starts and ends on lines you can
    /// see; a caption placed on the same graph paper landed wherever the
    /// pointer happened to be, which is the one thing on the canvas that did
    /// not sit on the paper. So the click is quantized the same way, and ⌘
    /// hands the point straight back the way it does everywhere else.
    ///
    /// It asks for a shapeless point with no other end, which is a narrower
    /// question than a drawn shape asks:
    ///
    /// - No edge magnets. Text has never had them, and a click carries no
    ///   direction to say which border it meant, so a caption dropped near a
    ///   line of the screenshot would jump onto that line's baseline.
    /// - No one cell floor. A click has no opposite end to be floored away
    ///   from, so there is no shape for a minimum size to protect.
    /// - Pinned guides, though. They are the one kind of line that is not
    ///   guessed from the picture: you put each one there by hand, on purpose,
    ///   and a caption is exactly the thing people line up on a margin they
    ///   pinned. Nothing lights up for it, because a click is over before a
    ///   line could be read — the caption simply lands on the guide.
    /// - No snap memory, in either direction. One click stands on nothing and
    ///   leaves nothing behind for the next gesture to stand on.
    func snappedTextOrigin(_ p: CGPoint, event: NSEvent) -> CGPoint {
        guard let viewport else { return p }
        let pull = canvasGridPull(at: p)
        return AnnotationSnapping.snap(p, shape: nil, opposite: nil, edges: edgeMap,
                                       zoom: viewport.zoom,
                                       free: event.modifierFlags.contains(.command),
                                       gridSpacing: pull.spacing,
                                       gridOrigin: pull.origin,
                                       gridAxes: pull.axes,
                                       guides: canvasSnapGuides).point
    }

    /// The grid lines the shape being DRAWN is standing on, lit while the drag
    /// runs. The move and resize drags carry theirs on their own snap result;
    /// a draw has two loose ends rather than a frame, so the answer lives here
    /// and `refreshGridSnapLines` reads it alongside the others.
    var annotationGridSnap: (x: CGFloat?, y: CGFloat?) = (nil, nil)

    /// A draw's memory of the GRID lines it is standing on, kept apart from
    /// `snapHold`, which remembers the picture's own borders.
    ///
    /// They cannot share one, because a held line is handed straight back as
    /// the guide: a grid line put into the edge memory comes back out claiming
    /// to be a border found in the picture, so the yellow guide lights for a
    /// line of graph paper and the grid's own quantize never gets a turn. Ask
    /// them separately and each keeps its own meaning.
    var drawGridHold = SnapHold.none

    /// A fresh draw starts with nothing caught. The press that begins one does
    /// not go through `resetDragMotion`, so without this the next shape would
    /// open standing on the last shape's lines.
    func resetDrawSnapMemory() {
        snapHold = .none
        drawGridHold = .none
    }

    /// Feeds the direction gate; call once per mouseDragged before snapping.
    func trackDragMotion(_ p: CGPoint) {
        dragGate.track(p)
    }

    /// A new drag starts with no direction and nothing caught.
    func resetDragMotion(_ p: CGPoint) {
        dragGate.reset(at: p)
        snapHold = .none
    }

    /// The lines a snapping drag may keep holding this event. ⌘ empties it and
    /// latches it empty for the rest of the drag: a magnet that came back when
    /// the key came up would move the thing you had just placed by hand.
    func snapHold(freeing free: Bool) -> SnapHold {
        if free { snapHold.free() }
        return snapHold
    }

    /// A captioned arrow's pill footprint in document space, at the width the
    /// label is really drawn at. Dragging it moves the label.
    func captionPillRect(_ layer: Layer) -> CGRect? {
        CanvasGrab.captionPillRect(of: layer,
                                   captionPillSize: layer.measuredCaptionPillSize)
    }

    /// The composite that was on screen when an annotation was committed. The
    /// preview shape stays up until a *different* image arrives, so the new
    /// annotation doesn't flash out while the re-render is in flight.
    var annotationCommitImage: CGImage?
    /// Current text style, echoed from EditorState; the inline editor restyles
    /// live when the font picker changes it. The string field is ignored.
    var textContent: TextContent?

    /// In-progress inline text edit (or arrow caption entry, which reuses the
    /// same editor overlay).
    struct TextEditSession {
        /// Nil while placing a new text block; set when re-editing a layer
        /// (or always, for a caption session).
        let layerID: UUID?
        /// The text frame's top-left in document coordinates — or, for a
        /// caption session, the pill's CENTER (the editor stays centered on it).
        let origin: CGPoint
        /// Non-nil marks this as an arrow-caption session and carries the
        /// caption's fixed style (white text at the caption font size).
        var captionStyle: TextContent?
        /// The arrow being captioned, so the editor can sit exactly where the
        /// pill for the CURRENT draft will render (it grows away from the tail
        /// and slides onto the picture the same way the committed pill does).
        var captionLayer: Layer?
        /// Where the pill hangs from and which way it grows, picked once when
        /// the field opened and held for the whole session: what you type
        /// extends the bubble away from the arrow, and nothing slides under the
        /// cursor mid-word. Committing writes this same spot.
        var captionPlacement = CaptionPlacement()
        /// Where the words sit in the box being re-edited. The font picker's
        /// style carries no placement, so restyling mid-edit used to drop a
        /// centred label to the left edge for as long as you were typing it;
        /// the session holds the placement and stamps it back on instead.
        var alignment: TextAlign?
        var verticalAlignment: TextVerticalAlign?
        /// True where the box being re-edited is one line and stays one line —
        /// a bar title. Rides on the session for the same reason the placement
        /// does: the font picker's style has never heard of the bar, so
        /// without this the draft wrapped into the bar's room while you typed
        /// and snapped back to one line on Return.
        var staysOnOneLine: Bool?
    }
    var textSession: TextEditSession?
    /// The session's editor overlay, positioned/scaled to track the viewport.
    var textEditor: NSTextView?
    /// The bubble drawn behind an arrow caption's editor, so the draft sits in
    /// the same pill the committed caption renders in. Nil for text sessions.
    var captionPill: CaptionPillView?
    /// What a title's words throw while they are typed, drawn behind the field.
    /// Nil whenever the words being typed wear no shadow.
    var textDraftShadow: TextDraftShadowView?
    /// The bubble an open caption field is drawing RIGHT NOW, in document
    /// points, or nil when no caption is being typed. `layoutCaptionEditor`
    /// works this box out every keystroke to place the field; publishing it is
    /// what lets the blue selection outline be drawn round the same rectangle
    /// instead of round the caption still on disk.
    var captionDraftPillRect: CGRect?
    /// The zoom `textEditor`'s font was last scaled for.
    var textEditorZoom: CGFloat = 0
    /// The style `textEditor` was last configured with (string empty), so
    /// font-picker changes mid-edit restyle the draft exactly once.
    var textEditorContent: TextContent?

    /// The layer whose name is open for typing on the canvas, and the field
    /// doing the typing. A name above a box is chrome rather than a text layer,
    /// so it gets a plain one-line field of its own instead of the inline
    /// editor above. See `CanvasNames.swift`.
    var canvasRenameID: UUID?
    var canvasNameField: CanvasNameFieldView?
    /// The name under the pointer, a screen's or a component's. It tints, which
    /// is the only thing telling anyone the name can be clicked at all.
    var hoveredNameLabelID: UUID?
    /// The component drawing the pointer is resting ON, as opposed to its name.
    /// That drawing spells its whole name out above itself while you look at
    /// it, which is how a copy wearing a bare mark says which component it came
    /// from without every copy on a screen shouting it at once
    /// (`CanvasNameLabels.caption`).
    var lookedAtComponentID: UUID?

    /// In-progress layer move.
    struct MoveDrag {
        let layerID: UUID
        /// Pointer offset from the frame origin at grab time (doc coords).
        let grabOffset: CGPoint
        let size: CGSize
        let startOrigin: CGPoint
        /// The boxes this drag can line itself up with, in canvas coordinates.
        /// Gathered ONCE at grab time: nothing but the dragged layer moves
        /// during a drag, so a crowded document costs nothing per frame.
        var peers: [CGRect] = []
        /// The columns of every screen showing them, in canvas coordinates,
        /// gathered ONCE at grab time beside the peers. They pull sideways
        /// only, so nothing on a screen quietly sticks to its top edge, and
        /// they are empty for every document with no screen showing columns —
        /// which is a screenshot, a plain canvas, and a screen with the switch
        /// off. See `FrameColumns`.
        var columns: [CGRect] = []
        var snapped: Snapping.Result
        /// Becomes true once the pointer travels past the click tolerance;
        /// a click that never moves selects without committing a move.
        var moved = false
        /// ⌥ was held: the original stays put and a copy is what travels.
        /// It latches ON and never off, so pressing ⌥ after the drag started
        /// still copies and letting go before the mouse does not take the copy
        /// away — a modifier released a moment early is not a change of mind.
        var copying = false
    }
    var moveDrag: MoveDrag?

    /// In-progress move of a whole multi-selection. What is being dragged is
    /// the BOX the selection makes: every member is offset by the same amount,
    /// so the group of layers keeps its shape and lines up by its outer edges
    /// rather than by whichever piece happens to be under the pointer.
    struct MultiMoveDrag {
        let plan: MultiLayerDrag
        /// The layer the press landed on, and the group it was resolved in.
        /// A press that never travels is a click on that one layer, and a
        /// click on one of several picked things narrows the selection to it.
        let pick: (id: UUID, context: UUID?)
        /// Pointer offset from the selection box's origin at grab time.
        let grabOffset: CGPoint
        /// The boxes this drag can line itself up with, in canvas coordinates,
        /// gathered ONCE at grab time. Every member is left out: they all
        /// travel with the drag, so none of them is something to line up with.
        var peers: [CGRect] = []
        /// The columns of every screen showing them, in canvas coordinates,
        /// gathered ONCE at grab time beside the peers. They pull sideways
        /// only, so nothing on a screen quietly sticks to its top edge, and
        /// they are empty for every document with no screen showing columns —
        /// which is a screenshot, a plain canvas, and a screen with the switch
        /// off. See `FrameColumns`.
        var columns: [CGRect] = []
        var snapped: Snapping.Result
        /// Becomes true once the pointer travels past the click tolerance; a
        /// press that never moves keeps the selection and does nothing else.
        var moved = false
        /// ⌥ was held: the originals stay put and copies are what travel.
        /// Latches on and never off, exactly as it does for one layer.
        var copying = false

        /// How far everything has travelled from where it started.
        var delta: CGPoint {
            CGPoint(x: snapped.origin.x - plan.bounds.origin.x,
                    y: snapped.origin.y - plan.bounds.origin.y)
        }
    }
    var multiMove: MultiMoveDrag?

    /// In-progress handle resize.
    struct ResizeDrag {
        let layerID: UUID
        let handle: ResizeHandle
        let startFrame: CGRect
        var frame: CGRect
        /// The boxes the dragged EDGE lines itself up with, in canvas
        /// coordinates. Gathered ONCE at grab time, exactly as a move gathers
        /// them: nothing but this layer changes during the drag, so a crowded
        /// document costs nothing per frame. Empty for a layer that is rotated
        /// or skewed, whose handle space is not canvas space.
        var peers: [CGRect] = []
        /// The columns of every screen showing them, in canvas coordinates,
        /// gathered ONCE at grab time beside the peers. They pull sideways
        /// only, so nothing on a screen quietly sticks to its top edge, and
        /// they are empty for every document with no screen showing columns —
        /// which is a screenshot, a plain canvas, and a screen with the switch
        /// off. See `FrameColumns`.
        var columns: [CGRect] = []
        /// The guides the last snap put down, for the overlay to draw. A resize
        /// draws the same yellow lines a move does, because it is lining up
        /// with the same things.
        var snapped = Snapping.FrameResult(frame: .zero)
        /// The ways the handle has been taken past the side opposite: the
        /// layer is drawn mirrored on those axes, inside its own box, and
        /// mouse-up keeps it so (`Handles.resizeFlipping`).
        var flips: Set<FlipAxis> = []
        /// From where the press landed to the edge or corner it took, in
        /// document points: an edge pill of the reworked selection sits just
        /// outside its edge, so the edge follows the hand from where it IS
        /// rather than jumping out to the pointer (`CanvasSelectionGrips`).
        var grabOffset: CGPoint = .zero
    }
    var resizeDrag: ResizeDrag?
    /// Where a 3D model last settled in a drag (`CanvasSolidPlacement`).
    var settledSolid: [UUID: (target: CGRect, box: CGRect)] = [:]

    /// In-flight pull on one of the four dots inside a shape's corners
    /// (`next-corner-handles`).
    ///
    /// The live corners are kept HERE rather than read back off the document,
    /// because the preview only re-renders the picture: the dots and the blue
    /// outline have to curve by the number under the hand on the very same
    /// frame the hand moved.
    struct CornerRadiusDrag {
        let layerID: UUID
        let corner: CornerRadii.Corner
        let startRadii: CornerRadii
        var radii: CornerRadii
        /// Where the button went down, in the handle's own space.
        let press: CGPoint
        /// ⌥ is held: only the pulled corner moves. Read on every move, so the
        /// key can be taken up or let go part way through a pull.
        var oneCorner: Bool
        /// Latched once the hand has really travelled, so a press that wobbled
        /// leaves the corners as they were (`CornerRadiusHandles.pullHasBegun`).
        var moved = false
        /// True once the pull actually changed something, so a press that
        /// never moved commits nothing and leaves no empty undo step.
        var changed: Bool { radii != startRadii }
    }
    var cornerRadiusDrag: CornerRadiusDrag?

    /// True only between a move/resize COMMIT and the post-commit composite
    /// landing — the window in which the sprite must be held at the committed
    /// frame so it doesn't flash. A static click-select sets up a drag preview
    /// (for a possible drag) but must NOT hold the sprite: the sprite is a baked
    /// bitmap CALayer composites in gamma space, which renders semi-transparent
    /// effects (notably shadows) slightly differently than the linear-space CI
    /// composite — so a held sprite makes a selected layer's shadow visibly
    /// darker. Showing the real composite for a static selection avoids that.
    var holdSpriteUntilRender = false

    /// In-progress rotate (knob) or skew (⌥-corner) drag.
    struct TransformDragSession {
        enum Kind {
            case rotate(grabAngle: CGFloat)
            case skew(corner: ResizeHandle, grabPoint: CGPoint)
        }
        let layerID: UUID
        let kind: Kind
        let startTransform: LayerTransform
        let center: CGPoint
        let frameSize: CGSize
        var transform: LayerTransform
    }
    var transformDrag: TransformDragSession?
    /// A 3D handle in the hand: an arc on the turn knob or the depth arrow
    /// (`CanvasSpaceHandles.swift`).
    var spaceHandleDrag: SpaceHandleDrag?
    /// Where the 3D handles were last drawn, read by the press and the cue.
    var drawnSpaceHandles: DrawnSpaceHandles?
    // The reworked selection (`next-transform-modes`, `CanvasSelectionGrips`):
    // the mode the chip is on, the grips as last drawn, the one under the
    // resting pointer, and the layers they are drawn on.
    var transformMode: TransformMode = .size
    var transformModeLayerID: UUID?
    var drawnSelectionGrips: (layerID: UUID, grips: SelectionGrips)?
    var hoveredGrip: SelectionGrip?
    /// The grip a drag in flight took hold of, so it stays lit.
    var heldGrip: SelectionGrip?
    /// Skew & distort in the hand (`CanvasSelectionGrips`): the reshape the
    /// drag started from and the one under the pointer, read in the layer's
    /// own unturned plane through `toPlane`.
    struct ReshapeDragSession {
        let layerID: UUID
        let grip: SelectionGrip
        let start: LayerReshape
        var reshape: LayerReshape
        let press: CGPoint
        let toPlane: Homography
        let size: CGSize
        var moved: Bool
        var words: String
    }
    var reshapeDrag: ReshapeDragSession?
    /// Keystone picked from the menu: a corner keystones without Shift until
    /// the mode changes.
    var reshapeKeystone = false
    /// The picked layer's unreshaped box as last drawn, in canvas points, and
    /// its four corners in view points: what a reshape drag reads the pointer
    /// against.
    var drawnGripPlane: (layerID: UUID, box: CGRect, quad: [CGPoint])?
    /// The last ask from the menu for a mode (`EditorState.transformModeRequest`).
    var transformModeRequestToken = 0
    let reshapeGhostLayer = CAShapeLayer()
    let selectionGripsLayer = CALayer()
    let gripsShapeLayer = CAShapeLayer()
    let gripStemsLayer = CAShapeLayer()
    let gripGlyphsLayer = CAShapeLayer()
    let litGripLayer = CAShapeLayer()
    let litGripGlyphLayer = CAShapeLayer()
    let chipPlateLayer = CAShapeLayer()
    let chipPickedLayer = CAShapeLayer()
    let chipIconsLayer = CAShapeLayer()
    let chipPickedIconLayer = CAShapeLayer()
    /// Sit on Floor's icon while a lit floor holds the picked 3D model.
    let chipHeldIconLayer = CAShapeLayer()
    /// The hairline between a 3D model's modes and its placing buttons.
    let chipDividerLayer = CAShapeLayer()
    /// The dot on a chip button whose mode has something to reset: accent
    /// ringed in white, and white ringed in the accent on the picked button.
    let chipDotsLayer = CAShapeLayer()
    let chipPickedDotLayer = CAShapeLayer()
    /// The modes wearing a dot as last drawn, read by walks.
    var chipDots: [TransformMode] = []
    /// A reset says what it did on the tag for a moment
    /// (`EditorState.transformResetSaid`).
    var transformResetSaidToken = 0
    var gripTagSaid: (words: String, until: Date)?
    var onTransformResetRow: (TransformReset, UUID) -> Void = { _, _ in }
    /// A placing button on a 3D model's chip (`PlacementAction`).
    var onPlaceSolid: (PlacementAction, UUID) -> Void = { _, _ in }
    let gripTagLayer = CAShapeLayer()
    let gripTagTextLayer = CATextLayer()
    /// The tag above a shape picked in an icon (`CanvasSelectionGrips`).
    let iconPlaceTagLayer = CAShapeLayer()
    let iconPlaceTagTextLayer = CATextLayer()
    /// What it says right now, and where, for a scripted walk to read back.
    var iconPlaceTagShown: (words: String, plate: CGRect)?
    /// The perspective pill beside the chip in 3D, and the dashed lines to
    /// the vanishing point while the perspective is scrubbed.
    let perspectivePlateLayer = CAShapeLayer()
    let perspectiveIconLayer = CAShapeLayer()
    let perspectiveTextLayer = CATextLayer()
    let vanishingLinesLayer = CAShapeLayer()
    var gripTagShown: String?
    /// The 3D handle the pointer cue last found under the pointer, set while
    /// the cue is read so the arc that lights is the one a press takes.
    var cueSpaceHandle: SpaceHandle?
    /// The 3D handle lit under the resting pointer (`CanvasHandleHover`).
    var hoveredSpaceHandle: SpaceHandle?
    /// The name beside a pointer resting on a 3D handle, and the wait for it.
    let spaceLabelLayer = CAShapeLayer()
    let spaceLabelTextLayer = CATextLayer()
    var spaceLabelWait: Task<Void, Never>?
    var spaceLabelShown: String?
    // The hover every handle wears (`CanvasHandleHover`): where each drawing
    // put its handles, what the pointer cue last said, and the lit handle.
    var handleMarks: [ObjectIdentifier: (owner: CALayer, marks: [HandleMark])] = [:]
    var handleHoverCue: CanvasPointerCue?
    var handleHoverPoint: CGPoint?
    var litHandle: HandleMark?
    var litZoomCorner: ResizeHandle?
    let handleHoverLayer = CAShapeLayer()
    /// After a transform commit, the sprite keeps the final delta applied
    /// until the re-rendered composite lands (no flash-back).
    var transformHold: (layerID: UUID, start: LayerTransform, transform: LayerTransform)?

    /// Puts the grid on the right side of the picture.
    ///
    /// Switched ON it goes over the picture, so it is still there once you have
    /// drawn something on top of it. Switched off, when only the surround
    /// carries it, it goes UNDER, so the canvas's own drop shadow falls across
    /// the graph paper and the paper reads as the surface the picture is lying
    /// on. Above the drag preview is exactly where it used to sit, so the
    /// switched-on case is unchanged, and re-ordering only happens when the
    /// side actually changes.
    func placeCanvasGrid(overPicture: Bool) {
        guard let host = layer else { return }
        guard canvasGridOverPicture != overPicture
                || canvasGridContainer.superlayer !== host else { return }
        canvasGridOverPicture = overPicture
        canvasGridContainer.removeFromSuperlayer()
        if overPicture {
            host.insertSublayer(canvasGridContainer, above: previewOverlayLayer)
        } else {
            host.insertSublayer(canvasGridContainer, below: contentLayer)
        }
    }

    /// Maps a document point into the selected layer's untransformed frame
    /// space, so frame-handle hit-testing and resizing agree with where the
    /// (transformed) chrome draws.
    ///
    /// Two swings come off, in the order they were put on: first whatever the
    /// cards above it have been turned by (`uprightPoint`), then the layer's
    /// own turn. A label inside a card on a slant is then exactly as easy to
    /// grab by a corner as one lying flat on the canvas.
    ///
    /// A layer seen in space has its squares drawn on the card the camera
    /// sees, so the pointer comes back off that card's plane instead
    /// (`spaceHandlePoint`), and every square drawn there is a square a press
    /// takes.
    func handleSpacePoint(_ p: CGPoint, layer: Layer?) -> CGPoint {
        guard let layer, !placesBySight(layer) else { return p }
        if let back = spaceHandlePoint(p, layer: layer) { return back }
        return CanvasPointer.handleSpacePoint(uprightPoint(p, of: layer.id), layer: layer)
    }

    /// The pointer carried back off the plane a layer seen in space is drawn
    /// on, onto its own upright box, or nil for a layer drawn flat. The same
    /// map the chrome draws its outline and squares through
    /// (`PhotonzDocument.drawnMap`), so the two cannot disagree.
    func spaceHandlePoint(_ p: CGPoint, layer: Layer) -> CGPoint? {
        guard let document, document.isSeenInSpace else { return nil }
        return document.handleSpacePoint(fromDrawn: p, of: layer.id)
    }

    /// The resized frame for a handle drag: the standard opposite-anchor resize,
    /// plus the magnets on the edge the pointer is holding, plus — for text —
    /// width-only sizing with a re-wrapped height (the top edge stays put, the
    /// block grows downward), plus anchor compensation so the corner opposite
    /// the dragged handle stays fixed in screen space under any rotation/skew
    /// (a plain resize would swing it — the "resize after rotate" bug).
    ///
    /// The guides come back with the frame, so the canvas can draw the line
    /// that says what the edge just caught.
    func resizedFrame(for layer: Layer?, start: CGRect, handle: ResizeHandle,
                              pointer p: CGPoint, preserveAspect: Bool,
                              peers: [CGRect] = [], columns: [CGRect] = [],
                              gridSpacing: CGFloat? = nil,
                              gridOrigin: CGPoint = .zero,
                              gridAxes: CanvasGridAxes = .columnsAndRows,
                              guides: [CanvasGuide] = [],
                              holding held: SnapHold = .none,
                              flips: Set<FlipAxis> = [])
        -> Snapping.FrameResult {
        // A layer seen in space resizes along its own plane: the pointer is
        // read off the card it is drawn on, and the edge you are not holding
        // stays where it is drawn. The magnets are all upright lines, which a
        // turned card's edges cannot lie along, so none of them pull.
        if let layer, let document, document.isSeenInSpace,
           let spaced = document.spaceResizedFrame(
               of: layer.id, start: start, handle: handle, pointer: p,
               resize: { local in
                   var frame = ZoomCalloutBuilder.draggedFrame(layer, from: start, handle: handle, to: local,
                                                               keepingShape: preserveAspect)
                   if layer.resizeWidthOnly, layer.text != nil {
                       frame = layer.textResized(from: start, to: frame, handle: handle,
                                                 givingRoom: Experiments.shared.placementEnabled)
                   }
                   return frame
               }) {
            return Snapping.FrameResult(frame: spaced)
        }
        let local = handleSpacePoint(p, layer: layer)
        // Past the side opposite: worked out as the plain drag on the near
        // side of that side, then reflected across it, with no magnets (the
        // lines they would catch are on the other side). See
        // `Handles.resizeFlipping`.
        if !flips.isEmpty {
            let near = Handles.reflectedPointer(local, handle: handle, in: start, flips: flips)
            var frame = layer.map {
                ZoomCalloutBuilder.draggedFrame($0, from: start, handle: handle, to: near,
                                                keepingShape: preserveAspect)
            } ?? Handles.resize(start, dragging: handle, to: near, preserveAspect: preserveAspect)
            if let layer, layer.resizeWidthOnly, layer.text != nil {
                frame = layer.textResized(from: start, to: frame, handle: handle,
                                          givingRoom: Experiments.shared.placementEnabled)
            }
            frame = Handles.reflectedFrame(frame, handle: handle, in: start, flips: flips)
            if let layer {
                frame = Handles.anchoredFrame(start: start, proposed: frame, handle: handle,
                                              transform: layer.transform, flips: flips)
            }
            return Snapping.FrameResult(frame: frame)
        }
        var frame = layer.map {
            ZoomCalloutBuilder.draggedFrame($0, from: start, handle: handle, to: local,
                                            keepingShape: preserveAspect)
        } ?? Handles.resize(start, dragging: handle, to: local, preserveAspect: preserveAspect)
        // A callout keeping its source's shape takes no magnet at all: catching
        // an edge would move one side and hand back the stretched picture the
        // shape is being kept to prevent.
        if preserveAspect, layer?.resizeKeepsShapeByDefault == true {
            if let layer {
                frame = Handles.anchoredFrame(start: start, proposed: frame, handle: handle,
                                              transform: layer.transform)
            }
            return Snapping.FrameResult(frame: frame)
        }
        // The magnets act on the edge the pointer is holding, before anything
        // downstream re-derives a height from it, so a re-wrapped text block is
        // measured at the width the drag actually settled on.
        // A piece inside a card on a slant is measured in the card's own space,
        // so the picture's own edges are not lines it can line up with.
        let upright = !isOnASlant(layer?.id)
        var result = Snapping.snapResizedFrame(frame, handle: handle,
                                               canvas: upright ? (viewport?.documentSize ?? .zero) : .zero,
                                               peers: peers, columnBands: columns,
                                               gridSpacing: gridSpacing,
                                               gridOrigin: gridOrigin,
                                               gridAxes: gridAxes,
                                               guides: guides,
                                               zoom: viewport?.zoom ?? 1,
                                               holding: held)
        frame = result.frame
        if let layer, layer.resizeWidthOnly, layer.text != nil {
            // Every number here is the box a person SEES: the handles are on
            // the words, so the width dragged out is the words' width and the
            // height handed back is how tall they came out. The rule itself
            // lives in `Layer.textResized` — the sides set the wrap width, the
            // top and bottom edges give the box room — so the drag and the
            // frame it commits cannot disagree about it.
            frame = layer.textResized(from: start, to: frame, handle: handle,
                                      givingRoom: Experiments.shared.placementEnabled)
        }
        if let layer {
            frame = Handles.anchoredFrame(start: start, proposed: frame, handle: handle,
                                          transform: layer.transform)
        }
        result.frame = frame
        return result
    }

    /// How far apart the lines a drag pulls to are, or nil when nothing is
    /// pulling: the feature off, the grid switched off, Snap to grid switched
    /// off, or nothing on the ladder far enough apart on screen to aim at.
    ///
    /// It follows the ZOOM, because it follows the lines actually drawn: what
    /// a drag lands on is always something you can watch it land on. See
    /// `CanvasGridSettings.snapSpacing(atZoom:)`.
    var canvasSnapSpacing: CGFloat? {
        guard canvasGridEnabled, let viewport else { return nil }
        return canvasGrid?.snapSpacing(atZoom: viewport.zoom)
    }

    /// The grid an arrow key steps by: the same lines, counted from the same
    /// place, as the ones a drag lands on. Nil when nothing is pulling, and
    /// then the keys are the one and ten points they have always been.
    var canvasNudgeGrid: NudgeGrid? {
        let held = pickedLayerIDs.count > 1 ? Array(pickedLayerIDs)
                                            : selectedLayerID.map { [$0] } ?? []
        return nudgeGrid(from: canvasGridPull(holding: held))
    }

    func nudgeGrid(from pull: CanvasGridPull) -> NudgeGrid? {
        pull.spacing.map { NudgeGrid(spacing: $0, origin: pull.origin, axes: pull.axes) }
    }

    /// Whether an arrow key has a layer to move: the same question the two
    /// nudge branches in `keyDown` ask, so the selection outline only claims
    /// the keys when they would otherwise do nothing. A locked layer counts as
    /// nothing, since a nudge cannot move it.
    var nudgeWouldMoveALayer: Bool {
        if pickedLayerIDs.count > 1 { return document?.multiLayerDrag(moving: pickedLayerIDs) != nil }
        guard let id = selectedLayerID, let layer = document?.canvasLayer(id: id) else { return false }
        return !layer.isLocked
    }

    /// The columns a drag can catch, gathered at grab time.
    ///
    /// Only a screen showing its columns offers any, so a screenshot, a plain
    /// canvas and a screen with the switch off each hand back nothing and drag
    /// exactly as they always have. Switching the columns off is therefore the
    /// whole of "stop pulling": there is no second switch to forget.
    func columnBands(excluding ids: Set<UUID>) -> [CGRect] {
        guard framesEnabled else { return [] }
        return document?.columnBands(excluding: ids) ?? []
    }

    /// Where the grid the drag is pulling to starts. Counting from the same
    /// point the lines are counted from is what keeps a snapped edge ON a line
    /// rather than beside it.
    var canvasSnapOrigin: CGPoint {
        guard canvasGridEnabled else { return .zero }
        return canvasGridOrigin
    }

    /// The guides a drag catches. Unlike the grid they do NOT depend on the
    /// grid being shown or on Snap to grid: you pinned each one on purpose, and
    /// the grid was only the ruler you pinned it with. ⌘ frees a drag from them
    /// the same way it frees it from everything else.
    var canvasSnapGuides: [CanvasGuide] {
        guard canvasGridEnabled else { return [] }
        return canvasGuides
    }

    /// Which ways the grid's lines run, so a grid set to columns pulls sideways
    /// and leaves the other axis alone: there is no line across to land on.
    var canvasSnapAxes: CanvasGridAxes {
        canvasGrid?.axes ?? .columnsAndRows
    }

    /// The zero point's own drag. Inside the mode a press anywhere else pins or
    /// picks up a GUIDE, so the markers are picked up by grabbing them: the
    /// knob at their crossing, or either line within `gridOriginGrabOnScreen`.
    var gridOriginDragging = false

    /// How near the pointer has to be to a zero-point marker, in screen points,
    /// to pick it up rather than pin a guide. Same reach a resize handle has.
    static let gridOriginGrabOnScreen: CGFloat = 8
    /// How near the pointer has to be to a pinned guide, in screen points, to
    /// pick that guide up rather than pin a new one.
    static let guideGrabOnScreen: CGFloat = 6

    /// Move the markers to a point on screen, pulling to the same edges and
    /// middles a dragged layer pulls to: the canvas's, and every layer's. It is
    /// the same call a layer drag makes, with no box around the point. ⌘ drops
    /// the magnets for the rest of the drag, as it does everywhere else.
    func moveGridOrigin(toViewPoint viewPoint: CGPoint, freeing: Bool) {
        guard let viewport, gridAdjust != nil else { return }
        let proposed = viewport.documentPoint(fromView: viewPoint)
        let held = snapHold(freeing: freeing)
        guard !held.isFree else {
            snapGuide = nil
            onGridOriginChange(proposed)
            refreshOverlays()
            return
        }
        // No grid spacing: the zero point catches real edges, never the grid it
        // is itself placing.
        let snapped = Snapping.snapFrameOrigin(proposed, size: .zero,
                                               canvas: viewport.documentSize,
                                               peers: document?.snapPeers(excluding: Set<UUID>()) ?? [],
                                               gridSpacing: nil,
                                               zoom: viewport.zoom,
                                               holding: held)
        snapHold.caught(x: snapped.guideX, y: snapped.guideY)
        snapGuide = (snapped.guideX, snapped.guideY)
        onGridOriginChange(snapped.origin)
        refreshOverlays()
    }

    /// One arrow-key press while the markers are up.
    func nudgeGridOrigin(by delta: CGVector) {
        guard let origin = gridAdjust else { return }
        snapGuide = nil
        onGridOriginChange(CGPoint(x: origin.x + delta.dx, y: origin.y + delta.dy))
        refreshOverlays()
    }

    /// In-progress endpoint drag on a selected line/arrow. The geometry lives
    /// in `AnnotationEndpointDrag` (core, tested); this wraps it with what the
    /// canvas needs for preview styling and Esc-cancel.
    struct EndpointDragSession {
        let layerID: UUID
        /// The layer's content, for styling the vector preview.
        let content: AnnotationContent
        let originalStart: CGPoint
        let originalEnd: CGPoint
        var drag: AnnotationEndpointDrag
        /// Set when the press landed on an arrow's BEND handle rather than an
        /// end: where the handle is now, in document coordinates. The ends
        /// stay put and the arrow curves through this (`CanvasArrowBend`).
        var bendHandle: CGPoint? = nil
        /// Where the bend handle was when the press landed, so a press that
        /// never moved records nothing.
        var bendHandleStart: CGPoint? = nil
    }
    var endpointDrag: EndpointDragSession?
    /// After an endpoint commit, the underlay + vector preview stay up until
    /// the re-rendered composite lands — the sprite can't represent the
    /// re-shaped layer, so this replaces the `previewedFrame` hold.
    var endpointHoldLayerID: UUID?

    // Viewport math is top-left origin; flipping makes view coords match.
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never

        contentLayer.contentsGravity = .resize
        contentLayer.minificationFilter = .linear
        contentLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        contentLayer.shadowOpacity = Self.pageShadowOpacity
        contentLayer.shadowRadius = 24
        contentLayer.shadowOffset = .zero
        layer?.addSublayer(contentLayer)

        crispLayer.contentsGravity = .resize
        crispLayer.minificationFilter = .linear
        crispLayer.isHidden = true
        layer?.addSublayer(crispLayer)

        previewSpriteLayer.contentsGravity = .resize
        previewSpriteLayer.isHidden = true
        layer?.addSublayer(previewSpriteLayer)

        previewOverlayLayer.contentsGravity = .resize
        previewOverlayLayer.minificationFilter = .linear
        previewOverlayLayer.isHidden = true
        layer?.addSublayer(previewOverlayLayer)

        // The column bands (Next, `next-frames`) sit right on the picture: over
        // everything a person has drawn, because a wash you build against has
        // to survive the first white screen, and UNDER every piece of chrome,
        // so a selection outline, a handle or the yellow line that says which
        // column just caught is never seen through a wash. Their colour lands
        // per refresh, from the surface of the screen they are drawn on.
        columnChromeLayer.strokeColor = nil
        columnChromeLayer.isHidden = true
        layer?.addSublayer(columnChromeLayer)

        // The icon guides sit exactly where the column bands do, and for the
        // same reason: over everything drawn, so the margin survives the white
        // an icon frame paints itself, and under every piece of chrome, so a
        // selection outline or a handle is never seen through a dash.
        // An icon's units go just under them: over what is drawn for the same
        // reason, and never across a keyline.
        for shape in iconUnitLayers {
            shape.fillColor = nil
            shape.lineWidth = 1
            shape.isHidden = true
            layer?.addSublayer(shape)
        }
        iconKeylineLayerGroup.isHidden = true
        layer?.addSublayer(iconKeylineLayerGroup)
        // The dots go over the keylines, as the mock stacks them: a crossing on
        // a keyline is as much a target as any other, and it is the one a
        // person is most likely aiming at.
        iconUnitDotLayer.strokeColor = nil
        iconUnitDotLayer.isHidden = true
        layer?.addSublayer(iconUnitDotLayer)

        // The grid sits on the canvas surface, and which side of the picture
        // that is depends on whether it is switched on over it: see
        // `placeCanvasGrid(overPicture:)`. Either way it is below every piece
        // of chrome, so a selection outline or a measurement is never competing
        // with it. Its colour and strength land per refresh.
        for shape in canvasGridLayers {
            shape.fillColor = nil
            shape.lineWidth = 1
            shape.isHidden = true
            canvasGridContainer.addSublayer(shape)
        }
        layer?.addSublayer(canvasGridContainer)

        annotationPreviewLayer.isHidden = true
        annotationPreviewLayer.lineCap = .round
        annotationPreviewLayer.lineJoin = .round
        annotationPreviewLayer.fillColor = nil
        annotationPreviewHeadLayer.strokeColor = nil
        annotationPreviewLayer.addSublayer(annotationPreviewHeadLayer)
        // Over the shaft, exactly as the rasterizer draws it: the pill covers
        // the round cap at the tail, so the arrow runs into the label.
        captionPreviewLayer.isHidden = true
        annotationPreviewLayer.addSublayer(captionPreviewLayer)
        // Over the squared U for the same reason: the pill covers the head bar
        // it sits on, exactly as the committed raster draws it.
        measureReadoutPreviewLayer.isHidden = true
        annotationPreviewLayer.addSublayer(measureReadoutPreviewLayer)
        layer?.addSublayer(annotationPreviewLayer)

        calloutFlightLeaderLayer.fillColor = nil
        calloutFlightLeaderLayer.lineCap = .round
        calloutFlightBandLayer.strokeColor = nil
        calloutFlightBandMask.fillRule = .evenOdd
        calloutFlightBandLayer.mask = calloutFlightBandMask
        calloutFlightLeaderLayer.addSublayer(calloutFlightBandLayer)
        calloutFlightOutlineLayer.fillColor = nil
        calloutFlightLayer.contentsGravity = .resize
        calloutFlightLayer.masksToBounds = true
        for flightLayer in [calloutFlightLeaderLayer, calloutFlightOutlineLayer, calloutFlightLayer] {
            flightLayer.isHidden = true
            layer?.addSublayer(flightLayer)
        }

        for shape in [canvasGrowthLayer, collageWellsLayer, slotHighlightLayer,
                      dropLandingLayer, dropHostFrameLayer,
                      selectionBaseLayer, selectionAntsLayer, layerOutlineLayer,
                      multiSelectOutlineLayer, gridSnapLayer, pinnedGuideLayer,
                      gridOriginLayer, gridOriginKnobLayer, guideHighlightLayer,
                      selectedGuideKnobLayer,
                      snapGuideLayer, handlesLayer, cornerRadiusHandlesLayer] {
            shape.fillColor = nil
            shape.lineWidth = 1
            shape.isHidden = true
            layer?.addSublayer(shape)
        }
        collageWellsLayer.strokeColor = NSColor.secondaryLabelColor.withAlphaComponent(0.55).cgColor
        collageWellsLayer.lineWidth = 1.5
        collageWellsLayer.lineDashPattern = [6, 4]
        slotHighlightLayer.strokeColor = NSColor.controlAccentColor.cgColor
        slotHighlightLayer.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        slotHighlightLayer.lineWidth = 2
        // The landing box is solid where the thing will be and the host frame
        // is dashed around it, so the two never read as one shape.
        dropLandingLayer.strokeColor = NSColor.controlAccentColor.cgColor
        dropLandingLayer.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        dropLandingLayer.lineWidth = 2
        dropHostFrameLayer.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
        dropHostFrameLayer.fillColor = nil
        dropHostFrameLayer.lineWidth = 2
        dropHostFrameLayer.lineDashPattern = [5, 4]
        // The sentence a drag in the air says, above everything else on the
        // canvas: it is the one thing that must never be behind what it is
        // talking about. See `CanvasTextStyleDrop.swift`.
        dropNoteLayer.strokeColor = nil
        dropNoteLayer.lineWidth = 0
        dropNoteLayer.isHidden = true
        dropNoteLayer.addSublayer(dropNoteTextLayer)
        layer?.addSublayer(dropNoteLayer)
        // The numbers a drag carries with it, above the outline and the guides
        // they are describing. See `CanvasDragReadout.swift`.
        setUpDragReadoutChrome()
        // Crop chrome stacks above the composite and the selection chrome
        // (which is hidden in crop mode anyway).
        cropDimLayer.fillColor = CGColor(gray: 0, alpha: 0.55)
        cropDimLayer.fillRule = .evenOdd
        cropGridLayer.fillColor = nil
        cropGridLayer.strokeColor = CGColor(gray: 1, alpha: 0.35)
        cropGridLayer.lineWidth = 1
        cropBorderLayer.fillColor = nil
        cropBorderLayer.strokeColor = CGColor(gray: 1, alpha: 1)
        cropBorderLayer.lineWidth = 2
        cropHandlesLayer.fillColor = CGColor(gray: 1, alpha: 1)
        cropHandlesLayer.strokeColor = CGColor(gray: 0, alpha: 0.4)
        cropHandlesLayer.lineWidth = 1
        for cropLayer in [cropDimLayer, cropGridLayer, cropBorderLayer, cropHandlesLayer] {
            cropLayer.isHidden = true
            layer?.addSublayer(cropLayer)
        }

        // The band's two looks live in `applyMarqueeBandStyle`; it starts on
        // the ants, which is what a band with nothing caught wears.
        applyMarqueeBandStyle(.picksPixels)

        // The new space a canvas drag is adding: filled, never stroked. The
        // dashed boundary on top is the outline; this is the paint.
        canvasGrowthLayer.strokeColor = nil
        canvasGrowthLayer.lineWidth = 0
        // Selection outline and the multi-selection's: the mocks' solid
        // accent ring in Next, the dotted blue line otherwise (`PickedRing`).
        applyPickedRingStyle()
        // The group you are inside: the same blue, quieter and finer, so it
        // reads as the room you are standing in rather than as a selection.
        // Stroke and dash come from `applyGroupContextStyle`, which also owns
        // the brighter version worn while a band is being swept in that room.
        groupContextLayer.fillColor = nil
        groupContextLayer.lineWidth = 1
        applyGroupContextStyle(lit: false)
        groupContextLayer.isHidden = true
        snapGuideLayer.strokeColor = NSColor.systemYellow.cgColor
        // The lit grid line: the grid's own accent, brought up to full strength
        // from the wash it is drawn at. One point wide and unbroken, like the
        // line underneath it, so it reads as that line lighting up rather than
        // as a second line arriving.
        gridSnapLayer.strokeColor = NSColor.controlAccentColor.cgColor
        // The zero point's two markers: the accent at full strength, twice as
        // wide as a grid line and unbroken, so they never read as two of the
        // lines they are placing.
        gridOriginLayer.strokeColor = NSColor.controlAccentColor.cgColor
        gridOriginLayer.lineWidth = 2
        // The knob: the accent filled, with a white rim so it reads on a dark
        // screenshot as well as on a light one.
        gridOriginKnobLayer.fillColor = NSColor.controlAccentColor.cgColor
        gridOriginKnobLayer.strokeColor = CGColor(gray: 1, alpha: 0.9)
        gridOriginKnobLayer.lineWidth = 1.5
        gridOriginKnobLayer.isHidden = true
        // A pinned guide: the same yellow as a snap guide, at half strength and
        // one point wide, so it reads as a rule laid on the paper rather than
        // as a snap that is happening right now. When a drag catches one, the
        // full strength snap guide lights directly on top of it.
        pinnedGuideLayer.strokeColor = NSColor.systemYellow.withAlphaComponent(0.7).cgColor
        pinnedGuideLayer.lineWidth = 1
        pinnedGuideLayer.isHidden = true
        // The line under the pointer, and the guide being held: full strength,
        // two points, so the thing you are about to pin is unmistakably the
        // thing you are about to pin.
        guideHighlightLayer.strokeColor = NSColor.systemYellow.cgColor
        guideHighlightLayer.lineWidth = 2
        guideHighlightLayer.isHidden = true
        // The handle on the guide you have hold of: the same yellow filled,
        // with a white rim so it reads on a dark screenshot as well as a light
        // one — the zero point's knob in the guides' colour, because it is the
        // same idea.
        selectedGuideKnobLayer.fillColor = NSColor.systemYellow.cgColor
        selectedGuideKnobLayer.strokeColor = CGColor(gray: 1, alpha: 0.9)
        selectedGuideKnobLayer.lineWidth = 1.5
        selectedGuideKnobLayer.isHidden = true
        handlesLayer.fillColor = CGColor(gray: 1, alpha: 1)
        handlesLayer.strokeColor = NSColor.controlAccentColor.cgColor
        cornerRadiusHandlesLayer.fillColor = CGColor(gray: 1, alpha: 1)
        cornerRadiusHandlesLayer.strokeColor = NSColor.controlAccentColor.cgColor
        rotateKnobLayer.fillColor = CGColor(gray: 1, alpha: 1)
        rotateKnobLayer.strokeColor = NSColor.controlAccentColor.cgColor
        rotateKnobLayer.lineWidth = 1
        rotateKnobLayer.isHidden = true
        layer?.addSublayer(rotateKnobLayer)
        layer?.addSublayer(groupContextLayer)

        // Frame chrome (Next, `next-frames`): the edge hairline under the
        // labels, both above the picture and both out of the export.
        // Mid grey rather than a theme separator: a frame's edge has to read
        // on a white surface and on a dark screenshot alike.
        frameEdgeLayer.strokeColor = CGColor(gray: 0.5, alpha: 0.7)
        frameEdgeLayer.fillColor = nil
        frameEdgeLayer.lineWidth = 1
        frameEdgeLayer.isHidden = true
        layer?.addSublayer(frameEdgeLayer)
        // Deliberately identical to the frame edge above: a container's box
        // looks the same whether the container keeps one or only has one while
        // your hand is on it.
        resizeBoxLayer.strokeColor = frameEdgeLayer.strokeColor
        resizeBoxLayer.fillColor = nil
        resizeBoxLayer.lineWidth = 1
        resizeBoxLayer.isHidden = true
        layer?.addSublayer(resizeBoxLayer)
        // (The column bands go in near the picture, not here: see the block
        // beside the preview sprite.)
        columnChromeLayer.strokeColor = nil
        columnChromeLayer.isHidden = true
        frameChromeLayer.isHidden = true
        layer?.addSublayer(frameChromeLayer)
        // Component chrome (Next, `next-components`) sits above the frame's,
        // because a promoted frame shows this instead of its own label.
        componentChromeLayer.isHidden = true
        layer?.addSublayer(componentChromeLayer)
        variantGridPanelLayer.isHidden = true
        layer?.insertSublayer(variantGridPanelLayer, below: contentLayer)

        // Hover snap dot: an accent-filled dot with a white ring, on top.
        snapDotLayer.fillColor = NSColor.controlAccentColor.cgColor
        snapDotLayer.strokeColor = CGColor(gray: 1, alpha: 0.95)
        snapDotLayer.lineWidth = 1.5
        snapDotLayer.isHidden = true
        layer?.addSublayer(snapDotLayer)

        // Hover-to-measure readout: outline styling lands per-refresh (it
        // follows the measure style's ink); the caliper sprites sit at reduced
        // opacity so a transient readout never reads as a committed caliper.
        hoverBoundsLayer.lineWidth = 1.5
        for hoverLayer in [hoverBoundsLayer, hoverWidthCaliperLayer, hoverHeightCaliperLayer] {
            hoverLayer.isHidden = true
            hoverLayer.zPosition = 95
            layer?.addSublayer(hoverLayer)
        }
        hoverWidthCaliperLayer.opacity = 0.85
        hoverHeightCaliperLayer.opacity = 0.85

        // Alignment-guide drag preview: dashed, in the measure ink (set per
        // refresh), above the composite but under handles/snap chrome.
        alignmentPreviewLayer.fillColor = nil
        alignmentPreviewLayer.lineDashPattern = [6, 4]
        alignmentPreviewLayer.lineCap = .round
        alignmentPreviewLayer.isHidden = true
        alignmentPreviewLayer.zPosition = 95
        layer?.addSublayer(alignmentPreviewLayer)

        // The Pen's chrome: the shape being drawn first, then the anchors on
        // top of it, then the handles, then the close ring, so the thing you
        // are aiming at is never buried under the thing you are drawing.
        setUpPenChrome()
        setUpBrushChrome()
        setUpDrawLandingChrome()
        setUpIconSnapReadoutChrome()
        setUpMotionPivotChrome()
        setUpSpaceHandleChrome()
        setUpMotionPathChrome()
        setUpPathEditChrome()
        setUpHandleHoverChrome()
        setUpSelectionGripChrome()

        // Selection handles and the snap dot sit above every other overlay.
        // (A caliper's head dot is not drawn while its readout pill covers
        // it, see `drawnMeasureHandles`, so nothing here draws on a number.)
        handlesLayer.zPosition = 100
        cornerRadiusHandlesLayer.zPosition = 100
        snapDotLayer.zPosition = 100

        // Everything the picture can be handed, and nothing else. AppKit only
        // sends a view dragging messages for the types named here, so a kind
        // `CanvasDrop.takes` knows how to answer but this list leaves out is a
        // drop the picture never even hears about: it was missing a saved text
        // style until 2026-09-16, and every walk still passed because a walk
        // calls the destination directly. Adding a kind to `takes` means adding
        // its type here too. One type at a time, never a whole family: taking
        // all of `FileDrop.types` would pull picture drags away from the
        // window-level drop that handles them today.
        registerForDraggedTypes([.fileURL,
                                 ComponentDrag.pasteboardType,
                                 DocumentImageDrag.pasteboardType,
                                 TextStyleDrag.pasteboardType])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Light to dark and back: the grid's ink is mixed against the window's
    /// appearance, so it is drawn again rather than left in yesterday's theme.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshOverlays()
    }


    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange(window)
        // The canvas takes the keyboard when the window has nobody holding it.
        //
        // Without this, every key the canvas answers needs a click on the
        // picture first, which nobody does and nobody should have to: opening a
        // recording and pressing space did nothing at all until you had clicked
        // the video. Only when the window is not already giving the keyboard to
        // something else, so a field somebody is typing in is never taken from
        // them.
        guard let window, window.firstResponder === window else { return }
        window.makeFirstResponder(self)
    }

    override func layout() {
        super.layout()
        if bounds.size != lastReportedSize {
            lastReportedSize = bounds.size
            onViewSizeChange(bounds.size)
            // A canvas just put back (Done in the modelling view) drew its
            // labels before it had a size, and one that comes back to the size
            // it left never hears of a new view: the tag under the box stayed
            // at the window's edge.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            refreshLayerSelectionDisplay()
            CATransaction.commit()
        }
    }


    var hoverTrackingArea: NSTrackingArea?

    /// The cursor currently forced onto the pointer by `applyGrabCursor`, so a
    /// move that changes nothing leaves the cursor alone and clearing it can
    /// hand control back to the tool's cursor rects.
    var grabCursor: NSCursor?

#if PHOTONZ_PLAYTEST
    /// What the canvas last decided was under the pointer, in words, so a walk
    /// can tell "the cue was wrong" apart from "the cue was right and the
    /// pointer did not follow it". A walk's pointer is synthesized, so this is
    /// recorded as the cue is read rather than re-derived from where the real
    /// OS pointer happens to be.
    private(set) var playtestPointerCue = "none"

    func recordPlaytestCue(_ hit: (cue: CanvasPointerCue, transform: LayerTransform)?) {
        guard let hit else { return playtestPointerCue = "none" }
        switch hit.cue {
        case .grab: playtestPointerCue = "grab"
        case .rotate: playtestPointerCue = "rotate"
        case .resize(let handle):
            playtestPointerCue = "resize-"
                + Handles.screenHandle(for: handle, transform: hit.transform).axis.rawValue
        }
    }

    /// What a press on a screen's own empty surface would do. "screen-sweep"
    /// is the one cue with no pointer of its own ON PURPOSE: a drag that bands
    /// keeps the plain arrow it wears on bare canvas, so a walk reading
    /// `cue: screen-sweep` next to `cursor: arrow` is reading agreement.
    func recordPlaytestCue(_ surface: ScreenSurfaceCue) {
        switch surface {
        case .sweep: playtestPointerCue = "screen-sweep"
        case .move: playtestPointerCue = "screen-move"
        case .moveCopy: playtestPointerCue = "screen-copy"
        }
    }

    /// The cues that are not shapes on a handle: a name label's drag grab, the
    /// ⌥ copy badge, and "none".
    func recordPlaytestCue(_ name: String) { playtestPointerCue = name }
#endif

    func viewRect(forDocRect r: CGRect, in viewport: Viewport) -> CGRect {
        let topLeft = viewport.viewPoint(fromDocument: r.origin)
        return CGRect(x: topLeft.x, y: topLeft.y,
                      width: r.width * viewport.zoom, height: r.height * viewport.zoom)
    }

    /// What the canvas is SHOWING right now, in screen coordinates: every top
    /// level layer you can see, minus anything that covers the whole page,
    /// because a backdrop IS the page rather than something drawn on it.
    ///
    /// This is what a tutorial card parked on the canvas keeps off
    /// (`TutorialCalloutLayout.place(busy:)`). A step about the whole picture
    /// has no side of the canvas to sit beside, so it sits on the canvas, and
    /// without this it sat on the very thing it was talking about.
    var tutorialBusyScreenRects: [CGRect] {
        guard let document, let viewport, let window, !bounds.isEmpty else { return [] }
        let page = CGRect(origin: .zero, size: document.canvasSize)
        return document.layers.compactMap { layer -> CGRect? in
            guard layer.isVisible else { return nil }
            // What the layer's drawing can really touch, its shadow and its
            // turn included: a card tucked under a slanted one would otherwise
            // land on the corner that sticks out.
            let box = layer.turnedReach
            guard box.width > 1, box.height > 1,
                  !box.insetBy(dx: -1, dy: -1).contains(page) else { return nil }
            let shown = viewRect(forDocRect: box, in: viewport).intersection(bounds)
            guard shown.width > 2, shown.height > 2 else { return nil }
            return window.convertToScreen(convert(shown, to: nil))
        }
    }
}
