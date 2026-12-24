import CoreGraphics
import Foundation

// MARK: - What the file does about the motions

extension SVGExport {

    /// Whether an exported file carries the document's motions.
    public enum Animation: Hashable, Sendable {
        /// A still picture of the drawing: what Export has always written.
        case still
        /// One lap of the loop, written into the file so it plays itself.
        case moving(cycleMS: Int)

        /// The lap in milliseconds, or nil where the file stands still.
        var cycleMS: Int? {
            guard case let .moving(ms) = self else { return nil }
            return max(1, ms)
        }

        /// Whether the file carries the motion at all.
        public var isMoving: Bool { cycleMS != nil }
    }
}

// MARK: - One layer's motions, as SMIL

/// Turns the motions on a layer into the animation elements an SVG plays by
/// itself.
///
/// **Milliseconds on screen, fractions in the file.** Every motion in a
/// document shares ONE lap — the same lap the canvas and the timing strip use
/// — and each one is written as a list of moments inside that lap, stated as
/// fractions of it. That is what keeps a ninety millisecond lag between two
/// parts of one drawing exactly ninety milliseconds after the trip: two
/// animations with two different durations would drift apart on the first
/// repeat (`MotionStrip.swift`).
///
/// SMIL rather than CSS keyframes, because a turn has to say the point it
/// turns ABOUT and `<animateTransform type="rotate">` says it in plain user
/// units, right there in the value. The CSS answer is `transform-origin`,
/// whose meaning inside an SVG depends on `transform-box` and on whether the
/// transform arrived as an attribute or as a property, and a bell that hangs
/// from the wrong point is the one mistake this feature exists to avoid
/// (`MotionPivot`).
///
/// Everything a host that strips the animation would be left with is stated
/// as an ordinary attribute too, so a file whose motion is thrown away still
/// draws the icon the way it was drawn rather than as a black square.
enum MotionSVG {

    /// The four control numbers of a `cubic-bezier`, the only easing SMIL can
    /// state rather than be shown.
    typealias Spline = (x1: Double, y1: Double, x2: Double, y2: Double)

    /// Straight through: what a hold and a sampled run both use.
    static let hold: Spline = (0, 0, 1, 1)

    /// What every line drawing itself measures out at, whatever its length.
    static let trimLength = 100.0
    /// How far past its end the dash stands at nothing drawn: a dash ending
    /// exactly on the line would still put down a round cap's dot.
    static let trimClear = 0.5

    /// What this file can move: what Ask may key for an animated SVG, so
    /// nothing it plans is left still in the file.
    static let carried: [MotionProperty] = [.position, .scale, .rotation, .opacity, .color, .strokeWidth, .trimStart, .trimEnd,
                                            .rotationX, .rotationY]

    /// The order the file nests what it carries, outermost first: the
    /// canvas's own (`MotionProperty.nestingOrder`), with a fold just inside
    /// the move. The canvas folds a layer about its hinge where the layer IS,
    /// moved or not, so in the file the hinge, said where it was drawn, has
    /// to travel with the move.
    static let fileOrder: [MotionProperty] = MotionProperty.nestingOrder.filter { !folds.contains($0) }
        .flatMap { $0 == .position ? [$0] + folds : [$0] }

    /// A fold: a flat card turned in space about a hinge across it (`rotationX`)
    /// or up it (`rotationY`). SVG has no space, so the file shows it as the
    /// card seen straight on, which is the card squeezed toward its hinge by
    /// the cosine of its turn and mirrored past 90 degrees. The canvas adds
    /// the camera's perspective; an icon's fold reads the same without it.
    static let folds: [MotionProperty] = [.rotationY, .rotationX]

    /// How many moments a fold is drawn with across one lap: a cosine is no
    /// cubic, so it is stated point by point, plus every key's own moment.
    static let foldSamples = 48

    /// The dash's offset for a percent of the line, 100 being all of it drawn.
    /// The dash is as long as the line: at nothing drawn it stands just before
    /// the start for an end, and just past the end for a start.
    static func trimOffset(_ percent: Double, of property: MotionProperty) -> Double {
        let share = min(max(percent, 0), 100) / trimLength
        return property == .trimEnd ? (1 - share) * (trimLength + trimClear) : -share * (trimLength + trimClear)
    }

