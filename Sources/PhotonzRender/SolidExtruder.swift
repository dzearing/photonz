import AppKit
import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore
import SceneKit

/// A layer extruded into a solid (`LayerExtrusion.swift`), ready for the
/// model renderer: its outline pushed back by its depth, its front face
/// wearing its own picture and its sides and bevel its colour.
///
/// Words take their font's own letter shapes (`TextRasterizer.outlinePath`),
/// so every curve is the type designer's and every corner sharp: a word
/// traced from its picture strayed from its letters by a pixel and more and
/// grew spikes where a corner met a curve, which a lit bevel shows at once
/// (`3d-words-and-end-cards-that-look-designed-not-li`). Anything else, and
/// words that draw more than their letters (a plate behind them, letters on a
/// path, a reveal part way in), is traced out of its coverage (`PictureEdge`),
/// so a shape, a path, painted strokes and a logo on a clear background all
/// extrude the same way. Nothing here knows what it is extruding.
public struct SolidShape: @unchecked Sendable {
    /// What it was built from, so it is rebuilt only when that changes.
    public var stamp: Int
    /// The outline, in the layer's own points, top-left origin.
    public var outline: CGPath
    /// The layer's box, in points.
    public var size: CGSize
    public var extrusion: Extrusion
    /// The layer's own picture, cut to the outline's bounds, worn on the
    /// front face (and the back, mirrored, as a sign seen from behind is).
    public var face: CGImage?
    /// The colour of its sides and bevel: the average of its ink.
    public var side: CGColor
    /// Whether the outline is the font's own letters rather than traced.
    public var fromLetters: Bool = false

    /// The longest side, in pixels, a layer is drawn flat at to trace its
    /// outline and dress its face.
    static let traceSide: CGFloat = 1600

