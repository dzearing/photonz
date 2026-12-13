import CoreGraphics
import Foundation

// The modern transitions (task `transitions-that-feel-expensive-a-modern-set-wit`,
// `docs/design/video-transitions.md`, "The modern set").
//
// The transitions a launch film makes at a join, studied in the task's audit
// (`queue/audits/2026-12-06-modern-transitions.json`): a whip pan, a zoom
// through, a spin, a flash, a light leak, a light sweep, a circle reveal and a
// slide. Each is quick (a quarter to six tenths of a second), runs on a curve
// with energy (`ClipTransitionKind.defaultCurve`) and, where it carries a
// picture across the frame, is smeared by the shutter by default
// (`ClipTransitionKind.defaultMotionBlur`).
//
// **One rule makes the smear right: the window holds still and the shot moves
// inside it.** Every kind that moves a shot draws it inside a window the size
// of the box both shots make (`box`), and the window never moves. So the
// window has nothing to smear and the shot inside it is smeared by exactly its
// own move (`smearedModernTransition`, through the same `smeared(reads:)` a
// title's letters use), and nothing of a shot ever spills past the box it had:
// a framed card on a backdrop whips across inside its own card's space.
//
// Like every other transition these are ordinary layers: windows, shots moved,
// grown or turned, panels of light added to the picture. The renderer draws
// them without knowing transitions exist.

extension ClipTransitionKind {

    /// How long the shutter is open over one of the modern set with its motion
    /// blur on. A whip, a zoom and a spin take the widest, a whole frame
    /// (360 degrees), because the streak IS the look and it is what joins
    /// one frame of the fastest part of the move to the next; a slide takes
    /// the usual half.
    var shutterMS: Double {
        let half = Layer.transitionShutterMS
        switch self {
        case .whipPan, .zoomThrough, .spin: return half * 2
        default: return half
        }
    }
}

extension Layer {

    /// **One of the modern set, drawn** at `p` (already along its curve): the
    /// outgoing shot whole at nought and the incoming one whole at one.
    static func modernTransitionDrawn(_ kind: ClipTransitionKind, direction: TitleDirection, progress p: Double,
                                      outgoing: Layer, incoming: Layer) -> [Layer] {
        guard p > 0 else { return [outgoing] }
        guard p < 1 else { return [incoming] }
        let stage = ModernStage(outgoing, incoming, clock: kind.defaultCurve.time(reaching: p))
        let box = stage.box
        switch kind {
        case .whipPan: return whipPanned(outgoing, into: incoming, stage: stage, direction: direction, progress: p)
        case .zoomThrough: return zoomedThrough(outgoing, into: incoming, stage: stage, progress: p)
        case .spin: return spun(outgoing, into: incoming, stage: stage, direction: direction, progress: p)
        case .lightLeak: return lightLeaked(outgoing, into: incoming, box: box, progress: p)
        case .lightSweep: return lightSwept(outgoing, into: incoming, stage: stage, direction: direction, progress: p)
        case .circleReveal: return circleRevealed(outgoing, into: incoming, stage: stage, progress: p)
        case .slide: return slid(outgoing, into: incoming, stage: stage, direction: direction, progress: p)
        default:
            // A flash is a dip (`dipBlend`): it never reaches here with two
            // shots, but if it did, a cut on the middle is what it is.
            return [p < 0.5 ? outgoing : incoming]
        }
    }

    /// **Where the modern set moves its shots** (task
    /// `every-transition-is-one-continuous-tween-nothing`).
    ///
    /// Two shots that sit alike (a recording on a full frame, two framed
    /// cards in one box) move inside a window that is their own box and holds
    /// still: it clips nothing at either end, since the shot fills it, so
    /// the clip never switches on or off; a card turned in space turns the
    /// window, not the shot inside it, so the card keeps its tilt all the way
    /// through.
    ///
    /// Two shots in different places have no box of their own to share, and
    /// a window round both of them was a hard cut-out in the middle of the
    /// frame that switched on with the transition and off when it ended, the
    /// tilted card flattened inside it (the user, stepping the BeepBox reel on
    /// 2026-12-13: "we should never turn on and off clipping like this and
    /// clip the main elements"). So there they move on their own, clipped only
    /// by the edge of the frame, and each fades out or in over the move
    /// rather than counting on the other to cover it.
    struct ModernStage {
        let together: Bool
        /// The box the move is measured in: the shared box, or the one both
        /// shots make.
        let box: CGRect
        let windowID: UUID
        /// The shot whose turn the window takes, where they share a box and
        /// it is turned.
        private let card: Layer?

