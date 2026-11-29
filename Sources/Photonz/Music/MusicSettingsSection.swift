import AppKit
import PhotonzCore
import SwiftUI

/// Settings > Music: the model Sequence > Make Music writes with, one row
/// like Ask's models, with its download size before it starts, a Stop while
/// it downloads, and Delete once it is on the Mac. The licence asks every
/// product that ships the model to say "Powered by Stability AI" and to carry
/// the licence: both are here.
struct MusicSettingsSection: View {
    @State private var installed = MusicServer.installed
    @State private var confirmingDelete = false
    private var fetch: AskModelDownload { AskModelDownload.music }

    var body: some View {
        Section {
            if let choice = installed ?? MusicServer.offered ?? MusicModelPlan.choices.last {
                row(choice)
            }
            if let trouble = fetch.trouble {
                Text(trouble).font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(MusicModelPlan.attribution)
                    .foregroundStyle(.secondary)
                Spacer()
                if let licence = MusicServer.licence {
                    Button("Licence") { NSWorkspace.shared.open(licence) }
                        .buttonStyle(.link)
                        .playtestControl("Music Licence", detail: MusicModelPlan.licenceName)
                }
            }
            .font(.callout)
        } header: {
            Text("Music")
        }
        .onChange(of: fetch.active) { _, _ in installed = MusicServer.installed }
        .onAppear { installed = MusicServer.installed }
    }

    private func row(_ choice: MusicModelPlan.Choice) -> some View {
        let fits = MusicModelPlan.offered(memoryGigabytes: AskLocalModel.memoryGigabytes) != nil
        let mac = AskMacSizes.smallest(holding: choice.gigabytes)
        let size = AskBuiltInModels.sizeWords(MusicModelPlan.downloadBytes(choice))
        return AskModelRow(
            name: choice.name, blurb: MusicModelPlan.blurb, inUse: installed != nil,
            needs: mac.map { "Needs \([8, 18].contains($0) ? "an" : "a") \($0) GB Mac" } ?? "Needs more memory",
            size: size, tooBig: !fits, measured: nil,
            downloading: fetch.active ? fetch : nil, settingUp: fetch.settingUp
        ) {
            if fetch.active {
                Button("Stop") { fetch.stop() }
                    .playtestControl("Music Stop", detail: "Stop")
            } else if confirmingDelete {
                Button("Cancel") { confirmingDelete = false }
                Button("Delete \(size)", role: .destructive) {
                    confirmingDelete = false
                    MusicServer.delete()
                    installed = MusicServer.installed
                }
                .playtestControl("Music Confirm Delete", detail: choice.name)
            } else if installed != nil {
                Button("Delete") { confirmingDelete = true }
                    .playtestControl("Music Delete", detail: "Delete")
            } else {
                Button("Download") { MusicServer.download(choice) }
                    .disabled(!fits)
                    .playtestControl("Music Download", detail: fits ? "Download \(size)" : "too big for this Mac")
            }
        }
        .playtestControl("Music Model", detail: [installed != nil ? "in use" : nil, fits ? nil : "too big"]
                            .compactMap { $0 }.joined(separator: ", "))
    }
}
