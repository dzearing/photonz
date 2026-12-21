import AppKit
import PhotonzCore
import SwiftUI

// MARK: - The finish picker: every material as a small lit ball
//
// The Finish row shows what is worn as a ball beside its name and opens every
// material at once, each a ball under the same soft light with its name under
// it, as the modeller mock draws it (docs/design/mocks/pages/modeler.html,
// "Choosing a finish"; `materials-go-on-any-part-of-a-model-and-lie-on-i`).
// A list of names said nothing about what brushed aluminium looks like beside
// anodized; the balls do. A click wears it and closes.

struct FinishPickerRow: View {
    /// What the row reads: the finish's name, the unset word, or Several.
    let value: String
    /// The finish it shows, for its ball; nil for none or several.
    let current: NaturalMaterial?
    /// The first tile's words: As Made, or Same as Model.
    let unset: String
    let isUnset: Bool
    let pick: (NaturalMaterial?) -> Void
    @State private var isOpen = false

    var body: some View {
        VideoKit.FieldRow(label: "Finish") {
            Button { isOpen.toggle() } label: {
                VideoKit.SelectFace(value: value, size: .small, isOpen: isOpen,
                                    leadPicture: current.flatMap { MaterialSwatches.shared.image(for: $0) })
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Finish")
            .accessibilityValue(value)
            .playtestControl("Finish", detail: "Model Material")
            .popover(isPresented: $isOpen, arrowEdge: .leading) {
                FinishPickerGrid(current: isUnset ? nil : current, unset: unset, isUnset: isUnset) { material in
                    isOpen = false
                    pick(material)
                }
            }
        }
        .panelReadout(value)
        .playtestField("Model Material")
    }
}

/// The balls, five across, by kind.
struct FinishPickerGrid: View {
    let current: NaturalMaterial?
    let unset: String
    let isUnset: Bool
    let pick: (NaturalMaterial?) -> Void

    static let ordered = NaturalMaterial.Family.allCases.flatMap { family in
        NaturalMaterial.allCases.filter { $0.family == family }
    }
    static let across = 5
    static let tile = CGSize(width: 68, height: 76)

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.tile.width), spacing: 2), count: Self.across), spacing: 2) {
            FinishTile(title: unset, image: nil, isOn: isUnset) { pick(nil) }
            ForEach(Self.ordered, id: \.self) { material in
                FinishTile(title: material.title, image: MaterialSwatches.shared.image(for: material),
                           isOn: current == material) { pick(material) }
            }
        }
        .padding(8)
    }
}

/// One finish: its ball and its name, the accent round the one worn.
private struct FinishTile: View {
    let title: String
    let image: NSImage?
    let isOn: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().interpolation(.high)
                            .clipShape(.circle)
                    } else {
                        Circle().strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    }
                }
                .frame(width: 36, height: 36)
                Text(title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .padding(.top, 6)
            .padding(.horizontal, 2)
            .frame(width: FinishPickerGrid.tile.width, height: FinishPickerGrid.tile.height)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(isOn ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.primary.opacity(hover ? 0.08 : 0))))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isOn ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .playtestHover("Finish \(title)") { hover = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .playtestControl(title, detail: "Finish")
    }
}