        /// How far through the transition's time a moment is, nought to one,
        /// read back off its curve. **Moves ride the curve; fades ride the
        /// clock**: a move rushing through its middle is smeared by the
        /// shutter and reads as speed, but a fade squeezed into that rush
        /// jumps most of the way in one frame and nothing can smear it.
        let clock: Double

        init(_ outgoing: Layer, _ incoming: Layer, clock: Double) {
            self.clock = clock
            together = outgoing.sitsLike(incoming)
            box = outgoing.turnedReach.union(incoming.turnedReach)
            windowID = Layer.transitionCardID(of: outgoing.id)
            card = together && !(outgoing.turn3D?.isFlat ?? true) ? outgoing : nil
        }

        /// What the outgoing shot is drawn at, `p` of the way: whole where
        /// the window carries it off, faded over the second half otherwise.
        func leaving(from a: Double = 0.2, to b: Double = 0.9) -> Double {
            together ? 1 : 1 - Layer.crossing(clock, a, b)
        }

        /// ...and the incoming one.
        func arriving(from a: Double = 0.1, to b: Double = 0.8) -> Double {
            together ? 1 : Layer.crossing(clock, a, b)
        }

        /// A crossing on the clock, whoever the shots are.
        func crossing(_ a: Double, _ b: Double) -> Double { Layer.crossing(clock, a, b) }

        /// `layers`, placed: inside the still window, or on their own.
        func hold(_ layers: [Layer]) -> [Layer] {
            guard together else { return layers.filter { $0.style.opacity > 0.001 } }
            guard let card else { return [Layer.window(box, holding: layers, id: windowID)] }
            // The card's turn goes on the window, about the same point it
            // turned the card about.
            var flat = layers
            for index in flat.indices { flat[index].turn3D = nil }
            return [Layer.window(box, holding: flat, id: windowID).turned(like: card)]
        }
    }

    // MARK: - The kinds

    /// The camera whips across: both shots travel together, a whole box's
    /// width (or height) between them, the outgoing one leaving the way
    /// `direction` says and the incoming one arriving behind it.
    static func whipPanned(_ outgoing: Layer, into incoming: Layer, stage: ModernStage, direction: TitleDirection,
                           progress p: Double) -> [Layer] {
        let way = direction.vector
        let travel = way.x != 0 ? stage.box.width : stage.box.height
        let out = outgoing.moved(by: way, times: travel * p).faded(by: stage.leaving())
        let into = incoming.moved(by: way, times: travel * (p - 1)).faded(by: stage.arriving())
        return stage.hold([out, into])
    }

    /// The camera flies into the outgoing shot, which grows past it, and out
    /// of the incoming one, which starts closer still and settles back to
    /// its size; the two cross through the middle, both moving fast and
    /// smeared.
    ///
    /// The two halves are not mirror images: the incoming shot starts closer
    /// than the outgoing one ends and takes over before the middle. Mirrored,
    /// the frames either side of the middle were the same picture and the
    /// move visibly paused there (a stall at half a second, 2026-12-06).
    static func zoomedThrough(_ outgoing: Layer, into incoming: Layer, stage: ModernStage,
                              progress p: Double) -> [Layer] {
        // They cross on the clock: on the curve, which rushes through its
        // middle, the crossing jumped three quarters of the way in one frame
        // (`TransitionContinuityRenderTests`).
        let out = outgoing.grown(by: pow(2.2, p / 0.5)).faded(by: 1 - stage.crossing(0.3, 0.7))
        let into = incoming.grown(by: pow(3.2, (1 - p) / 0.65)).faded(by: stage.crossing(0.3, 0.7))
        return stage.hold([out, into])
    }

