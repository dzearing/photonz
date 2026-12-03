import CoreGraphics
import Foundation

/// A captured window's own structure: the element frames and labels macOS
/// reported for it at the moment it was captured, mapped into the capture's
/// pixels (top-left origin), kept on the picture layer the capture opens as.
///
/// Pixels alone cannot tell a dark card from the window when the two are three
/// levels apart, cannot see the first letters of a bold heading the ink sweep
/// missed, and cannot tell a command glyph from a letter. The window itself
/// knows all three. So a click on a live window takes its structure along with
/// its picture, and Rebuild as Pieces asks it three things:
///
/// - where the lines of words are (`textLines`, `runs(_:withLines:)`), so a
///   line the sweep cut apart or missed comes out as one run;
/// - what each run says (`words(forRun:among:)`), which the reader uses only
///   when those words fit the ink at least as well as what it read itself;
/// - where the cards are (`cardsToLookFor`), so a card the box sweep could not
///   see is looked for at the frame the window gave.
///
/// Pixels alone when there is no structure: a capture of another app without
/// the Accessibility grant, a dragged region, a file opened from disk.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
public struct ScreenStructure: Codable, Sendable, Equatable, Hashable {

    /// What an element is, as far as taking a screen apart cares.
    public enum Kind: String, Codable, Sendable {
        case window, group, text, control, image, other
    }

    public struct Element: Codable, Sendable, Equatable {
        public var kind: Kind
        /// The role macOS reported (`AXStaticText`, `AXButton`, ...).
        public var role: String
        /// What the element says: a label's value, a button's title. Nil when
        /// it says nothing.
        public var words: String?
        /// In the capture's pixels, top-left origin.
        public var frame: CGRect
        /// How deep in the window's tree it sat; the window is 0.
        public var depth: Int

        public init(kind: Kind, role: String, words: String?, frame: CGRect, depth: Int) {
            self.kind = kind
            self.role = role
            self.words = words
            self.frame = frame
            self.depth = depth
        }
    }

    /// An element as it was read off the window, in global points with a
    /// top-left origin (the window server's space).
    public struct Seen: Sendable {
        public let role: String
        public let words: String?
        public let frame: CGRect
        public let depth: Int

        public init(role: String, words: String?, frame: CGRect, depth: Int) {
            self.role = role
            self.words = words
            self.frame = frame
            self.depth = depth
        }
    }

    /// The app the window belonged to.
    public var app: String
    public var elements: [Element]
    /// The picture the frames are measured in, when the window does not fill
    /// it: a capture saved with its shadow round it is a bigger picture with
    /// the window inset by the margin (`kept(in:forPixelSize:)`). Nil, the
    /// usual case, means the window fills the picture exactly.
    public var pictureSize: CGSize?

    public init(app: String, elements: [Element], pictureSize: CGSize? = nil) {
        self.app = app
        self.elements = elements
        self.pictureSize = pictureSize
    }

    /// The most elements a structure keeps. A window with more than this is a
    /// table or a web page with thousands of rows, and the first few thousand
    /// in tree order are the ones on screen.
    public static let maxElements = 4000

