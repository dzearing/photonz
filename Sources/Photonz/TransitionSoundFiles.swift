import Foundation
import PhotonzCore
import PhotonzMedia

/// The files a transition's sounds play (`PhotonzCore/TransitionSoundBars.swift`).
///
/// A transition's bar of sound is an ordinary sound layer, so the mix, the
/// waveform and the export ask the sound library for its file like any other.
/// This is where that file comes from: cut from the music the link names, at
/// the moment of the song the transition falls on (`MusicEffectMaker`), and
/// laid so the effect's own landing (a whoosh's loudest instant, a hit's
/// attack, a riser's end) is on the link's anchor, which is where the bar puts
/// the transition's middle. Made off the main thread the first time a document
/// holding it is drawn, into the app's caches, filed against the link's own
/// id. A project saved with one copies it in like any sound.
@MainActor
enum TransitionSoundFiles {

    /// Sounds already filed or being cut this run, so a redraw asks nothing
    /// twice.
    private static var filed: Set<UUID> = []
    /// Cuts still being made, so an export can wait for them.
    private static var pending: [UUID: Task<Void, Never>] = [:]

    static var folder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.dzearing.photonz")
            .appendingPathComponent("Transition Sounds", isDirectory: true)
    }

    /// Cut and file every transition sound `document` plays that has no file
    /// yet. Nothing at all when every one has.
    static func prepare(for document: PhotonzDocument) {
        let links = document.transitionSoundLinks
        guard !links.isEmpty else { return }
        for (id, link) in links where !filed.contains(id) {
            filed.insert(id)
            // A project read back already filed its own copy.
            if let kept = SoundLibrary.shared.url(forID: id), !kept.path.hasPrefix(folder.path) { continue }
            let url = folder.appendingPathComponent("\(id.uuidString).wav")
            if FileManager.default.fileExists(atPath: url.path) {
                SoundLibrary.shared.link(link.soundRef, to: url)
                SoundLibrary.shared.loadWaveform(for: link.soundRef)
                continue
            }
            guard let song = SoundLibrary.shared.url(forID: link.music) else {
                filed.remove(id)
                continue
            }
            let used = document.musicEffectSourcesMS(music: link.music)
            let request = MusicEffectMaker.Request(kind: link.kind, variant: link.variant, sourceMS: link.sourceMS,
                                                   musicGainDB: link.musicGainDB, avoidingSourceMS: used,
                                                   lengthMS: link.whooshMS)
            pending[id] = Task {
                defer { pending[id] = nil }
                guard let made = try? await MusicEffectMaker.making([request], from: song).first,
                      let laid = MusicEffectMaker.laidTogether([(made, link.anchorMS - made.landMS)],
                                                               lengthMS: link.lengthMS) else {
                    NSLog("Transition sound: no %@ could be cut from the music at %d ms", link.kind.title, link.sourceMS)
                    filed.remove(id)
                    return
                }
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try MusicEffectMaker.wav(laid).write(to: url, options: .atomic)
                } catch {
                    filed.remove(id)
                    return
                }
                SoundLibrary.shared.link(link.soundRef, to: url)
                SoundLibrary.shared.loadWaveform(for: link.soundRef)
            }
        }
    }

    /// Wait for every transition sound still being cut: what an export does
    /// before it reads the files.
    static func settle() async {
        for task in pending.values { await task.value }
    }
}
