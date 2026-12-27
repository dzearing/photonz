import PhotonzCore
import SwiftUI

/// Settings > 3D: the model that reads the shape in pictures, so clay can be
/// matched to them, one row like Ask's models.
struct ShapeSettingsSection: View {
    @State private var isInstalled = ShapeReader.isInstalled
    @State private var isAsking = false
    private var fetch: AskModelDownload { AskModelDownload.shapes }

    var body: some View {
        Section {
            let fits = ShapeModelPlan.fits(memoryGigabytes: AskLocalModel.memoryGigabytes)
            let size = AskBuiltInModels.sizeWords(ShapeModelPlan.downloadBytes(hasTools: isInstalled || AskPictureServer.toolsAreInstalled))
            AskModelRow(
                name: ShapeModelPlan.name, blurb: ShapeModelPlan.blurb, inUse: isInstalled,
                needs: AskMacSizes.smallest(holding: ShapeModelPlan.gigabytes).map { "Needs \([8, 18].contains($0) ? "an" : "a") \($0) GB Mac" } ?? "Needs more memory",
                size: size, tooBig: !fits, measured: nil, downloading: fetch.active ? fetch : nil, settingUp: fetch.settingUp
            ) {
                if fetch.active {
                    Button("Stop") { fetch.stop() }
                        .playtestControl("Shape Stop", detail: "Stop")
                } else if isAsking {
                    Button("Cancel") { isAsking = false }
                    Button("Delete \(size)", role: .destructive) {
                        isAsking = false
                        ShapeReader.delete()
                        isInstalled = ShapeReader.isInstalled
                    }
                    .playtestControl("Shape Confirm Delete", detail: "Delete")
                } else if isInstalled {
                    Button("Delete") { isAsking = true }
                        .playtestControl("Shape Delete", detail: "Delete")
                } else {
                    Button("Download") { ShapeReader.download() }
                        .disabled(!fits)
                        .playtestControl("Shape Download", detail: fits ? "Download" : "too big for this Mac")
                }
            }
            .playtestControl("Shape Reader", detail: isInstalled ? "in use" : fits ? "" : "too big")
            if let trouble = fetch.trouble {
                Text(trouble).font(.callout).foregroundStyle(.secondary)
            }
        } header: {
            Text("3D")
        }
        .onChange(of: fetch.active) { _, _ in isInstalled = ShapeReader.isInstalled }
        .onAppear { isInstalled = ShapeReader.isInstalled }
    }
}
