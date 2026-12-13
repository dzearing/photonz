import CoreGraphics
import Foundation

// Words meant to be read are always in focus
// (task words-meant-to-be-read-are-always-in-focus-lens).
//
// Focus, depth of field and the camera's smear are for softening what the
// viewer should not dwell on; they never fall on a line the viewer is
// reading. The Lamplighter pass 8 final (2026-12-13) shipped its pane words
// with 8 to 9 pixel edges and its closing link at 5.6, against 1.6 to 2.4 for
// the same words with the lens off: the lens was wide open at f/1.2 and its
// focus keyed to distances the moving camera never matched. The user: "You
// can use focal effects to diminish and/or highlight things ... but you can
// never do that on critical things a user should be able to read!"
//
// So the frame is drawn the way a focus puller works a shot with words in it:
// while a line is being read the focus is on it (on all of them, stopping the
// lens down only as far as that takes where two stand at different depths),
// and the shutter is short enough that a glide past them does not smear
// them. What decides "being read" is the drawn moment itself: a line of type
// (or a picture marked to be read) that is on, at least partly opaque, partly
// in frame, and past the first letters of its entrance. How much it counts
// rises with each of those, so the focus eases onto words as they fade or
// type in and lets go as they leave, never jumping a frame. Words that are
// already sharp where the lens is pointed pull nothing, so a shot already
// focused on them is drawn exactly as keyed. A layer marked
// `meantToBeRead = false` is left to the lens: blurred type as texture stays
// available.
//
// Pro tools reach the same place by hand (After Effects' Link Focus Distance
// to Layer, Cinema 4D's focus object, a focus puller on set); here it is the
// default, so no reel can ship a soft line by forgetting to key a pull.

/// A line of words being read in a drawn moment.
public struct WordsBeingRead: Hashable, Sendable {
    /// The layer whose words they are.
    public var id: UUID
    /// Where the lens sees them: their depth toward the viewer, in document
    /// points (the face's, for words on a solid).
    public var depth: Double
    /// How fully they are being read, 0 to 1: how opaque, how far into the
    /// frame and how far into their entrance.
    public var weight: Double
}

extension Layer {
    /// Whether this layer's words are meant to be read: as said
    /// (`meantToBeRead`), else true for a line of type with letters in it and
    /// false for anything else.
    public var readsAsWords: Bool {
        if let said = meantToBeRead { return said }
        if case .text(let words) = content {
            return words.string.contains { !$0.isWhitespace && !$0.isNewline }
        }
        return false
    }
}

extension PhotonzDocument {

    /// The widest blur circle a line being read is drawn with, in pixels
    /// across a 1080 frame: under a pixel, which nobody sees.
    public static let readingBlur: Double = 1.0
    /// The farthest the camera's move may smear the frame while a line is
    /// being read, in pixels at 1080: a 180 degree shutter on a glide carried
    /// the Lamplighter pane words 1 px wider than drawn still.
    public static let readingSmear: CGFloat = 1.5
    /// How long a typed or revealed line takes to count fully, from its first
    /// letter: the focus eases onto it over this.
    public static let readingEntranceMS = 500

    /// The lines being read in this drawn moment (`drawn(atTimeMS:)`).
    public func wordsBeingRead() -> [WordsBeingRead] {
        // Who holds a face's words: they are seen where the solid stands.
        var hosts: [UUID: UUID] = [:]
        var seen: [UUID: Double] = [:]
        func walk(_ list: [Layer], opacity: Double, visible: Bool) {
            for layer in list {
                let shows = visible && layer.isVisible
                let strength = shows ? opacity * layer.style.opacity : 0
                seen[layer.id] = strength
                if let model = layer.model, let screens = model.screens {
                    for screen in screens where model.face(named: screen.material) != nil
                        || model.materials.contains(screen.material) {
                        hosts[screen.source] = layer.id
                    }
                }
                if !layer.children.isEmpty { walk(layer.children, opacity: strength, visible: shows) }
            }
        }
        walk(layers, opacity: 1, visible: true)
        let frame = CGRect(origin: .zero, size: canvasSize)
        var found: [WordsBeingRead] = []
        for layer in flattenedLayers where layer.readsAsWords {
            let host = hosts[layer.id] ?? layer.id
            var strength = seen[host] ?? 0
            if host != layer.id { strength *= layer.style.opacity }
            guard strength > 0, let depth = focusDepth(of: host) else { continue }
            // In frame: the share of where it is seen that the frame shows.
            var inFrame = 1.0
            if let box = seenBox(of: host), box.width > 0, box.height > 0 {
                let within = box.intersection(frame)
                inFrame = within.isNull ? 0 : Double(within.width * within.height / (box.width * box.height))
            }
            // Into its entrance: from its first letter, over half a second.
            var entered = 1.0
            if case .text(let words) = layer.content, words.reveal != nil, let elapsed = words.revealElapsedMS {
                entered = Self.smooth(Double(elapsed) / Double(Self.readingEntranceMS))
            }
            let weight = Self.smooth(strength) * Self.smooth(inFrame * 4) * entered
            guard weight > 1e-4 else { continue }
            found.append(WordsBeingRead(id: layer.id, depth: depth, weight: min(1, weight)))
        }
        return found
    }

