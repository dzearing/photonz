import AppKit
import PhotonzCore
import SwiftUI

// The camera's keys on a thin row at the top of the timeline
// (`show-the-camera-s-keys-on-a-thin-row-at-the-top`).
//
// `video-depth.html`, "Camera A · a setting of the frame": "Keyed camera moves
// show on a thin row at the top of the timeline." The camera is not a layer,
// so this is not a track: it has no clip, no switches and no place in the
// track order. It comes in once a camera value is keyed and goes with the last
// key. Its diamonds are moments (`CameraRow.swift`): a click picks the frame
// and goes to the key, a drag retimes every camera key there, a right click
// eases them as a layer's key is eased, and ⌫ deletes them, each one undo
// step.

struct TimelineCameraRow: View {
    @Environment(EditorState.self) private var editorState
    let laneWidth: CGFloat

    /// The painted diamond the pointer rests on.
    @State private var hovered: Int?
    /// Whether the diamond in the hand was taken from among painted ones.
    @State private var heldInACrowd = false

    /// As thin as a key lane under a track (`KeyLanesView.laneHeight`).
    static let height: CGFloat = KeyLanesView.laneHeight
    /// How near the playhead a dragged diamond lands on it, as a key's does.
    private static let keySnap: CGFloat = 6

    var body: some View {
        HStack(spacing: TimelineDock.gap) {
            label
            lane
        }
        .frame(height: Self.height)
        .playtestField("Camera row")
    }

    // MARK: The name in the gutter

