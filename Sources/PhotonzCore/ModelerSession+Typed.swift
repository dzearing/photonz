import Foundation

// MARK: - A size typed while something is being drawn
//
// The shape follows the number as it is typed, so the outline and the label
// beside it never disagree. What the pointer drew is kept to one side
// (`ModelerPointed`) and every character works the shape out again from that
// and the whole number: a plain number keeps the way the pointer was going, a
// number taken back gives the shape back, and nothing drifts.
//
// What is drawn is the very steps Return hands back, run on a copy of the
// body, so what is seen is what lands. Steps the kernel turns down are drawn
// as no result at all (grey where there is an outline to show) and are still
// handed back by Return, for the view to say why.

/// What was being drawn when the first character was typed.
struct ModelerPointed: Sendable {
    var draft: ModelerDraft?
    var cagePull: ModelerCagePull?
    var preview: ModelerBody?
    var inference: ModelerInference?
    var offsetCorner: ModelerOffsetCorner?
    var refusal: String?
    /// The pointer has moved since.
    var moved = false

    init(_ s: ModelerSession) {
        draft = s.draft
        cagePull = s.cagePull
        preview = s.preview
        inference = s.inference
        offsetCorner = s.offsetCorner
        refusal = s.refusal
    }
}

extension ModelerSession {

    // MARK: Big models, worked out off the keys

    /// The most faces a size is worked out on in the key press itself: up to
    /// here a character costs a few milliseconds, on 20,000 it is up to 0.3 s.
    static let facesWorkedInTheKey = 1_000

    /// The most faces a row of copies is drawn with before Return: a count
    /// typed on a big model can ask for millions.
    static let mostFacesInARow = 60_000

    /// The number of the size still to be worked out (`workedTyped`): set
    /// only where the view asked for that (`worksTypedAhead`) and the model
    /// is big. What was drawn before stays until it is.
    public var typedToWork: Int? { owesTyped ? typedStamp : nil }

    /// This session with its typed size worked out: what the view runs off
    /// the main thread, then hands to `takeWorked`.
    public func workedTyped() -> ModelerSession {
        var out = self
        out.settleTyped()
        return out
    }

    /// Shows what `done` worked out for the size numbered `stamp`; false, and
    /// nothing changed, when another has been typed since.
    @discardableResult
    public mutating func takeWorked(_ done: ModelerSession, _ stamp: Int) -> Bool {
        guard typedToWork == stamp, done.typed == typed else { return false }
        draft = done.draft
        cagePull = done.cagePull
        preview = done.preview
        inference = done.inference
        refusedSteps = done.refusedSteps
        refusal = done.refusal
        typedMost = done.typedMost
        typedReads = done.typedReads
        owesTyped = false
        return true
    }

    /// Works out here and now a size that was left for later: Return and a
    /// click land what the number says, however fast they follow it.
    mutating func settleTyped() {
        guard owesTyped else { return }
        let ahead = worksTypedAhead
        worksTypedAhead = false
        retype()
        worksTypedAhead = ahead
    }

    /// Whether `text` is left for later. A row is as big as all its copies.
    private func leavesForLater(_ text: String) -> Bool {
        guard worksTypedAhead else { return false }
        let copies = takesArrayCount ? Self.array(text)?.0 ?? 1 : 1
        return body.faces.count * copies > facesWorkedAtOnce
    }

    /// The size typed so far is one the tool will refuse.
    public var typedIsRefused: Bool { refusedSteps != nil }

    // MARK: The keys

    /// Characters that go to a size while something is being drawn.
    static let sizeCharacters = Set("0123456789.,-+x×*mcikftn'\" /:°")

    /// A character typed. True when it went to the size being typed; false
    /// when nothing is being drawn, so the key is the app's (a tool's letter).
    public mutating func type(_ ch: Character) -> Bool {
        if typesForRefusedPress(ch) { return true }
        guard draft != nil || cageCommandUnderWay || takesArrayCount || takesResizeLength, let lower = ch.lowercased().first,
              Self.sizeCharacters.contains(lower) || (lower == "s" && isBevelling) else { return false }
        // The pen takes no sizes: its points are placed by hand.
        if case .pen? = draft { return false }
        // An s only after a number: 3s, a bevel's steps.
        if lower == "s", typed.isEmpty { return false }
        if typed.isEmpty, ch == " " { return true }
        if typed.isEmpty { pointed = ModelerPointed(self) }
        typed.append(ch)
        retype()
        return true
    }

