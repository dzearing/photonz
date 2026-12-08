// The kit stands on its own (Scripts/test.sh typechecks it alone, and the
// gallery compiles it with nothing else), so the one pure piece of core it
// uses, `TileGridPlan`, is compiled in beside it there instead of imported.
#if canImport(PhotonzCore)
import PhotonzCore
#endif
import SwiftUI

// MARK: - A tile

extension VideoKit {
    /// A picker tile (`shell.css` `.libtile`): a thumbnail over a name and a
    /// line of detail. The one card every "pick one of these" uses, whether it
    /// is media, a component, a style or a transition, so a person learns the
    /// grammar once.
    struct Tile<Thumbnail: View>: View {
        /// What colour says "this one is picked". Accent for most things,
        /// the component colour for components, amber for a transition (the
        /// same amber a picked cut wears).
        enum Emphasis { case accent, component, cut }

        let name: String
        var detail: String?
        var isSelected = false
        var isDisabled = false
        var emphasis: Emphasis = .accent
        /// The thumbnail's height. Nil for a card thumbnail that keeps a 16:10
        /// shape as the tile grows; the transition tiles use a 30pt strip.
        var thumbnailHeight: CGFloat?
        @ViewBuilder let thumbnail: Thumbnail

        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10)
            VStack(alignment: .leading, spacing: 0) {
                thumbnailWell
                VStack(alignment: .leading, spacing: 1) {
                    // A name a few points too long for the card ("Tutorial
                    // Sample.mp4" on a Library card at the dock's resting
                    // width) sets a little smaller rather than losing its end.
                    Text(name)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .truncationMode(.tail)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 9, design: .monospaced))
                            .kerning(0.2)
                            .foregroundStyle(Palette.faint)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.top, 5)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(shape.fill(Palette.glassThin))
            .overlay(alignment: .top) {
                Rectangle().fill(Palette.edgeHi).frame(height: 1).padding(.horizontal, 6)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(borderStyle, lineWidth: isSelected ? 2 : 1))
            .shadow(color: isHovering && !isSelected ? .black.opacity(0.35) : .clear, radius: 6, y: 5)
            .offset(y: isHovering && !isDisabled ? -1 : 0)
            // Quieter, never gone: at 42% its faint detail read 1.5:1, under
            // the system's own disabled label (`Legibility.disabledFloor`).
            .opacity(isDisabled ? 0.55 : 1)
            .contentShape(shape)
            .kitHover(name) { isHovering = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }

        @ViewBuilder private var thumbnailWell: some View {
            if let thumbnailHeight {
                thumbnail
                    .frame(maxWidth: .infinity)
                    .frame(height: thumbnailHeight)
                    .clipped()
            } else {
                Color.clear
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .frame(minHeight: 40)
                    .overlay { thumbnail }
                    .clipped()
            }
        }

        private var borderStyle: AnyShapeStyle {
            guard isSelected else {
                return isHovering ? AnyShapeStyle(Palette.accent.opacity(0.32)) : AnyShapeStyle(Palette.edgeLo)
            }
            switch emphasis {
            case .accent: return AnyShapeStyle(Palette.accent)
            case .component: return AnyShapeStyle(Palette.comp)
            case .cut: return AnyShapeStyle(Palette.warn)
            }
        }
    }
}

// MARK: - The grid they sit in