    // MARK: What wraps one layer

    /// The groups one animated layer is wrapped in, and what its own shapes
    /// must therefore stop saying for themselves.
    struct Wrap {
        /// The opening tags, outermost first, each already indented.
        var opens: [String] = []
        /// The closing tags, innermost first.
        var closes: [String] = []
        /// How many levels deeper the layer's own body now sits.
        var levels = 0
        /// Paint roles ("fill", "stroke") the wrapper animates, which the
        /// shape inside must leave unsaid so it inherits them.
        var omitPaint: Set<String> = []
        /// Whether the line width is animated and so inherited.
        var omitsStrokeWidth = false
        /// Whether the layer's own fade is animated, so stating it as well
        /// would fade the drawing twice over.
        var omitsOpacity = false
        /// Whether a turn owns the layer's angle outright, so the still
        /// placement must not turn it a second time.
        var ownsTheTurn = false
        /// Whether a line's trim is animated, so the shape inside measures
        /// itself out of `MotionSVG.trimLength` for the dash to run along.
        var pathLength = false
        /// Parts of the motion the file could not carry, each with the reason
        /// in words a person can read.
        var dropped: [SVGExport.Fallback] = []

        var isEmpty: Bool { opens.isEmpty }
    }

    /// Everything the file needs around `layer` for its motions to play.
    static func wrap(for layer: Layer, cycleMS: Int, level: Int,
                     isPicture: Bool) -> Wrap {
        var wrap = Wrap()
        let motions = (layer.motions ?? []).filter(\.isOn)
        guard !motions.isEmpty, cycleMS > 0 else { return wrap }

        // The groups that do the animating sit OUTSIDE the one that puts the
        // layer in its place, so every point in them is stated where the layer
        // sits — the same space `turnPivot` answers in, and the same space the
        // layer's own frame is stated in.
        let box = layer.isGroup ? layer.localBounds : layer.frame
        let pivot = layer.turnPivot

        func push(_ attributes: String, _ children: [String]) {
            wrap.opens.append(indent(level + wrap.levels) + "<g\(attributes)>")
            for child in children {
                wrap.opens.append(indent(level + wrap.levels + 1) + child)
            }
            wrap.closes.insert(indent(level + wrap.levels) + "</g>", at: 0)
            wrap.levels += 1
        }

        func drop(_ property: MotionProperty, _ reason: String) {
            wrap.dropped.append(SVGExport.Fallback(
                layerName: layer.name,
                reason: "\(property.title.lowercased()) \(reason)"))
        }

        // Outermost first: a fade over everything, then the move, then the
        // turn, then the growth. That is the order the canvas composes them
        // in, where a move shifts the whole drawing and a turn swings what is
        // inside it (`LayerMotion.applied`).
        for property in fileOrder {
            guard let motion = motions.first(where: { $0.property == property }) else { continue }
            guard let track = track(for: motion, layer: layer, pivot: pivot, cycleMS: cycleMS)
            else {
                drop(property, "could not be written into the file")
                continue
            }
            switch property {
            case .opacity:
                wrap.omitsOpacity = true
                let base = track.base == "1" ? "" : " opacity=\"\(track.base)\""
                push(base, [track.element])
            case .position:
                let base = track.base == "0 0" ? "" : " transform=\"translate(\(track.base))\""
                push(base, [track.element])
            case .rotation:
                // A turn on a layer that is also flipped or skewed cannot be
                // lifted out of the matrix that says the rest, so it stays
                // still rather than turning about the wrong thing.
                if layer.transform.skewX != 0 || layer.transform.skewY != 0
                    || layer.transform.flipHorizontal || layer.transform.flipVertical {
                    drop(property, "cannot be separated from the flip or skew on the same layer")
                    continue
                }
                wrap.ownsTheTurn = true
                push(" transform=\"rotate(\(track.base))\"", [track.element])
            case .scale:
                // Growing happens about the middle of the layer, so the file
                // steps out to the middle, grows, and steps back.
                let middle = "\(SVGExport.num(box.midX)) \(SVGExport.num(box.midY))"
                let back = "\(SVGExport.num(-box.midX)) \(SVGExport.num(-box.midY))"
                push(" transform=\"translate(\(middle))\"", [])
                let base = track.base == "1 1" ? "" : " transform=\"scale(\(track.base))\""
                push(base, [track.element])
                push(" transform=\"translate(\(back))\"", [])
            case .rotationX, .rotationY:
                // Folding happens about the hinge, so the file steps out to
                // it, squeezes, and steps back, as a grow does about the middle.
                let hinge = layer.spacePivot
                push(" transform=\"translate(\(SVGExport.num(hinge.x)) \(SVGExport.num(hinge.y)))\"", [])
                let base = track.base == "1 1" ? "" : " transform=\"scale(\(track.base))\""
                push(base, [track.element])
                push(" transform=\"translate(\(SVGExport.num(-hinge.x)) \(SVGExport.num(-hinge.y)))\"", [])
            case .color:
                guard !isPicture, let role = paintRole(of: layer) else {
                    drop(property, isPicture
                        ? "belongs to a layer that goes out as a picture"
                        : "has no flat colour in the file to change")
                    continue
                }
                wrap.omitPaint.insert(role)
                push(" \(role)=\"\(track.base)\"", [track.element])
            case .blur, .cornerRadius, .shadow, .textSize, .tracking, .fontWeight, .fontStretch, .lineHeight, .glow, .gradientShift, .pathStart,
             .shadowDistance, .shadowDirection, .shadowColor, .shadowOpacity, .glowColor, .glowOpacity,
             .borderWidth, .borderColor,
             .cropLeft, .cropTop, .cropRight, .cropBottom,
             .backgroundBlur, .backgroundZoom,
             .gradeTemperature, .gradeTint, .gradeExposure, .gradeContrast, .gradeSaturation,
             .gradeLift, .gradeGamma, .gradeGain, .gradeAccentHue, .gradeAccent, .gradeVignette,
             .bloomAmount, .bloomHalation, .bloomFringe,
             .depth, .pivotDepth,
             .cameraPerspective, .cameraDepth, .cameraX, .cameraY, .cameraZoom, .cameraRoll, .cameraTip, .cameraSwing, .cameraFocus, .cameraBlur, .cameraBloom, .cameraHalation, .cameraFocalLength, .cameraAperture, .cameraFocusDistance,
             .lightAngle, .lightAltitude, .lightSoftness, .lightStrength,
             .lightWindow, .lightShimmer, .lightBounce, .lightHaze, .lightShafts, .lightShaftLength,
             .lightHour, .lightExposure, .lightSurround:
                // An animated SVG has no way to say this yet: a blur in the
                // file is a filter, and animating its softness means writing a
                // filter and animating the number inside it. Said out loud in
                // the fallback list rather than quietly left out, which is the
                // rule for everything this exporter cannot carry.
                drop(property, "is not written into an animated SVG yet")
                continue
            case .strokeWidth:
                guard !isPicture, canInheritStrokeWidth(layer) else {
                    drop(property, widthReason(for: layer, isPicture: isPicture))
                    continue
                }
                wrap.omitsStrokeWidth = true
                push(" stroke-width=\"\(track.base)\"", [track.element])
            case .trimStart, .trimEnd:
                guard !isPicture, layer.keyStill(property) != nil else {
                    drop(property, "has no line in the file to draw on")
                    continue
                }
                // One dash runs along the line, so one number moves it. Both
                // ends keyed would need the dash's length to move as well.
                guard !wrap.pathLength else {
                    drop(property, "cannot move with the other end of the line in the file")
                    continue
                }
                wrap.pathLength = true
                push(" stroke-dasharray=\"\(number(trimLength)) \(number(trimLength * 2))\" stroke-dashoffset=\"\(track.base)\"", [track.element])
            }
        }
        return wrap
    }

