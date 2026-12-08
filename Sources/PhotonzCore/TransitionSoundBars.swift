import Foundation

// A transition can carry a sound (task
// `transitions-that-feel-expensive-a-modern-set-wit`): a whoosh as a whip pan
// tears across, a hit under a flash, a swell into a light leak. Launch films
// almost never move a picture that fast in silence, and a reel whose cuts
// made no sound was scored 2 of 5 for sound three times over (reel lab 3,
// 2026-11-30).
//
// **What it plays is cut from the video's own music** (`MusicSoundEffects`,
// `PhotonzMedia/MusicEffectMaker`), in its key and its room and set at its
// level against it. So a video with no music has nothing to cut one from and
// the transition is silent: never a synthesised stand-in (the user,
// 2026-11-30, on synthesised effects: "repetitive, don't really fit, too
// jarring").
//
// **One bar of sound per sounding transition, owned by its cut**, on a Sound
// Effects track, the way a title owns its whoosh (`TitleSounds.swift`). Every
// edit ends with `keepTransitionSoundsInStep`, which puts each bar back where
// its transition's middle now is with what it should now play, makes one for
// a transition that has none, and takes away any whose transition is gone or
// silent. So a trim, a ripple, a change of kind or of length needed to learn
// nothing about sounds, and undo puts both back together. The bar is an
// ordinary sound layer, so it is heard, exported, muted with its track and
// turned down like any other, and a bar somebody deletes turns that
// transition's sound off rather than coming back.
//
// The bar's file has a fixed layout worked out here, before anything is cut
// (`TransitionSoundLink.layout`): the moment the sound is for falls
// `anchorMS` into it. The app cuts the effect and lays it so its own landing
// (a whoosh's loudest instant, a hit's attack, a riser's end) is on the
// anchor (`TransitionSoundFiles`), so the bar can be placed on the step that
// asks for it, a moment before its file exists.

/// What makes a sound layer a transition's: which cut, and everything the
/// app needs to cut its file from the music.
public struct TransitionSoundLink: Hashable, Codable, Sendable {
    /// The clip that arrives at the cut.
    public var clip: UUID
    /// The piece that arrives, for a join inside one clip; nil for the edit
    /// point where `clip` starts.
    public var join: Int?
    public var kind: MusicEffectKind
    /// The song's file (its `SoundRef` id).
    public var music: UUID
    /// Where in the song's file the moment is.
    public var sourceMS: Int
    /// How loud the song plays there, so the effect is set against it.
    public var musicGainDB: Double
    /// How long a whoosh is asked to be: the move's length and a little more.
    public var whooshMS: Int?
    /// How many of its kind come before it in the video, so two whooshes are
    /// cut from different moments of the song.
    public var variant: Int
    /// Where in the bar's file the moment falls.
    public var anchorMS: Int
    /// How long the bar's file is.
    public var lengthMS: Int

    public init(clip: UUID, join: Int?, kind: MusicEffectKind, music: UUID, sourceMS: Int, musicGainDB: Double,
                whooshMS: Int?, variant: Int, anchorMS: Int, lengthMS: Int) {
        self.clip = clip
        self.join = join
        self.kind = kind
        self.music = music
        self.sourceMS = sourceMS
        self.musicGainDB = musicGainDB
        self.whooshMS = whooshMS
        self.variant = variant
        self.anchorMS = anchorMS
        self.lengthMS = lengthMS
    }

    /// The bar's file, laid out before anything is cut: how long a whoosh is
    /// asked to be, where in the file the moment falls, and how long the file
    /// runs, room enough round the anchor for the longest each kind is cut
    /// and the tail its room gives it.
    public static func layout(_ kind: MusicEffectKind, spanMS: Int) -> (anchorMS: Int, lengthMS: Int, whooshMS: Int?) {
        switch kind {
        case .whoosh:
            // A whoosh a little longer than the move, so it swells before the
            // picture starts going and its peak is the fastest frame.
            let asked = Int((Double(spanMS) * 1.6 / 10).rounded()) * 10
            let whoosh = min(max(asked, 300), 1_200)
            return (whoosh, whoosh + 900, whoosh)
        case .hit: return (60, 2_600, nil)
        case .tap: return (60, 900, nil)
        case .riser: return (2_500, 3_200, nil)
        }
    }

    /// The sound this is, the same every time it is worked out: a bar read
    /// back finds the file it was playing, and anything that changes what
    /// it should play is a new sound.
    public var soundID: UUID {
        let gain = (musicGainDB * 2).rounded() / 2
        let text = "photonz-transition-sound-1|\(kind.rawValue)|\(music.uuidString)|\(sourceMS)|\(gain)"
            + "|\(whooshMS ?? 0)|\(variant)|\(anchorMS)|\(lengthMS)"
        return TitleSoundScore.stableUUID(text)
    }

    public var soundRef: SoundRef { SoundRef(id: soundID, durationMS: lengthMS) }

    /// The cut it belongs to, as a key two bars of one cut share.
    var cutKey: String { "\(clip.uuidString)|\(join ?? -1)" }
}

extension PhotonzDocument {

