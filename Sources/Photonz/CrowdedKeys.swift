import AppKit
import PhotonzCore
import SwiftUI

// Hundreds of keys on one lane, drawn as one picture with one surface to press
// (task `editing-stays-instant-when-a-layer-or-the-camera`, `KeyCrowd.swift`).
//
// Up to `KeyCrowd.liveLimit` keys on screen are a view each. Past that a view
// each, with its menu, its tip and its drag, was built again for every key on
// every edit, seconds a time on a film an agent keyed frame by frame. Here the
// diamonds are the very same views drawn once per look and stamped where the
// keys are, and a press asks the crowd which key it landed on.

/// One key as it is painted: what it looks like, and where its middle is.
struct PaintedKey<Look: Hashable> {
    var look: Look
    var at: CGPoint
    /// Drawn over its neighbours: picked, or under the pointer. Among
    /// hundreds it would be lost beneath the next one otherwise.
    var isOnTop = false
}

/// Keys painted where they are: `glyph` is the view a key of that look is.
struct PaintedKeys<Look: Hashable, Glyph: View>: View {
    let keys: [PaintedKey<Look>]
    @ViewBuilder let glyph: (Look) -> Glyph

    var body: some View {
        Canvas { context, _ in
            var stamps: [Look: GraphicsContext.ResolvedSymbol] = [:]
            for key in keys.filter({ !$0.isOnTop }) + keys.filter(\.isOnTop) {
                if stamps[key.look] == nil { stamps[key.look] = context.resolveSymbol(id: key.look) }
                if let stamp = stamps[key.look] { context.draw(stamp, at: key.at) }
            }
        } symbols: {
            // Room round it for a picked key's glow.
            ForEach(Array(Set(keys.map(\.look))), id: \.self) { look in glyph(look).padding(4).tag(look) }
        }
        .allowsHitTesting(false)
    }
}

/// What takes the presses meant for a crowd of diamonds on a row (a clip's
/// bar, the Camera row, a layer's key line): only the stretches they cover,
/// so everything round them on the row still answers for itself.
struct CrowdedKeySurface<Menu: View>: View {
    let crowd: KeyCrowd
    let width: CGFloat
    let height: CGFloat
    /// Whether the row slides along as the timeline scrolls, so a drag is read
    /// in the window, which does not (`ClipPiecesBar.handSpace`).
    var slides = false
    @Binding var hovered: Int?
    let help: (Int) -> String
    /// Where the latest right click landed across the row, or nil where
    /// nothing noted it: the key under the pointer then.
    var rightPressX: @MainActor () -> CGFloat? = { nil }
    let click: (Int) -> Void
    /// The key in the hand, and how far across the hand has gone.
    let carry: (Int, CGFloat) -> Void
    let letGo: () -> Void
    @ViewBuilder let menu: (Int) -> Menu

    /// The key in the hand, and the press that took it: a drag called off
    /// leaves this behind, and the next press is not taken for it.
    @State private var held: (index: Int, start: CGPoint)?
    @State private var place = Place()

    /// Where the surface is in the space the hand is read in: kept out of what the view reads,
    /// so a row that scrolls is not built again for it.
    private final class Place { var origin = CGPoint.zero }

    var body: some View {
        Color.clear
            .frame(width: width, height: height)
            .contentShape(KeyRuns(runs: crowd.runs(halfWidth: 6), height: 12))
            .onGeometryChange(for: CGPoint.self) { [slides] in slides ? $0.frame(in: .global).origin : .zero } action: { [place] in
                place.origin = $0
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: slides ? .global : .local)
                .onChanged { value in
                    if held?.start != value.startLocation {
                        let at = CGPoint(x: value.startLocation.x - place.origin.x,
                                         y: value.startLocation.y - place.origin.y)
                        held = crowd.nearest(to: at).map { ($0, value.startLocation) }
                    }
                    if let held { carry(held.index, value.translation.width) }
                }
                .onEnded { _ in
                    if held != nil { letGo() }
                    held = nil
                })
            .onTapGesture(coordinateSpace: .local) { at in
                if let index = crowd.nearest(to: at) { click(index) }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                let under: Int? = if case .active(let at) = phase { crowd.nearest(to: at) } else { nil }
                if hovered != under { hovered = under }
            }
            .contextMenu {
                BuiltAsItOpens(content: {
                    let pressed = rightPressX().flatMap { crowd.nearest(to: CGPoint(x: $0, y: height / 2)) }
                    if let index = pressed ?? hovered { menu(index) }
                })
            }
            .help(hovered.map(help) ?? "")
    }
}

/// The stretches a crowd of diamonds covers, along the middle of its row.
struct KeyRuns: Shape {
    let runs: [ClosedRange<CGFloat>]
    let height: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for run in runs {
            path.addRect(CGRect(x: run.lowerBound, y: rect.midY - height / 2,
                                width: run.upperBound - run.lowerBound, height: height))
        }
        return path
    }
}