    // MARK: What the shape inside must stop saying

    /// Which paint a colour change lands on, exactly where the paint bucket
    /// puts it (`MotionProperty.paintedColorHex`), or nil where the layer has
    /// no flat colour an inherited one could replace.
    ///
    /// A ramp is never it: a shape pointing at a gradient goes on pointing at
    /// it whatever the group around it says, so a colour written on the group
    /// would simply be ignored.
    static func paintRole(of layer: Layer) -> String? {
        switch layer.content {
        case let .path(path):
            if path.paintsAnInside, let fill = path.fill {
                return fill.isGradient ? nil : "fill"
            }
            return path.paint.isGradient ? nil : "stroke"
        case let .annotation(annotation):
            switch annotation.shape {
            case .rectangle, .ellipse:
                if let fill = annotation.fill { return fill.isGradient ? nil : "fill" }
                return annotation.paint.isGradient ? nil : "stroke"
            case .line:
                return annotation.paint.isGradient ? nil : "stroke"
            case .arrow, .highlight:
                return nil
            }
        case .text:
            return "fill"
        default:
            return nil
        }
    }

    /// Why a width written on the group would not reach the line this layer
    /// draws, in words a person can read on the Export sheet.
    static func widthReason(for layer: Layer, isPicture: Bool) -> String {
        if isPicture { return "belongs to a layer that goes out as a picture" }
        switch layer.content {
        case .annotation(let annotation)
            where annotation.shape == .arrow || annotation.shape == .highlight:
            return "belongs to a mark the file draws in several pieces"
        case .measure:
            return "belongs to a mark the file draws in several pieces"
        default:
            return "belongs to a line the file draws in two halves"
        }
    }

