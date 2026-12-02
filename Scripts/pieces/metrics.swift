// Measures for "a capture rebuilt as pieces" (task
// take-an-app-s-screen-apart-into-clean-pieces-tha). Run by Scripts/pieces/measure.mjs.
//
//   swift Scripts/pieces/metrics.swift words <png>        lines of words Vision reads, as JSON
//   swift Scripts/pieces/metrics.swift edge <png> [x,y,w,h]   median edge width in pixels (10% to 90% rise)
//   swift Scripts/pieces/metrics.swift diff <a.png> <b.png>   mean absolute error per channel, 0 to 255
//
// Edge width: every strong step across a row or a column of the picture is
// followed from 10 to 90 percent of its own rise, with the crossings found to a
// fraction of a pixel. A crisp edge drawn at its own size reads about 1; a
// capture blown up three times spreads its edges over 3 to 5.

import AppKit
import CoreGraphics
import Foundation
import Vision

func load(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        FileHandle.standardError.write("cannot read \(path)\n".data(using: .utf8)!)
        exit(2)
    }
    return image
}

/// RGBA8, premultiplied, sRGB, at the picture's own size (or the size given).
func rgba(_ image: CGImage, width: Int? = nil, height: Int? = nil) -> (pixels: [UInt8], width: Int, height: Int) {
    let w = width ?? image.width, h = height ?? image.height
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    pixels.withUnsafeMutableBytes { raw in
        let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return (pixels, w, h)
}

func luma(_ image: CGImage) -> (values: [Double], width: Int, height: Int) {
    let (p, w, h) = rgba(image)
    var out = [Double](repeating: 0, count: w * h)
    for i in 0..<(w * h) {
        out[i] = (0.2126 * Double(p[i * 4]) + 0.7152 * Double(p[i * 4 + 1]) + 0.0722 * Double(p[i * 4 + 2])) / 255
    }
    return (out, w, h)
}

/// The 10 to 90 percent widths of every strong step along one line of values.
func edgeWidths(_ line: [Double], minimumRise: Double) -> [Double] {
    var widths: [Double] = []
    let n = line.count
    var i = 1
    while i < n {
        let d = line[i] - line[i - 1]
        guard abs(d) > 0.004 else { i += 1; continue }
        let sign: Double = d > 0 ? 1 : -1
        // Follow the step while it keeps going the same way.
        var start = i - 1, end = i
        while end + 1 < n, (line[end + 1] - line[end]) * sign > 0.004 { end += 1 }
        while start - 1 >= 0, (line[start] - line[start - 1]) * sign > 0.004 { start -= 1 }
        let low = line[start], high = line[end]
        let rise = (high - low) * sign
        if rise >= minimumRise {
            func crossing(_ fraction: Double) -> Double {
                let target = low + (high - low) * fraction
                for k in start..<end {
                    let a = line[k], b = line[k + 1]
                    if (target - a) * sign >= 0, (b - target) * sign >= 0 {
                        let t = b == a ? 0 : (target - a) / (b - a)
                        return Double(k) + t
                    }
                }
                return Double(end)
            }
            widths.append(max(0, crossing(0.9) - crossing(0.1)))
        }
        i = end + 1
    }
    return widths
}

func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let s = values.sorted()
    return s[s.count / 2]
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: metrics.swift words|edge|diff <png> [<png>]")
    exit(2)
}

switch args[1] {
case "words":
    let image = load(args[2])
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    try VNImageRequestHandler(cgImage: image).perform([request])
    let w = Double(image.width), h = Double(image.height)
    var lines: [[String: Any]] = []
    for observation in request.results ?? [] {
        guard let best = observation.topCandidates(1).first, best.confidence >= 0.3 else { continue }
        let b = observation.boundingBox
        lines.append([
            "text": best.string,
            "words": best.string.split(whereSeparator: { $0.isWhitespace }).count,
            "x": b.minX * w, "y": (1 - b.maxY) * h, "width": b.width * w, "height": b.height * h,
        ])
    }
    let data = try JSONSerialization.data(withJSONObject: lines, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)

case "edge":
    // Optional: edge <png> x,y,w,h  measures only that box of the picture.
    var picture = load(args[2])
    if args.count >= 4 {
        let n = args[3].split(separator: ",").compactMap { Double($0) }
        if n.count == 4, let cut = picture.cropping(to: CGRect(x: n[0], y: n[1], width: n[2], height: n[3]).integral) {
            picture = cut
        }
    }
    let (v, w, h) = luma(picture)
    let range = (v.max() ?? 1) - (v.min() ?? 0)
    let minimumRise = max(0.15, range * 0.4)
    var widths: [Double] = []
    for y in 0..<h { widths += edgeWidths(Array(v[(y * w)..<((y + 1) * w)]), minimumRise: minimumRise) }
    for x in 0..<w { widths += edgeWidths((0..<h).map { v[$0 * w + x] }, minimumRise: minimumRise) }
    let out: [String: Any] = ["median": median(widths), "edges": widths.count,
                              "p75": widths.isEmpty ? 0 : widths.sorted()[widths.count * 3 / 4]]
    let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)

case "diff":
    guard args.count >= 4 else { print("diff needs two pictures"); exit(2) }
    let a = load(args[2]), b = load(args[3])
    let (pa, w, h) = rgba(a)
    let (pb, _, _) = rgba(b, width: w, height: h)
    var total = 0.0
    var over = 0
    for i in 0..<(w * h) {
        var px = 0.0
        for c in 0..<3 { px += abs(Double(pa[i * 4 + c]) - Double(pb[i * 4 + c])) }
        total += px
        if px / 3 > 24 { over += 1 }
    }
    let out: [String: Any] = ["meanError": total / Double(w * h * 3),
                              "pixelsOff": Double(over) / Double(w * h)]
    let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)

default:
    print("unknown measure \(args[1])")
    exit(2)
}
