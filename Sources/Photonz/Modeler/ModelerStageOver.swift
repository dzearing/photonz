import AppKit
import PhotonzCore
import PhotonzRender
import SwiftUI

// MARK: - What is drawn over the model
//
// The picks, the pointer's hover, corners and cage points, Select's box, the
// size being drawn, the snap hint, the view cube and Display ▸ Rendered's
// picture. Each viewport's are a part of the 3D scene (`ModelerMarkLayer`),
// put where they belong in the same step its camera is, so a frame that shows
// the model turned shows them turned with it. As SwiftUI and AppKit views over
// the scene they reached the screen two frames before the model did, and the
// selection slid 30 to 60 points off a model being turned quickly (the user,
// 2026-12-24; `modelerGesture` with `glued` measures it on film).

/// Display ▸ Rendered's picture for one viewport, and the camera it is of.
struct ModelerTracedPicture {
    var image: CGImage
    var camera: ModelerCamera
}

extension ModelerStage {
    /// Everything over the model in every viewport drawn again, the model and
    /// the cameras as they are.
    func drawOver() {
        let shown = liveViews.compactMap(over)
        hand.settle()
        isPlaced = true
        shown.forEach { $0() }
    }

    /// Everything over the model in `viewport`, for the camera it has now.
    func over(_ viewport: ModelerSceneNSView) -> ModelerSceneHand.Change? {
        let size = viewport.bounds.size
        guard size.width > 1, size.height > 1 else { return nil }
        let pane = viewport.pane, scale = Double(viewport.window?.backingScaleFactor ?? 2)
        let layer = overLayer(pane)
        let dark = viewport.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ground = dark ? 0.13 : 0.93
        let drawn = controller.marks(pane: pane, size: size)
        let four = controller.view.layout == .four
        let pointed = !four || (controller.pointerPane ?? controller.activePane) == pane
        var pictures = pointed ? words(scale: scale, ground: ground) : [:]
        pictures["cube"] = cube(over: viewport, scale: scale, ground: ground)
        pictures["traced"] = tracedPicture(pane: pane, size: size, ground: ground)
        let over = ModelerMarkLayer.Over(marks: drawn.marks, dots: drawn.dots, pictures: pictures, scale: scale, inks: .init())
        return { layer.show(over) }
    }

    /// The size being drawn and the snap hint, where the pointer is.
    private func words(scale: Double, ground: Double) -> [String: ModelerMarkLayer.Picture] {
        var out: [String: ModelerMarkLayer.Picture] = [:]
        if let (words, at) = controller.sizeShown, let made = labels.picture(ModelerSizeTag(words: words), key: "size \(words)", scale: scale) {
            out["size"] = .init(image: made.image, size: made.size, at: .model(at), offset: CGSize(width: 14, height: -16),
                                inset: CGSize(width: 40, height: 14), ground: ground)
        }
        guard let hint = controller.session.inference else { return out }
        if let made = labels.picture(ModelerHintMark(kind: hint.kind).padding(4), key: "mark \(hint.kind)", scale: scale) {
            out["mark"] = .init(image: made.image, size: made.size, at: .model(hint.point), needsItsPoint: true, ground: ground)
        }
        if let label = hint.label,
           let made = labels.picture(ModelerHintTag(hint: hint), key: "tag \(label) \(hint.guide.map { "\($0)" } ?? "") \(hint.kind)", scale: scale) {
            out["tag"] = .init(image: made.image, size: made.size, at: .model(hint.point), offset: CGSize(width: 16, height: 18),
                               inset: CGSize(width: 40, height: 12), needsItsPoint: true, ground: ground)
        }
        return out
    }

    /// The view cube, as its own view paints it, where that view lies.
    private func cube(over viewport: ModelerSceneNSView, scale: Double, ground: Double) -> ModelerMarkLayer.Picture? {
        guard let cube = controller.cubes.lazy.compactMap(\.view).first(where: { $0.pane == viewport.pane }),
              cube.window != nil, cube.window === viewport.window, cube.bounds.width > 1, let image = cube.painted(scale: scale) else { return nil }
        let r = cube.convert(cube.bounds, to: viewport)
        let middle = CGPoint(x: r.midX, y: viewport.isFlipped ? r.midY : viewport.bounds.height - r.midY)
        return .init(image: image, size: cube.bounds.size, at: .view(middle), ground: ground)
    }

