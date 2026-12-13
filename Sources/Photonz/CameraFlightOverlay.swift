import PhotonzCore
import SwiftUI

/// A camera flight drawn over the canvas while the frame is picked (the
/// Camera row or the Camera section): the path the camera looks along from
/// its first stop to its last, dashed, and each stop as a numbered dot, seen
/// through the camera at the playhead (`PhotonzDocument.flightOnCanvas`).
/// Drawn over the picture, never into the film, and never in the way of a
/// click. Next only, with the rest of the camera's space (`next-turn-in-depth`).
struct CameraFlightOverlay: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        if Experiments.shared.turnInDepthEnabled, editorState.isCanvasSelected,
           let document = editorState.document, document.camera?.flight != nil,
           let viewport = editorState.viewport {
            let drawn = document.flightOnCanvas(atMS: editorState.documentTimeMS)
            let path = drawn.path.map { $0.map { viewport.viewPoint(fromDocument: $0) } }
            let stops = drawn.stops.map { $0.map { viewport.viewPoint(fromDocument: $0) } }
            ZStack(alignment: .topLeading) {
                Self.line(through: path)
                    .stroke(Color.black.opacity(0.45), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                Self.line(through: path)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6, 4]))
                ForEach(Array(stops.enumerated()), id: \.offset) { index, point in
                    if let point {
                        Text("\(index + 1)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color.accentColor))
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1))
                            .position(point)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The line through `points`, broken wherever a point is behind the camera.
    private static func line(through points: [CGPoint?]) -> Path {
        Path { path in
            var drawing = false
            for point in points {
                guard let point else {
                    drawing = false
                    continue
                }
                if drawing { path.addLine(to: point) } else { path.move(to: point) }
                drawing = true
            }
        }
    }
}