    /// How much bigger than its points a layer `size` big is drawn flat:
    /// enough that its longest side is about `traceSide` pixels, never less
    /// than its own size and never more than four times it.
    public static func traceScale(for size: CGSize) -> CGFloat {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return 1 }
        return min(4, max(1, traceSide / longest))
    }

    /// The solid `layer` makes, given `picture`, the layer drawn flat on
    /// clear at any scale in a box `size` points: from its letters where it
    /// is words that draw only their letters, else traced.
    public static func make(for layer: Layer, picture: CGImage, size: CGSize, extrusion: Extrusion,
                            stamp: Int) -> SolidShape? {
        if let letters = letterOutline(of: layer, size: size),
           let shape = dressed(picture, outline: letters, size: size, extrusion: extrusion, stamp: stamp) {
            return shape
        }
        return trace(picture, size: size, extrusion: extrusion, stamp: stamp)
    }

    /// The words' own letter shapes, their overlaps merged (a variable face
    /// draws a t's bar over its stem as two loops), in the layer's points
    /// with the origin top left. Nil where the layer draws more than letters.
    static func letterOutline(of layer: Layer, size: CGSize) -> CGPath? {
        // Words turned into points, or any filled outline with no line round
        // it, is its own exact edge: traced from its picture it would lose it.
        if let path = layer.path, path.isClosed, path.fill != nil, path.strokeWidth <= 0, path.brush == nil,
           path.trim == nil {
            let box = path.cgPath.normalized(using: path.fillRule == .evenOdd ? .evenOdd : .winding)
            return box.isEmpty ? nil : box
        }
        guard case .text(let text) = layer.content, text.platePaint == nil, text.onPath == nil,
              text.reveal == nil, (text.hollow ?? 0) <= 0, (text.stretch ?? 1) == 1,
              let letters = TextRasterizer.outlinePath(text, size: size) else { return nil }
        let merged = letters.normalized(using: .winding)
        return merged.isEmpty ? nil : merged
    }

    /// The colour of a picture's ink and the box it covers, in its pixels
    /// with the origin top left; nil where it has no ink.
    static func ink(of picture: CGImage) -> (alpha: [UInt8], side: CGColor, box: CGRect)? {
        let width = picture.width, height = picture.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = bytes.bindMemory(to: UInt8.self, capacity: width * height * 4)
        // Row 0 of the context's memory is the picture's top row.
        var alpha = [UInt8](repeating: 0, count: width * height)
        var red = 0.0, green = 0.0, blue = 0.0, inked = 0.0
        var minX = width, minY = height, maxX = -1, maxY = -1
        for index in 0..<(width * height) {
            let a = pixels[index * 4 + 3]
            alpha[index] = a
            guard a >= PictureEdge.threshold else { continue }
            let share = 255 / Double(a)
            red += Double(pixels[index * 4]) * share
            green += Double(pixels[index * 4 + 1]) * share
            blue += Double(pixels[index * 4 + 2]) * share
            inked += 1
            let x = index % width, y = index / width
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
        guard inked > 0 else { return nil }
        let side = CGColor(colorSpace: space, components: [CGFloat(red / inked / 255), CGFloat(green / inked / 255),
                                                            CGFloat(blue / inked / 255), 1])
            ?? CGColor(gray: 0.5, alpha: 1)
        return (alpha, side, CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
    }

    /// The solid `outline` makes, wearing `picture`. Nil where the outline
    /// and the picture's ink disagree on where the words are by more than a
    /// couple of pixels (a layout the outline does not know), so the caller
    /// traces instead and the face always lands on its block.
    static func dressed(_ picture: CGImage, outline: CGPath, size: CGSize, extrusion: Extrusion,
                        stamp: Int) -> SolidShape? {
        guard size.width > 0, size.height > 0, let ink = ink(of: picture) else { return nil }
        let width = CGFloat(picture.width), height = CGFloat(picture.height)
        let bounds = outline.boundingBoxOfPath
        guard !bounds.isEmpty else { return nil }
        let inPixels = CGRect(x: bounds.minX / size.width * width, y: bounds.minY / size.height * height,
                              width: bounds.width / size.width * width, height: bounds.height / size.height * height)
        let slack: CGFloat = 3
        guard abs(inPixels.minX - ink.box.minX) <= slack, abs(inPixels.maxX - ink.box.maxX) <= slack,
              abs(inPixels.minY - ink.box.minY) <= slack, abs(inPixels.maxY - ink.box.maxY) <= slack else { return nil }
        let face = picture.cropping(to: inPixels.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height)))
        return SolidShape(stamp: stamp, outline: outline, size: size, extrusion: extrusion, face: face,
                          side: ink.side, fromLetters: true)
    }

    /// The solid a flat picture of a layer makes: `picture` is the layer
    /// drawn on clear, its box `size` points, at any scale. Nil where it has
    /// no ink at all.
    public static func trace(_ picture: CGImage, size: CGSize, extrusion: Extrusion, stamp: Int) -> SolidShape? {
        let width = picture.width, height = picture.height
        guard width > 0, height > 0, size.width > 0, size.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = bytes.bindMemory(to: UInt8.self, capacity: width * height * 4)
        // Row 0 of the context's memory is the picture's top row.
        var alpha = [UInt8](repeating: 0, count: width * height)
        var red = 0.0, green = 0.0, blue = 0.0, inked = 0.0
        for index in 0..<(width * height) {
            let a = pixels[index * 4 + 3]
            alpha[index] = a
            guard a >= PictureEdge.threshold else { continue }
            let share = 255 / Double(a)
            red += Double(pixels[index * 4]) * share
            green += Double(pixels[index * 4 + 1]) * share
            blue += Double(pixels[index * 4 + 2]) * share
            inked += 1
        }
        guard inked > 0 else { return nil }
        let side = CGColor(colorSpace: space, components: [CGFloat(red / inked / 255), CGFloat(green / inked / 255),
                                                            CGFloat(blue / inked / 255), 1])
            ?? CGColor(gray: 0.5, alpha: 1)
        // A picture solid to its edges has its box for an outline.
        let fractions = PictureEdge.outline(alpha: alpha, width: width, height: height)
            ?? CGPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil)
        // Smoothed in the picture's own pixels, where its steps are a pixel
        // high, then brought to points.
        var toPixels = CGAffineTransform(scaleX: CGFloat(width), y: CGFloat(height))
        guard let inPixels = fractions.copy(using: &toPixels) else { return nil }
        var toPoints = CGAffineTransform(scaleX: size.width / CGFloat(width), y: size.height / CGFloat(height))
        guard let outline = smoothed(inPixels).copy(using: &toPoints),
              !outline.boundingBoxOfPath.isEmpty else { return nil }
        let bounds = outline.boundingBoxOfPath
        let crop = CGRect(x: bounds.minX / size.width * CGFloat(width), y: bounds.minY / size.height * CGFloat(height),
                          width: bounds.width / size.width * CGFloat(width),
                          height: bounds.height / size.height * CGFloat(height)).integral
        let face = picture.cropping(to: crop.intersection(CGRect(x: 0, y: 0, width: width, height: height)))
        return SolidShape(stamp: stamp, outline: outline, size: size, extrusion: extrusion, face: face, side: side)
    }

    /// `path`'s loops with the pixel steps of a traced edge ironed out and
    /// its corners kept: a curve traced from pixels wobbles by a fraction of
    /// a pixel, which a flat picture hides and the side of a block, lit at a
    /// glancing angle, shows as ripples. Each loop is walked at one point a
    /// pixel; a point where the edge turns sharply, judged over a few pixels
    /// either side so a step is not a corner, stays put; the rest are
    /// averaged with their neighbours a few times; then the points on a
    /// straight run are dropped.
    static func smoothed(_ path: CGPath) -> CGPath {
        var loops: [[CGPoint]] = []
        var current: [CGPoint] = []
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                if current.count >= 3 { loops.append(current) }
                current = [e.points[0]]
            case .addLineToPoint:
                current.append(e.points[0])
            case .addQuadCurveToPoint:
                current.append(e.points[1])
            case .addCurveToPoint:
                current.append(e.points[2])
            case .closeSubpath:
                if current.count >= 3 { loops.append(current) }
                current = []
            @unknown default:
                break
            }
        }
        if current.count >= 3 { loops.append(current) }
        let result = CGMutablePath()
        for loop in loops {
            let even = resampled(loop, every: 1)
            guard even.count >= 8 else {
                result.addLines(between: loop)
                result.closeSubpath()
                continue
            }
            let ironed = simplified(ironedOut(even), tolerance: 0.12)
            guard ironed.count >= 3 else { continue }
            result.addLines(between: ironed)
            result.closeSubpath()
        }
        return result
    }

    /// A closed loop walked at one point every `step`, its own corners kept.
    static func resampled(_ loop: [CGPoint], every step: CGFloat) -> [CGPoint] {
        var out: [CGPoint] = []
        let n = loop.count
        for i in 0..<n {
            let a = loop[i], b = loop[(i + 1) % n]
            out.append(a)
            let length = hypot(b.x - a.x, b.y - a.y)
            let pieces = Int(length / step)
            guard pieces > 1 else { continue }
            for k in 1..<pieces {
                let t = CGFloat(k) / CGFloat(pieces)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return out
    }

    /// Averages each point with its neighbours a few times, leaving the
    /// corners where they are.
    static func ironedOut(_ points: [CGPoint]) -> [CGPoint] {
        let n = points.count
        let reach = 3
        var pinned = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let back = points[(i - reach + n) % n], here = points[i], ahead = points[(i + reach) % n]
            let ux = here.x - back.x, uy = here.y - back.y, vx = ahead.x - here.x, vy = ahead.y - here.y
            let lu = hypot(ux, uy), lv = hypot(vx, vy)
            guard lu > 1e-6, lv > 1e-6 else { continue }
            let cosine = (ux * vx + uy * vy) / (lu * lv)
            // Turning by more than about 50 degrees over three pixels is a
            // corner, not a step.
            if cosine < 0.64 { pinned[i] = true }
        }
        var smooth = points
        for _ in 0..<4 {
            var next = smooth
            for i in 0..<n where !pinned[i] {
                let prev = smooth[(i - 1 + n) % n], after = smooth[(i + 1) % n]
                next[i] = CGPoint(x: smooth[i].x * 0.5 + (prev.x + after.x) * 0.25,
                                  y: smooth[i].y * 0.5 + (prev.y + after.y) * 0.25)
            }
            smooth = next
        }
        return smooth
    }

    /// The loop with every point dropped that lies within `tolerance` of the
    /// straight line its neighbours kept make (Douglas and Peucker, on a loop
    /// split at its first point and the point farthest from it).
    static func simplified(_ loop: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard loop.count > 4 else { return loop }
        let first = loop[0]
        var far = 0
        var farthest: CGFloat = -1
        for (i, p) in loop.enumerated() {
            let d = hypot(p.x - first.x, p.y - first.y)
            if d > farthest { farthest = d; far = i }
        }
        guard far > 0 else { return loop }
        func run(_ points: ArraySlice<CGPoint>) -> [CGPoint] {
            guard let a = points.first, let b = points.last, points.count > 2 else { return Array(points) }
            let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
            var worst: CGFloat = -1
            var at = points.startIndex
            for i in points.indices.dropFirst().dropLast() {
                let p = points[i]
                let d = length < 1e-9 ? hypot(p.x - a.x, p.y - a.y) : abs((p.x - a.x) * dy - (p.y - a.y) * dx) / length
                if d > worst { worst = d; at = i }
            }
            guard worst > tolerance else { return [a, b] }
            let left = run(points[points.startIndex...at])
            let right = run(points[at...points.index(before: points.endIndex)])
            return left.dropLast() + right
        }
        let closed = loop + [first]
        let one = run(closed[0...far])
        let two = run(closed[far...closed.count - 1])
        return Array((one.dropLast() + two).dropLast())
    }

    /// The block itself, centred on the box's middle, y up, front face
    /// toward +z, in points.
    func node() -> SCNNode? {
        var centred = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -size.width / 2, ty: size.height / 2)
        guard let flipped = outline.copy(using: &centred) else { return nil }
        let bezier = NSBezierPath(cgPath: flipped)
        bezier.windingRule = .evenOdd
        // Letters' curves are walked finely: a lit edge shows every facet.
        bezier.flatness = fromLetters ? 0.08 : 0.25
        let shape = SCNShape(path: bezier, extrusionDepth: CGFloat(extrusion.depth))
        if extrusion.bevel > 0 {
            shape.chamferMode = .both
            shape.chamferRadius = CGFloat(extrusion.bevel)
            shape.chamferProfile = extrusion.edge == .chamfer ? Self.flatChamfer() : Self.roundedBevel()
        }
        // SCNShape's parts, in its order: front, back, sides, front bevel,
        // back bevel.
        shape.materials = Self.materials(face: face.map { $0 as Any } ?? side, side: side, finish: extrusion.finish)
        return SCNNode(geometry: shape)
    }

    /// A quarter round from the face to the side, so the bevel catches the
    /// light in one soft band rather than a hard facet.
    static func roundedBevel() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 0, y: 1))
        path.curve(to: CGPoint(x: 1, y: 0), controlPoint1: CGPoint(x: 0.55, y: 1),
                   controlPoint2: CGPoint(x: 1, y: 0.55))
        path.flatness = 0.05
        return path
    }

    /// A straight cut at 45 degrees: one flat facet all round each letter,
    /// which catches the light as one crisp line.
    static func flatChamfer() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 0, y: 1))
        path.line(to: CGPoint(x: 1, y: 0))
        return path
    }

    /// The five materials of a block in `finish`: its face wears `face`, its
    /// sides and edges are `side`. A restrained finish keeps its face calm
    /// and polishes its edge, so the edge is where the light lands.
    static func materials(face: Any, side: CGColor, finish: ExtrusionFinish) -> [SCNMaterial] {
        // Graphite: the face keeps the words' colour, the block is dark.
        let body = finish == .graphite ? CGColor(srgbRed: 0.075, green: 0.078, blue: 0.085, alpha: 1) : side
        let front = surface(face, roughness: finish.roughness, finish: finish, isEdge: false)
        let back = surface(body, roughness: finish.roughness, finish: finish, isEdge: false)
        let sides = surface(body, roughness: finish.roughness, finish: finish, isEdge: false)
        // Graphite's edge is polished steel round a dark block, so the line
        // it catches is light, not a dark mirror.
        let edgeColour = finish == .graphite ? CGColor(srgbRed: 0.62, green: 0.63, blue: 0.66, alpha: 1) : body
        let edge = surface(edgeColour, roughness: finish.edgeRoughness, finish: finish, isEdge: true)
        return [front, back, sides, edge, edge]
    }

    private static func surface(_ contents: Any, roughness: Double, finish: ExtrusionFinish,
                                isEdge: Bool) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = contents
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        material.roughness.contents = roughness
        switch finish {
        case .metal:
            material.metalness.contents = 1.0
        case .brushed:
            // Not all metal, so the face keeps some colour of its own when
            // the light is low and never reads dark on a dark card.
            material.metalness.contents = isEdge ? 1.0 : 0.6
            // Brushed metal reflects a little less than a polished one.
            if !isEdge { material.diffuse.intensity = 0.7 }
            // Fine streaks across the face, so its reflection is drawn out
            // sideways the way brushed aluminium's is.
            if !isEdge, let streaks = brushedStreaks {
                material.roughness.contents = streaks
                material.roughness.wrapS = .repeat
                material.roughness.wrapT = .repeat
                material.roughness.contentsTransform = SCNMatrix4MakeScale(1, 6, 1)
            }
        case .graphite:
            // The block is dark metal, so its chamfer mirrors the studio's
            // light as a bright line; its face is the words' satin colour.
            material.metalness.contents = isEdge ? 1.0 : 0.0
        case .satin:
            // A machined edge: a touch of metal, so the line it catches is
            // light, not a grey sheen.
            material.metalness.contents = isEdge ? 0.6 : 0.0
        case .glass:
            // Smoked glass: a deep tint of the colour under a clear, sharp
            // coat, so the face is dark and mirror-calm and the studio's
            // light lands on it and its edges as clean reflections. Drawn
            // opaque: SceneKit's see-through surfaces show the seams of the
            // block's triangles across the letters.
            material.metalness.contents = 0.0
            material.diffuse.intensity = isEdge ? 0.85 : 0.6
            material.clearCoat.contents = 1.0
            material.clearCoatRoughness.contents = 0.03
        case .gloss:
            material.metalness.contents = 0.0
            material.clearCoat.contents = 1.0
            material.clearCoatRoughness.contents = 0.08
        case .matte:
            material.metalness.contents = 0.0
        }
        material.isDoubleSided = false
        return material
    }

    /// A roughness map of fine horizontal streaks, for brushed metal: rows of
    /// slightly different roughness, each row's value drifting along it.
    static let brushedStreaks: CGImage? = {
        let width = 64, height = 256
        var pixels = [UInt8](repeating: 0, count: width * height)
        var seed: UInt32 = 0x9E37_79B9
        func next() -> Double {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            return Double(seed % 10_000) / 10_000
        }
        for y in 0..<height {
            let row = 0.55 + 0.14 * next()
            for x in 0..<width {
                let value = row + 0.03 * (next() - 0.5)
                pixels[y * width + x] = UInt8(max(0, min(255, value * 255)))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }()
}
