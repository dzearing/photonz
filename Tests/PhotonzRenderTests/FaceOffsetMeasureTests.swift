import CoreGraphics
import ImageIO
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// How far each terminal of a Lamplighter set lands from its pane's face, in
/// pixels of a 1080p frame, every frame of the reel
/// (`words-and-pictures-put-on-a-3d-pane-stay-on-it-t`). The lit room is
/// stood up as the real-light renderer stands it (`LitStage.scene`: cards and
/// solids lifted, shrunk and rested), and each terminal's corners are
/// projected through the room's own camera against the points of its pane's
/// front face it was laid over at rest.
///
/// Opt-in: `PHOTONZ_FACE_MEASURE_DOCS=<a.photonz>,<b.photonz>` (a set saved
/// by `Scripts/lamplighter-reel.mjs --save`, with `--cards` for the old way),
/// and `PHOTONZ_FACE_MEASURE_OUT=<folder>` for the tables.
@Suite("Words against their pane's face, measured", .serialized)
struct FaceOffsetMeasureTests {

    struct Row: Codable {
        var seconds: Double
        var terminal: Int
        var pixels: Double
    }

    /// The renderer's pieces for a moment: the set at the bottom, every other
    /// visible piece a card or a solid, in the drawing order.
    static func scene(_ d: PhotonzDocument) -> LitScene? {
        guard let light = d.light else { return nil }
        let canvas = d.canvasSize
        let whole = CGRect(origin: .zero, size: canvas)
        let order = d.drawingOrder.filter { layer in
            if case .sound = layer.content { return false }
            return layer.isVisible
        }
        var setCount = 0
        for layer in order {
            let box = layer.frame.intersection(whole)
            guard !box.isNull, box.width * box.height >= whole.width * whole.height * DocumentRenderer.setShare
            else { break }
            setCount += 1
        }
        func solid(_ layer: Layer, name: String) -> LitStageSolid? {
            guard let primitive = layer.model?.primitive else { return nil }
            let e = primitive.mesh(detail: .coarse).extent
            return LitStageSolid(mesh: name, extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                 tip: layer.modelPose.rotationX, swing: layer.modelPose.rotationY,
                                 primitive: primitive)
        }
        var pieces: [LitStagePiece] = []
        for layer in order.dropFirst(setCount) {
            let name = layer.name
            if let made = solid(layer, name: name) {
                pieces.append(LitStagePiece(name: name, frame: layer.frame, lift: layer.turn3D?.depth ?? 0, solid: made))
            } else {
                pieces.append(LitStagePiece(name: name, frame: layer.frame, lift: layer.turn3D?.depth ?? 0,
                                            foot: layer.frame.maxY, top: layer.frame.minY))
            }
        }
        let floorPieces: [LitStagePiece]? = light.floor == nil ? nil : d.layers.compactMap { layer in
            if case .sound = layer.content { return nil }
            if !layer.isVisible, d.isOnAFace(layer.id) { return nil }
            let box = layer.frame.intersection(whole)
            guard !box.isNull, box.width * box.height < whole.width * whole.height * DocumentRenderer.setShare
            else { return nil }
            return LitStagePiece(name: "", frame: layer.frame, lift: layer.turn3D?.depth ?? 0,
                                 solid: solid(layer, name: ""))
        }
        return LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: pieces,
                              seconds: 0, view: d.camera, floorPieces: floorPieces)
    }

    /// The worst corner's distance, in pixels, between terminal `i`'s words
    /// as the room has them and where they belong on pane `i`'s front face.
    static func offset(_ i: Int, scene: LitScene, document d: PhotonzDocument, rest: PhotonzDocument,
                       size: CGSize) -> Double? {
        guard let pane = d.layers.first(where: { $0.name == "Pane \(i)" }),
              let term = d.layers.first(where: { $0.name == "Terminal \(i)" }),
              let paneSolid = scene.solids.first(where: { $0.name == pane.name }),
              case let .mesh(_, size3) = paneSolid.shape,
              let paneAtRest = rest.layers.first(where: { $0.name == "Pane \(i)" }),
              let termAtRest = rest.layers.first(where: { $0.name == "Terminal \(i)" }),
              paneAtRest.frame.width > 0, paneAtRest.frame.height > 0 else { return nil }
        // Where the words lie over the pane at rest, as shares of its front.
        let area = PhotonzDocument.faceArea(of: termAtRest.frame, on: .front, of: paneAtRest)
        let e = SIMD3<Double>(size3.x, size3.y, size3.z)
        func world(_ s: Double, _ t: Double) -> Vec3 {
            let p = SolidFace.front.point(s: s, t: t, extent: e)
            return paneSolid.toWorld(Vec3(p.x, p.y, p.z))
        }
        let shares = [(area.minX, area.minY), (area.maxX, area.minY), (area.maxX, area.maxY), (area.minX, area.maxY)]
        let belongs = shares.map { world(Double($0.0), Double($0.1)) }
        // Where the words are drawn: a card of their own, or a sheet of the pane.
        var drawn: [Vec3]
        if let card = scene.solids.first(where: { $0.name == term.name }), case let .cutout(w, h) = card.shape {
            drawn = [Vec3(-w / 2, h / 2, 0), Vec3(w / 2, h / 2, 0), Vec3(w / 2, -h / 2, 0), Vec3(-w / 2, -h / 2, 0)]
                .map { card.toWorld($0) }
        } else if pane.model?.screen(for: "Front") == term.id {
            let sheet = FaceSheet(picture: try! #require(Self.dot), face: .front, rect: area)
            let unitsPerPoint = size3.x / Double(pane.frame.width)
            drawn = sheet.corners(extent: SIMD3<Float>(Float(size3.x), Float(size3.y), Float(size3.z)),
                                  unitsPerPoint: unitsPerPoint)
                .map { paneSolid.toWorld(Vec3(Double($0.x), Double($0.y), Double($0.z))) }
        } else {
            return nil
        }
        var worst = 0.0
        for (a, b) in zip(drawn, belongs) {
            guard let pa = scene.camera.project(a, in: size), let pb = scene.camera.project(b, in: size) else { return nil }
            // Only what is in the frame counts.
            guard pb.x > -50, pb.y > -50, pb.x < size.width + 50, pb.y < size.height + 50 else { return nil }
            worst = max(worst, Double(hypot(pa.x - pb.x, pa.y - pb.y)))
        }
        return worst
    }

    static let dot: CGImage? = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_FACE_MEASURE_DOCS"] != nil))
    func measureEveryFrame() throws {
        let env = ProcessInfo.processInfo.environment
        let paths = (env["PHOTONZ_FACE_MEASURE_DOCS"] ?? "").split(separator: ",").map(String.init)
        let out = URL(fileURLWithPath: env["PHOTONZ_FACE_MEASURE_OUT"] ?? NSTemporaryDirectory())
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var lines: [String] = []
        for path in paths {
            let document = try PackageIO.readDocument(from: URL(fileURLWithPath: path))
            let rest = document.drawn(atTimeMS: 0)
            let size = document.canvasSize
            var rows: [Row] = []
            let last = max(document.documentDurationMS - 1, 0)
            var ms = 0
            while ms <= last {
                let d = document.drawn(atTimeMS: ms)
                if let scene = Self.scene(d) {
                    for i in 1...6 {
                        // Counted only while the words show.
                        guard let term = d.layers.first(where: { $0.name == "Terminal \(i)" }),
                              term.style.opacity > 0.05 || d.isOnAFace(term.id) else { continue }
                        if let px = Self.offset(i, scene: scene, document: d, rest: rest, size: size) {
                            rows.append(Row(seconds: Double(ms) / 1000, terminal: i, pixels: px))
                        }
                    }
                }
                ms += 1000 / 30
            }
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            try JSONEncoder().encode(rows).write(to: out.appendingPathComponent("\(name)-offsets.json"))
            let sorted = rows.map(\.pixels).sorted()
            let worst = rows.max { $0.pixels < $1.pixels }
            let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
            let over1 = rows.filter { $0.pixels >= 1 }.count
            var line = "\(name): \(rows.count) terminal-frames, worst \(String(format: "%.2f", worst?.pixels ?? 0)) px"
            line += " (terminal \(worst?.terminal ?? 0) at \(String(format: "%.2f", worst?.seconds ?? 0)) s)"
            line += ", median \(String(format: "%.2f", median)) px, \(over1) frames at 1 px or more"
            for probe in [4.0, 17.4] {
                let at = rows.filter { abs($0.seconds - probe) < 0.02 }.map { "T\($0.terminal) \(String(format: "%.1f", $0.pixels))" }
                line += "\n  at \(probe) s: " + at.joined(separator: ", ")
            }
            lines.append(line)
        }
        let table = lines.joined(separator: "\n")
        try table.write(to: out.appendingPathComponent("summary.txt"), atomically: true, encoding: .utf8)
        print(table)
    }
}

