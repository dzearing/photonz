import Foundation
import PhotonzCore
import PhotonzMedia

/// Add Sound Effect: a tap, whoosh, riser or hit cut from the music already
/// on the timeline (`PhotonzCore/MusicSoundEffects.swift`,
/// `PhotonzMedia/MusicEffectMaker.swift`), laid at a moment on a Sound
/// Effects track, one step to undo.
///
/// Offered only where there is music to cut from: a video with none gets no
/// row at all rather than a synthesised beep (the user, 2026-11-30: never a
/// bare synthesised sound).
extension EditorState {

    /// The music effects are cut from: the sound bars and beats are counted
    /// on, and the file it plays.
    var musicForEffects: (layerID: UUID, sound: SoundRef, url: URL)? {
        guard Experiments.shared.soundOnTheTimelineEnabled, let document, let grid = musicGrid, let layer = document.layer(id: grid.layerID),
              let sound = layer.sound, let url = SoundLibrary.shared.url(for: sound) else { return nil }
        return (grid.layerID, sound, url)
    }

    var canAddMusicEffect: Bool {
        documentHasTime && musicForEffects != nil && !musicEffectInTheMaking
    }

    /// Where made effects are written: the app's caches, like title sounds.
    /// A project saved with one copies it in like any sound.
    static var musicEffectsFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.dzearing.photonz")
            .appendingPathComponent("Sound Effects", isDirectory: true)
    }

    /// The four kinds, as menu rows acting at `ms` (the ruler's right click)
    /// or at the playhead (the menu bar).
    func addSoundEffectMenuRows(atMS ms: Int?) -> [MenuRow] {
        MusicEffectKind.allCases.map { kind in
            .command(kind.title, enabled: canAddMusicEffect) {
                Task { await self.addMusicEffect(kind, atMS: ms ?? self.documentTimeMS) }
            }
        }
    }

    /// Cut one effect from the music and lay it so it lands on `ms`: a
    /// tap or hit starting there, a whoosh peaking there, a riser ending
    /// there. Answers the new sound, or nil with a beep where nothing could
    /// be cut.
    @discardableResult
    func addMusicEffect(_ kind: MusicEffectKind, atMS asked: Int) async -> UUID? {
        // A right click past either end of the bar still means the video.
        let ms = min(max(0, asked), lastDocumentTimeMS)
        guard let document, let music = musicForEffects,
              let heard = document.musicHeard(atMS: ms, musicLayer: music.layerID) else {
            NSLog("Add Sound Effect: no music heard at %d ms", ms)
            AppBeep.play()
            return nil
        }
        musicEffectInTheMaking = true
        defer { musicEffectInTheMaking = false }
        let request = MusicEffectMaker.Request(
            kind: kind, variant: document.musicEffectVariant(kind, music: music.sound.id),
            sourceMS: heard.sourceMS, musicGainDB: heard.isOutside ? -96 : heard.gainDB,
            avoidingSourceMS: document.musicEffectSourcesMS(music: music.sound.id))
        let made: MusicEffectMaker.Made
        do {
            guard let first = try await MusicEffectMaker.making([request], from: music.url).first else {
                throw MusicEffectMaker.MakeError.tooShort
            }
            made = first
        } catch {
            NSLog("Add Sound Effect: nothing could be cut from %@ at %d ms: %@", music.url.lastPathComponent,
                  heard.sourceMS, String(describing: error))
            AppBeep.play()
            return nil
        }
        guard let url = Self.writeMusicEffect(made, kind: kind),
              let sound = await SoundLibrary.shared.sound(at: url) else {
            NSLog("Add Sound Effect: the cut %@ could not be written or read back", kind.title)
            AppBeep.play()
            return nil
        }
        // The document may have moved on while it was cut: read it again.
        guard let now = self.document else { return nil }
        let link = MusicEffectLink(kind: kind, music: music.sound.id, sourceMS: made.sourceMS, landsAtMS: ms,
                                   variant: now.musicEffectVariant(kind, music: music.sound.id))
        var landed: UUID?
        pauseDocument()
        perform {
            landed = $0.placeMusicEffect(sound, link: link, landMS: made.landMS, clipGainDB: made.clipGainDB)
            $0.rememberMedia(.sound(sound), named: kind.title)
        }
        guard let landed else {
            NSLog("Add Sound Effect: %@ at %d ms would land wholly before the video starts", kind.title, ms)
            AppBeep.play()
            return nil
        }
        selectLayer(landed)
        SoundLibrary.shared.loadWaveform(for: sound)
        documentMomentChanged()
        raiseCanvasNotice(.soundAdded(name: kind.title))
        return landed
    }

    /// The made effect written as a file of its own.
    static func writeMusicEffect(_ made: MusicEffectMaker.Made, kind: MusicEffectKind) -> URL? {
        let url = musicEffectsFolder.appendingPathComponent("\(kind.title) \(UUID().uuidString.prefix(8)).wav")
        do {
            try FileManager.default.createDirectory(at: musicEffectsFolder, withIntermediateDirectories: true)
            try MusicEffectMaker.wav(made).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
