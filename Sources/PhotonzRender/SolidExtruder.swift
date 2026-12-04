import AppKit
import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore
import SceneKit

/// A layer extruded into a solid (`LayerExtrusion.swift`), ready for the
/// model renderer: the outline its own picture has, pushed back by its depth,
/// its front face wearing that picture and its sides and bevel its colour.
///
/// The outline is traced out of the layer's coverage (`PictureEdge`), so
/// words in any font, a shape, a path, painted strokes and a logo on a clear
/// background all extrude the same way. Nothing here knows what it is
/// extruding.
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
        bezier.flatness = 0.25
        let shape = SCNShape(path: bezier, extrusionDepth: CGFloat(extrusion.depth))
        if extrusion.bevel > 0 {
            shape.chamferMode = .both
            shape.chamferRadius = CGFloat(extrusion.bevel)
            shape.chamferProfile = Self.roundedBevel()
        }
        let finish = extrusion.finish
        let front = Self.material(face.map { $0 as Any } ?? side, finish: finish)
        let back = Self.material(side, finish: finish)
        let edge = Self.material(side, finish: finish)
        // SCNShape's parts, in its order: front, back, sides, front bevel,
        // back bevel.
        shape.materials = [front, back, edge, edge, edge]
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

    private static func material(_ contents: Any, finish: ExtrusionFinish) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = contents
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        material.roughness.contents = finish.roughness
        material.metalness.contents = finish.isMetal ? 1.0 : 0.0
        if finish == .gloss {
            material.clearCoat.contents = 1.0
            material.clearCoatRoughness.contents = 0.08
        }
        material.isDoubleSided = false
        return material
    }
}