    public mutating func deleteTyped() {
        if typed.count > 1 {
            typed.removeLast()
            retype()
        } else if !typed.isEmpty {
            dropTyped()
        }
    }

    /// The number goes, and the shape is the pointer's again, wherever that
    /// has gone meanwhile.
    mutating func dropTyped() {
        let was = pointed
        if let was { giveBack(was) }
        typed = ""
        if was?.moved == true, let followed { follow(followed) }
        refreshAsk()
    }

    private mutating func giveBack(_ was: ModelerPointed) {
        draft = was.draft
        cagePull = was.cagePull
        preview = was.preview
        inference = was.inference
        offsetCorner = was.offsetCorner
        refusedSteps = nil
        refusal = was.refusal
        typedMost = nil
    }

    // MARK: Drawing it

    /// The shape at the size typed. While the number does not read yet (2,
    /// or a minus sign alone) it is the last one that did.
    mutating func retype() {
        if ask != nil { return refreshAsk() }
        guard !typed.isEmpty, cageLoopCut == nil, let was = pointed else { return }
        typedStamp &+= 1
        var text = typed
        while !text.isEmpty, !take(text, from: was) { text.removeLast() }
        if text.isEmpty {
            giveBack(was)
            owesTyped = false
        }
        typedReads = text == typed
    }

    /// Draws what was under way at the size `text` says; false when it does
    /// not read as one.
    private mutating func take(_ text: String, from was: ModelerPointed) -> Bool {
        owesTyped = leavesForLater(text)
        if takesResizeLength {
            guard let k = resizeFactor(text) else { return false }
            show(abs(k - 1) > 1e-9 ? [.resize(by: k)] : nil)
            return true
        }
        if takesArrayCount {
            guard let steps = arraySteps(text) else { return false }
            if body.faces.count * (Self.array(text)?.0 ?? 1) > Self.mostFacesInARow {
                owesTyped = false
                (preview, refusedSteps, typedMost) = (nil, nil, nil)
                return true
            }
            show(steps)
            return true
        }
        if var pull = was.cagePull {
            guard let amount = typedAmount(text, of: pull) else { return false }
            pull.amount = amount
            cagePull = pull
            show(pull.isNothing ? nil : [.cage(pull.cage, pull.change)])
            return true
        }
        guard let base = was.draft, var sized = sized(base, to: text) else { return false }
        if owesTyped {
            // The outline drawn stays until the one at this size is found.
            if case .offset(let face, let plane, let d, let round, _, let to) = sized, case .offset(_, _, _, _, let drawn, _)? = draft {
                sized = .offset(face: face, plane: plane, distance: d, round: round, outline: drawn, to: to)
            }
            draft = sized
            inference = hint(for: sized, was.inference)
            return true
        }
        draft = sized
        inference = hint(for: sized, was.inference)
        switch sized {
        case .offset(let face, let plane, let d, let round, _, let to):
            drawOffset(face: face, plane: plane, by: d, round: round, to: to)
        case .bevel(var d):
            d.largest = largestBevel(d)
            d.reachItsSize()
            draft = .bevel(d)
        default: break
        }
        var trial = self
        trial.typed = ""
        let steps = trial.landDraft()
        guard case .pull(let face, let anchor, let normal, let d) = sized, abs(d) > ModelerBody.tolerance * 100 else {
            show(steps)
            typedMost = isBevelling ? bevelHeldAt : nil
            return true
        }
        guard case .pushPull(_, let went, _)? = steps?.first else {
            // Nowhere to go at all: the push itself, for its reason.
            show([.pushPull(.id(face), by: d, newFace: copyFace)])
            return true
        }
        show(steps)
        if abs(went - d) > ModelerBody.tolerance {
            // Stopped by something: drawn, and said, where it stops.
            draft = .pull(face: face, anchor: anchor, normal: normal, distance: went)
            typedMost = abs(went)
        }
        return true
    }

    /// `steps` tried on a copy of the body: what they make is the preview of
    /// a tool that shows the body changed.
    private mutating func show(_ steps: [ModelerStep]?) {
        if owesTyped { return }
        preview = nil
        refusedSteps = nil
        refusal = nil
        typedMost = nil
        guard let steps else { return }
        var trial = body
        if (try? trial.run(steps)) != nil {
            preview = showsTheBody ? trial : nil
            return
        }
        refusedSteps = steps
        refusal = refusalWords(steps)
        // No copy to show where none can be made.
        if case .offset(let face, let plane, let d, let round, _, let to)? = draft {
            draft = .offset(face: face, plane: plane, distance: d, round: round, outline: [], to: to)
        }
    }