    /// The traced picture, only while the view stands where it was taken and
    /// nothing is being drawn or dragged.
    private func tracedPicture(pane: Int, size: CGSize, ground: Double) -> ModelerMarkLayer.Picture? {
        guard let picture = traced[pane], picture.camera == controller.camera(of: pane), !controller.isWorking else { return nil }
        return .init(image: picture.image, size: size, at: .view(CGPoint(x: size.width / 2, y: size.height / 2)), underMarks: true,
                     fadesIn: 0.18, ground: ground)
    }

    /// Display ▸ Rendered's picture of `pane` arrived, or went.
    func showTraced(_ picture: ModelerTracedPicture?, pane: Int) {
        traced[pane] = picture
        drawOver()
    }
}

/// Small SwiftUI views made into pictures for the scene to draw, the last few
/// dozen kept.
@MainActor
final class ModelerLabelPictures {
    private var made: [String: (image: CGImage, size: CGSize)] = [:]
    private var order: [String] = []

    func picture(_ view: some View, key: String, scale: Double) -> (image: CGImage, size: CGSize)? {
        let key = "\(key) @\(scale)"
        if let kept = made[key] { return kept }
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        let new = (image, CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale))
        made[key] = new
        order.append(key)
        if order.count > 64 { made[order.removeFirst()] = nil }
        return new
    }
}

/// A size in white on the redline red.
struct ModelerSizeTag: View {
    let words: String

    var body: some View {
        Text(words)
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color(nsColor: ModelerSceneNSView.redline)))
            .fixedSize()
    }
}

/// What the point being drawn snapped to, said: along an axis the tag wears
/// the axis's colour.
struct ModelerHintTag: View {
    let hint: ModelerInference

    var body: some View {
        Text(hint.label ?? "")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(fill))
            .fixedSize()
    }

    /// Dark for a point, the axis's own colour along an axis, both deep
    /// enough for white words in light and dark.
    private var fill: Color {
        switch hint.guide {
        case .axis(let a)? where hint.kind == .grid || hint.kind == .onFace:
            Color(nsColor: (ModelerSceneNSView.axisColours[a] ?? .black).blended(withFraction: 0.25, of: .black) ?? .black)
        case .parallel?, .perpendicular?, .faceNormal?:
            Color(nsColor: ModelerSceneNSView.edgeGuide.blended(withFraction: 0.25, of: .black) ?? .black)
        default:
            Color.black.opacity(0.78)
        }
    }
}

extension ModelerController {
    /// A drag, a draft or a stroke under way: the live model shows.
    var isWorking: Bool { session.draft != nil || session.preview != nil || carrying != nil }

    /// The size beside what is being drawn, and the point it stands at.
    var sizeShown: (words: String, at: Vec3)? {
        let sizing = sizingReadout
        guard let words = sizing?.words ?? session.readout, let at = sizing?.at ?? session.readoutAnchor else { return nil }
        return (words, at)
    }

    /// The marks over the model in viewport `pane`, and the dots of a smooth
    /// object's cage under them.
    func marks(pane: Int, size: CGSize) -> (marks: [ModelerMark], dots: [ModelerMark]) {
        let pointMode = session.pickMode == .vertex && session.tool == .select
        // Behind a face a mark is faint, unless the view sees through.
        let through = view.panes.indices.contains(pane) && view.panes[pane].display.picksThroughFaces
        let eye = camera(of: pane).eye
        let picker = session.picker, cagePicker = session.cagePicker, skinPicker = session.skinPicker
        let hidden: (Vec3) -> Bool = {
            through ? false : picker.isHidden($0, from: eye) || cagePicker.isHidden($0, from: eye) || skinPicker.isHidden($0, from: eye)
        }
        let corners = pointMode ? visibleCorners(pane: pane, size: size).compactMap { session.body.vertices[$0.id]?.position } : []
        let marks = session.marks(in: ModelerMarkView(
            corners: corners, box: pickBox.flatMap { $0.pane == pane ? ($0.from, $0.to) : nil }, hidden: hidden,
            pieces: { self.pieces(of: $0, pane: pane, hidden: hidden) }))
        let dots = pointMode ? cageDots(pane: pane) : []
        return (marks, dots)
    }
}