extension VideoKit {
    /// The grid of tiles (`.libgrid`): as many columns as fit at 96pt or
    /// wider, every tile the same width, so the dock decides how many cards
    /// there are (two at rest, four in a widened dock) instead of the grid
    /// forcing a count. `columns` pins a count, as the transition picker's two
    /// do.
    struct TileGrid: Layout {
        var minimumWidth: CGFloat = Metrics.tileMinimumWidth
        var columns: Int?
        var spacing: CGFloat = 8

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            // An unbounded offer (a frame with no maximum) is answered with
            // the narrowest grid that fits: `TileGridPlan` owns why.
            let plan = plan(width: proposal.width)
            let heights = rowHeights(subviews, plan: plan)
            let total = heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))
            return CGSize(width: plan.width, height: total)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let plan = plan(width: bounds.width)
            let heights = rowHeights(subviews, plan: plan)
            var y = bounds.minY
            for (row, height) in heights.enumerated() {
                for column in 0..<plan.columns {
                    let index = row * plan.columns + column
                    guard index < subviews.count else { break }
                    let x = bounds.minX + CGFloat(column) * (plan.tileWidth + spacing)
                    subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                          proposal: ProposedViewSize(width: plan.tileWidth, height: height))
                }
                y += height + spacing
            }
        }

        private func plan(width: CGFloat?) -> TileGridPlan {
            TileGridPlan(offeredWidth: width, minimumWidth: minimumWidth, spacing: spacing, columns: columns)
        }

        private func rowHeights(_ subviews: Subviews, plan: TileGridPlan) -> [CGFloat] {
            stride(from: 0, to: subviews.count, by: plan.columns).map { start in
                subviews[start..<min(start + plan.columns, subviews.count)]
                    .map { $0.sizeThatFits(ProposedViewSize(width: plan.tileWidth, height: nil)).height }
                    .max() ?? 0
            }
        }
    }
}

// MARK: - Transition thumbnails

extension VideoKit {
    /// The picture on a transition tile (`.th-diss`, `.th-dip`, …): one clip's
    /// colour becoming the other's, the way that transition does it.
    struct TransitionThumbnail: View {
        enum Style: CaseIterable {
            case dissolve, dipToBlack, slide, push, morph, cut
            case dipToWhite, wipe, blurThrough
            // The ones that turn in depth: drawn from the same corners the
            // renderer turns the shots to (`DepthTransition.quads`).
            case flip, cube, swing, doorway, revolve, pushInDepth
            // The modern set (`ModernTransitions.swift`), drawn here the way
            // the renderer moves the shots, at a tile's size.
            case whipPan, zoomThrough, spin, flash, lightLeak, lightSweep, circleReveal, slideOver
            // The match cut (`MatchCutTransitions.swift`): one element of the
            // outgoing shot carried into its place in the incoming one.
            case matchCut
        }

        let style: Style

        private static let from = rgb(0x12C2E9)
        private static let to = rgb(0xFF5D8F)