    /// Whether a width written on the group reaches the line this layer
    /// draws. An inside or an outside line is drawn at double width and cut
    /// in half, so a width handed down from above would come out half the
    /// size it says (`SVGExport` writes that pair).
    static func canInheritStrokeWidth(_ layer: Layer) -> Bool {
        switch layer.content {
        case let .path(path):
            return path.strokeWidth > 0 && path.effectiveStrokePosition == .center
        case let .annotation(annotation):
            switch annotation.shape {
            case .rectangle, .ellipse, .line: return annotation.strokeWidth > 0
            case .arrow, .highlight: return false
            }
        default:
            return false
        }
    }

    // MARK: One motion, as one element

    struct Track {
        /// The whole `<animate…/>` element.
        var element: String
        /// What the value is at the top of the lap, for a host that throws
        /// the animation away and shows the attribute underneath instead.
        var base: String
    }

    static func track(for motion: LayerMotion, layer: Layer, pivot: CGPoint,
                      cycleMS: Int) -> Track? {
        // A one way Forever goes round at its own length rather than once a
        // lap (`MotionRepeat.keepsItsOwnPace`), so it is written as one turn
        // of its own, begun once at its start: held to the lap, a spinner
        // shorter than it would sit still at the end of every turn.
        let ownPace = motion.repeats.keepsItsOwnPace
        let lapMS = ownPace ? max(1, motion.timing.durationMS) : max(1, cycleMS)
        let played = ownPace
            ? motion.retimed(to: MotionTiming(startMS: 0, durationMS: lapMS)) : motion
        let stops = folds.contains(motion.property)
            ? sampledStops(for: played, cycleMS: lapMS) : stops(for: played, cycleMS: lapMS)
        guard stops.count >= 2 else { return nil }
        let texts = stops.compactMap {
            text(of: $0.value, property: motion.property, layer: layer, pivot: pivot)
        }
        guard texts.count == stops.count else { return nil }

        let cycle = Double(lapMS)
        let keyTimes = stops.map { SVGExport.num(CGFloat(min(max($0.ms / cycle, 0), 1))) }
        let splines = stops.dropLast().map(\.spline)
        let stepping: Bool = if case .steps = motion.curve { true } else { false }

        // A transform animation REPLACES the transform attribute beside it
        // while it plays, which is exactly what is wanted: that attribute is
        // the still pose, kept for a host that strips the animation out.
        let element: String
        let attributes: String
        switch motion.property {
        case .position:
            element = "animateTransform"
            attributes = "attributeName=\"transform\" type=\"translate\""
        case .rotation:
            element = "animateTransform"
            attributes = "attributeName=\"transform\" type=\"rotate\""
        case .scale, .rotationX, .rotationY:
            element = "animateTransform"
            attributes = "attributeName=\"transform\" type=\"scale\""
        case .opacity:
            element = "animate"
            attributes = "attributeName=\"opacity\""
        case .color:
            element = "animate"
            attributes = "attributeName=\"\(paintRole(of: layer) ?? "fill")\""
        case .strokeWidth:
            element = "animate"
            attributes = "attributeName=\"stroke-width\""
        case .trimStart, .trimEnd:
            element = "animate"
            attributes = "attributeName=\"stroke-dashoffset\""
        case .blur, .cornerRadius, .shadow, .textSize, .tracking, .fontWeight, .fontStretch, .lineHeight, .glow, .gradientShift, .pathStart,
             .shadowDistance, .shadowDirection, .shadowColor, .shadowOpacity, .glowColor, .glowOpacity,
             .borderWidth, .borderColor,
             .cropLeft, .cropTop, .cropRight, .cropBottom,
             .backgroundBlur, .backgroundZoom,
             .gradeTemperature, .gradeTint, .gradeExposure, .gradeContrast, .gradeSaturation,
             .gradeLift, .gradeGamma, .gradeGain, .gradeAccentHue, .gradeAccent, .gradeVignette,
             .bloomAmount, .bloomHalation, .bloomFringe,
             .depth, .pivotDepth,
             .cameraPerspective, .cameraDepth, .cameraX, .cameraY, .cameraZoom, .cameraRoll, .cameraTip, .cameraSwing, .cameraFocus, .cameraBlur, .cameraBloom, .cameraHalation, .cameraFocalLength, .cameraAperture, .cameraFocusDistance,
             .lightAngle, .lightAltitude, .lightSoftness, .lightStrength,
             .lightWindow, .lightShimmer, .lightBounce, .lightHaze, .lightShafts, .lightShaftLength,
             .lightHour, .lightExposure, .lightSurround:
            // Never reached: these are dropped before a track is asked for.
            return nil
        }

        var parts = ["<\(element) \(attributes)"]
        if ownPace, motion.timing.startMS > 0 {
            parts.append("begin=\"\(motion.timing.startMS)ms\"")
        }
        parts.append("dur=\"\(lapMS)ms\"")
        parts.append("repeatCount=\"\(repeatCount(motion.repeats))\"")
        if motion.repeats.cycles != nil { parts.append("fill=\"freeze\"") }
        if stepping {
            parts.append("calcMode=\"discrete\"")
        } else if splines.contains(where: { !isHold($0) }) {
            parts.append("calcMode=\"spline\"")
            parts.append("keySplines=\"" + splines.map(text(of:)).joined(separator: ";") + "\"")
        } else {
            parts.append("calcMode=\"linear\"")
        }
        parts.append("keyTimes=\"" + keyTimes.joined(separator: ";") + "\"")
        parts.append("values=\"" + texts.joined(separator: ";") + "\"/>")
        return Track(element: parts.joined(separator: " "), base: texts[0])
    }

