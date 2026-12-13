import CoreGraphics
import Foundation

// What is on other tracks leaves and arrives with a transition.
//
// The user, 2026-11-29, on an ad made of framed shots and lines of words: "This
// should have been gracefully smooth without sudden disappearance of
// elements." A transition carries the two clips either side of its cut from
// one to the other. Anything else on screen that ends on that very cut (a line
// of words over the outgoing shot, a framed picture on a track above it) used
// to stay at full strength up to the cut and vanish on it, in the middle of a
// transition that was carrying everything else across gently; and anything
// that starts on the cut popped on there.
//
// So such a layer goes down over the part of the transition before the cut,
// and one that starts on the cut comes up over the part after it, unless it is
// told to stay (`Layer.keepsThroughTransitions`). Two things are left alone:
// a layer cut straight to the next one on its own track, since that track has
// a cut of its own there and fading both would dip it through what is under
// it; and the two clips of the transition, which the transition draws.
//
// Premiere and Final Cut leave the other tracks alone, and an editor there
// adds a fade to each title by hand. Doing it for them is the easier answer,
// and the one the user asked for; keeping a layer through is one switch away.

extension PhotonzDocument {

    /// How close to a cut a layer's end has to be to count as ending on it:
    /// half a frame at thirty frames a second, so a layer set to end "at 2.6
    /// seconds" ends on a cut at 2.6 seconds however it was rounded.
    static let carryToleranceMS = 17

    /// How far up each layer a transition carries is drawn at `ms`, by id.
    /// Empty when no transition is near, which is nearly always.
    func transitionCarry(atMS ms: Int) -> [UUID: Double] {
        guard hasEditPointTransitions else { return [:] }
        var amounts: [UUID: Double] = [:]
        let tolerance = Self.carryToleranceMS
        for found in editPointTransitions() {
            guard let drawn = found.drawn else { continue }
            let cut = found.cut.atMS
            let back = cut + drawn.holdMS
            // The part of the transition before the cut, or half its length
            // where it has none before (placed after the cut): a layer that
            // ends on the cut can only go down before it.
            let outWindow = max(drawn.beforeMS, drawn.lengthMS / 2)
            let inWindow = max(drawn.afterMS, drawn.lengthMS / 2)
            guard ms >= cut - outWindow - tolerance, ms < back + inWindow + tolerance else { continue }
            for layer in layers where layer.id != found.incoming && layer.id != found.outgoing {
                guard layer.keepsThroughTransitions != true, layer.isVisible, !layer.isSoundOnly,
                      let time = layer.time else { continue }
                var amount: Double?
                if abs(time.outMS - cut) <= tolerance, ms < time.outMS,
                   !anotherStarts(onTrackOf: layer, atMS: time.outMS) {
                    let window = max(1, min(outWindow, time.lengthMS / 2))
                    amount = Self.carryEase(Double(time.outMS - ms) / Double(window))
                } else if abs(time.inMS - back) <= tolerance, ms >= time.inMS,
                          !anotherEnds(onTrackOf: layer, atMS: time.inMS) {
                    let window = max(1, min(inWindow, time.lengthMS / 2))
                    amount = Self.carryEase(Double(ms - time.inMS) / Double(window))
                }
                guard let amount, amount < 1 else { continue }
                amounts[layer.id] = min(amounts[layer.id] ?? 1, max(0, amount))
            }
        }
        return amounts
    }

    /// Whether a transition carries this layer out or in at all: it ends or
    /// starts on a cut with a transition, and nothing on its own track takes
    /// over from it there. Whether it has been told to stay is not asked, so
    /// the right-click row that tells it is there either way.
    public func transitionCarries(layerID id: UUID) -> Bool {
        guard hasEditPointTransitions, let layer = layer(id: id), let time = layer.time,
              !layer.isSoundOnly else { return false }
        let tolerance = Self.carryToleranceMS
        return editPointTransitions().contains { found in
            guard let drawn = found.drawn, id != found.incoming, id != found.outgoing else { return false }
            let cut = found.cut.atMS
            if abs(time.outMS - cut) <= tolerance, !anotherStarts(onTrackOf: layer, atMS: time.outMS) { return true }
            return abs(time.inMS - (cut + drawn.holdMS)) <= tolerance
                && !anotherEnds(onTrackOf: layer, atMS: time.inMS)
        }
    }

    /// Eased both ways, so a layer carried out starts going down gently and
    /// lands on nothing gently, the way the transition's own shots move.
    static func carryEase(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// `shown` with each layer a transition carries drawn as far up as it is.
    func withTransitionCarryShown(_ shown: PhotonzDocument, atMS ms: Int) -> PhotonzDocument {
        let carried = transitionCarry(atMS: ms)
        guard !carried.isEmpty else { return shown }
        var shown = shown
        for index in shown.layers.indices {
            guard let amount = carried[shown.layers[index].id] else { continue }
            shown.layers[index].style.opacity *= amount
        }
        return shown
    }

    /// Whether something on this layer's track takes over from it at `ms`
    /// IN ITS PLACE: a cut straight to the next picture where this one
    /// stood, which fading both would dip through what is under it. Two
    /// things that only share a track (a line of words on the left handing
    /// over to a headline on the right, the BeepBox reel of 2026-12-13) do
    /// not: there the old one vanished on the cut, so each is carried on its
    /// own.
    private func anotherStarts(onTrackOf layer: Layer, atMS ms: Int) -> Bool {
        guard let track = trackID(ofClip: layer.id) else { return false }
        return layers.contains { other in
            guard other.id != layer.id, let time = other.time,
                  abs(time.inMS - ms) <= Self.carryToleranceMS else { return false }
            return trackID(ofClip: other.id) == track && Self.standInEachOthersPlace(layer, other)
        }
    }

    private func anotherEnds(onTrackOf layer: Layer, atMS ms: Int) -> Bool {
        guard let track = trackID(ofClip: layer.id) else { return false }
        return layers.contains { other in
            guard other.id != layer.id, let time = other.time,
                  abs(time.outMS - ms) <= Self.carryToleranceMS else { return false }
            return trackID(ofClip: other.id) == track && Self.standInEachOthersPlace(layer, other)
        }
    }

    /// Whether two layers cover much the same part of the frame: half the
    /// smaller one or more. A layer with no box of its own (a group, a
    /// sound) is taken to stand anywhere.
    static func standInEachOthersPlace(_ a: Layer, _ b: Layer) -> Bool {
        let one = a.isGroup ? a.localBounds : a.frame, two = b.isGroup ? b.localBounds : b.frame
        guard one.width > 0, one.height > 0, two.width > 0, two.height > 0 else { return true }
        let shared = one.intersection(two)
        guard !shared.isNull else { return false }
        return shared.width * shared.height >= 0.5 * min(one.width * one.height, two.width * two.height)
    }
}