        var body: some View {
            switch style {
            case .dissolve:
                LinearGradient(stops: [.init(color: Self.from, location: 0),
                                       .init(color: rgb(0x5B53FF), location: 0.45),
                                       .init(color: Self.to, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            case .dipToBlack:
                LinearGradient(colors: [Self.from, .black, Self.to], startPoint: .leading, endPoint: .trailing)
            case .slide:
                LinearGradient(stops: [.init(color: Self.from, location: 0.46),
                                       .init(color: Self.to, location: 0.54)],
                               startPoint: .leading, endPoint: .trailing)
                    .overlay {
                        GeometryReader { geo in
                            LinearGradient(colors: [.clear, .white.opacity(0.55)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                                .frame(width: geo.size.width * 0.34)
                                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.29, d: 1, tx: 0, ty: 0))
                                .offset(x: geo.size.width * 0.5)
                        }
                    }
            case .push:
                // Drawn rather than stacked, so the stripes never ask the
                // tile for more width than its column has.
                Canvas { context, size in
                    var x: CGFloat = 0
                    var index = 0
                    while x < size.width {
                        let stripe = CGRect(x: x, y: 0, width: 5, height: size.height)
                        context.fill(Path(stripe), with: .color(index.isMultiple(of: 2) ? rgb(0x7C4DFF) : Self.from))
                        x += 5
                        index += 1
                    }
                }
            case .morph:
                ZStack {
                    rgb(0x5B53FF)
                    RadialGradient(colors: [Self.from, .clear], center: UnitPoint(x: 0.3, y: 0.5),
                                   startRadius: 0, endRadius: 40)
                    RadialGradient(colors: [Self.to, .clear], center: UnitPoint(x: 0.7, y: 0.5),
                                   startRadius: 0, endRadius: 40)
                }
            case .cut:
                HStack(spacing: 0) { Self.from; Self.to }
                    .overlay { Rectangle().fill(rgb(0x05060A)).frame(width: 2) }
            case .dipToWhite, .wipe, .blurThrough, .flip, .cube, .swing, .doorway, .revolve, .pushInDepth,
                 .whipPan, .zoomThrough, .spin, .flash, .lightLeak, .lightSweep, .circleReveal, .slideOver,
                 .matchCut:
                TransitionMovie(style: style, progress: 0.5)
            }
        }
    }

    /// One frame of a transition between the kit's two stand-in shots, or
    /// between two real pictures where it is handed them: the last frame of
    /// the clip going out and the first of the one coming in, each filling
    /// the tile the way the canvas fills the frame.
    struct TransitionMovie: View {
        let style: TransitionThumbnail.Style
        let progress: Double
        var outgoing: CGImage?
        var incoming: CGImage?

        var body: some View {
            Canvas { context, size in
                let p = min(max(progress, 0), 1)
                let whole = CGRect(origin: .zero, size: size)
                func shotA(_ rect: CGRect, in context: GraphicsContext) {
                    if let outgoing { return Self.fill(outgoing, rect, in: context) }
                    context.fill(Path(rect), with: .linearGradient(
                        Gradient(colors: [rgb(0x12C2E9), rgb(0x7C4DFF)]),
                        startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                }
                func shotB(_ rect: CGRect, opacity: Double = 1, in context: GraphicsContext) {
                    var layer = context
                    layer.opacity = opacity
                    if let incoming { return Self.fill(incoming, rect, in: layer) }
                    layer.fill(Path(rect), with: .linearGradient(
                        Gradient(colors: [rgb(0xFF9D5C), rgb(0xFF5D8F)]),
                        startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                }
                switch style {
                case .dissolve, .morph:
                    shotA(whole, in: context)
                    shotB(whole, opacity: p, in: context)
                case .blurThrough:
                    var soft = context
                    soft.addFilter(.blur(radius: 5 * (1 - abs(2 * p - 1))))
                    if outgoing == nil {
                        soft.fill(Path(whole), with: .color(rgb(0x12C2E9)))
                    } else {
                        shotA(whole, in: soft)
                    }
                    if incoming == nil {
                        var over = soft
                        over.opacity = p
                        over.fill(Path(whole), with: .color(rgb(0xFF9D5C)))
                    } else {
                        shotB(whole, opacity: p, in: soft)
                    }
                case .dipToBlack, .dipToWhite:
                    if p < 0.5 { shotA(whole, in: context) } else { shotB(whole, in: context) }
                    let amount = p < 0.5 ? p * 2 : 2 - p * 2
                    var dip = context
                    dip.opacity = amount
                    dip.fill(Path(whole), with: .color(style == .dipToWhite ? .white : rgb(0x05060A)))
                case .push, .slide:
                    shotA(whole.offsetBy(dx: -p * size.width, dy: 0), in: context)
                    shotB(whole.offsetBy(dx: (1 - p) * size.width, dy: 0), in: context)
                case .wipe:
                    shotA(whole, in: context)
                    var revealed = context
                    revealed.clip(to: Path(CGRect(x: 0, y: 0, width: p * size.width, height: size.height)))
                    shotB(whole, in: revealed)
                    if p > 0.02, p < 0.98 {
                        context.fill(Path(CGRect(x: p * size.width - 0.5, y: 0, width: 1, height: size.height)),
                                     with: .color(.white.opacity(0.8)))
                    }
                case .cut:
                    if p < 0.5 { shotA(whole, in: context) } else { shotB(whole, in: context) }
                case .matchCut:
                    Self.matchCut(p: p, size: size, in: context,
                                  shotA: { rect, ctx in shotA(rect, in: ctx) },
                                  shotB: { rect, opacity, ctx in shotB(rect, opacity: opacity, in: ctx) })
                case .whipPan, .zoomThrough, .spin, .flash, .lightLeak, .lightSweep, .circleReveal, .slideOver:
                    Self.modern(style, p: p, size: size, in: context,
                                shotA: { rect, ctx in shotA(rect, in: ctx) },
                                shotB: { rect, opacity, ctx in shotB(rect, opacity: opacity, in: ctx) })
                case .flip, .cube, .swing, .doorway, .revolve, .pushInDepth:
                    context.fill(Path(whole), with: .color(rgb(0x05060A)))
                    #if canImport(PhotonzCore)
                    for (part, quad) in DepthTransition.quads(Self.depthKind(style), direction: .left,
                                                               progress: p, size: size) {
                        guard let quad, part.opacity > 0.001 else { continue }
                        var path = Path()
                        path.addLines(quad)
                        path.closeSubpath()
                        var face = context
                        face.opacity = part.opacity
                        let picture = part.shot == .outgoing ? outgoing : incoming
                        if let picture, let onto = Self.mapping(part.window, of: size, onto: quad) {
                            // The picture turned with the face: flat in its
                            // own box, carried onto the face's corners. At a
                            // tile's size the face's slant reads as depth.
                            var turned = face
                            turned.clip(to: path)
                            turned.concatenate(onto)
                            Self.fill(picture, whole, in: turned)
                        } else {
                            let box = path.boundingRect
                            let colours = part.shot == .outgoing ? [rgb(0x12C2E9), rgb(0x7C4DFF)]
                                                                 : [rgb(0xFF9D5C), rgb(0xFF5D8F)]
                            face.fill(path, with: .linearGradient(Gradient(colors: colours), startPoint: box.origin,
                                                                  endPoint: CGPoint(x: box.maxX, y: box.maxY)))
                        }
                        face.stroke(path, with: .color(.white.opacity(0.35)), lineWidth: 0.5)
                    }
                    #else
                    if p < 0.5 { shotA(whole, in: context) } else { shotB(whole, in: context) }
                    #endif
                }
            }
        }

        /// One of the modern set at `p`, at a tile's size: the same moves the
        /// renderer makes (`ModernTransitions.swift`), with a blur standing
        /// in for the shutter's smear where something moves fast.
        static func modern(_ style: TransitionThumbnail.Style, p raw: Double, size: CGSize,
                           in context: GraphicsContext,
                           shotA: (CGRect, GraphicsContext) -> Void,
                           shotB: (CGRect, Double, GraphicsContext) -> Void) {
            let whole = CGRect(origin: .zero, size: size)
            // The energetic curve the kinds run on: slow off the rest, fast
            // through the middle, soft on landing; a reveal goes out fast.
            func inOut(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
            func outQuint(_ t: Double) -> Double { 1 - pow(1 - t, 5) }
            func crossing(_ t: Double, _ a: Double, _ b: Double) -> Double {
                let x = min(max((t - a) / (b - a), 0), 1)
                return x * x * (3 - 2 * x)
            }
            let streak = sin(Double.pi * min(max(raw, 0), 1))
            var clipped = context
            clipped.clip(to: Path(whole))
            switch style {
            case .whipPan:
                let p = inOut(raw)
                var moving = clipped
                moving.addFilter(.blur(radius: 6 * streak))
                shotA(whole.offsetBy(dx: -p * size.width, dy: 0), moving)
                shotB(whole.offsetBy(dx: (1 - p) * size.width, dy: 0), 1, moving)
            case .zoomThrough:
                let p = inOut(raw)
                var moving = clipped
                moving.addFilter(.blur(radius: 4 * streak))
                func grown(_ s: Double) -> CGRect {
                    let w = size.width * s, h = size.height * s
                    return CGRect(x: size.width / 2 - w / 2, y: size.height / 2 - h / 2, width: w, height: h)
                }
                var out = moving
                out.opacity = 1 - crossing(p, 0.9, 1)
                shotA(grown(pow(2.4, p * 2)), out)
                shotB(grown(pow(2.4, (p - 1) * 2)), crossing(p, 0.15, 0.55), moving)
            case .spin:
                let p = inOut(raw)
                func turned(_ angle: Double, _ draw: (GraphicsContext) -> Void) {
                    var turning = clipped
                    turning.addFilter(.blur(radius: 4 * streak))
                    let c = abs(cos(angle)), s = abs(sin(angle))
                    let cover = max((size.width * c + size.height * s) / size.width,
                                    (size.width * s + size.height * c) / size.height)
                    turning.translateBy(x: size.width / 2, y: size.height / 2)
                    turning.rotate(by: .radians(angle))
                    turning.scaleBy(x: cover, y: cover)
                    turning.translateBy(x: -size.width / 2, y: -size.height / 2)
                    draw(turning)
                }
                let turn = Double.pi / 3
                turned(turn * p / 0.5) { ctx in
                    var out = ctx
                    out.opacity = 1 - crossing(p, 0.3, 0.7)
                    shotA(whole, out)
                }
                turned(-turn * (1 - p) / 0.5) { ctx in shotB(whole, crossing(p, 0.3, 0.7), ctx) }
            case .flash:
                if raw < 0.5 { shotA(whole, clipped) } else { shotB(whole, 1, clipped) }
                let light = raw < 0.5 ? pow(raw * 2, 2.5) : pow(2 - raw * 2, 2.5)
                var burst = clipped
                burst.blendMode = .plusLighter
                burst.opacity = light
                burst.fill(Path(whole), with: .color(.white))
            case .lightLeak:
                let p = inOut(raw)
                shotA(whole, clipped)
                shotB(whole, p, clipped)
                var leak = clipped
                leak.blendMode = .screen
                leak.opacity = pow(streak, 1.5)
                leak.fill(Path(whole), with: .radialGradient(
                    Gradient(colors: [rgb(0xFF9A3C), rgb(0xFF4F7B).opacity(0.5), .clear]),
                    center: CGPoint(x: size.width * (-0.15 + 1.3 * p), y: size.height * 0.4),
                    startRadius: 0, endRadius: size.width * 0.6))
            case .lightSweep:
                let p = inOut(raw)
                let line = size.width * (1 - p)
                shotA(whole, clipped)
                var revealed = clipped
                revealed.clip(to: Path(CGRect(x: line, y: 0, width: size.width - line, height: size.height)))
                shotB(whole, 1, revealed)
                var band = clipped
                band.blendMode = .plusLighter
                band.opacity = 0.9 * sqrt(streak)
                band.addFilter(.blur(radius: 3))
                band.fill(Path(CGRect(x: line - 4, y: 0, width: 8, height: size.height)), with: .color(rgb(0x9CC4FF)))
                band.fill(Path(CGRect(x: line - 1, y: 0, width: 2, height: size.height)), with: .color(.white))
            case .circleReveal:
                let p = outQuint(raw)
                let grow = 1 + 0.08 * p
                let w = size.width * grow, h = size.height * grow
                shotA(CGRect(x: size.width / 2 - w / 2, y: size.height / 2 - h / 2, width: w, height: h), clipped)
                let r = hypot(size.width, size.height) / 2 * 1.02 * p
                let circle = CGRect(x: size.width / 2 - r, y: size.height / 2 - r, width: r * 2, height: r * 2)
                var opening = clipped
                opening.clip(to: Path(ellipseIn: circle))
                shotB(whole, 1, opening)
                var ring = clipped
                ring.blendMode = .plusLighter
                ring.opacity = 0.7 * streak
                ring.stroke(Path(ellipseIn: circle), with: .color(.white), lineWidth: 1.5)
            case .slideOver:
                let p = outQuint(raw)
                shotA(whole.offsetBy(dx: -p * size.width / 3, dy: 0), clipped)
                var shade = clipped
                shade.opacity = 0.45 * p
                shade.fill(Path(whole.offsetBy(dx: -p * size.width / 3, dy: 0)), with: .color(.black))
                var moving = clipped
                moving.addFilter(.blur(radius: 3 * streak))
                shotB(whole.offsetBy(dx: (1 - p) * size.width, dy: 0), 1, moving)
            default:
                shotA(whole, clipped)
            }
        }

        /// A match cut at a tile's size: the frame dissolving softly while a
        /// small card of the outgoing shot flies and grows into a large one
        /// of the incoming shot, solid the whole way, on the same spring the
        /// renderer gives it (`MatchCutTransitions.swift`). The two regions
        /// are the tile's own, since a tile is drawn before anything is
        /// matched.
        nonisolated static func matchCut(p raw: Double, size: CGSize, in context: GraphicsContext,
                                         shotA: (CGRect, GraphicsContext) -> Void,
                                         shotB: (CGRect, Double, GraphicsContext) -> Void) {
            let whole = CGRect(origin: .zero, size: size)
            func smooth(_ a: Double, _ b: Double) -> Double {
                let t = min(max((raw - a) / (b - a), 0), 1)
                return t * t * (3 - 2 * t)
            }
            let fade = smooth(0.1, 0.9)
            var soft = context
            soft.addFilter(.blur(radius: 1.5 * sin(.pi * raw)))
            shotA(whole, soft)
            shotB(whole, fade, soft)
            // The spring: 1 - (1 + 7t)e^(-7t), normalised to land on one.
            let k = 7.0
            let t = (1 - (1 + k * raw) * exp(-k * raw)) / (1 - (1 + k) * exp(-k))
            let from = CGRect(x: size.width * 0.1, y: size.height * 0.58, width: size.width * 0.22,
                              height: size.height * 0.26)
            let to = CGRect(x: size.width * 0.38, y: size.height * 0.14, width: size.width * 0.52,
                            height: size.height * 0.62)
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(t) }
            let w = mix(from.width, to.width), h = mix(from.height, to.height)
            let box = CGRect(x: mix(from.midX, to.midX) - w / 2, y: mix(from.midY, to.midY) - h / 2,
                             width: w, height: h)
            let corner = min(w, h) * 0.06
            var shadow = context
            shadow.addFilter(.shadow(color: .black.opacity(0.4 * sin(.pi * raw)), radius: 4, y: 2))
            shadow.fill(Path(roundedRect: box, cornerRadius: corner), with: .color(.black.opacity(0.01)))
            var card = context
            card.clip(to: Path(roundedRect: box, cornerRadius: corner))
            // Each side's own region, grown to cover the card, the incoming
            // one coming up over it.
            func carried(_ region: CGRect) -> CGRect {
                let s = max(box.width / region.width, box.height / region.height)
                return CGRect(x: box.midX - (region.midX - whole.minX) * s, y: box.midY - (region.midY - whole.minY) * s,
                              width: size.width * s, height: size.height * s)
            }
            shotA(carried(from), card)
            shotB(carried(to), smooth(0.25, 0.75), card)
        }

        /// A picture filling `rect` the way the canvas fills the frame:
        /// scaled to cover it, centred, the overflow cut off.
        nonisolated static func fill(_ picture: CGImage, _ rect: CGRect, in context: GraphicsContext) {
            let width = CGFloat(picture.width), height = CGFloat(picture.height)
            guard width > 0, height > 0, rect.width > 0, rect.height > 0 else { return }
            let scale = max(rect.width / width, rect.height / height)
            let drawn = CGSize(width: width * scale, height: height * scale)
            var inside = context
            inside.clip(to: Path(rect))
            inside.draw(Image(decorative: picture, scale: 1),
                        in: CGRect(x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2,
                                   width: drawn.width, height: drawn.height))
        }

        /// What carries the part of the shot in `window` (a fraction of a
        /// tile of `size`) onto a face's four corners, top left first: the
        /// flat mapping of its top left, top right and bottom left.
        nonisolated static func mapping(_ window: CGRect, of size: CGSize, onto quad: [CGPoint]) -> CGAffineTransform? {
            guard quad.count == 4 else { return nil }
            let box = CGRect(x: window.minX * size.width, y: window.minY * size.height,
                             width: window.width * size.width, height: window.height * size.height)
            guard box.width > 0, box.height > 0 else { return nil }
            let q0 = quad[0], q1 = quad[1], q3 = quad[3]
            let a = (q1.x - q0.x) / box.width, b = (q1.y - q0.y) / box.width
            let c = (q3.x - q0.x) / box.height, d = (q3.y - q0.y) / box.height
            return CGAffineTransform(a: a, b: b, c: c, d: d,
                                     tx: q0.x - a * box.minX - c * box.minY,
                                     ty: q0.y - b * box.minX - d * box.minY)
        }

        #if canImport(PhotonzCore)
        static func depthKind(_ style: TransitionThumbnail.Style) -> ClipTransitionKind {
            switch style {
            case .cube: .cube
            case .swing: .swing
            case .doorway: .doorway
            case .revolve: .revolve
            case .pushInDepth: .pushInDepth
            default: .flip
            }
        }
        #endif
    }
}
