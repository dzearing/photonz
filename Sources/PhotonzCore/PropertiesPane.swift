import Foundation

// The Properties pane beside a clip, a title or a sound
// (`docs/design/mocks/pages/video.html`, `renderProps`).
//
// The timeline says WHEN, this pane says WHAT. It opens on one line that names
// the thing and says where it starts, where it ends, how long it is and how
// fast it plays, then lists only the values that are ANIMATING. Every other
// value is one click away in a picker, because the list only grows: effects
// bring their own values, and a clip already offers fifteen.

/// The pane's first line: `Sample Talk        2.0s → 14.9s  12.9s · 1.0x`.
public struct ClipLine: Hashable, Sendable {
    public let name: String
    public let startMS: Int
    public let endMS: Int
    /// How fast it plays: 100 as recorded, 0 for a held frame.
    public let speedPercent: Int
    /// Whether the piece's speed changes across it (`SpeedRamp.swift`).
    public let isRamped: Bool

    /// The line for a layer with time: for a cut clip, the piece at `piece`
    /// (the one the timeline has in hand), since each piece is its own clip on
    /// the timeline and has its own in, out and speed. Nil without time.
    public init?(layer: Layer, piece: Int? = nil) {
        guard let time = layer.time else { return nil }
        name = layer.displayName
        if let piece, let pieces = layer.clipPieces, let one = pieces.piece(at: piece) {
            startMS = time.inMS + pieces.startMS(ofPiece: piece)
            endMS = startMS + one.lengthMS
            speedPercent = one.speedPercent
            isRamped = one.speedRamp != nil
        } else {
            startMS = time.inMS
            endMS = time.outMS
            speedPercent = ClipPiece.asRecordedPercent
            isRamped = false
        }
    }

    public var lengthMS: Int { max(0, endMS - startMS) }

    public var inText: String { Self.seconds(startMS) }
    public var outText: String { Self.seconds(endMS) }
    public var lengthText: String { Self.seconds(lengthMS) }
    public var speedText: String { isRamped ? ClipSpeed.rampBadge : Self.speedText(percent: speedPercent) }

    /// Everything after the name, as one string for a walk to read back.
    public var reading: String {
        "\(inText) \u{2192} \(outText) \u{00B7} \(lengthText) \u{00B7} \(speedText)"
    }

    /// Seconds to one decimal, the mock's `12.9s`.
    public static func seconds(_ ms: Int) -> String {
        String(format: "%.1fs", Double(ms) / 1000)
    }

    /// `0.5x`, `2x`, `0.25x`: the same reading as the speed badge on the
    /// piece's bar (`ClipSpeed.multiple`), so the panel and the timeline say
    /// one thing. At the recorded speed, where the bar has no badge, it is the
    /// mock's `1.0x`.
    public static func speedText(percent: Int) -> String {
        guard percent > 0 else { return "held" }
        guard percent != ClipPiece.asRecordedPercent else { return "1.0x" }
        return ClipSpeed.multiple(percent)
    }

    /// The chip on the pane's header: what kind of thing is picked, in the
    /// mock's words.
    public static func kind(of layer: Layer) -> String {
        if layer.isCaptionsLayer { return "Captions" }
        if layer.isCaption { return "Caption" }
        if layer.isComponentInstance { return "Instance" }
        // The compositing mock's chip on its colour grade layer.
        if layer.isColorGrade { return "Adjustment" }
        switch TimePanelOrder.role(of: layer) {
        case .heard: return "Audio"
        case .onScreen:
            if layer.isText { return "Title" }
            // A shape, a line, a picture placed in time: Premiere's Graphic.
            return layer.isPlacedInTime && !layer.isGroup ? "Graphic" : "Clip"
        case .playing, .captioned, nil: return "Clip"
        }
    }
}

/// Animating's count and the Animate a property picker.
public enum PropertyPicker {

    /// One group of the picker: a small caps heading and its values.
    public struct Group: Hashable, Sendable {
        public let title: String
        public let properties: [KeyedProperty]
    }

