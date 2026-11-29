import Foundation

// Where made music puts its biggest moment when nobody says
// (`docs/design/music-model.md`): a marker named Drop inside the music, else
// the start of the end card, else nowhere. The moment asked for outright (the
// sheet's Peak, make_music's peakSeconds) always wins over both.

extension TimelineMarker {
    /// The name that says "the music peaks here", any case.
    public static let dropName = "Drop"

    public var isDrop: Bool { name.caseInsensitiveCompare(Self.dropName) == .orderedSame }
}

extension PhotonzDocument {

    /// Sequence > Mark as Drop on a marker: it becomes the one Drop (any other
    /// marker called Drop loses the name), or, already the Drop, stops being.
    /// False where there is no such marker.
    @discardableResult
    public mutating func toggleDropMarker(_ id: UUID) -> Bool {
        guard let marker = markers.first(where: { $0.id == id }) else { return false }
        if marker.isDrop { return nameMarker(id, "") }
        for other in markers where other.id != id && other.isDrop { nameMarker(other.id, "") }
        return nameMarker(id, TimelineMarker.dropName)
    }

    /// The marker named Drop inside the music's span, its moment; the first
    /// when there are several.
    public func musicDropMarkerMS(startMS: Int, endMS: Int) -> Int? {
        markers.first { $0.isDrop && $0.atMS > startMS && $0.atMS < endMS }?.atMS
    }

    /// The start of the end card: the title that starts last among those
    /// running to the music's end (within half a second), when it holds the
    /// screen for less than half the music. A title over the whole edit is a
    /// watermark, not an end card.
    public func musicEndCardStartMS(startMS: Int, endMS: Int) -> Int? {
        let span = endMS - startMS
        guard span > 0 else { return nil }
        let reach = 500
        return allLayers.compactMap { layer -> Int? in
            guard layer.isTitleText, let time = layer.time else { return nil }
            guard abs(time.outMS - endMS) <= reach || (time.outMS > endMS && time.inMS < endMS) else { return nil }
            guard time.inMS > startMS, endMS - time.inMS < span / 2 else { return nil }
            return time.inMS
        }.max()
    }

    /// Where the biggest moment lands when nobody says, in seconds from where
    /// the music starts: a Drop marker, else the end card's start, else nil.
    /// Nil too where it would leave less than a second either side, which
    /// is not heard as a peak (`MusicRequest.peak`).
    public func musicPeakSeconds(startMS: Int, endMS: Int) -> Double? {
        guard let at = musicDropMarkerMS(startMS: startMS, endMS: endMS)
                ?? musicEndCardStartMS(startMS: startMS, endMS: endMS) else { return nil }
        let seconds = Double(at - startMS) / 1000
        let length = Double(endMS - startMS) / 1000
        return seconds >= 1 && seconds <= length - 1 ? seconds : nil
    }
}
