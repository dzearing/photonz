import CoreGraphics
import Foundation

// Keycaps: the shortcuts pressed while a recording was made, shown as keys on
// the picture (task `callouts-and-keycaps-that-follow-the-app-shortcu`).
//
// Raycast's and Superhuman's films show each shortcut as a row of keycaps that
// pops in near the bottom of the frame as it is pressed. Photonz makes its
// recordings itself, so it writes the shortcuts down beside the file as it
// records, the way it writes the clicks (`PointerTrack.swift`).
//
// **Privacy first.** Only shortcuts are written: a key pressed with Command or
// Control, or a named key (Return, Escape, Tab, Delete, the arrows, the
// function keys). Letters, numbers and symbols typed on their own, with Shift
// or with Option (which types accented letters) are never written, so nothing
// a person typed is ever in the record. And none of it is written unless
// Keep Shortcuts was chosen before recording.
//
// On the clip it works like the click effect (`ClickEffect.swift`): one switch,
// a look, a place, and a copy of the recorded shortcuts kept when it is turned
// on, so an export and a copy of the document draw the same. Each shortcut is
// drawn as ordinary shapes and words over the clip on the drawn document only,
// at the moment its frame plays, so playback, stills and every export agree.

/// One shortcut pressed during a recording.
public struct RecordedKeystroke: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// Milliseconds from the recording's first frame to the press.
    public var downMS: Int
    /// What each keycap says, in the order they are drawn: the modifiers in
    /// the Mac's own order (⌃ ⌥ ⇧ ⌘) and then the key.
    public var keys: [String]

    public init(id: UUID = UUID(), downMS: Int, keys: [String]) {
        self.id = id
        self.downMS = downMS
        self.keys = keys
    }
}

/// Which keys are kept, and what their caps say. Pure: the app hands over the
/// key's code, its character and the modifiers held.
public enum Keystroke {

    /// The keys that are shown pressed on their own, by their macOS virtual
    /// key code, with what their cap says.
    public static let namedKeys: [UInt16: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 53: "esc", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    /// The space bar: never kept on its own (it is typing), kept with ⌘ or ⌃.
    public static let spaceKeyCode: UInt16 = 49

    /// The caps for a key press, or nil when it is not a shortcut and must not
    /// be kept: a character with no Command or Control held is typing.
    public static func caps(keyCode: UInt16, characters: String?, command: Bool, shift: Bool,
                            option: Bool, control: Bool) -> [String]? {
        var modifiers: [String] = []
        if control { modifiers.append("⌃") }
        if option { modifiers.append("⌥") }
        if shift { modifiers.append("⇧") }
        if command { modifiers.append("⌘") }
        if let named = namedKeys[keyCode] { return modifiers + [named] }
        guard command || control else { return nil }
        if keyCode == spaceKeyCode { return modifiers + ["Space"] }
        guard let key = characters?.trimmingCharacters(in: .whitespacesAndNewlines),
              let first = key.first, key.count == 1, !first.isNewline else { return nil }
        // A modifier key pressed alone arrives with no character at all.
        return modifiers + [key.uppercased()]
    }
}

/// How keycaps look.
public enum KeycapStyle: String, Codable, CaseIterable, Hashable, Sendable {
    /// Near-black keys with white marks: reads over any recording.
    case dark
    /// White keys with dark marks.
    case light

    public var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        }
    }

    var keyHex: String { self == .dark ? "#1C1C1E" : "#FFFFFF" }
    var edgeHex: String { self == .dark ? "#48484A" : "#D1D1D6" }
    var markHex: String { self == .dark ? "#FFFFFF" : "#1C1C1E" }
}

/// Where the keycaps sit on the clip.
public enum KeycapPlace: String, Codable, CaseIterable, Hashable, Sendable {
    /// Along the bottom, unless the clicks near that moment are down there,
    /// then along the top: out of the way of the action.
    case auto
    case bottom
    case top

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .bottom: "Bottom"
        case .top: "Top"
        }
    }
}

/// The keycaps on one clip.
public struct KeycapEffect: Codable, Hashable, Sendable {
    public var isOn: Bool
    public var style: KeycapStyle
    public var place: KeycapPlace
    /// The recorder's shortcuts, kept when the keycaps were turned on.
    public var recorded: [RecordedKeystroke]?
    /// Shortcuts a person hid, by id.
    public var hiddenIDs: [UUID]?