    /// Whether what is under way is seen as the body changed, rather than as
    /// an outline on it.
    private var showsTheBody: Bool {
        switch draft {
        case .pull?, .bevel?, .shell?, .move?, .rotate?, .scale?, .reshape?, nil: true
        default: false
        }
    }

    private var bevelHeldAt: Double? {
        if case .bevel(let d)? = draft { return d.largest }
        return nil
    }

    /// `base` at the size `text` says, kept going the way it was going; nil
    /// when it does not read as one for that tool.
    private func sized(_ base: ModelerDraft, to text: String) -> ModelerDraft? {
        let plain = text.trimmingCharacters(in: .whitespaces)
        switch base {
        case .pen:
            return nil
        case .divide(let edge, _, let to):
            guard let n = Int(plain), n >= 2, n <= 1_000 else { return nil }
            return .divide(edge: edge, count: n, to: to)
        case .bevel(var d):
            guard let steps = Self.bevelSteps(plain) else { break }
            d.softening.segments = steps
            return .bevel(d)
        case .protractor(let plane, let centre, let from, let to), .rotate(let plane, let centre, let from, let to):
            // An angle (45) or a slope (1:2), the way the pointer swung; a
            // minus sign, the other way.
            guard let from, var deg = ModelerAngle.degrees(text) else { return nil }
            if (base.protractorAngle ?? 0) < 0 { deg = -deg }
            let far = (to - centre).length, reach = far > 1e-6 ? far : 1
            let at = centre + ModelerProtractor.direction(base: from, plane: plane, degrees: deg) * reach
            if case .rotate = base { return .rotate(plane: plane, centre: centre, base: from, to: at) }
            return .protractor(plane: plane, centre: centre, base: from, to: at)
        case .scale(let anchor, let grab, _):
            let parts = text.replacingOccurrences(of: ";", with: ",").split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let n = parts.compactMap(ModelerTyped.amount)
            guard n.count == parts.count, n.allSatisfy({ $0 > 0 }) else { return nil }
            switch n.count {
            case 1: return .scale(anchor: anchor, grab: grab, factors: Vec3(n[0], n[0], n[0]))
            // Red, green, blue: x, depth (z), up (y).
            case 3: return .scale(anchor: anchor, grab: grab, factors: Vec3(n[0], n[2], n[1]))
            default: return nil
            }
        case .helix:
            // A length (the radius, then the rise), then the turns: a count,
            // not a length, so it is read as a plain number.
            let parts = text.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let size = parts.first.flatMap({ units.values($0)?.first }) else { return nil }
            guard parts.count > 1, !parts[1].isEmpty else { return base.sized([size]) }
            guard let turns = Double(parts[1]), abs(turns) <= Self.mostTurns else { return nil }
            return base.sized([size, turns])
        case .offset(let face, let plane, 0, let round, let outline, let to) where offsetHole > 0:
            // Round a hole there is only outward.
            return units.values(text)?.first.map {
                .offset(face: face, plane: plane, distance: $0, round: round, outline: outline, to: to)
            }
        default:
            break
        }
        return units.values(text).map(held(base).sized)
    }

    /// The most turns a typed helix winds.
    static let mostTurns = 1_000.0

    /// "3s", a bevel's steps.
    static func bevelSteps(_ text: String) -> Int? {
        guard text.lowercased().hasSuffix("s"), let n = Int(text.dropLast().trimmingCharacters(in: .whitespaces)),
              n >= 1, n <= 64 else { return nil }
        return n
    }

    /// `base` along the direction held, the way the pointer went along it: an
    /// arrow key may have been pressed with the pointer still.
    private func held(_ base: ModelerDraft) -> ModelerDraft {
        guard let lock else { return base }
        func along(_ from: Vec3, _ to: Vec3) -> Vec3 {
            from + lock.direction * ((to - from).dot(lock.direction) < 0 ? -1 : 1)
        }
        switch base {
        case .move(let grab, let plane, let to):
            return .move(grab: grab, plane: plane, to: along(grab, to))
        case .line(let face, let plane, let points, let to):
            return points.last.map { .line(face: face, plane: plane, points: points, to: along($0, to)) } ?? base
        case .path(let face, let normal, let points, let to):
            return points.last.map { .path(face: face, normal: normal, points: points, to: along($0, to)) } ?? base
        case .reshape(let id, let k, let plane, let from, let to):
            return .reshape(sweep: id, anchor: k, plane: plane, from: from, to: along(from, to))
        default:
            return base
        }
    }