    /// The mock's `2 of 9 properties`, or `nothing yet`.
    public static func countText(keyed: Int, of total: Int) -> String {
        guard keyed > 0 else { return "nothing yet" }
        return "\(keyed) of \(total) \(total == 1 ? "property" : "properties")"
    }

    /// Which heading a value sits under in the picker, the mock's `g`.
    public static func group(_ property: KeyedProperty) -> String {
        switch property {
        case .volume:
            return "Levels"
        case let .motion(motion, _):
            switch motion {
            case .position, .scale, .rotation: return "Transform"
            case .opacity, .cornerRadius, .strokeWidth, .color: return "Appearance"
            case .blur, .shadow, .shadowDistance, .shadowDirection, .shadowColor, .shadowOpacity,
                 .glow, .glowColor, .glowOpacity, .borderWidth, .borderColor,
                 .backgroundBlur, .backgroundZoom,
                 .gradeTemperature, .gradeTint, .gradeExposure, .gradeContrast, .gradeSaturation,
                 .gradeLift, .gradeGamma, .gradeGain, .gradeAccentHue, .gradeAccent, .gradeVignette,
                 .bloomAmount, .bloomHalation, .bloomFringe:
                return "Effects"
            case .trimStart, .trimEnd: return "Appearance"
            case .rotationX, .rotationY, .depth, .pivotDepth: return "3D"
            case .cameraPerspective, .cameraDepth, .cameraX, .cameraY, .cameraZoom, .cameraRoll, .cameraTip, .cameraSwing, .cameraFocus, .cameraBlur, .cameraBloom, .cameraHalation, .cameraFocalLength, .cameraAperture, .cameraFocusDistance: return "Camera"
            case .lightAngle, .lightAltitude, .lightSoftness, .lightStrength,
                 .lightWindow, .lightShimmer, .lightBounce, .lightHaze, .lightShafts, .lightShaftLength,
                 .lightHour, .lightExposure, .lightSurround: return "Light"
            case .textSize, .tracking, .fontWeight, .fontStretch, .lineHeight, .gradientShift, .pathStart: return "Text"
            case .cropLeft, .cropTop, .cropRight, .cropBottom: return "Crop"
            }
        }
    }

    /// What the picker offers: every value not already animating whose name
    /// holds the query, grouped in the order the values come. `title` is what
    /// each row is called, which on a layer with three shadows says which
    /// (`KeyedProperty.title(on:)`), so "shadow 3" finds the third's values.
    public static func groups(all: [KeyedProperty], keyed: Set<KeyedProperty>,
                              query: String,
                              title: (KeyedProperty) -> String = { $0.title }) -> [Group] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var order: [String] = []
        var members: [String: [KeyedProperty]] = [:]
        for property in all where !keyed.contains(property) {
            if !needle.isEmpty, !title(property).lowercased().contains(needle) { continue }
            let title = group(property)
            if members[title] == nil { order.append(title) }
            members[title, default: []].append(property)
        }
        return order.map { Group(title: $0, properties: members[$0] ?? []) }
    }

    /// What the picker says when it has nothing to offer.
    public static func emptyText(query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Every property is already animating."
                               : "Nothing matches \u{201C}\(trimmed)\u{201D}."
    }
}

/// An Animating row in the Properties pane: `‹ ◆ › Position`, the value, and
/// the cross that stops it animating. One line while all three fit with the
/// mock's gaps (2pt between pieces, at least 6pt before the value); otherwise
/// the value goes under the name, so a narrow dock never cuts the name to a
/// letter ("P", 2026-09-24).
public enum KeyRowLine {
    public static let gap: Double = 2
    public static let beforeValue: Double = 6

    public static func oneLineWidth(head: Double, value: Double, stop: Double) -> Double {
        head + gap + beforeValue + gap + value + gap + stop
    }

    public static func fitsOnOneLine(head: Double, value: Double, stop: Double, width: Double) -> Bool {
        oneLineWidth(head: head, value: value, stop: stop) <= width
    }
}