    static func repeatCount(_ repeats: MotionRepeat) -> String {
        guard let cycles = repeats.cycles else { return "indefinite" }
        return String(cycles)
    }

    static func isHold(_ spline: Spline) -> Bool {
        spline.x1 == 0 && spline.y1 == 0 && spline.x2 == 1 && spline.y2 == 1
    }

    static func text(of spline: Spline) -> String {
        [spline.x1, spline.y1, spline.x2, spline.y2]
            .map { SVGExport.num(CGFloat($0)) }.joined(separator: " ")
    }

    // MARK: The moments inside one lap

    struct Stop {
        var ms: Double
        var value: MotionValue
        /// How the value travels from here to the next moment.
        var spline: Spline
    }

    /// Every moment of one lap this motion has to state, in milliseconds.
    ///
    /// The value at each moment is asked of the motion ITSELF rather than
    /// worked out again here, so the file and the canvas can never disagree
    /// about what a curve, a delay or a there-and-back means.
    static func stops(for motion: LayerMotion, cycleMS: Int) -> [Stop] {
        let cycle = max(1, cycleMS)
        let lap = Double(cycle)
        if let keyed = keyStops(for: motion, cycleMS: cycle) { return keyed }
        let startMS = min(Double(motion.timing.startMS), lap)
        let exact = spline(for: motion.curve)

        // What the lap is made of: the run out, and for a there-and-back the
        // run home, each clipped to the lap. A bar is allowed to overrun the
        // lap, which is what a lag in something that repeats IS, and the part
        // past the edge is simply never seen.
        struct Run {
            var from: Double
            var to: Double
            /// Where the run LANDS, said outright rather than sampled: at the
            /// very end of a run the clock has already moved on to whatever
            /// comes next, and asking then would answer for the next lap.
            var lands: MotionValue
            var spline: Spline?
            var truncated: Bool
        }
        var runs: [Run] = []
        let out = Double(motion.timing.startMS)
        let home = Double(motion.timing.endMS)
        if motion.repeats.reverses {
            let middle = out + Double(motion.timing.durationMS) / 2
            runs.append(Run(from: out, to: middle, lands: motion.to,
                            spline: exact, truncated: false))
            runs.append(Run(from: middle, to: home, lands: motion.from,
                            spline: exact.map(reversed), truncated: false))
        } else {
            runs.append(Run(from: out, to: home, lands: motion.to,
                            spline: exact, truncated: false))
        }
        runs = runs.compactMap { run in
            guard run.from < lap, run.to > run.from else { return nil }
            var run = run
            if run.to > lap {
                run.to = lap
                run.truncated = true
            }
            return run
        }
        guard !runs.isEmpty else { return [] }

        // The value the motion itself says it has at that moment. The very
        // end of the lap is never asked for: there the clock has wrapped and
        // the answer is the top of the NEXT lap, which is the first value in
        // this list already.
        func value(at ms: Double) -> MotionValue {
            let asked = min(max(ms, 0), lap - 0.5)
            return motion.value(atMS: Int(asked.rounded()), cycleMS: cycle)
        }

        var stops: [Stop] = []
        func add(_ ms: Double, _ value: MotionValue, _ spline: Spline) {
            if let last = stops.last, abs(last.ms - ms) < 0.5 {
                stops[stops.count - 1].spline = spline
                return
            }
            stops.append(Stop(ms: ms, value: value, spline: spline))
        }

        // It holds where it was drawn until its turn comes.
        if startMS > 0 { add(0, motion.from, hold) }

        for (index, run) in runs.enumerated() {
            // ...and a move with keys nailed down INSIDE it is always drawn
            // point by point, whatever its curve. One spline can only say
            // where a run starts and where it lands, so a punch-in that goes
            // out, holds and comes back would export as a single slide from
            // its first value to its last and lose everything in between
            // (`MotionStop`).
            let holds = !(motion.stops ?? []).isEmpty
            let samples = run.truncated || run.spline == nil || holds
                ? sampleCount(for: motion.curve) : 0
            if samples <= 0, let spline = run.spline {
                add(run.from, index == 0 ? motion.from : runs[index - 1].lands, spline)
                continue
            }
            // A curve SVG cannot state — one that overshoots, or one cut off
            // by the edge of the lap — is drawn point by point instead.
            let step = (run.to - run.from) / Double(max(1, samples))
            for step_index in 0..<max(1, samples) {
                let ms = run.from + step * Double(step_index)
                let value = step_index == 0 && index == 0 && !motion.repeats.reverses
                    ? motion.from : value(at: ms)
                add(ms, value, hold)
            }
        }

        // Where the last run lands, and what it sits at for the rest of the
        // lap. A run cut off by the edge of the lap lands wherever it had got
        // to, which is the one case that has to be asked for.
        guard let last = runs.last else { return [] }
        let landed = last.truncated ? value(at: last.to - 1) : last.lands
        add(last.to, landed, hold)
        if last.to < lap - 0.5 { add(lap, landed, hold) }
        return stops
    }