    /// How long a shortcut stays up when nothing follows it.
    public static let holdMS = 1200
    /// How long it takes to come in and to go out.
    public static let inMS = 200
    public static let outMS = 180
    /// How small it starts as it comes in.
    static let popFrom: CGFloat = 0.86

    public init(isOn: Bool = false, style: KeycapStyle = .dark, place: KeycapPlace = .auto) {
        self.isOn = isOn
        self.style = style
        self.place = place
    }

    public func isHidden(_ id: UUID) -> Bool { hiddenIDs?.contains(id) == true }
}

// MARK: - On the clip

extension Layer {

    /// The shortcuts this clip shows, in order: the kept copy, or `fallback`
    /// (the record beside the file) while there is none.
    public func keystrokes(recorded fallback: [RecordedKeystroke]?) -> [RecordedKeystroke] {
        (keycaps?.recorded ?? fallback ?? []).sorted { $0.downMS < $1.downMS }
    }

    /// Derived ids for a shortcut's parts, so each is the same id in every
    /// render and never the id of a real layer.
    static func keycapPartID(of id: UUID, part: Int) -> UUID {
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        bytes[0] ^= 0x5A
        bytes[14] ^= UInt8(truncatingIfNeeded: part &+ 1)
        bytes[15] ^= 0xA5
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The stretches of the document each shown shortcut is up for: from the
    /// moment its frame plays until it has been held, or until the next one
    /// comes in and it has gone out under it.
    public func keycapSpans() -> [(stroke: RecordedKeystroke, inMS: Int, outMS: Int)] {
        guard let effect = keycaps else { return [] }
        let shown = keystrokes(recorded: nil).compactMap { stroke -> (RecordedKeystroke, Int)? in
            guard !effect.isHidden(stroke.id), let at = timelineMS(ofClickAtSourceMS: stroke.downMS) else { return nil }
            return (stroke, at)
        }.sorted { $0.1 < $1.1 }
        var spans: [(stroke: RecordedKeystroke, inMS: Int, outMS: Int)] = []
        for (i, (stroke, at)) in shown.enumerated() {
            var out = at + KeycapEffect.holdMS
            if i + 1 < shown.count { out = min(out, shown[i + 1].1 + KeycapEffect.outMS) }
            spans.append((stroke, at, max(out, at + KeycapEffect.inMS)))
        }
        return spans
    }

    /// This layer, with the keycaps of every shortcut up now drawn over it.
    func withKeycapsDrawn(atDocumentTimeMS ms: Int) -> [Layer] {
        var drawn = self
        if isGroup {
            drawn.children = children.flatMap { $0.withKeycapsDrawn(atDocumentTimeMS: ms) }
        }
        guard isVisible, let effect = keycaps, effect.isOn, movie != nil,
              let time, time.contains(ms: ms) else { return [drawn] }
        var parts: [Layer] = []
        let spans = keycapSpans()
        for span in spans where ms >= span.inMS && ms < span.outMS {
            parts += keycapRow(span.stroke, effect: effect, elapsedMS: ms - span.inMS,
                               leftMS: span.outMS - ms)
        }
        return [drawn] + parts
    }

    /// Whether the clicks round a moment are low on the clip, so keycaps
    /// along the bottom would sit on the action.
    func clicksAreLow(aroundDocumentMS ms: Int) -> Bool {
        guard let movie else { return false }
        let box = frame.standardized
        for mark in clickMarks(recorded: nil) where !mark.isHidden {
            guard let at = timelineMS(ofClickAtSourceMS: mark.click.downMS), abs(at - ms) <= 1500,
                  let p = canvasPoint(ofClickAt: mark.click.point, movie: movie) else { continue }
            if p.y > box.minY + box.height * 0.7 { return true }
        }
        return false
    }

    /// The keys of one shortcut, `elapsedMS` after it came in and `leftMS`
    /// before it goes, as shapes and words over this clip.
    func keycapRow(_ stroke: RecordedKeystroke, effect: KeycapEffect, elapsedMS: Int, leftMS: Int) -> [Layer] {
        let box = frame.standardized
        guard box.width > 0, box.height > 0, !stroke.keys.isEmpty else { return [] }
        let height = max(18, min(box.width, box.height) * 0.075)
        let font = height * 0.46
        let gap = height * 0.18
        let widths = stroke.keys.map { key -> CGFloat in
            let words = CGFloat(key.count) * font * (key.count > 1 ? 0.62 : 0.8)
            return max(height, words + height * 0.6)
        }
        let rowWidth = widths.reduce(0, +) + gap * CGFloat(widths.count - 1)
        let margin = box.height * 0.07
        let top: Bool
        switch effect.place {
        case .top: top = true
        case .bottom: top = false
        case .auto: top = clicksAreLow(aroundDocumentMS: timelineMS(ofClickAtSourceMS: stroke.downMS) ?? 0)
        }
        let restY = top ? box.minY + margin : box.maxY - margin - height
        // In: up from a little lower, a little smaller, fading up. Out: fades.
        let tIn = min(1, Double(elapsedMS) / Double(KeycapEffect.inMS))
        let tOut = min(1, Double(leftMS) / Double(KeycapEffect.outMS))
        let rise = CGFloat(EasingCurve.easeOutBack.value(at: tIn))
        let grow = KeycapEffect.popFrom + (1 - KeycapEffect.popFrom) * rise
        let opacity = EasingCurve.easeOut.value(at: tIn) * EasingCurve.easeOut.value(at: tOut)
        let lift = (1 - rise) * height * 0.35 * (top ? -1 : 1)
        let centre = CGPoint(x: box.midX, y: restY + height / 2 + lift)

        var parts: [Layer] = []
        var x = box.midX - rowWidth / 2
        for (i, key) in stroke.keys.enumerated() {
            let w = widths[i]
            let rest = CGRect(x: x, y: restY + lift, width: w, height: height)
            let cap = CGRect(x: centre.x + (rest.minX - centre.x) * grow,
                             y: centre.y + (rest.minY - centre.y) * grow,
                             width: w * grow, height: height * grow)
            var plate = AnnotationContent(shape: .rectangle, strokeWidth: max(1, height * 0.03),
                                          colorHex: effect.style.edgeHex,
                                          start: .zero, end: CGPoint(x: cap.width, y: cap.height),
                                          cornerRadii: CornerRadii(cap.height * 0.24),
                                          fillColorHex: effect.style.keyHex)
            plate.strokePosition = .inside
            var key0 = Layer(id: Self.keycapPartID(of: stroke.id, part: i * 2), name: "\(name) key",
                             content: .annotation(plate), frame: cap, isLocked: true)
            key0.style.opacity = opacity
            key0.style.shadows = [ShadowStyle(radius: height * 0.25, offset: CGSize(width: 0, height: height * 0.08),
                                              opacity: 0.35)]
            var words = TextContent(string: key, fontSize: font * grow, colorHex: effect.style.markHex,
                                    weight: .semibold, alignment: .center, verticalAlignment: .middle)
            words.staysOnOneLine = true
            var mark = Layer(id: Self.keycapPartID(of: stroke.id, part: i * 2 + 1), name: "\(name) key mark",
                             content: .text(words), frame: cap, isLocked: true)
            mark.style.opacity = opacity
            parts += [key0, mark]
            x += w + gap
        }
        return parts
    }
}

// MARK: - Making and changing it

extension PhotonzDocument {

    /// Whether anything in this document draws keycaps.
    var hasKeycaps: Bool { treeFacts.keycaps }

    /// Change a clip's keycaps, making them if it has none. Turned on with no
    /// copy of the recorded shortcuts yet, it keeps `recorded`.
    public mutating func setKeycaps(onClip id: UUID, recorded: [RecordedKeystroke]?,
                                    _ change: (inout KeycapEffect) -> Void) {
        guard let layer = layer(id: id), layer.movie != nil else { return }
        var effect = layer.keycaps ?? KeycapEffect()
        change(&effect)
        if effect.isOn, effect.recorded == nil, let recorded, !recorded.isEmpty {
            effect.recorded = recorded
        }
        updateLayer(id: id) { $0.keycaps = effect }
    }
}
