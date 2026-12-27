import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Finds, with the Mac's own detectors, what a picture shows that clay can be
/// matched to: where the subject is, and a face's landmarks when it has one.
public enum SubjectFinder {

    public struct Mark: Hashable, Sendable {
        public var name: String
        /// 0 to 1 across and down from the picture's top left.
        public var x: Double
        public var y: Double
    }

    /// A picture as bytes: red, green, blue and solid, the top row first.
    public struct Pixels: Sendable {
        public var width: Int
        public var height: Int
        public var rgba: [UInt8]
    }

    /// `image` in sRGB, no larger than `most` pixels a side, on nothing.
    public static func pixels(_ image: CGImage, most: Int = 2048) -> Pixels? {
        let k = min(1, Double(most) / Double(max(image.width, image.height, 1)))
        let w = max(1, Int((Double(image.width) * k).rounded())), h = max(1, Int((Double(image.height) * k).rounded()))
        var out = [UInt8](repeating: 0, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let isDrawn = out.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return isDrawn ? Pixels(width: w, height: h, rgba: out) : nil
    }

    /// 1 on the subject and 0 off it, a pixel each: what is solid in a cut
    /// out picture, else what stands out from its background. Nil when
    /// nothing does.
    public static func outline(of image: CGImage, _ pixels: Pixels) -> [Float]? {
        let n = pixels.width * pixels.height
        let clear = (0..<n).reduce(0) { $0 + (pixels.rgba[$1 * 4 + 3] < 128 ? 1 : 0) }
        if clear > n / 50 { return (0..<n).map { Float(pixels.rgba[$0 * 4 + 3]) / 255 } }
        if let plain = onPlain(pixels) { return plain }
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first,
              let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else { return nil }
        return (0..<n).map { k in
            let x = min((k % pixels.width) * w / pixels.width, w - 1), y = min((k / pixels.width) * h / pixels.height, h - 1)
            return base.load(fromByteOffset: y * row + x * 4, as: Float.self)
        }
    }

    /// A subject on one flat colour (a render, a product shot) is everything
    /// else, to the pixel. Nil when the edge of the picture is not that plain.
    private static func onPlain(_ p: Pixels) -> [Float]? {
        let w = p.width, h = p.height
        guard w > 16, h > 16 else { return nil }
        func at(_ k: Int) -> SIMD3<Int> { SIMD3(Int(p.rgba[k * 4]), Int(p.rgba[k * 4 + 1]), Int(p.rgba[k * 4 + 2])) }
        // A subject may run off one side, so the corners along the top speak
        // for the rest, and most of the edge has to agree.
        let ground = at(2 * w + 2)
        func isGround(_ k: Int, _ near: Int = 6) -> Bool {
            let d = at(k) &- ground
            return abs(d.x) <= near && abs(d.y) <= near && abs(d.z) <= near
        }
        var edge: [Int] = Array(0..<w)
        edge += ((h - 1) * w)..<(h * w)
        for y in 0..<h { edge += [y * w, y * w + w - 1] }
        guard edge.reduce(0, { $0 + (isGround($1, 3) ? 1 : 0) }) > edge.count * 55 / 100 else { return nil }
        // Only what joins the edge is background: the same colour inside the
        // subject is the subject's.
        var out = [Float](repeating: 1, count: w * h), queue = edge.filter { isGround($0) }
        for k in queue { out[k] = 0 }
        while let k = queue.popLast() {
            for o in [k % w > 0 ? k - 1 : -1, k % w < w - 1 ? k + 1 : -1, k - w, k + w] where o >= 0 && o < w * h && out[o] == 1 && isGround(o) {
                out[o] = 0
                queue.append(o)
            }
        }
        let on = out.reduce(0) { $0 + Int($1) }
        return on > w * h / 200 && on < w * h * 98 / 100 ? out : nil
    }

    // MARK: Landmarks

    /// A face's landmarks, only those to be trusted. The detector is as sure
    /// of a wrong point as of a right one, so its word is not taken: the
    /// picture is read again mirrored and again closer in, and a point that
    /// moves between them is left out. A face seen from the side has none.
    public static func marks(in image: CGImage) -> [Mark] {
        guard let first = face(image, mirrored: false, zoom: 1), !first.isEmpty else { return [] }
        let others = [face(image, mirrored: true, zoom: 1), face(image, mirrored: false, zoom: 0.86)].compactMap { $0 }
        guard others.count == 2, let l = first["left eye, outer corner"], let r = first["right eye, outer corner"] else { return [] }
        // By how wide the eyes are: a hundredth of a head is about a twentieth of it.
        let near = max(hypot(l.x - r.x, (l.y - r.y)) * 0.075, 0.002)
        return first.compactMap { name, p in
            for o in others {
                guard let q = o[name], hypot(q.x - p.x, q.y - p.y) < near else { return nil }
            }
            return Mark(name: name, x: p.x, y: p.y)
        }.sorted { $0.name < $1.name }
    }

    private static func face(_ image: CGImage, mirrored: Bool, zoom: Double) -> [String: CGPoint]? {
        let w = Double(image.width), h = Double(image.height), cut = CGRect(x: w * (1 - zoom) / 2, y: h * (1 - zoom) / 2, width: w * zoom, height: h * zoom).integral
        guard var part = zoom < 1 ? image.cropping(to: cut) : image else { return nil }
        if mirrored {
            guard let context = CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.translateBy(x: CGFloat(part.width), y: 0)
            context.scaleBy(x: -1, y: 1)
            context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
            guard let turned = context.makeImage() else { return nil }
            part = turned
        }
        let request = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(cgImage: part).perform([request])) != nil,
              let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }), let marks = face.landmarks,
              abs(face.yaw?.doubleValue ?? 0) < 1 else { return nil }
        let size = CGSize(width: part.width, height: part.height)
        func points(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            (r?.pointsInImage(imageSize: size) ?? []).map { p in
                let x = mirrored ? 1 - p.x / size.width : p.x / size.width, y = 1 - p.y / size.height
                guard zoom < 1 else { return CGPoint(x: x, y: y) }
                return CGPoint(x: (x * cut.width + cut.minX) / w, y: (y * cut.height + cut.minY) / h)
            }
        }
        var out: [String: CGPoint] = [:]
        func left(_ p: [CGPoint]) -> CGPoint? { p.min { $0.x < $1.x } }
        func right(_ p: [CGPoint]) -> CGPoint? { p.max { $0.x < $1.x } }
        // Left and right as they are in the picture, whichever way it was read.
        let eyes = [points(marks.leftEye), points(marks.rightEye)].filter { !$0.isEmpty }.sorted { ($0.first?.x ?? 0) < ($1.first?.x ?? 0) }
        guard eyes.count == 2 else { return nil }
        out["left eye, outer corner"] = left(eyes[0])
        out["left eye, inner corner"] = right(eyes[0])
        out["right eye, inner corner"] = left(eyes[1])
        out["right eye, outer corner"] = right(eyes[1])
        let nose = points(marks.nose), mouth = points(marks.outerLips)
        out["nose, left side"] = left(nose)
        out["nose, right side"] = right(nose)
        out["nose, underneath"] = nose.max { $0.y < $1.y }
        out["mouth, left corner"] = left(mouth)
        out["mouth, right corner"] = right(mouth)
        out["mouth, bottom"] = mouth.max { $0.y < $1.y }
        out["chin"] = points(marks.faceContour).max { $0.y < $1.y }
        return out
    }
}
