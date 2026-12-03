import PhotonzCore
import SwiftUI

/// A music clip's stems, a lane each under it (`SoundStems.swift`): opened
/// and closed with the track's arrow, the way its keyed values and its speed
/// curve open, and the way Final Cut opens a clip's audio components.
///
/// Each lane has the stem's name and its mute and solo switches in the
/// gutter, and the stem's own waveform under its level line along the clip.
/// A drag up or down on the lane is the stem's fader, one step to undo; its
/// level line's keyed points (set_sound with a stem) draw on it.
struct StemLanes: View {
    @Environment(EditorState.self) private var editorState
    let layerID: UUID
    let laneWidth: CGFloat
    var indent: CGFloat = 0
    var isLocked = false
    /// The track is out of the mix: every stem draws faint.
    var isOff = false

    /// Tall enough for a waveform to read and a level line above it.
    static let laneHeight: CGFloat = 30

    var body: some View {
        if let layer = (editorState.shownDocument(forClip: layerID) ?? editorState.document)?.layer(id: layerID),
           let stems = layer.soundStems, let time = layer.time {
            let soloing = stems.contains(where: \.isSoloed)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(stems) { stem in
                    StemLane(layerID: layerID, layer: layer, stem: stem, time: time, laneWidth: laneWidth,
                             indent: indent, isLocked: isLocked,
                             isHeard: !isOff && !stem.isMuted && (!soloing || stem.isSoloed))
                }
            }
        }
    }
}

/// One stem's lane.
private struct StemLane: View {
    @Environment(EditorState.self) private var editorState
    let layerID: UUID
    let layer: PhotonzCore.Layer
    let stem: SoundStem
    let time: LayerTime
    let laneWidth: CGFloat
    let indent: CGFloat
    let isLocked: Bool
    let isHeard: Bool

    /// The fader while the hand has it, written once when it lets go.
    @State private var draggedGain: Double?

    private static let inset: CGFloat = 4

    var body: some View {
        HStack(spacing: TimelineDock.gap) {
            gutter
            lane
                .frame(width: laneWidth, height: StemLanes.laneHeight)
                .clipped()
        }
        .frame(height: StemLanes.laneHeight)
        .playtestField("\(layer.name) \(stem.part.name) stem")
    }

    // MARK: The gutter: its name, mute and solo

    private var gutter: some View {
        HStack(spacing: TrackHeaderLayout.switchSpacing) {
            Text(stem.part.shortName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isHeard ? VideoKit.Palette.dim : VideoKit.Palette.faint)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            TrackSwitch(symbol: stem.isMuted ? "speaker.slash.fill" : "speaker.wave.2", isOn: stem.isMuted,
                        tint: VideoKit.Palette.crit,
                        label: stem.isMuted ? "Unmute \(stem.part.name)" : "Mute \(stem.part.name)") {
                editorState.toggleStemMuted(layerID, stem.part)
            }
            .playtestControl("Stem \(stem.part.name) Mute", detail: "Timeline")
            TrackSwitch(letter: "S", isOn: stem.isSoloed, tint: VideoKit.Palette.warn,
                        label: stem.isSoloed ? "Stop soloing \(stem.part.name)" : "Solo \(stem.part.name)") {
                editorState.toggleStemSoloed(layerID, stem.part)
            }
            .playtestControl("Stem \(stem.part.name) Solo", detail: "Timeline")
        }
        .disabled(isLocked)
        .help(stem.part.name)
        .padding(.leading, indent + 20)
        .padding(.trailing, 8)
        .frame(width: TimelineDock.gutter, alignment: .leading)
    }

    // MARK: The lane: its waveform and level line under the clip

    private var level: AudioLevel {
        var level = stem.level ?? AudioLevel()
        if let draggedGain { level.gain = draggedGain }
        return level
    }

    private var lane: some View {
        let ruler = editorState.motionStripRuler
        let x0 = laneWidth * CGFloat(ruler.fraction(ofMS: Double(time.inMS)))
        let x1 = laneWidth * CGFloat(ruler.fraction(ofMS: Double(time.outMS)))
        let visible = CGRect(x: max(0, x0), y: 0, width: max(0, min(laneWidth, x1) - max(0, x0)),
                             height: StemLanes.laneHeight)
        let color = VideoKit.Palette.soundTrack(0)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4)
                .fill(color.opacity(isHeard ? 0.18 : 0.07))
                .frame(width: max(0, x1 - x0), height: StemLanes.laneHeight)
                .offset(x: x0)
            waveform(from: x0, to: x1, color: color)
            line(from: x0, to: x1)
        }
        .frame(width: laneWidth, height: StemLanes.laneHeight, alignment: .topLeading)
        .contentShape(Rectangle().path(in: visible))
        .gesture(fader, including: isLocked ? .none : .all)
        .help("\(stem.part.name): \(level.label)")
    }

    private func waveform(from x0: CGFloat, to x1: CGFloat, color: Color) -> some View {
        let width = max(0, x1 - x0)
        let count = max(1, min(800, Int(width / 2)))
        let length = layer.clipPieces?.totalLengthMS ?? time.lengthMS
        let heights: [Float] = {
            guard let wave = SoundLibrary.shared.waveform(for: stem.sound), width > 1 else { return [] }
            let columns = layer.clipPieces.map { wave.columns(count: count, forPieces: $0) }
                ?? wave.columns(count: count, fromSourceMS: time.sourceInMS, toSourceMS: time.sourceInMS + length)
            return Waveform.drawnHeights(ofPeaks: columns, level: level, fromLayerMS: 0, toLayerMS: length)
        }()
        return SoundWaveform(heights: heights, color: color.opacity(isHeard ? 0.75 : 0.3), isShape: true)
            .frame(width: width, height: StemLanes.laneHeight - 2 * Self.inset)
            .offset(x: x0, y: Self.inset)
            .onAppear { SoundLibrary.shared.loadWaveform(for: stem.sound) }
    }

    /// The stem's level along the clip, as the clip's own line is drawn.
    private func line(from x0: CGFloat, to x1: CGFloat) -> some View {
        let length = max(1, layer.clipPieces?.totalLengthMS ?? time.lengthMS)
        let level = level
        let height = StemLanes.laneHeight
        return Canvas { context, _ in
            let steps = max(2, min(400, Int((x1 - x0) / 3)))
            var path = Path()
            for index in 0...steps {
                let ms = Int(Double(length) * Double(index) / Double(steps))
                let x = x0 + (x1 - x0) * CGFloat(index) / CGFloat(steps)
                let y = SoundLaneShape.levelY(forGain: level.gain(atLayerMS: ms), height: height, inset: Self.inset)
                if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path, with: .color(.white.opacity(isHeard ? 0.9 : 0.4)), lineWidth: 1.5)
            for point in level.points {
                let x = x0 + (x1 - x0) * CGFloat(point.atMS) / CGFloat(length)
                let y = SoundLaneShape.levelY(forGain: level.gain(atLayerMS: point.atMS), height: height, inset: Self.inset)
                context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(.white))
            }
        }
        .allowsHitTesting(false)
    }

    /// Up and down anywhere on the lane: the stem's fader.
    private var fader: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { drag in
                draggedGain = SoundLaneShape.gain(atLevelY: drag.location.y, height: StemLanes.laneHeight,
                                                  inset: Self.inset)
            }
            .onEnded { _ in
                if let draggedGain { editorState.setStemGain(layerID, stem.part, gain: draggedGain) }
                draggedGain = nil
            }
    }
}
