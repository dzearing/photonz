import PhotonzCore
import SwiftUI

/// The music's beats, bars and sections drawn over the track it plays on, as
/// Final Cut draws its Beat Detection: a line down the clip at every bar with
/// its number, a short tick at every other beat, and the song's parts (Intro,
/// Build, Drop, ...) as a coloured band along the top (the music-drives-the-cut
/// task, 2026-12-02).
///
/// Drawn over the clips and taking no presses, so every grip under it works as
/// it did. Only on the track the bars are counted on (`MusicGrid.layerID`),
/// and only once Photonz has heard the music; nothing at all for a video with
/// no music.
struct TimelineMusicMarks: View {
    @Environment(EditorState.self) private var editorState
    @Environment(\.colorScheme) private var colorScheme
    let trackID: UUID
    let ruler: MotionStripRuler
    let laneWidth: CGFloat
    let laneHeight: CGFloat
    /// The stretch of the timeline the lane draws, in milliseconds.
    let stretch: ClosedRange<Double>

    /// How far apart two marks must be, in points, before both are drawn.
    static let beatRoom: CGFloat = 6
    static let numberRoom: CGFloat = 22
    /// The band along the top that says which part of the song this is.
    static let bandHeight: CGFloat = 3

    var body: some View {
        if let grid = editorState.musicGrid,
           editorState.document?.trackID(ofClip: grid.layerID) == trackID {
            let ruler = self.ruler
            let laneWidth = self.laneWidth
            let height = laneHeight
            let lo = Int(stretch.lowerBound.rounded(.down)), hi = Int(stretch.upperBound.rounded(.up))
            let shown = Array(grid.beats(fromMS: lo, toMS: hi))
            let sections = grid.sections.filter { $0.outMS > lo && $0.inMS < hi }
            let beatsPerBar = max(1, grid.beatsPerBar)
            let ink = colorScheme == .dark ? Color.white : Color.black
            Canvas { context, _ in
                func x(_ ms: Int) -> CGFloat { laneWidth * ruler.fraction(ofMS: Double(ms)) }
                // How many points one beat and one bar take at this zoom.
                let beatPoints = laneWidth * ruler.fraction(spanningMS: 60_000 / max(1, grid.bpm))
                let barPoints = beatPoints * CGFloat(beatsPerBar)
                // Every bar where they fit, else every second, fourth, ...
                var barStep = 1
                while barPoints * CGFloat(barStep) < Self.beatRoom, barStep < 4096 { barStep *= 2 }
                var numberStep = 1
                while barPoints * CGFloat(numberStep) < Self.numberRoom, numberStep < 4096 { numberStep *= 2 }
                let ticks = beatPoints >= Self.beatRoom
                for section in sections {
                    let x0 = x(section.inMS), x1 = x(section.outMS)
                    guard x1 - x0 >= 1 else { continue }
                    context.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0 - 1, height: Self.bandHeight)),
                                 with: .color(Self.colour(of: section.kind)))
                }
                var bars = Path(), beats = Path()
                for beat in shown {
                    let at = x(beat.ms)
                    if beat.beat == 1, beat.bar >= 1 {
                        guard (beat.bar - 1) % barStep == 0 else { continue }
                        bars.addRect(CGRect(x: at, y: Self.bandHeight, width: 1, height: height - Self.bandHeight))
                    } else if ticks {
                        beats.addRect(CGRect(x: at, y: height * 0.72, width: 1, height: height * 0.28))
                    }
                }
                context.fill(beats, with: .color(ink.opacity(0.28)))
                context.fill(bars, with: .color(ink.opacity(0.5)))
                // Each part's name where it starts, on a chip of its own colour
                // so it reads over any waveform. At the foot of the lane: the
                // top holds the clip's name and its fade grips.
                var chips: [CGRect] = []
                for section in sections {
                    let x0 = max(x(section.inMS), x(lo)), x1 = x(section.outMS)
                    let name = Self.name(of: section.kind)
                    let text = context.resolve(Text(name).font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white))
                    let size = text.measure(in: CGSize(width: 200, height: 20))
                    guard x1 - x0 >= size.width + 14 else { continue }
                    let chip = CGRect(x: x0 + 2, y: height - size.height - 4, width: size.width + 8,
                                      height: size.height + 2)
                    context.fill(Path(roundedRect: chip, cornerRadius: 3),
                                 with: .color(Self.colour(of: section.kind).opacity(0.95)))
                    context.fill(Path(roundedRect: chip, cornerRadius: 3), with: .color(.black.opacity(0.25)))
                    context.draw(text, at: CGPoint(x: chip.minX + 4, y: chip.minY + 1), anchor: .topLeading)
                    chips.append(chip)
                }
                // The bar's number beside its line at the foot, where there is
                // room and no part's chip already stands.
                for beat in shown where beat.beat == 1 && beat.bar >= 1 && (beat.bar - 1) % numberStep == 0 {
                    let text = context.resolve(Text("\(beat.bar)")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(ink.opacity(0.8)))
                    let size = text.measure(in: CGSize(width: 60, height: 20))
                    let spot = CGRect(x: x(beat.ms) + 3, y: height - size.height - 3, width: size.width,
                                      height: size.height)
                    guard !chips.contains(where: { $0.insetBy(dx: -2, dy: 0).intersects(spot) }) else { continue }
                    context.draw(text, at: spot.origin, anchor: .topLeading)
                }
            }
            .frame(width: laneWidth, height: laneHeight, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// What a part of the song is called on the timeline.
    static func name(of kind: String) -> String {
        switch kind {
        case "intro": "Intro"
        case "build": "Build"
        case "drop": "Drop"
        case "breakdown": "Breakdown"
        case "outro": "Outro"
        default: "Groove"
        }
    }

    /// Each part's colour: cool while it is quiet, warm as it builds, hot at
    /// the drop.
    static func colour(of kind: String) -> Color {
        switch kind {
        case "intro": Color(red: 0.25, green: 0.62, blue: 0.85)
        case "build": Color(red: 0.95, green: 0.6, blue: 0.15)
        case "drop": Color(red: 0.92, green: 0.26, blue: 0.4)
        case "breakdown": Color(red: 0.42, green: 0.45, blue: 0.85)
        case "outro": Color(red: 0.55, green: 0.42, blue: 0.75)
        default: Color(red: 0.35, green: 0.68, blue: 0.5)
        }
    }
}
