import AppKit
import ImageIO
import PhotonzCore
import PhotonzRender

/// match_pictures (`AgentMatch.swift`): the pictures read, their subjects
/// found, a lump of clay matched to them and set in the model as one undo
/// step, or a sculpt already there scored.
@MainActor
enum AgentMatchWork {

    typealias Failure = AgentWork.Failure
    typealias Answer = AgentWork.Answer

    static func answer(_ id: String?, _ call: AgentMatchCall) async throws -> Answer {
        let editor = try AgentDocuments.editor(id).get(), began = Date()
        guard editor.document != nil else { throw fail("no document is open.") }
        let kept = try sculpt(editor, call)
        let images = try call.pictures.enumerated().map { try image($0.element, $0.offset, editor) }
        // Finding the subject takes the Mac's detectors a moment each.
        let found = await Task.detached(priority: .userInitiated) { () -> [Found?] in
            await withTaskGroup(of: (Int, Found?).self) { group in
                for (i, image) in images.enumerated() { group.addTask { (i, Found(image)) } }
                var out = [Found?](repeating: nil, count: images.count)
                for await (i, one) in group { out[i] = one }
                return out
            }
        }.value
        var photos: [ClayPhoto] = [], marks: [ClayMark] = []
        for (i, p) in call.pictures.enumerated() {
            guard let f = found[i] else { throw fail("picture \(i + 1) shows nothing that stands clear of its background. Cut it out, or give one on a plain background.") }
            var points = p.points
            for m in f.marks where points[m.name] == nil { points[m.name] = CGPoint(x: m.x, y: m.y) }
            marks += points.sorted { $0.key < $1.key }.map { ClayMark(name: $0.key, picture: i, x: $0.value.x, y: $0.value.y) }
            photos.append(ClayPhoto(shot: ClayShot(width: f.pixels.width, height: f.pixels.height, mask: f.mask, yaw: p.yaw, pitch: p.pitch,
                                                   points: points.mapValues { SIMD2(Float($0.x) * Float(f.pixels.width), Float($0.y) * Float(f.pixels.height)) }),
                                    rgba: f.pixels.rgba))
        }
        let box = kept?.sculpt.mesh.bounds
        var work = ClayWork(photos: photos, height: call.height ?? box.map { $0.1.y - $0.0.y } ?? 0.25)
        if let (lo, hi) = box { work.at = SIMD3(Float((lo.x + hi.x) / 2), Float(lo.y), Float((lo.z + hi.z) / 2)) }
        work.symmetric = call.symmetric ?? kept?.sculpt.symmetry ?? false
        work.detail = call.detail
        work.marks = marks
        let names = call.pictures.map(\.says)
        work.areas = call.areas.isEmpty ? ClayArea.everywhere(photos.map(\.shot), names: names) : call.areas
        do {
            let ready = work
            if call.isScore {
                guard let mesh = kept?.sculpt.mesh else { throw fail("there is no sculpt there to score.") }
                let made = try await ShapeReader.shared.reading { try await ready.scored(mesh, read: $0) }
                return answer(Told(layer: call.layer ?? "", name: "", part: call.part, sculpt: kept?.id, triangles: mesh.triangles.count,
                                   detail: kept?.sculpt.detail ?? 0, height: ready.height, symmetric: kept?.sculpt.symmetry ?? false,
                                   score: AgentMatchScore(made.score, names: names, said: call.pictures.map { ($0.yaw, $0.pitch) }, placed: made.pictures), seconds: Date().timeIntervalSince(began)), made.shown, editor)
            }
            let made = try await ShapeReader.shared.reading { try await ready.matched(read: $0) }
            let step = ModelerStep.sculpt(.matched(made.mesh, detail: made.detail, middle: made.middle, on: kept.map { .id($0.id) }))
            let layer: UUID, body: ModelerBody, target = call.layer.flatMap { UUID(uuidString: $0) }
            if let part = call.part {
                (layer, _, body) = try editor.modelSolidPart(target, part: part, group: call.group, steps: [step], name: call.name)
            } else {
                (layer, body) = try editor.modelSolid(target, steps: [step], name: call.name)
            }
            return answer(Told(layer: layer.uuidString, name: "", part: call.part, sculpt: kept?.id ?? body.sculpts?.keys.max(),
                               triangles: made.mesh.triangles.count, detail: made.detail, height: ready.height, symmetric: made.middle != nil,
                               score: AgentMatchScore(made.score, names: names, said: call.pictures.map { ($0.yaw, $0.pitch) }, placed: made.pictures), seconds: Date().timeIntervalSince(began)), made.shown, editor)
        } catch let failure as ShapeReader.Failure {
            throw fail(failure.words)
        } catch let failure as SculptError {
            throw fail("\(failure.description).")
        } catch let failure as EditorState.ModelerFailure {
            throw fail("\(failure.words) Nothing was changed.")
        }
    }

