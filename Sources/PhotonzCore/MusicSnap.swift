import Foundation

// The music drives the cut (2026-12-02): what Photonz heard in the music
// (`MusicGrid`, `MusicTime.swift`) is a set of places an edit lands on, the
// way Final Cut's Beat Detection lets a clip, the playhead and a key snap to
// the song's bars and beats. Everything here is on the video's clock.

extension MusicGrid {

    /// How often a cut on the music falls.
    public enum Every: String, Sendable, CaseIterable {
        case beat, bar
    }

    /// Every beat as a place a dragged edge catches on, named as an editor
    /// says it: "Bar 5" for a downbeat, "Bar 5 beat 3" for the rest. A
    /// downbeat counts as a start, so it wins a tie with a clip's end.
    /// Beats before the first downbeat (bar 0) are "Pickup beat 4".
    public var snapEdges: [MotionStripEdge] {
        beats.map { beat in
            MotionStripEdge(ms: beat.ms, name: Self.name(of: beat), isStart: beat.beat == 1)
        }
    }

    /// What one beat is called on the timeline's readout.
    public static func name(of beat: Beat) -> String {
        guard beat.bar >= 1 else { return "Pickup beat \(beat.beat)" }
        return beat.beat == 1 ? "Bar \(beat.bar)" : "Bar \(beat.bar) beat \(beat.beat)"
    }

    /// Every beat, as moments the playhead and a key catch on.
    public var snapMoments: [Int] { beats.map(\.ms) }

    /// The beats, or only the downbeats, heard strictly between two moments
    /// of the video, in order: where a cut between them falls.
    public func moments(every: Every, fromMS: Int, toMS: Int) -> [Int] {
        beats(fromMS: fromMS + 1, toMS: toMS - 1)
            .filter { every == .beat || ($0.beat == 1 && $0.bar >= 1) }
            .map(\.ms)
    }

    /// The beats heard from `fromMS` to `toMS`, both included, found by
    /// halving rather than by reading every beat: the timeline asks for the
    /// stretch it shows on every draw.
    public func beats(fromMS: Int, toMS: Int) -> ArraySlice<Beat> {
        guard fromMS <= toMS else { return [] }
        let low = firstBeat(atOrAfter: fromMS)
        let high = firstBeat(atOrAfter: toMS + 1)
        return beats[low..<max(low, high)]
    }

    private func firstBeat(atOrAfter ms: Int) -> Int {
        var low = 0, high = beats.count
        while low < high {
            let mid = (low + high) / 2
            if beats[mid].ms < ms { low = mid + 1 } else { high = mid }
        }
        return low
    }
}

extension PhotonzDocument {

    /// Everything a clip's edge can land on, with the music's beats and bars
    /// as well (`clipBarEdges(excluding:playheadMS:)`). The music's own beats
    /// are left out while the music itself is in the hand: they move with it.
    public func clipBarEdges(excluding layerIDs: Set<UUID>, playheadMS: Int?,
                             music: MusicGrid?) -> [MotionStripEdge] {
        var edges = clipBarEdges(excluding: layerIDs, playheadMS: playheadMS)
        if let music, !layerIDs.contains(music.layerID), !musicLayers(of: music).contains(where: layerIDs.contains) {
            edges += music.snapEdges
        }
        return edges
    }

    /// The sounds the music is heard from: the one it is counted on and the
    /// copies beside it on its track (`musicGrid(_:)`).
    func musicLayers(of music: MusicGrid) -> [UUID] {
        guard let track = trackID(ofClip: music.layerID) else { return [music.layerID] }
        return allLayers.filter { $0.isSoundOnly && trackID(ofClip: $0.id) == track }.map(\.id)
    }

    /// Cut on Every Beat, Cut on Every Bar: every clip is cut wherever a
    /// beat (or a downbeat) is heard inside it, so a recording is laid out in
    /// pieces that each last a beat or a bar, ready to be moved, thrown away
    /// or given a transition.
    ///
    /// `clips` names the clips to cut (the picked ones); nil cuts every clip
    /// that holds a recording or a sound, except the music itself, which
    /// nobody wants chopped into bars by accident. Only inside the marked In
    /// and Out where both are set. A clip on a locked track is left whole.
    /// Answers how many cuts were made.
    @discardableResult
    public mutating func cutOnMusic(_ music: MusicGrid, every: MusicGrid.Every, clips: Set<UUID>? = nil) -> Int {
        var cut = 0
        for (id, moments) in musicCuts(music, every: every, clips: clips) {
            for ms in moments where splitClip(id, atMS: ms) { cut += 1 }
        }
        return cut
    }

    /// Whether `cutOnMusic` would cut anything, without cutting.
    public func canCutOnMusic(_ music: MusicGrid, every: MusicGrid.Every, clips: Set<UUID>? = nil) -> Bool {
        musicCuts(music, every: every, clips: clips).contains { !$0.moments.isEmpty }
    }

    private func musicCuts(_ music: MusicGrid, every: MusicGrid.Every,
                           clips: Set<UUID>?) -> [(id: UUID, moments: [Int])] {
        let locked = layerIDsOnLockedTracks()
        let theMusic = Set(musicLayers(of: music))
        var low = Int.min, high = Int.max
        if let markIn = markInMS, let markOut = markOutMS, markOut > markIn {
            low = markIn
            high = markOut
        }
        var out: [(id: UUID, moments: [Int])] = []
        for layer in allLayers {
            if let clips {
                guard clips.contains(layer.id) else { continue }
            } else {
                guard layer.holdsMedia, !theMusic.contains(layer.id) else { continue }
            }
            guard let time = layer.time, !locked.contains(layer.id) else { continue }
            let from = max(time.inMS, low), to = min(time.outMS, high)
            guard from < to else { continue }
            // Strictly inside: the marks are where the cutting starts and
            // stops, not cuts of their own (Split at Range Edges does that).
            out.append((layer.id, music.moments(every: every, fromMS: from, toMS: to)))
        }
        return out
    }
}