    /// The moments of a motion whose keys say their own curves, one stretch at
    /// a time, or nil where `motion.curve` speaks for it or the old way has to
    /// answer: a run the lap cuts off, a there-and-back, or a path that bends.
    ///
    /// `motion.curve` says nothing for a key somebody eased: read that way, a
    /// linear spin went out easing and a held key slid, so the file played
    /// something the timeline did not. Each stretch states its own curve when
    /// SVG can, and is drawn point by point when it cannot.
    private static func keyStops(for motion: LayerMotion, cycleMS: Int) -> [Stop]? {
        let keys = motion.keyframes
        let lap = Double(cycleMS)
        let says = keys.count > 2 || keys.contains { $0.ease != nil || $0.curve != nil || $0.handles != nil }
        guard says, keys.count > 1, !motion.repeats.reverses, Double(motion.timing.endMS) <= lap,
              keys.allSatisfy({ $0.bend == nil }), let first = keys.first, let last = keys.last else { return nil }
        var stops: [Stop] = []
        func add(_ ms: Double, _ value: MotionValue, _ spline: Spline) {
            if let end = stops.last, abs(end.ms - ms) < 0.5 {
                stops[stops.count - 1].spline = spline
                return
            }
            stops.append(Stop(ms: ms, value: value, spline: spline))
        }
        if first.atMS > 0 { add(0, first.value, hold) }
        for (left, right) in zip(keys, keys.dropFirst()) {
            let from = Double(left.atMS)
            let span = Double(right.atMS) - from
            // A run that glides through a key is shaped by the keys round it.
            let glides = left.curve == nil && left.ease != .hold && (left.ease == .autoBezier || right.ease == .autoBezier)
            let curve = glides ? .autoBezier : motion.segmentCurve(leaving: left, arriving: right)
            if let exact = spline(for: curve) {
                add(from, left.value, exact)
            } else if case let .steps(count) = curve {
                // A jump is a value held to a millisecond short of the next.
                let steps = max(1, count)
                for step in 0..<steps {
                    let share = Double(step) / Double(steps)
                    let value = left.value.blended(to: right.value, progress: share) ?? left.value
                    add(from + span * share, value, hold)
                    add(from + span * Double(step + 1) / Double(steps) - 1, value, hold)
                }
            } else {
                let samples = max(1, sampleCount(for: curve))
                for sample in 0..<samples {
                    let ms = from + span * Double(sample) / Double(samples)
                    add(ms, sample == 0 ? left.value : motion.value(atMS: Int(ms.rounded()), cycleMS: cycleMS), hold)
                }
            }
        }
        add(Double(last.atMS), last.value, hold)
        if Double(last.atMS) < lap - 0.5 { add(lap, last.value, hold) }
        return stops
    }