    private static func fail(_ words: String) -> Failure { Failure("match_pictures: \(words)") }

    // MARK: What there is

    /// The sculpt the call is about: the one it names, or the only one there.
    private static func sculpt(_ editor: EditorState, _ call: AgentMatchCall) throws -> (id: Int, sculpt: ModelerSculpt)? {
        guard let said = call.layer else { return nil }
        guard let id = UUID(uuidString: said), let layer = editor.document?.layer(id: id) else { throw fail("no layer \(said); read_document lists them.") }
        guard let modeled = layer.model?.modeled else { throw fail("\(layer.name) is not a modelled solid; leave layer out to start one.") }
        var body = editor.modeledBody(of: layer)
        if let part = call.part {
            let tree = modeled.partTree
            body = (UUID(uuidString: part).flatMap { tree.node($0) } ?? tree.node(named: part)).flatMap { editor.partBody($0) }
        }
        let all = body?.sculpts ?? [:]
        if let n = call.sculpt {
            guard let one = all[n] else { throw fail("there is no sculpt \(n) there; it has \(all.keys.sorted()).") }
            return (n, one)
        }
        guard all.count < 2 else { throw fail("there are \(all.count) sculpts there; say sculpt: one of \(all.keys.sorted()).") }
        return all.first.map { ($0.key, $0.value) }
    }

    private static func image(_ p: AgentMatchPicture, _ i: Int, _ editor: EditorState) throws -> CGImage {
        if let said = p.layer {
            guard let id = UUID(uuidString: said), let document = editor.document, let layer = document.layer(id: id) else { throw fail("picture \(i + 1): no layer \(said).") }
            if let image = layer.imageRef.flatMap({ editor.store.image(for: $0) }) { return image }
            guard let image = DocumentRenderer(forStills: true).render(document, store: editor.store, only: id, scale: 1) else { throw fail("picture \(i + 1): \(layer.name) could not be drawn.") }
            return image
        }
        let url = URL(fileURLWithPath: ((p.path ?? "") as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else { throw fail("picture \(i + 1): there is no file at \(p.path ?? "").") }
        // The right way up, whichever way the camera was held.
        let how = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                   kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 2048] as [CFString: Any] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, how) else {
            throw fail("picture \(i + 1): \(url.lastPathComponent) is no picture.")
        }
        return image
    }

    private struct Found: Sendable {
        var pixels: SubjectFinder.Pixels
        var mask: [Float]
        var marks: [SubjectFinder.Mark]

        init?(_ image: CGImage) {
            guard let pixels = SubjectFinder.pixels(image), let mask = SubjectFinder.outline(of: image, pixels) else { return nil }
            (self.pixels, self.mask, marks) = (pixels, mask, SubjectFinder.marks(in: image))
        }
    }

    // MARK: The answer

    private struct Told: Encodable {
        var layer: String
        var name: String
        var part: String?
        var sculpt: Int?
        var triangles: Int
        var detail: Double
        var height: Double
        var symmetric: Bool
        var score: AgentMatchScore
        var seconds: Double
    }

    private static func answer(_ told: Told, _ shown: [ClayWork.Shown], _ editor: EditorState) -> Answer {
        var told = told
        told.name = UUID(uuidString: told.layer).flatMap { editor.document?.layer(id: $0)?.name } ?? ""
        told.seconds = (told.seconds * 10).rounded() / 10
        told.detail = (told.detail * 1e5).rounded() / 1e5
        var out = Answer.json(told)
        if let sheet = sheet(shown), let png = ImageCodec.encode(sheet, format: .png) {
            out.content += [.text("The pictures above, the clay below them, seen the same way in the same light."), .png(png)]
        }
        return out
    }

    /// The pictures in a row over the clay seen like each.
    private static func sheet(_ shown: [ClayWork.Shown]) -> CGImage? {
        let side = ClayReading.side, cell = shown.count > 3 ? 320 : 420
        guard !shown.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: cell * shown.count, height: cell * 2, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        for (i, s) in shown.enumerated() {
            for (bytes, y) in [(s.picture, cell), (s.clay, 0)] {
                guard let data = CGDataProvider(data: Data(bytes) as CFData),
                      let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data, decode: nil,
                                          shouldInterpolate: true, intent: .defaultIntent) else { continue }
                context.draw(image, in: CGRect(x: i * cell, y: y, width: cell, height: cell))
            }
        }
        return context.makeImage()
    }
}