    /// Every sound a document's transitions play, by the sound each one is:
    /// what the app makes files from.
    public var transitionSoundLinks: [UUID: TransitionSoundLink] {
        var found: [UUID: TransitionSoundLink] = [:]
        forEachLayer { layer in
            if let link = layer.transitionSound { found[link.soundID] = link }
        }
        return found
    }

    /// Put every transition's sound where its transition says, as the last
    /// part of an edit. `music` is the layer the sounds are cut from (the
    /// one bars and beats are counted on), nil where the video has none.
    /// `was` is the document before the edit: a bar it had that somebody has
    /// since deleted, under a transition still sounding, turns that
    /// transition's sound off rather than coming straight back.
    public mutating func keepTransitionSoundsInStep(music: UUID?, since was: PhotonzDocument? = nil) {
        // Cheap to ask on every edit: most videos have neither.
        var anySounding = false
        var bars: [String: [Layer]] = [:]
        forEachLayer { layer in
            if let link = layer.transitionSound {
                bars[link.cutKey, default: []].append(layer)
            } else if layer.arrivalTransition?.sound != nil
                        || layer.cuts?.pieces.contains(where: { $0.transitionIn?.sound != nil }) == true {
                anySounding = true
            }
        }
        guard anySounding || !bars.isEmpty else { return }

        struct Wanted {
            let place: TimelineCutPlace
            let key: String
            let link: TransitionSoundLink
            let time: LayerTime
        }
        var wanted: [Wanted] = []
        if anySounding, let music, let song = layer(id: music)?.sound {
            // The sounds never make the video longer: the edit ends where it
            // ended without them.
            let end = durationMS ?? allLayers.filter { $0.transitionSound == nil }.compactMap { $0.time?.outMS }.max() ?? 0
            var counted: [MusicEffectKind: Int] = [:]
            for cut in transitionCuts() {
                guard let transition = cut.cut.drawnTransition, let kind = transition.sound else { continue }
                let moment = cut.atMS - transition.beforeMS + transition.spanMS / 2
                guard let heard = musicHeard(atMS: moment, musicLayer: music), !heard.isOutside,
                      heard.sound.id == song.id else { continue }
                let shape = TransitionSoundLink.layout(kind, spanMS: transition.spanMS)
                let (clip, join): (UUID, Int?) = switch cut.place {
                case let .join(clip, index): (clip, index)
                case let .edit(_, incoming): (incoming, nil)
                }
                let link = TransitionSoundLink(
                    clip: clip, join: join, kind: kind, music: song.id, sourceMS: heard.sourceMS,
                    musicGainDB: heard.gainDB, whooshMS: shape.whooshMS, variant: counted[kind, default: 0],
                    anchorMS: shape.anchorMS, lengthMS: shape.lengthMS)
                let start = moment - shape.anchorMS
                let head = max(0, -start)
                let out = min(start + shape.lengthMS, end)
                guard out - max(0, start) >= LayerTime.shortestMS else { continue }
                counted[kind, default: 0] += 1
                wanted.append(Wanted(place: cut.place, key: link.cutKey, link: link,
                                     time: LayerTime(inMS: max(0, start), outMS: out, sourceInMS: head,
                                                     sourceLengthMS: shape.lengthMS)))
            }
        }

        // A bar deleted by hand is somebody saying they do not want it.
        if let was, !wanted.isEmpty {
            var hadBar: Set<String> = []
            was.forEachLayer { layer in
                if let link = layer.transitionSound { hadBar.insert(link.cutKey) }
            }
            let deliberate = wanted.filter { hadBar.contains($0.key) && bars[$0.key] == nil }
            for one in deliberate {
                guard var silent = documentCut(at: one.place)?.cut.transition else { continue }
                silent.sound = nil
                setTransition(silent, at: one.place)
            }
            let gone = Set(deliberate.map(\.key))
            wanted.removeAll { gone.contains($0.key) }
        }

        var remove: Set<UUID> = []
        var added = false
        for want in wanted {
            let owned = bars.removeValue(forKey: want.key) ?? []
            let ref = want.link.soundRef
            if let bar = owned.first {
                remove.formUnion(owned.dropFirst().map(\.id))
                guard bar.time != want.time || bar.transitionSound != want.link || bar.sound != ref
                        || bar.cuts != nil || bar.name != want.link.kind.title else { continue }
                updateLayer(id: bar.id) { edited in
                    edited.content = .sound(ref)
                    edited.time = want.time
                    edited.cuts = nil
                    edited.name = want.link.kind.title
                    edited.transitionSound = want.link
                }
            } else {
                var bar = Layer.sound(ref, name: want.link.kind.title, time: want.time)
                bar.transitionSound = want.link
                bar.trackID = effectsTrack(for: want.time.inMS..<max(want.time.inMS + 1, want.time.outMS))
                addLayer(bar)
                added = true
            }
        }
        // Bars whose transition is gone, silent, or has no music under it.
        for owned in bars.values { remove.formUnion(owned.map(\.id)) }
        if !remove.isEmpty { removeLayers(ids: remove) }
        if added { restackByTracks() }
    }
}