    /// This drawn moment with its camera keeping every line being read in
    /// focus and unsmeared (see the top of this file). Unchanged where no
    /// line is being read, or where every one already is.
    public func keepingWordsSharp() -> PhotonzDocument {
        guard let camera, camera.lens?.aperture != nil || (camera.focus?.amount ?? 0) > 0
                || camera.frameSmear != nil else { return self }
        let read = wordsBeingRead()
        guard !read.isEmpty else { return self }
        var kept = camera
        if let lens = camera.lens, let n = lens.aperture {
            kept = Self.lensKeeping(read, camera: camera, aperture: n, canvas: canvasSize,
                                    followed: lens.follow.flatMap { focusDepth(of: $0) })
        } else if let focus = camera.focus, focus.amount > 0 {
            kept.focus = Self.focusKeeping(read, focus: focus, canvas: canvasSize)
        }
        if let smear = camera.frameSmear {
            let most = Self.readingSmear * canvasSize.height / 1080
            let reading = read.map(\.weight).max() ?? 0
            if smear.span > most, reading > 0 {
                let full = Double(most / smear.span)
                kept.frameSmear = smear.shortened(by: CGFloat(1 + (full - 1) * reading))
            }
        }
        guard kept != camera else { return self }
        var moved = self
        moved.camera = kept
        return moved
    }

    /// A smooth step from 0 to 1 as `x` goes from 0 to 1.
    static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The lens with its focus on the lines that need it and stopped down
    /// as far as holding every line takes.
    static func lensKeeping(_ read: [WordsBeingRead], camera: SceneCamera, aperture n: Double, canvas: CGSize,
                            followed: Double?) -> SceneCamera {
        let f = camera.focalLength
        let zoom = max(camera.zoom, SceneCamera.narrowestZoom) / 100
        let focus = followed.map { camera.distance(ofDepth: $0, canvas: canvas) } ?? camera.focusDistance(canvas: canvas)
        guard focus > f / 1000 else { return camera }
        func blur(_ subject: Double, focus: Double, aperture: Double) -> Double {
            CameraLens.blurDiameter(focalLength: f, aperture: aperture, focus: focus, subject: subject,
                                    frameHeight: 1080, zoom: zoom)
        }
        let lines = read.compactMap { line -> (distance: Double, weight: Double)? in
            let d = camera.distance(ofDepth: line.depth, canvas: canvas)
            return d > f / 1000 ? (d, line.weight) : nil
        }
        guard !lines.isEmpty else { return camera }
        // How much each line pulls the focus: none while it is sharp where
        // the lens points, all of it once it is twice too soft.
        let pulls = lines.map { line in
            line.weight * smooth(blur(line.distance, focus: focus, aperture: n) / readingBlur - 1)
        }
        let pull = pulls.max() ?? 0
        var held = focus
        if pull > 0 {
            // Where they stand, in dioptres, which is how depth of field is
            // shared either side of the focus.
            let total = pulls.reduce(0, +)
            let words = zip(lines, pulls).reduce(0) { $0 + $1.1 / $1.0.distance } / total
            held = 1 / ((1 - pull) / focus + pull * words)
        }
        // Then as far down as every line needs, each as much as it counts.
        var stopped = n
        for line in lines {
            let open = blur(line.distance, focus: held, aperture: 1)
            let needed = min(max(open / readingBlur, n), CameraLens.apertures.upperBound)
            stopped = max(stopped, n + (needed - n) * line.weight)
        }
        guard pull > 0 || stopped > n + 1e-9 else { return camera }
        return camera.withLens { lens in
            lens.follow = nil
            lens.focusDistance = CameraLens.clampFocus(held)
            lens.aperture = CameraLens.clampAperture(stopped)
        }
    }

    /// The canvas's own depth of field (no lens) moved onto the lines that
    /// need it and narrowed as far as holding every line takes.
    static func focusKeeping(_ read: [WordsBeingRead], focus: CameraFocus, canvas: CGSize) -> CameraFocus {
        let limit = readingBlur * SceneCamera.discSoftness * Double(canvas.height) / 1080
        let pulls = read.map { $0.weight * smooth(focus.blurRadius(atDepth: $0.depth) / limit - 1) }
        let pull = pulls.max() ?? 0
        var kept = focus
        if pull > 0 {
            let total = pulls.reduce(0, +)
            let words = zip(read, pulls).reduce(0) { $0 + $1.1 * $1.0.depth } / total
            kept.depth = focus.depth + (words - focus.depth) * pull
        }
        for line in read {
            let away = abs(line.depth - kept.depth)
            guard away > 0 else { continue }
            let needed = min(kept.amount, limit * 100 / away)
            kept.amount = min(kept.amount, focus.amount + (needed - focus.amount) * line.weight)
        }
        return kept
    }
}

extension MotionSmear {
    /// The same smear with the shutter open for `share` of the time: every
    /// place it is drawn at that much nearer where the frame is now.
    public func shortened(by share: CGFloat) -> MotionSmear {
        let k = min(max(share, 0), 1)
        let near = samples.map { t in
            CGAffineTransform(a: 1 + (t.a - 1) * k, b: t.b * k, c: t.c * k, d: 1 + (t.d - 1) * k,
                              tx: t.tx * k, ty: t.ty * k)
        }
        return MotionSmear(samples: near, span: span * k)
    }
}