    /// Every moment of one lap drawn point by point, straight between them:
    /// the motion asked at `foldSamples` even moments and at each key, and a
    /// millisecond before each, so a Hold still jumps where it jumps.
    static func sampledStops(for motion: LayerMotion, cycleMS: Int) -> [Stop] {
        let lap = max(1, cycleMS)
        var moments = Set((0...foldSamples).map { lap * $0 / foldSamples })
        for key in motion.keyframes where key.atMS > 0 && key.atMS < lap {
            moments.insert(key.atMS)
            moments.insert(key.atMS - 1)
        }
        return moments.sorted().map { ms in
            // The very end of the lap is where the clock has wrapped; it is
            // asked a moment before, as `stops` does.
            Stop(ms: Double(ms), value: motion.value(atMS: min(ms, lap - 1), cycleMS: lap), spline: hold)
        }
    }

    /// The same easing, read backwards: what the run HOME does on a
    /// there-and-back, where the value travels from To to From as time goes
    /// forward.
    static func reversed(_ spline: Spline) -> Spline {
        (1 - spline.x2, 1 - spline.y2, 1 - spline.x1, 1 - spline.y1)
    }

    /// The cubic SVG can state for this curve, or nil where it has to be
    /// drawn point by point. SMIL keeps both control points inside the unit
    /// square, so every curve that overshoots or jumps is in the second camp.
    static func spline(for curve: EasingCurve) -> Spline? {
        switch curve {
        case .linear: return hold
        case .easeInOut: return (0.4, 0, 0.2, 1)
        case .easeIn: return (0.4, 0, 1, 1)
        case .easeOut: return (0, 0, 0.2, 1)
        case .easeOutQuint: return (0.22, 1, 0.36, 1)
        case .easeOutExpo: return (0.16, 1, 0.3, 1)
        case let .custom(x1, y1, x2, y2):
            let inside = [x1, y1, x2, y2].allSatisfy { $0 >= 0 && $0 <= 1 }
            return inside ? (x1, y1, x2, y2) : nil
        case .easeInOutSine, .easeOutBack, .easeOutElastic, .smooth, .steps, .autoBezier:
            return nil
        }
    }