    /// The outgoing shot spins away and the incoming one spins in from the
    /// other side, each grown just enough that its turned picture still
    /// covers the frame, crossing in the middle two fifths.
    static func spun(_ outgoing: Layer, into incoming: Layer, stage: ModernStage, direction: TitleDirection,
                     progress p: Double) -> [Layer] {
        let turn = CGFloat.pi / 3 * (direction == .right || direction == .down ? -1 : 1)
        // Grown to cover only where the window is their own box: a card
        // apart from the other spins as itself, never swelling past its box.
        let grows = stage.together
        let out = outgoing.turned(by: turn * CGFloat(p / 0.5), covering: grows)
            .faded(by: 1 - stage.crossing(0.3, 0.7))
        let into = incoming.turned(by: -turn * CGFloat((1 - p) / 0.5), covering: grows)
            .faded(by: stage.crossing(0.3, 0.7))
        return stage.hold([out, into])
    }

    /// Warm light drifts across the picture, brightest on the cut, while the
    /// shots cross underneath it: two soft blooms of colour screened over
    /// the frame and a wash of light added to it.
    static func lightLeaked(_ outgoing: Layer, into incoming: Layer, box: CGRect, progress p: Double) -> [Layer] {
        let crossed = crossFaded(outgoing, into: incoming, progress: p)
        let glow = pow(sin(Double.pi * p), 2)
        let soft = min(box.width, box.height)
        let amber = bloom(id: transitionLightID(of: outgoing.id, 1), name: "Amber light", hex: "#FF9A3C",
                          centre: CGPoint(x: box.minX + box.width * (-0.15 + 1.3 * p), y: box.minY + box.height * 0.35),
                          size: CGSize(width: box.width * 0.75, height: box.height * 1.2),
                          blur: soft * 0.14, opacity: glow, blend: .screen)
        let rose = bloom(id: transitionLightID(of: outgoing.id, 2), name: "Rose light", hex: "#FF4F7B",
                         centre: CGPoint(x: box.minX + box.width * (1.1 - 0.9 * p), y: box.minY + box.height * 0.8),
                         size: CGSize(width: box.width * 0.5, height: box.height * 0.7),
                         blur: soft * 0.12, opacity: glow * 0.7, blend: .screen)
        let wash = panel(id: transitionLightID(of: outgoing.id, 3), name: "Wash of light", hex: "#FFE2B8", box: box,
                         opacity: glow * 0.3, blend: .add)
        return crossed + [amber, rose, wash].compactMap { $0 }
    }

    /// A band of light crosses the picture the way `direction` says, the
    /// incoming shot uncovered behind it: a soft cool glow round a bright
    /// core, added to the picture, brightest mid-way.
    static func lightSwept(_ outgoing: Layer, into incoming: Layer, stage: ModernStage, direction: TitleDirection,
                           progress p: Double) -> [Layer] {
        let box = stage.box
        let way = direction.vector
        let across = way.x != 0
        let length = across ? box.width : box.height
        // Where the line is, along the way it travels: from the side the
        // incoming shot arrives from to the other.
        let start = across ? (way.x < 0 ? box.maxX : box.minX) : (way.y < 0 ? box.maxY : box.minY)
        let line = start + (across ? way.x : way.y) * length * CGFloat(p)
        func span(_ a: CGFloat, _ b: CGFloat) -> CGRect {
            let lo = min(a, b), hi = max(a, b)
            return across ? CGRect(x: lo, y: box.minY, width: hi - lo, height: box.height)
                : CGRect(x: box.minX, y: lo, width: box.width, height: hi - lo)
        }
        let far = across ? (way.x < 0 ? box.minX : box.maxX) : (way.y < 0 ? box.minY : box.maxY)
        // In one box the line uncovers the incoming shot, each shot cut by a
        // window in its own plane that grows or shrinks with the line. Two
        // cards apart have no shared picture for a line to divide: the band
        // crosses both and they cross under it.
        let shots: [Layer]
        if stage.together {
            shots = [outgoing.windowedInPlane(span(line, far), id: transitionWindowID(of: outgoing.id)),
                     incoming.windowedInPlane(span(start, line), id: transitionWindowID(of: incoming.id))]
                .compactMap { $0 }
        } else {
            shots = [outgoing.faded(by: 1 - stage.crossing(0.15, 0.85)), incoming.faded(by: stage.crossing(0.15, 0.85))]
                .filter { $0.style.opacity > 0.001 }
        }
        let strength = 0.9 * sqrt(sin(Double.pi * p))
        func band(_ n: UInt8, _ name: String, thickness: CGFloat, blur: CGFloat, hex: String,
                  opacity: Double) -> Layer? {
            let frame = across
                ? CGRect(x: line - thickness / 2, y: box.minY, width: thickness, height: box.height)
                : CGRect(x: box.minX, y: line - thickness / 2, width: box.width, height: thickness)
            var band = panel(id: transitionLightID(of: outgoing.id, n), name: name, hex: hex, box: frame,
                             opacity: opacity, blend: .add)
            band?.style.blurRadius = blur
            return band
        }
        let soft = min(box.width, box.height)
        return shots + [band(4, "Sweep glow", thickness: length * 0.07, blur: soft * 0.04, hex: "#9CC4FF",
                             opacity: strength * 0.8),
                        band(5, "Sweep core", thickness: length * 0.012, blur: soft * 0.006, hex: "#FFFFFF",
                             opacity: strength)]
            .compactMap { $0 }
    }

