// The words Vision reads in each frame of a reel, for Scripts/reel-floors.mjs.
//
//   swift Scripts/reel-floors-words.swift <frame.png> [<frame.png> ...]
//
// Prints one JSON array: for each frame, its lines of words, each with the
// text, Vision's confidence and its box as fractions of the frame, measured
// from the top left.
import AppKit
import CoreGraphics
import Foundation
import Vision

struct Line: Codable { var text: String; var confidence: Float; var box: [Double] }

var out: [[Line]] = []
for path in CommandLine.arguments.dropFirst() {
    guard let image = NSImage(contentsOfFile: path),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { out.append([]); continue }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: cg).perform([request])
    let lines: [Line] = (request.results ?? []).compactMap { observation in
        guard let best = observation.topCandidates(1).first else { return nil }
        let b = observation.boundingBox
        return Line(text: best.string, confidence: best.confidence,
                    box: [b.minX, 1 - b.maxY, b.width, b.height])
    }
    out.append(lines)
}
let data = try JSONEncoder().encode(out)
FileHandle.standardOutput.write(data)