    /// How many moments a curve that has to be drawn is drawn with: enough
    /// that the eye reads a curve, few enough that the file stays a file you
    /// could read.
    static func sampleCount(for curve: EasingCurve) -> Int {
        switch curve {
        case .easeInOutSine, .smooth: return 10
        case .easeOutBack: return 14
        case .easeOutElastic: return 28
        case let .steps(count): return max(1, count)
        case .linear, .easeIn, .easeOut, .easeInOut, .easeOutQuint, .easeOutExpo, .custom, .autoBezier: return 12
        }
    }

    // MARK: One value, as the file says it

    static func text(of value: MotionValue, property: MotionProperty,
                     layer: Layer, pivot: CGPoint) -> String? {
        switch (property, value) {
        case let (.rotation, .number(degrees)):
            return "\(number(degrees)) \(SVGExport.num(pivot.x)) \(SVGExport.num(pivot.y))"
        case let (.scale, .number(percent)):
            let factor = percent / 100
            return "\(number(factor)) \(number(factor))"
        case let (.rotationX, .number(degrees)):
            return "1 \(number(foldShare(degrees)))"
        case let (.rotationY, .number(degrees)):
            return "\(number(foldShare(degrees))) 1"
        case let (.position, .point(point)):
            return "\(SVGExport.num(point.x - layer.frame.origin.x))"
                + " \(SVGExport.num(point.y - layer.frame.origin.y))"
        case let (.opacity, .number(percent)):
            return number(min(max(percent / 100, 0), 1))
        case let (.strokeWidth, .number(points)):
            return number(max(0, points))
        case let (.trimStart, .number(percent)), let (.trimEnd, .number(percent)):
            return number(trimOffset(percent, of: property))
        case let (.color, .color(hex)):
            guard let rgba = RGBA(hex: hex) else { return nil }
            return MotionValue.hex(rgba)
        default:
            return nil
        }
    }

    static func number(_ value: Double) -> String { SVGExport.num(CGFloat(value)) }

    /// How much of a card turned `degrees` in space is seen straight on, with
    /// its sign: a card past edge on shows its back, mirrored.
    static func foldShare(_ degrees: Double) -> Double {
        let share = cos(degrees * .pi / 180)
        return abs(share) < 0.0005 ? 0 : share
    }

    static func indent(_ level: Int) -> String { String(repeating: "  ", count: max(level, 0)) }
}

private extension MotionProperty {
    /// Whether this is one of the three that move the drawing about, which
    /// SVG says with one element and one attribute between them.
    var isTransform: Bool {
        switch self {
        case .position, .rotation, .scale: true
        case .opacity, .color, .strokeWidth, .blur, .cornerRadius, .shadow, .textSize, .tracking, .fontWeight, .fontStretch, .lineHeight, .glow, .gradientShift, .pathStart,
             .shadowDistance, .shadowDirection, .shadowColor, .shadowOpacity, .glowColor, .glowOpacity,
             .borderWidth, .borderColor,
             .cropLeft, .cropTop, .cropRight, .cropBottom,
             .backgroundBlur, .backgroundZoom, .trimStart, .trimEnd,
             .gradeTemperature, .gradeTint, .gradeExposure, .gradeContrast, .gradeSaturation,
             .gradeLift, .gradeGamma, .gradeGain, .gradeAccentHue, .gradeAccent, .gradeVignette,
             .bloomAmount, .bloomHalation, .bloomFringe,
             .rotationX, .rotationY, .depth, .pivotDepth,
             .cameraPerspective, .cameraDepth, .cameraX, .cameraY, .cameraZoom, .cameraRoll, .cameraTip, .cameraSwing, .cameraFocus, .cameraBlur, .cameraBloom, .cameraHalation, .cameraFocalLength, .cameraAperture, .cameraFocusDistance,
             .lightAngle, .lightAltitude, .lightSoftness, .lightStrength,
             .lightWindow, .lightShimmer, .lightBounce, .lightHaze, .lightShafts, .lightShaftLength,
             .lightHour, .lightExposure, .lightSurround: false
        }
    }
}
