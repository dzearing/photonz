import AppKit
import Observation
import PhotonzCore
import SwiftUI

// The clays a sculpt is worked in (`SculptClay`): a row of six balls in the
// viewport header beside Display (`modeler.html`, "Clays"). A way of looking,
// so it is kept with the app and never with the document: the sculpt's own
// material, its picture and what is exported do not know of it.

/// Which clay is worn, in every window, and the balls that show them.
@MainActor
@Observable
final class SculptClays {
    static let shared = SculptClays()
    static let key = "modeler.clay"
    /// How big a ball is in the header, points.
    nonisolated static let side: CGFloat = 18

    private(set) var worn = UserDefaults.standard.string(forKey: key).flatMap(SculptClay.init(named:)) ?? .standard
    /// Each clay's ball, drawn once by the app itself (`SculptSample`).
    private(set) var balls: [SculptClay: NSImage] = [:]
    @ObservationIgnored private var isDrawing = false
    @ObservationIgnored private let stages = NSHashTable<ModelerStage>.weakObjects()

    func follow(_ stage: ModelerStage) {
        stages.add(stage)
        drawBalls()
    }

    func wear(_ clay: SculptClay) {
        guard clay != worn else { return }
        worn = clay
        UserDefaults.standard.set(clay.rawValue, forKey: Self.key)
        for stage in stages.allObjects { stage.redraw() }
    }

    /// What View ▸ Clay's rows and the header's balls hand `modeler_clay`.
    nonisolated static func option(_ clay: SculptClay) -> [String: AgentJSON] { ["clay": .string(clay.rawValue)] }

    /// Back to the one everybody starts in.
    func reset() {
        wear(.standard)
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func drawBalls() {
        guard !isDrawing else { return }
        isDrawing = true
        Task(priority: .userInitiated) {
            let made = await Task.detached(priority: .userInitiated) {
                SculptSample.pictures(side: Int(Self.side) * 3).compactMapValues(SculptSamples.image)
            }.value
            balls = made.mapValues { NSImage(cgImage: $0, size: CGSize(width: Self.side, height: Self.side)) }
        }
    }
}

/// The balls in the header: one click changes the sculpt at once, and nothing
/// opens over it. A narrow header has the worn one and the same six in a menu.
struct SculptClayPicker: View {
    /// What the playtest register files it under.
    let place: String
    let isNarrow: Bool
    let wear: (SculptClay) -> Void
    private var clays: SculptClays { .shared }

    var body: some View {
        if isNarrow {
            Menu {
                ForEach(SculptClay.allCases, id: \.self) { clay in
                    Toggle(isOn: Binding(get: { clays.worn == clay }, set: { _ in wear(clay) })) {
                        Text(clay.title)
                        if let ball = clays.balls[clay] { Image(nsImage: ball) }
                    }
                }
            } label: {
                if let ball = clays.balls[clays.worn] { Image(nsImage: ball) } else { Text(clays.worn.title) }
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.visible)
            .controlSize(.small)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(height: 22)
            .help("Clay")
            .accessibilityLabel("Clay")
            .playtestControl("Clay", detail: place)
        } else {
            HStack(spacing: 3) {
                ForEach(SculptClay.allCases, id: \.self, content: ball)
            }
            .padding(.horizontal, 2)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Clay")
        }
    }

    private func ball(_ clay: SculptClay) -> some View {
        let isWorn = clays.worn == clay
        return Button { wear(clay) } label: {
            ZStack {
                if let picture = clays.balls[clay] {
                    Image(nsImage: picture).resizable().interpolation(.high)
                } else {
                    Circle().fill(Color.primary.opacity(0.12))
                }
            }
            .frame(width: isWorn ? 16 : SculptClays.side, height: isWorn ? 16 : SculptClays.side)
            .frame(width: 22, height: 22)
            .overlay { if isWorn { Circle().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .panelHelp("\(clay.title): \(clay.purpose)")
        .accessibilityLabel("\(clay.title) Clay")
        .accessibilityAddTraits(isWorn ? .isSelected : [])
        .playtestControl("\(clay.title) Clay", detail: isWorn ? "\(place), on" : place)
    }
}