    // Hashing reads the app and the count only: a layer is hashed far more
    // often than it changes, and equal structures always agree on both.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(app)
        hasher.combine(elements.count)
    }

    // MARK: - Mapping

    /// Maps what was read off a window into the pixels of its capture.
    /// `window` is the window's frame in the same space as every `Seen` frame;
    /// `pixelScale` is the capture's pixels per point. Anything clipped to
    /// nothing by the window's edge is dropped.
    public static func mapping(_ seen: [Seen], app: String, window: CGRect,
                               pixelScale: CGFloat) -> ScreenStructure {
        let scale = max(pixelScale, 0.01)
        let bounds = CGRect(x: 0, y: 0, width: window.width * scale, height: window.height * scale)
        var out: [Element] = []
        for item in seen {
            guard out.count < maxElements else { break }
            let local = CGRect(x: (item.frame.minX - window.minX) * scale,
                               y: (item.frame.minY - window.minY) * scale,
                               width: item.frame.width * scale, height: item.frame.height * scale)
            let clipped = local.intersection(bounds)
            guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { continue }
            let words = item.words?.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(Element(kind: kind(ofRole: item.role), role: item.role,
                               words: (words?.isEmpty ?? true) ? nil : words,
                               frame: clipped, depth: item.depth))
        }
        return ScreenStructure(app: app, elements: out)
    }

    public static func kind(ofRole role: String) -> Kind {
        switch role {
        case "AXWindow", "AXSheet", "AXDrawer": return .window
        case "AXStaticText", "AXHeading": return .text
        case "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton",
             "AXSlider", "AXTextField", "AXTextArea", "AXComboBox", "AXIncrementor",
             "AXDisclosureTriangle", "AXLink", "AXSegmentedControl", "AXSwitch",
             "AXToggle", "AXColorWell", "AXSearchField":
            return .control
        case "AXGroup", "AXScrollArea", "AXSplitGroup", "AXToolbar", "AXTabGroup",
             "AXList", "AXTable", "AXOutline", "AXRow", "AXCell", "AXLayoutArea",
             "AXWebArea", "AXRadioGroup", "AXBrowser", "AXGrid", "AXLayoutItem":
            return .group
        case "AXImage": return .image
        default: return .other
        }
    }

    /// The structure a saved layered copy of a capture kept for a picture of
    /// `pixelSize`: the first layer in it carrying one that fits. Nil when the
    /// copy kept none, or kept one for a picture of another size (cropped or
    /// resized since, so its frames point at the wrong pixels).
    ///
    /// A clicked window is saved with its shadow round it: the file is a
    /// bigger picture with the window's own picture inset by the margin. Its
    /// structure then comes back moved in by that margin (and scaled, should
    /// the copy be at another scale than the file), marked as measured in the
    /// whole file so it fits that file and no other.
    public static func kept(in document: PhotonzDocument, forPixelSize pixelSize: CGSize) -> ScreenStructure? {
        for layer in document.layers {
            guard let structure = layer.screenStructure, let ref = layer.imageRef,
                  structure.fits(pixelSize: ref.pixelSize) else { continue }
            if structure.fits(pixelSize: pixelSize) { return structure }
            // Only a plain upright picture lying in the canvas can be mapped.
            let canvas = document.canvasSize
            guard layer.turn3D == nil, layer.transform == .identity, canvas.width > 0, canvas.height > 0,
                  ref.pixelSize.width > 0, ref.pixelSize.height > 0 else { continue }
            let sx = pixelSize.width / canvas.width, sy = pixelSize.height / canvas.height
            guard abs(sx - sy) <= 0.01 * max(sx, sy) else { continue }
            let box = CGRect(x: layer.frame.minX * sx, y: layer.frame.minY * sy,
                             width: layer.frame.width * sx, height: layer.frame.height * sy)
            let kx = box.width / ref.pixelSize.width, ky = box.height / ref.pixelSize.height
            let moved = structure.elements.map { element -> Element in
                var out = element
                out.frame = CGRect(x: box.minX + element.frame.minX * kx, y: box.minY + element.frame.minY * ky,
                                   width: element.frame.width * kx, height: element.frame.height * ky)
                return out
            }
            let mapped = ScreenStructure(app: structure.app, elements: moved, pictureSize: pixelSize)
            if mapped.fits(pixelSize: pixelSize) { return mapped }
        }
        return nil
    }

    /// Whether this structure was taken for a picture of this size: the
    /// window it describes fills it exactly. A picture resized or cropped
    /// since has pixels the frames no longer point at.
    public func fits(pixelSize: CGSize) -> Bool {
        let outer = elements.first { $0.kind == .window }?.frame
            ?? elements.reduce(CGRect.null) { $0.union($1.frame) }
        guard !outer.isNull else { return false }
        if let pictureSize {
            return abs(pictureSize.width - pixelSize.width) <= 1 && abs(pictureSize.height - pixelSize.height) <= 1
                && CGRect(origin: .zero, size: pixelSize).insetBy(dx: -1, dy: -1).contains(outer)
        }
        return abs(outer.minX) <= 1 && abs(outer.minY) <= 1
            && abs(outer.width - pixelSize.width) <= 1 && abs(outer.height - pixelSize.height) <= 1
    }

    // MARK: - Lines of words

    /// Every label that is one line of words: a text element that says
    /// something, on one line, and no taller than about one line of the labels
    /// around it (a paragraph's frame is several lines tall, and a run is one).
    public var textLines: [Element] {
        let said = elements.filter { $0.kind == .text && isOneLine($0.words) }
        guard !said.isEmpty else { return [] }
        let heights = said.map(\.frame.height).sorted()
        let typical = heights[(heights.count - 1) / 2]
        return said.filter { $0.frame.height <= typical * 1.9 }
    }

    /// The lines a window reported, without any the page read.
    public var windowTextLines: [Element] { textLines.filter { $0.role != Self.readRole } }

    /// The lines the page read (`read`, `addingReadLines`), which only ever
    /// add a line, grow one run or take a label off a picture
    /// (`runs(_:withReadLines:)`).
    public var readTextLines: [Element] { textLines.filter { $0.role == Self.readRole } }

    private func isOneLine(_ words: String?) -> Bool {
        guard let words, !words.isEmpty else { return false }
        return !words.contains(where: \.isNewline)
    }

    /// The sweep's runs, corrected by the window's lines of words.
    ///
    /// `lines` are the ink boxes of the window's one-line labels, found in the
    /// capture's pixels. A line no run touches is added as a run. A line whose
    /// runs all sit inside it becomes ONE run spanning them and its ink, which
    /// is how a heading whose first letters the sweep missed, or a label it
    /// cut in two, comes out whole. A line whose run reaches well past it is
    /// left as the sweep had it, and so is any merge that would take in part
    /// of a run that is not the line's.
    public static func runs(_ runs: [CGRect], withLines lines: [CGRect]) -> [CGRect] {
        var out = runs
        for line in lines where line.width >= 1 && line.height >= 1 {
            let reach = line.insetBy(dx: -2, dy: -2)
            let members = out.indices.filter { out[$0].intersects(line) }
            if members.isEmpty {
                guard !out.contains(where: { $0.intersects(reach) }) else { continue }
                out.append(line)
                continue
            }
            let inside = members.allSatisfy { index in
                let run = out[index]
                let shared = run.intersection(reach)
                return !shared.isNull && shared.width * shared.height >= 0.8 * run.width * run.height
            }
            guard inside else {
                if members.count == 1, let parts = labelBeside(out[members[0]], line: line) {
                    out = out.indices.filter { $0 != members[0] }.map { out[$0] } + parts
                }
                continue
            }
            let merged = members.reduce(line) { $0.union(out[$1]) }
            let others = out.indices.filter { !members.contains($0) }
            guard !others.contains(where: { out[$0].intersects(merged) }) else { continue }
            guard members.count > 1 || merged != out[members[0]] else { continue }
            out = others.map { out[$0] } + [merged]
        }
        return out
    }

    /// The sweep's runs, corrected by lines the text recogniser read off the
    /// pixels, which are a weaker witness than a window's own labels: the
    /// recogniser reads a bullet, a chevron and the words after it as one
    /// line, and on a web page whole rows of separate things. So a read line
    /// is added where no run touches it, grows the ONE run inside it (a
    /// heading whose first letters the sweep missed), or takes a label off the
    /// taller picture the sweep joined it to; it never joins two runs.
    public static func runs(_ runs: [CGRect], withReadLines lines: [CGRect]) -> [CGRect] {
        var out = runs
        for line in lines where line.width >= 1 && line.height >= 1 {
            let reach = line.insetBy(dx: -2, dy: -2)
            let members = out.indices.filter { out[$0].intersects(line) }
            if members.isEmpty {
                guard !out.contains(where: { $0.intersects(reach) }) else { continue }
                out.append(line)
                continue
            }
            guard members.count == 1 else { continue }
            let index = members[0]
            let run = out[index]
            let shared = run.intersection(reach)
            if !shared.isNull, shared.width * shared.height >= 0.8 * run.width * run.height {
                // Sideways only: a read line's box can reach down onto the
                // slider or field edge under a label, and those rows are not
                // its words.
                let merged = CGRect(x: min(line.minX, run.minX), y: run.minY,
                                    width: max(line.maxX, run.maxX) - min(line.minX, run.minX),
                                    height: run.height)
                guard merged != run,
                      !out.indices.contains(where: { $0 != index && out[$0].intersects(merged) }) else { continue }
                out[index] = merged
            } else if let parts = labelBeside(run, line: line) {
                out = out.indices.filter { $0 != index }.map { out[$0] } + parts
            }
        }
        return out
    }

    /// A run the sweep made of a label and the taller picture beside it (a
    /// layer row's thumbnail and its name), taken apart: the line on its own,
    /// and whatever the run held to either side of it as a run of its own, so
    /// nothing it claimed goes unclaimed. Nil when the run is not that: the
    /// line is not inside it, the run is not clearly taller than the line, or
    /// nothing of the run sits beside the line.
    static func labelBeside(_ run: CGRect, line: CGRect) -> [CGRect]? {
        // The line lies in the run's rows and starts inside it; it may run
        // on past the run's right edge, where the sweep stopped short of its
        // last letters (the caller has made sure nothing else is there).
        guard line.minY >= run.minY - 2, line.maxY <= run.maxY + 2,
              line.minX >= run.minX - 2, line.minX < run.maxX,
              run.height >= 1.6 * line.height else { return nil }
        let space = max(2, (line.height / 8).rounded())
        let enough = line.height / 2
        var parts = [line]
        let left = line.minX - space - run.minX
        if left >= enough {
            parts.append(CGRect(x: run.minX, y: run.minY, width: left, height: run.height))
        }
        let right = run.maxX - (line.maxX + space)
        // Only a run that reaches PAST the line on the right has anything
        // there to keep.
        if right >= enough {
            parts.append(CGRect(x: line.maxX + space, y: run.minY, width: right, height: run.height))
        }
        return parts.count > 1 ? parts : nil
    }

    // MARK: - Lines the page reads

    /// A line of words the text recogniser read off a picture, in its pixels
    /// with a top-left origin.
    public struct ReadLine: Sendable, Equatable {
        public var frame: CGRect
        public var words: String

        public init(frame: CGRect, words: String) {
            self.frame = frame
            self.words = words
        }
    }

    /// The role a line read off the pixels carries, so it is never mistaken
    /// for something a window said.
    public static let readRole = "PhotonzReadLine"

    /// A structure made of what the page reads, for a picture no window
    /// described: a window filling the picture and one label per line read.
    /// It answers the same two questions a window's own labels do (where the
    /// lines are, what a run says) and sends nobody looking for a card.
    public static func read(_ lines: [ReadLine], pictureSize: CGSize) -> ScreenStructure {
        var elements = [Element(kind: .window, role: readRole, words: nil,
                                frame: CGRect(origin: .zero, size: pictureSize), depth: 0)]
        elements += lines.map(readElement)
        return ScreenStructure(app: "", elements: elements)
    }

    /// This structure with the lines the page reads added where the window
    /// said nothing: a read line on top of a label (or a titled control) the
    /// window reported is dropped, since the window's own words are the
    /// better answer.
    public func addingReadLines(_ lines: [ReadLine]) -> ScreenStructure {
        let said = elements.filter { $0.kind == .text || ($0.kind == .control && $0.words != nil) }.map(\.frame)
        var out = self
        for line in lines {
            let area = line.frame.width * line.frame.height
            guard area > 0 else { continue }
            let covered = said.contains { frame in
                let shared = frame.intersection(line.frame)
                return !shared.isNull && shared.width * shared.height >= 0.5 * area
            }
            if !covered { out.elements.append(Self.readElement(line)) }
        }
        return out
    }

    private static func readElement(_ line: ReadLine) -> Element {
        Element(kind: .text, role: readRole, words: line.words, frame: line.frame, depth: 1)
    }

    /// The words the window said for this run, or nil when it said nothing
    /// that is plainly this run's.
    ///
    /// A run takes a label's words when its middle is inside the label, no
    /// other run's middle is, and (for a label, whose frame hugs its words) it
    /// is at least six tenths of the label's width. A control's title goes to
    /// the one run inside the control. The reader still checks the words
    /// against the ink before using them.
    public func words(forRun run: CGRect, among runs: [CGRect]) -> String? {
        let middle = CGPoint(x: run.midX, y: run.midY)
        var best: (area: CGFloat, words: String)?
        for element in elements where element.kind == .text || element.kind == .control {
            guard let words = element.words, isOneLine(words) else { continue }
            let reach = element.frame.insetBy(dx: -2, dy: -2)
            guard reach.contains(middle) else { continue }
            let alone = !runs.contains { other in
                other != run && reach.contains(CGPoint(x: other.midX, y: other.midY))
            }
            guard alone else { continue }
            if element.kind == .text, run.width < 0.6 * element.frame.width { continue }
            let area = element.frame.width * element.frame.height
            if best == nil || area < (best?.area ?? .infinity) { best = (area, words) }
        }
        return best?.words
    }

    // MARK: - Cards

    /// Groups the window reported that no box the sweep found stands for:
    /// places to look for a card. Big enough to be one, smaller than most of
    /// the window (a layout that fills it is not a card), one per frame,
    /// biggest first.
    public func cardsToLookFor(in size: CGSize, notAlready found: [CGRect]) -> [CGRect] {
        // Measured against the window, not the picture: a capture saved with
        // its shadow round it is bigger than the window, and the window's own
        // content area must still read as the window, never as a card.
        let window = elements.first { $0.kind == .window }?.frame
        let whole = window.map { $0.size } ?? size
        let area = whole.width * whole.height
        guard area > 0 else { return [] }
        let side = max(24, 0.03 * min(size.width, size.height))
        var out: [CGRect] = []
        let groups = elements.filter { $0.kind == .group }.map(\.frame)
            .sorted { $0.width * $0.height > $1.width * $1.height }
        for frame in groups {
            let own = frame.width * frame.height
            guard frame.width >= side, frame.height >= side,
                  own >= 0.004 * area, own <= 0.85 * area else { continue }
            guard !found.contains(where: { Self.overlap($0, frame) >= 0.8 }),
                  !out.contains(where: { Self.overlap($0, frame) >= 0.9 }) else { continue }
            out.append(frame)
        }
        return out
    }

    // MARK: - How well pieces line up with it

    public struct LineUp: Sendable, Equatable {
        /// Labels, controls and images the structure holds.
        public let leaves: Int
        /// Their mean best overlap (intersection over union) with any piece.
        public let meanOverlap: Double
        /// How many of them a piece overlaps by at least half.
        public let matched: Int
    }

    /// How closely a set of pieces lines up with the window's own elements.
    public static func lineUp(of pieces: [CGRect], against structure: ScreenStructure) -> LineUp {
        let leaves = structure.elements.filter {
            ($0.kind == .text || $0.kind == .control || $0.kind == .image)
                && $0.frame.width * $0.frame.height >= 16
        }
        guard !leaves.isEmpty else { return LineUp(leaves: 0, meanOverlap: 0, matched: 0) }
        var total = 0.0
        var matched = 0
        for leaf in leaves {
            let best = pieces.map { overlap($0, leaf.frame) }.max() ?? 0
            total += best
            if best >= 0.5 { matched += 1 }
        }
        return LineUp(leaves: leaves.count, meanOverlap: total / Double(leaves.count), matched: matched)
    }

    /// Intersection over union.
    public static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let shared = a.intersection(b)
        guard !shared.isNull else { return 0 }
        let inter = Double(shared.width * shared.height)
        let union = Double(a.width * a.height + b.width * b.height) - inter
        return union > 0 ? inter / union : 0
    }
}
