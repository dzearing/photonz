import Foundation

// MARK: - Saying why, as it happens
//
// A tool that cannot do what is asked of it says so in a few words while it is
// being asked: under a drag or a typed size the kernel turns down, and on a
// press that starts nothing. Until 2026-12-25 the readout went on counting
// over a model that stood still, and a click on a cylinder's side was met with
// silence. `refusal` is what the view shows, for as long as it is true.

/// A press that started nothing.
struct ModelerRefusedPress: Hashable, Sendable {
    /// The face it was on; the words go when the pointer leaves it.
    var face: Int?
    /// The size being typed for it: no letter of it is a tool's.
    var typed = ""
}

extension ModelerSession {

    /// The face Push Pull or Offset would start on, lit before the press:
    /// a flat one, for they do nothing with a curved one.
    public var litFace: Int? {
        guard [.pushPull, .offset].contains(tool), draft == nil else { return nil }
        // Offset works on what is picked, wherever the press lands.
        if tool == .offset, let source = body.offsetSource(for: worked) { return source.face }
        return hover?.plane == nil ? nil : hover?.face
    }

    /// What a press would take with nothing picked: Bevel the edge, round or
    /// face's edges it would soften, Move, Rotate and Scale the edge or face.
    mutating func noteWouldTake(_ ray: ModelerRay) {
        guard draft == nil, ask == nil, cagePull == nil, [.bevel, .move, .rotate, .scale].contains(tool), picks.isEmpty,
              cagePick == nil, skinPick == nil, body.faces.count <= Self.facesWorkedInTheKey else {
            (wouldTake, wouldTakeFace) = ([], nil)
            return
        }
        guard tool == .bevel else {
            wouldTake = under(ray).map { [$0] } ?? []
            return
        }
        // A face's edges are the same all over it.
        let onLine = picker.edge(along: ray, throughFaces: seesThrough) != nil || picker.softEdge(along: ray) != nil
        let face = onLine ? nil : hover?.face
        if let face, face == wouldTakeFace { return }
        wouldTakeFace = face
        wouldTake = (bevelEdges(under: ray)?.edges ?? []).map { .edge($0) }
    }

    /// `found` as a hint, without the words On Face where it has run off
    /// `face`.
    func onlyIfOn(_ face: Int?, _ found: ModelerInference) -> ModelerInference {
        guard found.kind == .onFace, let face, case .plane(let plane)? = body.faces[face]?.surface,
              let outline = body.outline(of: face, detail: .standard) else { return found }
        guard !ModelerTriangulate.contains(outline.map(plane.local), plane.local(found.point), strictly: false) else { return found }
        var off = found
        off.kind = .grid
        return off
    }

    /// Why the kernel turns `steps` down, in the words the view uses; nil
    /// when it does not.
    func refusalWords(_ steps: [ModelerStep]) -> String? {
        var trial = body
        do {
            try trial.run(steps)
            return nil
        } catch let failure as ModelerStepFailure {
            guard let reason = failure.reason else { return Self.cannot }
            return Self.label(for: reason, of: steps.indices.contains(failure.step - 1) ? steps[failure.step - 1] : steps.last)
        } catch {
            return Self.cannot
        }
    }

    /// What there is to say when the kernel gives no reason.
    public static let cannot = "Can't do that here"

    /// Offset as it is drawn: whether it would land. On a big model only
    /// where the copy would lie is looked at, which is quick; the rest is
    /// left to Return, as a size typed is (`facesWorkedAtOnce`).
    mutating func noteOffsetRefusal(_ face: Int, by d: Double, round: Bool, outline: [Vec3]?) {
        refusal = nil
        guard abs(d) > ModelerBody.tolerance * 100 else { return }
        let radius = round ? cornerRadius : nil
        let step = offsetHole > 0 ? ModelerStep.offsetHole(.id(face), hole: offsetHole, by: d, round: round, radius: radius)
            : .offset(.id(face), by: d, round: round, radius: radius)
        guard body.faces.count > facesWorkedAtOnce else {
            refusal = refusalWords([step])
            return
        }
        guard let outline, let first = outline.first else {
            refusal = Self.label(for: .tooFewCorners, of: step)
            return
        }
        guard d > 0 else { return }
        if offsetGround?.face != face || offsetGround?.hole != offsetHole {
            offsetGround = (face, offsetHole, body.offsetGround(face, hole: offsetHole))
        }
        guard let ground = offsetGround?.ground else { return }
        let ring = outline.count > 1 && outline.last == first ? Array(outline.dropLast()) : outline
        refusal = body.offsetStop(ring, on: ground, soft: picker.soft).map { Self.label(for: .cannotOffset($0), of: step) }
    }

    // MARK: A press that started nothing

    mutating func forgetRefusedPress() {
        guard refusedPress != nil else { return }
        refusedPress = nil
        refusal = nil
    }

    /// After a press that handed nothing back: says what the tool wants when
    /// it started nothing either.
    mutating func noteRefusedPress(_ ray: ModelerRay) {
        guard draft == nil, ask == nil, cagePull == nil, measured == nil, let words = refusedPressWords(ray) else { return }
        refusal = words
        refusedPress = ModelerRefusedPress(face: hover?.face)
    }

    private func refusedPressWords(_ ray: ModelerRay) -> String? {
        let curved = hover != nil && hover?.plane == nil
        switch tool {
        case .pushPull, .offset, .protractor: return curved ? "Click a flat face" : nil
        case .followPath: return curved && followProfile == nil ? "Click a flat face" : nil
        case .rectangle, .circle, .path, .helix, .pen, .line: return curved ? "Draw on a flat face" : nil
        case .bevel:
            // Nothing under the pointer at all is a click on empty space.
            guard hover?.face != nil || picker.edge(along: ray, throughFaces: seesThrough) != nil else { return nil }
            return "Curved edges can't be rounded"
        case .scale: return !picks.isEmpty || under(ray) != nil ? "Grab it away from its middle" : nil
        default: return nil
        }
    }

    /// A size typed after a press that started nothing goes nowhere: without
    /// this "100mm" would change the pick mode and take up Move.
    mutating func typesForRefusedPress(_ ch: Character) -> Bool {
        guard draft == nil, let typed = refusedPress?.typed else { return false }
        let more = typed + ch.lowercased()
        if ch.isNumber || ".-".contains(ch) || (typed.last?.isNumber == true && ch == " ") {
            refusedPress?.typed = more
            return true
        }
        // Letters while they still spell a unit; the next is a tool's.
        let unit = String(more.drop { !$0.isLetter })
        guard !typed.isEmpty, ["mm", "cm", "km", "in", "ft"].contains(where: { $0.hasPrefix(unit) }) else { return false }
        refusedPress?.typed = more
        return true
    }
}