/// Frames of a saved set for a before and after reel, drawn by the same
/// renderer an export uses. `PHOTONZ_FACE_FRAMES_DOC=<file.photonz>`,
/// `PHOTONZ_FACE_FRAMES_RANGES=3.2-4.8,17-20` (seconds),
/// `PHOTONZ_FACE_FRAMES_FPS=24`, `PHOTONZ_FACE_FRAMES_SCALE=0.5`,
/// `PHOTONZ_FACE_FRAMES_OUT=<folder>`: writes
/// `r<range>-<frame>.png` there.
@Suite("Words on faces, a saved set's frames", .serialized)
struct FaceReelFrameTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_FACE_FRAMES_DOC"] != nil))
    func framesOfASavedSet() throws {
        let env = ProcessInfo.processInfo.environment
        let store = ImageStore()
        let document = try PackageIO.read(from: URL(fileURLWithPath: env["PHOTONZ_FACE_FRAMES_DOC"] ?? ""), into: store)
        let fps = Double(env["PHOTONZ_FACE_FRAMES_FPS"] ?? "24") ?? 24
        let scale = CGFloat(Double(env["PHOTONZ_FACE_FRAMES_SCALE"] ?? "1") ?? 1)
        let out = URL(fileURLWithPath: env["PHOTONZ_FACE_FRAMES_OUT"] ?? "/tmp/face-frames")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let renderer = DocumentRenderer(forStills: true)
        let ranges = (env["PHOTONZ_FACE_FRAMES_RANGES"] ?? "3.2-4.8").split(separator: ",").compactMap { part -> (Double, Double)? in
            let ends = part.split(separator: "-").compactMap { Double($0) }
            return ends.count == 2 ? (ends[0], ends[1]) : nil
        }
        for (r, (from, to)) in ranges.enumerated() {
            let count = Int(((to - from) * fps).rounded())
            for k in 0..<count {
                let ms = Int(((from + Double(k) / fps) * 1000).rounded())
                let image = try #require(renderer.render(document.drawn(atTimeMS: ms), store: store, scale: scale))
                let url = out.appendingPathComponent(String(format: "r%d-%05d.png", r, k))
                let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
        }
    }
}