    /// The direction it runs along, still shown, to where the number puts it;
    /// what the pointer had landed on is not where the shape is any more.
    private func hint(for sized: ModelerDraft, _ was: ModelerInference?) -> ModelerInference? {
        let run: (from: Vec3?, to: Vec3) = switch sized {
        case .line(_, _, let points, let to), .path(_, _, let points, let to): (points.last, to)
        case .move(let from, _, let to), .reshape(_, _, _, let from, let to): (from, to)
        default: (nil, .zero)
        }
        guard let from = run.from, (run.to - from).length > 1e-9, let guide = lock?.guide ?? was?.guide else { return nil }
        return ModelerInference(point: run.to, kind: .grid, guide: guide, from: from, locked: lock != nil)
    }

    // MARK: Landing it

    /// What a click or Return makes of the draft as it stands.
    mutating func landDraft() -> [ModelerStep]? {
        switch draft {
        case .line?: click()
        case .path?: clickPath()
        case .helix?: clickHelix()
        case .reshape?: commitReshape()
        default: commit()
        }
    }

    /// Return with a size typed: what is drawn lands. A number that does not
    /// read lands nothing, and the shape is the pointer's again.
    mutating func enterTyped() -> [ModelerStep]? {
        if typeBevelSteps() { return nil }
        settleTyped()
        guard typedReads else {
            dropTyped()
            return nil
        }
        if let refusedSteps {
            // For the view to say why.
            cancel()
            return refusedSteps
        }
        if takesResizeLength {
            let k = resizeFactor(typed) ?? 1
            dropTyped()
            measured = nil
            return abs(k - 1) > 1e-9 ? [.resize(by: k)] : nil
        }
        if takesArrayCount {
            let steps = arraySteps(typed)
            dropTyped()
            lastCopy = nil
            return steps?.isEmpty == false ? steps : nil
        }
        if cagePull != nil {
            typed = ""
            return commitCagePull()
        }
        let was = pointed, sized = draft
        // A move of nothing is not one: it is still under way.
        if case .move? = draft, draftMotion == nil {
            dropTyped()
            return nil
        }
        typed = ""
        let steps = landDraft()
        // A size of nothing landed nothing.
        if steps == nil, draft != nil, draft == sized, let was { giveBack(was) }
        return steps
    }

    /// A press or a release with a size typed. True when the size was the
    /// answer (`steps` is what it lands); false when the pointer carries on,
    /// the number given up: a row or a length nobody pressed Return on, or a
    /// protractor with no base for an angle to be read from.
    mutating func pressTyped() -> (landed: Bool, steps: [ModelerStep]?) {
        guard !typed.isEmpty, ask == nil, cageLoopCut == nil else { return (false, nil) }
        switch draft {
        case .protractor(_, _, nil, _)?, .rotate(_, _, nil, _)?:
            dropTyped()
            return (false, nil)
        case nil where cagePull == nil:
            dropTyped()
            return (false, nil)
        default:
            // A bevel's steps typed are kept, and the click lands it.
            return typeBevelSteps() ? (false, nil) : (true, enterTyped())
        }
    }

    // MARK: Changed while a number is there

    /// Runs `change` on what the pointer drew, then draws the number on that
    /// again: an arrow key, Option or a tool's option pressed half way through
    /// a number changes the shape, not the size. `follows` when the pointer's
    /// own shape has to be found again after it.
    @discardableResult
    mutating func underTyped<T>(follows: Bool = false, _ change: (inout ModelerSession) -> T) -> T {
        guard !typed.isEmpty, let was = pointed, draft != nil || cagePull != nil else { return change(&self) }
        let text = typed
        giveBack(was)
        typed = ""
        let out = change(&self)
        if follows, let followed { follow(followed) }
        guard draft != nil || cagePull != nil else { return out }
        pointed = ModelerPointed(self)
        pointed?.moved = was.moved && !follows
        typed = text
        retype()
        return out
    }
}
