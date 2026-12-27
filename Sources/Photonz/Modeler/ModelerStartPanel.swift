import AppKit
import Observation
import PhotonzCore
import SwiftUI

// What an empty 3D layer offers to start with (`modeler.html`, "What to start
// with"): four pictures and their names over the tool bar, and in the same
// place, once Shape is picked, the shapes. They go as soon as anything is
// begun, here or with any tool.

/// Their pictures, made by the tools themselves off the main thread the first
/// time a 3D view opens empty, and kept.
@MainActor
@Observable
final class ModelerStartPictures {
    static let shared = ModelerStartPictures()
    nonisolated static let size = CGSize(width: 104, height: 76)
    nonisolated static let shapeSize = CGSize(width: 84, height: 62)

    private(set) var starts: [ModelerStart: CGImage] = [:]
    private(set) var shapes: [ModelerStartShape: CGImage] = [:]
    @ObservationIgnored private var isStarted = false

    private enum Made: Sendable { case start(ModelerStart, CGImage?), shape(ModelerStartShape, CGImage?) }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        Task(priority: .userInitiated) {
            await withTaskGroup(of: Made.self) { group in
                // The four seen first, first.
                for start in ModelerStart.allCases {
                    group.addTask { .start(start, SculptSamples.image(start.picture(width: Int(Self.size.width) * 2, height: Int(Self.size.height) * 2))) }
                }
                for await made in group { keep(made) }
                for shape in ModelerStartShape.allCases {
                    group.addTask(priority: .utility) {
                        .shape(shape, SculptSamples.image(shape.picture(width: Int(Self.shapeSize.width) * 2, height: Int(Self.shapeSize.height) * 2)))
                    }
                }
                for await made in group { keep(made) }
            }
        }
    }

    private func keep(_ made: Made) {
        switch made {
        case .start(let start, let picture): starts[start] = picture
        case .shape(let shape, let picture): shapes[shape] = picture
        }
    }
}

struct ModelerStartPanel: View {
    let controller: ModelerController

    private static let columns = 6
    private static let gap: CGFloat = 8

    var body: some View {
        let pictures = ModelerStartPictures.shared
        VStack(alignment: .leading, spacing: 8) {
            if controller.choosingShape {
                HStack(spacing: 4) {
                    Button { _ = controller.stepBackToStarts() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                            .frame(width: 20, height: 20).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Back (\u{238B})")
                    .accessibilityLabel("Back")
                    .playtestControl("Back", detail: "Start with")
                    heading(ModelerStart.shape.title)
                }
                Grid(alignment: .topLeading, horizontalSpacing: Self.gap, verticalSpacing: Self.gap) {
                    ForEach(rows, id: \.self) { row in
                        GridRow {
                            ForEach(row, id: \.self) { shape in
                                tile(shape.title, pictures.shapes[shape], ModelerStartPictures.shapeSize, hint: shape.detail) {
                                    controller.add(shape)
                                }
                            }
                        }
                    }
                }
            } else {
                HStack {
                    heading("Start with")
                    Spacer(minLength: Self.gap)
                    if Experiments.shared.tutorialsEnabled { guide }
                }
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(ModelerStart.allCases, id: \.self) { start in
                        tile(start.title, pictures.starts[start], ModelerStartPictures.size, hint: start.detail) { controller.begin(start) }
                    }
                }
            }
        }
        .padding(12)
        .fixedSize()
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        // A click between the tiles is not a click on the ground behind.
        .contentShape(.rect(cornerRadius: 16))
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Start with")
        .onAppear { pictures.start() }
    }

    /// The guide that makes a head out of the first of them, in a window of
    /// its own.
    private var guide: some View {
        Button {
            guard let coordinator = AppDelegate.coordinator else { return }
            TutorialLauncher.start(TutorialGuides.sculptAHead, coordinator: coordinator, editor: nil)
        } label: {
            Label("Learn to sculpt a head", systemImage: "graduationcap").font(.system(size: 11, weight: .medium)).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .help("Shows you how, step by step")
        .playtestControl("Learn to sculpt a head", detail: "Start with")
    }

    private var rows: [[ModelerStartShape]] {
        let all = ModelerStartShape.allCases
        return stride(from: 0, to: all.count, by: Self.columns).map { Array(all[$0..<min($0 + Self.columns, all.count)]) }
    }

    private func heading(_ words: String) -> some View {
        Text(words).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }

    private func tile(_ title: String, _ picture: CGImage?, _ size: CGSize, hint: String, action: @escaping () -> Void) -> some View {
        SculptTile(title: title, picture: picture, size: size, isInHand: false, isReached: false, hint: hint, place: "Start with", action: action) {
            EmptyView()
        }
    }
}