    /// The incoming shot opens out of the middle in a circle that grows past
    /// the corners, a soft ring of light on its edge, while the outgoing shot
    /// pushes gently toward the camera.
    static func circleRevealed(_ outgoing: Layer, into incoming: Layer, stage: ModernStage,
                               progress p: Double) -> [Layer] {
        // In one box the circle opens out of its middle; apart, out of the
        // middle of the incoming card, in the card's own plane, until it
        // reaches past the card's corners.
        let box = stage.box
        let opensIn = stage.together ? box : incoming.frame
        let centre = CGPoint(x: opensIn.midX, y: opensIn.midY)
        let farthest = hypot(opensIn.width, opensIn.height) / 2 * 1.02
        let radius = farthest * CGFloat(p)
        let circle = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
        // The outgoing shot goes down over the last of the opening on its own,
        // never left whole for the circle to cover and then taken away.
        let behind = stage.hold([outgoing.grown(by: 1 + 0.08 * p).faded(by: 1 - stage.crossing(0.5, 1))])
        var drawn = behind
        let soft = min(box.width, box.height)
        let ring = soft * 0.012
        if radius > ring {
            var glow = Layer(id: transitionLightID(of: outgoing.id, 6), name: "\(outgoing.name) light",
                             content: .annotation(AnnotationContent(
                                shape: .ellipse, strokeWidth: ring, colorHex: "#FFFFFF",
                                start: .zero, end: CGPoint(x: circle.width + ring, y: circle.height + ring))),
                             frame: circle.insetBy(dx: -ring / 2, dy: -ring / 2), isVisible: true, isLocked: true)
            glow.style.blurRadius = soft * 0.01
            glow.style.opacity = 0.7 * sin(Double.pi * p)
            glow.style.blendMode = .add
            drawn.append(glow.turned(like: incoming))
        }
        if let opening = incoming.windowedInPlane(circle, id: transitionWindowID(of: incoming.id)) {
            var opening = opening
            opening.style.cornerRadius = radius
            drawn.append(opening)
        }
        return drawn
    }

    /// The incoming shot slides over from the side `direction` points away
    /// from, while the outgoing one drifts the same way a third as far and
    /// darkens under it, the way one screen slides over another.
    static func slid(_ outgoing: Layer, into incoming: Layer, stage: ModernStage, direction: TitleDirection,
                     progress p: Double) -> [Layer] {
        let way = direction.vector
        let travel = way.x != 0 ? stage.box.width : stage.box.height
        // It drifts and darkens under the incoming one, and goes down on its
        // own over the last of the move rather than being left whole for the
        // incoming one to cover and then taken away.
        let going = 1 - stage.crossing(0.45, 1)
        let out = outgoing.moved(by: way, times: travel * p / 3).faded(by: going)
        // The outgoing shot's own shape, so a rounded card darkens as a
        // rounded card.
        var shade = panel(id: transitionLightID(of: outgoing.id, 7), name: "Shade", hex: "#000000", box: out.frame,
                          opacity: 0.45 * p * going, blend: .normal)
        shade?.transform = out.transform
        shade?.turn3D = out.turn3D
        shade?.style.cornerRadii = out.style.cornerRadii
        let into = incoming.moved(by: way, times: travel * (p - 1)).faded(by: stage.arriving(from: 0, to: 0.6))
        return stage.hold([out, shade, into].compactMap { $0 })
    }

    // MARK: - Pieces

