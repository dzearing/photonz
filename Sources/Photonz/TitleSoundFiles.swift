import Foundation
import PhotonzCore
import PhotonzMedia

/// The files a title's whoosh and ticks play (`TitleSounds.swift`,
/// `PhotonzMedia/TitleSoundSynth.swift`).
///
/// A title's bar of sound is an ordinary sound layer, so the mix, the waveform
/// and the export all ask the sound library for its file like any other. This
/// is where that file comes from: made from the score the bar carries, the
/// first time a document holding it is drawn, into the app's caches folder,
/// and filed against the score's own id. Nobody ever picks one, and a project
/// saved with title sounds in it copies them in like any sound, so it opens
/// anywhere with them.
///
/// **Where the video has music, the sounds are cut from it**
/// (`MusicEffectMaker`, 2026-12-08): the whoosh is the song's own pads
/// reversed and swept, each tick one of its plucks or drum hits, each set at
/// its level against the song where the title plays. So a title sounds like
/// part of the music rather than a beep laid on it (the user, 2026-11-30:
/// never a bare synthesised sound). Only a video with no music keeps the
/// made whoosh and ticks.
@MainActor
enum TitleSoundFiles {

    /// The scores already filed this run, against the music they were cut
    /// from ("made" for none), so a redraw asks nothing twice and new music
    /// cuts them again.
    private static var filed: Set<String> = []
    /// Cuts still being made, so an export can wait for them.
    private static var pending: [String: Task<Void, Never>] = [:]

    static var folder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.dzearing.photonz")
            .appendingPathComponent("Title Sounds", isDirectory: true)
    }

    /// Make and file every score `document` plays that has no file yet.
    /// A few milliseconds for a new score made from nothing, nothing at all
    /// otherwise; one cut from the music is made off the main thread and
    /// linked when it is ready.
    static func prepare(for document: PhotonzDocument,
                        music: (layerID: UUID, sound: SoundRef, url: URL)? = nil) {
        let scores = document.titleSoundScores
        guard !scores.isEmpty else { return }
        let bars = document.allLayers.filter { $0.titleSound != nil }
            .sorted { ($0.time?.inMS ?? 0) < ($1.time?.inMS ?? 0) }
        for (id, score) in scores {
            let key = "\(id.uuidString)-\(music?.sound.id.uuidString ?? "made")"
            guard !filed.contains(key) else { continue }
            filed.insert(key)
            // A project read back already filed its own copy.
            if let kept = SoundLibrary.shared.url(forID: id),
               !kept.path.hasPrefix(folder.path) { continue }
            if let music, let index = bars.firstIndex(where: { $0.sound?.id == id }),
               let start = bars[index].time?.inMS {
                cutFromTheMusic(score, id: id, key: key, startMS: start, titleIndex: index,
                                music: music, document: document)
                continue
            }
            let url = folder.appendingPathComponent("\(id.uuidString).wav")
            if !FileManager.default.fileExists(atPath: url.path) {
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try TitleSoundSynth.wav(for: score).write(to: url, options: .atomic)
                } catch {
                    filed.remove(key)
                    continue
                }
            }
            SoundLibrary.shared.link(score.soundRef, to: url)
            SoundLibrary.shared.loadWaveform(for: score.soundRef)
        }
    }

    /// Wait for every title sound still being cut from the music: what an
    /// export does before it reads the files.
    static func settle() async {
        for task in pending.values { await task.value }
    }

    /// The score's whoosh and ticks cut from the music where the title plays,
    /// laid into one file as long as the score.
    private static func cutFromTheMusic(_ score: TitleSoundScore, id: UUID, key: String, startMS: Int,
                                        titleIndex: Int, music: (layerID: UUID, sound: SoundRef, url: URL),
                                        document: PhotonzDocument) {
        let url = folder.appendingPathComponent("\(id.uuidString)-\(music.sound.id.uuidString).wav")
        if FileManager.default.fileExists(atPath: url.path) {
            SoundLibrary.shared.link(score.soundRef, to: url)
            SoundLibrary.shared.loadWaveform(for: score.soundRef)
            return
        }
        let used = document.musicEffectSourcesMS(music: music.sound.id)
        var cues: [TitleSoundCue] = []
        var requests: [MusicEffectMaker.Request] = []
        for (k, cue) in score.cues.enumerated() {
            guard let heard = document.musicHeard(atMS: startMS + cue.atMS, musicLayer: music.layerID) else { continue }
            let kind: MusicEffectKind = cue.kind == .whoosh ? .whoosh : .tap
            cues.append(cue)
            requests.append(.init(kind: kind, variant: titleIndex * 4 + k, sourceMS: heard.sourceMS,
                                  musicGainDB: heard.isOutside ? -96 : heard.gainDB, avoidingSourceMS: used,
                                  lengthMS: cue.kind == .whoosh ? cue.lengthMS : nil))
        }
        let lengthMS = score.lengthMS
        pending[key] = Task {
            defer { pending[key] = nil }
            guard let made = try? await MusicEffectMaker.making(requests, from: music.url),
                  // A whoosh's loudest moment lands where the made one's did.
                  let laid = MusicEffectMaker.laidTogether(zip(made, cues).map { made, cue in
                      (made, cue.kind == .whoosh
                          ? cue.atMS + Int(Double(cue.lengthMS) * TitleSoundSynth.whooshCrest) - made.landMS
                          : cue.atMS)
                  }, lengthMS: lengthMS) else {
                filed.remove(key)
                return
            }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try MusicEffectMaker.wav(laid).write(to: url, options: .atomic)
            } catch {
                filed.remove(key)
                return
            }
            SoundLibrary.shared.link(score.soundRef, to: url)
            SoundLibrary.shared.loadWaveform(for: score.soundRef)
        }
    }
}