    private var label: some View {
        Button {
            editorState.pickCameraRow()
        } label: {
            VideoKit.TrackHeader(title: "Camera", symbol: "camera", width: TimelineDock.gutter,
                                 uppercase: false, isSelected: editorState.showsCameraSection)
                .frame(height: Self.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Camera keys")
        .playtestControl("Camera row", detail: "Timeline")
    }

    // MARK: The lane

    private var lane: some View {
        let ruler = editorState.motionStripRuler
        let moments = editorState.cameraKeyMoments
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5)
                .fill(VideoKit.Palette.panel2)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(
                    editorState.showsCameraSection ? AnyShapeStyle(VideoKit.Palette.accent.opacity(0.6))
                                                    : AnyShapeStyle(VideoKit.Palette.line),
                    lineWidth: 1))
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { editorState.pickCameraRow() }
                .contextMenu {
                    MenuRowsView(rows: [editorState.cameraMoveMenu, .separator,
                                        .command("Show Camera Settings") { editorState.openSceneSettings(.camera) },
                                        .command("Show Light Settings") { editorState.openSceneSettings(.light) }])
                }
            segment(moments, ruler: ruler)
            let held = editorState.cameraKeyDrag.flatMap { drag in
                moments.firstIndex { abs($0.ms - drag.fromMS) <= PropertyKeys.nearMS }
            }
            let crowd = KeyCrowd(points: moments.map { CGPoint(x: x(shownMS($0), ruler), y: Self.height / 2) },
                                 across: 0...max(0, laneWidth), always: held.map { [$0] } ?? [])
            // Hundreds of diamonds are one picture (`CrowdedKeys.swift`).
            if held == nil ? crowd.isCrowded : heldInACrowd {
                crowded(moments, crowd: crowd, held: held, ruler: ruler)
            } else {
                ForEach(crowd.drawn.map { (index: $0, moment: moments[$0]) }, id: \.moment.ms) { index, moment in
                    diamond(moment, index: index, ruler: ruler)
                }
            }
        }
        .frame(width: laneWidth, height: Self.height, alignment: .topLeading)
        .clipShape(TimelineEdgeClip())
        .panelReadout("camera row: \(moments.count) key\(moments.count == 1 ? "" : "s") at "
                      + moments.map { MotionStripRuler.timecode(Double($0.ms)) }.joined(separator: ", "))
    }

    private func x(_ ms: Int, _ ruler: MotionStripRuler) -> CGFloat {
        laneWidth * ruler.fraction(ofMS: Double(ms))
    }

    /// Where a diamond is drawn: carried by the drag in the air.
    private func shownMS(_ moment: CameraKeyMoment) -> Int {
        guard let drag = editorState.cameraKeyDrag, abs(drag.fromMS - moment.ms) <= PropertyKeys.nearMS
        else { return moment.ms }
        return min(max(0, moment.ms + drag.byMS), editorState.document?.documentDurationMS ?? moment.ms)
    }

    /// The faint accent line from the first key to the last, as a key lane
    /// draws it (`.kfseg`), so the stretch where the camera moves reads at a
    /// glance.
    private func segment(_ moments: [CameraKeyMoment], ruler: MotionStripRuler) -> some View {
        let spots = moments.map { x(shownMS($0), ruler) }.sorted()
        return Canvas { context, size in
            guard spots.count > 1, let first = spots.first, let last = spots.last else { return }
            let rect = CGRect(x: first, y: size.height / 2 - 1, width: last - first, height: 2)
            context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(.accentColor.opacity(0.45)))
        }
        .allowsHitTesting(false)
    }

    private func diamond(_ moment: CameraKeyMoment, index: Int, ruler: MotionStripRuler) -> some View {
        let isPicked = editorState.isCameraKeyPicked(moment.ms)
        let dragging = editorState.cameraKeyDrag.map { abs($0.fromMS - moment.ms) <= PropertyKeys.nearMS } ?? false
        let at = x(shownMS(moment), ruler)
        let grab: CGFloat = 14
        let time = MotionStripRuler.timecode(Double(moment.ms))
        // Its shape says how it eases, as a key on a layer's lane does.
        return KeyGlyph(ease: moment.ease ?? .linear, isPicked: isPicked)
            .scaleEffect(dragging ? 1.25 : 1)
            .frame(width: grab, height: grab)
            .contentShape(Rectangle())
            .gesture(drag(moment, ruler: ruler))
            .onTapGesture { editorState.pickCameraKey(atMS: moment.ms) }
            .contextMenu { MenuRowsView(rows: editorState.cameraKeyMenuRows(atMS: moment.ms)) }
            .help("\(moment.reading) at \(time)")
            .playtestControl("Camera key \(index + 1)", detail: "Timeline")
            .panelReadout("camera key \(index + 1): \(moment.reading) at \(time), \(moment.ease?.title ?? "Mixed")"
                          + (isPicked ? ", picked" : ""))
            // Placed by padding, so the diamond's frame is where it is drawn
            // and a right click lands on it.
            .padding(.leading, max(0, at - grab / 2))
            .padding(.top, max(0, Self.height / 2 - grab / 2))
    }

    private func drag(_ moment: CameraKeyMoment, ruler: MotionStripRuler) -> some Gesture {
        // Read in a space that does not move with the diamond
        // (`ClipPiecesBar.handSpace`).
        DragGesture(minimumDistance: 2, coordinateSpace: ClipPiecesBar.handSpace)
            .onChanged { value in
                heldInACrowd = false
                carry(moment, across: value.translation.width, ruler: ruler)
            }
            .onEnded { _ in editorState.commitCameraKeyDrag() }
    }

    private func carry(_ moment: CameraKeyMoment, across: CGFloat, ruler: MotionStripRuler) {
        if editorState.cameraKeyDrag == nil { editorState.beginCameraKeyDrag(fromMS: moment.ms) }
        var moved = Int(ruler.msSpanning(fraction: Double(across / laneWidth)).rounded())
        // It lands on the playhead as it comes near, the way a key does.
        let playhead = editorState.documentTimeMS
        if laneWidth * ruler.fraction(spanningMS: Double(abs(moment.ms + moved - playhead))) <= Self.keySnap {
            moved = playhead - moment.ms
        }
        editorState.updateCameraKeyDrag(byMS: moved)
    }

    private struct Look: Hashable {
        var ease: KeyEase
        var isPicked, isHovered, isHeld, isEdged: Bool
    }

    private func crowded(_ moments: [CameraKeyMoment], crowd: KeyCrowd, held: Int?,
                         ruler: MotionStripRuler) -> some View {
        ZStack(alignment: .topLeading) {
            PaintedKeys(keys: crowd.drawn.map { index in
                let moment = moments[index]
                return PaintedKey(look: Look(ease: moment.ease ?? .linear, isPicked: editorState.isCameraKeyPicked(moment.ms),
                                        isHovered: hovered == index, isHeld: held == index,
                                        isEdged: hovered == index || !crowd.isPacked(index)),
                             at: CGPoint(x: x(shownMS(moment), ruler), y: Self.height / 2),
                             isOnTop: hovered == index || held == index || editorState.isCameraKeyPicked(moment.ms))
            }) { look in
                KeyGlyph(ease: look.ease, isPicked: look.isPicked, isHovered: look.isHovered, isEdged: look.isEdged)
                    .scaleEffect(look.isHeld ? 1.25 : 1)
            }
            CrowdedKeySurface(crowd: crowd, width: laneWidth, height: Self.height, hovered: $hovered,
                              help: { "\(moments[$0].reading) at \(MotionStripRuler.timecode(Double(moments[$0].ms)))" },
                              rightPressX: { editorState.timelineLastRightPressMS.map { x($0, ruler) } },
                              click: { editorState.pickCameraKey(atMS: moments[$0].ms) },
                              carry: { index, across in
                                  heldInACrowd = true
                                  carry(moments[index], across: across, ruler: ruler)
                              },
                              letGo: { editorState.commitCameraKeyDrag() }) { index in
                MenuRowsView(rows: editorState.cameraKeyMenuRows(atMS: moments[index].ms))
            }
        }
        .panelReadout("camera keys painted: \(moments.count) as \(crowd.drawn.count)")
    }
}
