import PhotonzCore
import SwiftUI

// MARK: - The values while a drag sets the brush

/// The brush's size and strength beside the ring while Control, Option and a
/// drag set them, the one being set brighter. A view of its own, so a move
/// draws two numbers again and not the marks over the model.
struct SculptBrushReadout: View {
    let sculpting: ModelerSculpting
    let pane: Int
    let view: CGSize

    private static let size = CGSize(width: 124, height: 46)

    var body: some View {
        if let setting = sculpting.setting, setting.pane == pane {
            let set = setting.drag.settings
            // Clear of the viewport's header and the bar at the bottom.
            let room = CGRect(x: 8, y: ModelerViewportHeader.height + 8, width: max(view.width - 16, Self.size.width),
                              height: max(view.height - ModelerViewportHeader.height - 88, Self.size.height))
            let frame = SculptBrushDrag.labelFrame(Self.size, ring: setting.at, mirror: setting.mirror, size: set.size, in: room)
            let size = "\(Int(set.size.rounded())) pt", strength = "\(Int((set.strength * 100).rounded()))%"
            let force = sculpting.desk.tool.strengthTitle
            VStack(spacing: 2) {
                row("Size", size, isSet: setting.drag.axis != .strength)
                row(force, strength, isSet: setting.drag.axis != .size)
            }
            .padding(.horizontal, 10)
            .frame(width: Self.size.width, height: Self.size.height)
            .background(RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.78)))
            .position(x: frame.midX, y: frame.midY)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Brush size \(size), \(force.lowercased()) \(strength)")
            .playtestControl("Brush Setting", detail: "\(size), \(strength)")
        }
    }

    private func row(_ name: String, _ value: String, isSet: Bool) -> some View {
        HStack(spacing: 0) {
            Text(name).font(.system(size: 12, weight: .medium))
            Spacer(minLength: 6)
            Text(value).font(.system(size: 12, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(.white.opacity(isSet ? 1 : 0.7))
    }
}