    /// `layers`, placed on the canvas, inside a window round `box` that cuts
    /// off whatever goes past it and holds still. Anything wholly outside it,
    /// or faded to nothing, is left out.
    static func window(_ box: CGRect, holding layers: [Layer], id: UUID) -> Layer {
        let inside = layers.filter { $0.style.opacity > 0.001 && $0.turnedReach.intersects(box) }.map { layer in
            var placed = layer
            placed.frame = layer.frame.offsetBy(dx: -box.minX, dy: -box.minY)
            return placed
        }
        return Layer(id: id, name: layers.first?.name ?? "Transition",
                     content: .group(GroupContent(children: inside, isFrame: true)),
                     frame: box, isVisible: true, isLocked: true)
    }

    /// How far through a crossing from `a` to `b` a moment is: nought before
    /// it, one after it and smooth between.
    static func crossing(_ p: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(max((p - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// A soft bloom of colour: an ellipse, blurred to nothing at its edge.
    static func bloom(id: UUID, name: String = "Light", hex: String, centre: CGPoint, size: CGSize, blur: CGFloat,
                      opacity: Double, blend: BlendMode) -> Layer? {
        guard opacity > 0.001 else { return nil }
        var bloom = Layer(id: id, name: name, content: .annotation(AnnotationContent(
            shape: .ellipse, strokeWidth: 0, colorHex: hex, start: .zero,
            end: CGPoint(x: size.width, y: size.height), fillColorHex: hex)),
                          frame: CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2,
                                        width: size.width, height: size.height),
                          isVisible: true, isLocked: true)
        bloom.style.blurRadius = blur
        bloom.style.opacity = opacity
        bloom.style.blendMode = blend
        return bloom
    }

    /// A panel of colour over `box`, met by `blend`.
    static func panel(id: UUID, name: String = "Light", hex: String, box: CGRect, opacity: Double,
                      blend: BlendMode) -> Layer? {
        guard opacity > 0.001, box.width >= 0.5, box.height >= 0.5 else { return nil }
        var panel = Layer(id: id, name: name, content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: hex, start: .zero,
            end: CGPoint(x: box.width, y: box.height), fillColorHex: hex)),
                          frame: box, isVisible: true, isLocked: true)
        panel.style.opacity = opacity
        panel.style.blendMode = blend
        return panel
    }

    /// This layer moved `distance` along `way`.
    func moved(by way: CGPoint, times distance: CGFloat) -> Layer {
        var moved = self
        moved.frame = frame.offsetBy(dx: way.x * distance, dy: way.y * distance)
        return moved
    }

    /// This layer grown `scale` times about its middle.
    func grown(by scale: Double) -> Layer {
        var grown = self
        let s = CGFloat(scale)
        grown.frame = CGRect(x: frame.midX - frame.width * s / 2, y: frame.midY - frame.height * s / 2,
                             width: frame.width * s, height: frame.height * s)
        return grown
    }

    /// This layer turned `angle` about its middle, grown just enough that the
    /// turned picture still covers the box it stood in.
    func turned(by angle: CGFloat, covering: Bool = true) -> Layer {
        let c = abs(cos(angle)), s = abs(sin(angle))
        let w = max(frame.width, 1), h = max(frame.height, 1)
        let cover = covering ? max((w * c + h * s) / w, (w * s + h * c) / h) : 1
        var turned = grown(by: Double(cover))
        turned.transform.rotation = transform.rotation + angle
        return turned
    }

    /// This layer at `share` of its own opacity.
    func faded(by share: Double) -> Layer {
        var faded = self
        faded.style.opacity = style.opacity * share
        return faded
    }

    /// This layer inside a window that cuts off what is outside `window`,
    /// under `id`. Nil for a window too thin to draw.
    func windowed(_ window: CGRect, id: UUID) -> Layer? {
        guard window.width >= 0.5, window.height >= 0.5 else { return nil }
        var inside = self
        inside.frame = frame.offsetBy(dx: -window.minX, dy: -window.minY)
        return Layer(id: id, name: name, content: .group(GroupContent(children: [inside], isFrame: true)),
                     frame: window, isVisible: true, isLocked: true)
    }

    /// This layer turned in space as `card` is, about the same point of the
    /// canvas: a window, or a ring of light, drawn in the card's own plane.
    /// Unchanged where the card is not turned.
    func turned(like card: Layer) -> Layer {
        guard let turn = card.turn3D, !turn.isFlat else { return self }
        let f = card.frame
        let pivot = turn.hinge.map { CGPoint(x: f.minX + f.width * $0.x, y: f.minY + f.height * $0.y) }
            ?? CGPoint(x: f.midX, y: f.midY)
        var held = turn
        held.hinge = CGPoint(x: frame.width > 0 ? (pivot.x - frame.minX) / frame.width : 0.5,
                             y: frame.height > 0 ? (pivot.y - frame.minY) / frame.height : 0.5)
        var turned = self
        turned.turn3D = held
        return turned
    }

    /// This layer cut to `window` in its own plane: flat inside a window that
    /// turns as it did, so a tilted card is cut where it stands rather than
    /// flattened into a cut-out (the BeepBox reel's whip, 2026-12-13).
    func windowedInPlane(_ window: CGRect, id: UUID) -> Layer? {
        var flat = self
        flat.turn3D = nil
        return flat.windowed(window, id: id)?.turned(like: self)
    }

    /// The ids the light a modern transition adds is drawn under: one per
    /// piece of light, never the id of anything somebody has.
    static func transitionLightID(of id: UUID, _ n: UInt8) -> UUID {
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        bytes[3] ^= 0x40 &+ n
        bytes[12] ^= 0x40 &+ n
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    // MARK: - The smear

    /// The pictures of one of the modern set at `ms`, each smeared by what
    /// moved inside it while the shutter was open, measured through the same
    /// `smeared(reads:)` a title's moving letters are: the window holds
    /// still, so only the shot inside it streaks.
    static func smearedModernTransition(_ pictures: [Layer], atMS ms: Int, projection: Projection3D,
                                        shutterMS shutter: Double, drawnAt: (Int) -> [Layer]?) -> [Layer] {
        let from = Int((Double(ms) - shutter / 2).rounded(.down))
        let to = Int((Double(ms) + shutter / 2).rounded(.up))
        let reads = (from...to).map { $0 == ms ? pictures : (drawnAt($0) ?? pictures) }
        let clock = SmearClock(fromMS: from, moment: ms)
        return pictures.map { picture in
            guard picture.isVisible else { return picture }
            let mine = reads.map { read in read.first { $0.id == picture.id } ?? picture }
            return picture.smeared(reads: mine, origins: mine.map { _ in .zero }, clock: clock,
                                   inherited: shutter, projection: projection)
        }
    }

    /// **One frame of a transition, as the document draws it**: the pictures
    /// a cut at `cutAtMS` between `outgoing` and `incoming` puts on screen at
    /// `ms`, smeared where its motion blur is on. What a test, a measure or a
    /// reel reads to see a transition without building a whole edit around it.
    public static func transitionFrame(_ transition: ClipTransition, atMS ms: Int, cutAtMS: Int,
                                       outgoing: Layer, incoming: Layer, canvas: CGSize) -> [Layer] {
        let kind = transition.kind
        if let hex = kind.dipColorHex {
            let shot = ms < cutAtMS ? outgoing : incoming
            let amount = ClipTransition.shownDipAmount(atMS: ms, cutAtMS: cutAtMS, transition)
            // Over the whole picture where the two shots stand apart, as a
            // cut between two clips draws it (`dipBox`).
            let over = outgoing.sitsLike(incoming) ? nil : CGRect(origin: .zero, size: canvas)
            return amount > 0 ? [shot.underDip(amount),
                                 shot.dipPanel(hex: hex, amount: amount, over: over, blend: kind.dipBlend)]
                : [shot]
        }
        func pictures(at moment: Int) -> [Layer] {
            let p = ClipTransition.shownProgress(atMS: moment, cutAtMS: cutAtMS, transition)
            return transitionDrawn(kind, progress: p, outgoing: outgoing, incoming: incoming,
                                   direction: transition.direction, canvas: canvas,
                                   matching: transition.matchingMoment(atMS: moment, cutAtMS: cutAtMS))
        }
        let drawn = pictures(at: ms)
        guard transition.motionBlur else { return drawn }
        return smearedTransition(drawn, atMS: ms, projection: Projection3D(camera: nil, canvas: canvas),
                                 kind: kind) { pictures(at: $0) }
    }
}
