import AppKit
import PhotonzCore

// The tool in hand's options (`ModelerToolOptions.swift`): where the capsule
// stands, what the pointer does on its way to it, and a tap of Option. What
// each option does to the shape is the session's (`ModelerSession+Options.swift`).

extension ModelerController {

    /// What decides where the options stand. Not the size being drawn: they
    /// never move while a shape is dragged out under a still camera.
    struct OptionsKey: Equatable {
        var tool: ModelerTool
        var picks: [ModelerPick]
        var working: [Int]
        var cameraRests: Int
        var area: CGSize
        var panes: Int
        var active: Int
        var opening: CGSize
        var room: Double
    }

    /// What the draft works on, for the key.
    var optionsWorking: [Int] {
        switch session.draft {
        case .offset(let face, _, _, _, _, _)?: [face]
        case .bevel(let d)?: d.edges
        case .helix(_, _, let rim, _, _)?: [rim == nil ? 0 : 1]
        default: []
        }
    }

    /// Each viewport's place in the modelling view, as if no strip were up.
    static func paneFrames(_ view: ModelerViewSettings, in area: CGSize) -> [(pane: Int, frame: CGRect)] {
        guard view.layout == .four else { return [(view.active, CGRect(origin: .zero, size: area))] }
        let w = (area.width - 2) / 2, h = (area.height - 2) / 2
        return (0..<4).map { ($0, CGRect(x: $0 % 2 == 0 ? 0 : w + 2, y: $0 < 2 ? 0 : h + 2, width: w, height: h)) }
    }

    /// Stands the options clear of what is in hand, in every viewport.
    func placeOptions(_ key: OptionsKey, was old: OptionsKey?) {
        guard key.area.width > 1, key.opening.width > 1 else { return }
        let panes = Self.paneFrames(view, in: key.area)
        let small = view.layout == .four
        func seen(_ things: [ModelerInHand]) -> [ModelerOptionsPlace.Shape] {
            panes.flatMap { pane, frame in
                let camera = camera(of: pane)
                return things.flatMap { thing -> [ModelerOptionsPlace.Shape] in
                    let points = thing.seen(by: camera, in: frame.size).map { CGPoint(x: $0.x + frame.minX, y: $0.y + frame.minY) }
                    guard !points.isEmpty else { return [] }
                    let shape = ModelerOptionsPlace.Shape(points: points, isArea: thing.isArea)
                    // Only what the viewport shows of it is on screen.
                    return small ? shape.clipped(to: frame) : [shape]
                }
            }
        }
        let side: Double = small ? 56 : 72
        var taken = panes.map { _, f in
            CGRect(x: f.maxX - side - (small ? 8 : 12), y: f.minY + ModelerViewportHeader.height + (small ? 6 : 10), width: side, height: side)
        }
        if showsNavigationCard, let f = panes.first(where: { $0.pane == activePane })?.frame {
            taken.append(CGRect(x: f.minX + 12, y: f.minY + ModelerViewportHeader.height + 10, width: 300, height: 190))
        }
        func place(_ shapes: [ModelerOptionsPlace.Shape]) -> ModelerOptionsPlace {
            .clear(key.opening, room: key.room, in: key.area, bar: ModelingView.barHeight, foot: ModelingView.barFoot,
                   top: ModelerViewportHeader.height, of: shapes, taken: taken, was: optionsPlace)
        }
        // The strip starts the view lower, so it is settled when the tool is
        // picked or the camera moves, never by a click on the model: up when
        // any face Offset could be pressed on would leave the capsule nowhere.
        var next = place(seen(session.inHand))
        let sameView = old.map { $0.tool == key.tool && $0.cameraRests == key.cameraRests && $0.area == key.area && $0.panes == key.panes && $0.opening.width > 1 } ?? false
        if sameView, optionsPlace == .strip {
            next = .strip
        } else if !sameView, key.tool == .offset, next != .strip,
                  seen(session.facesTowards(session.camera)).contains(where: { place([$0]) == .strip }) {
            next = .strip
        }
        if next != optionsPlace { optionsPlace = next }
    }

    // MARK: The pointer on its way

    /// The pointer moved over the model: a shape it had rested on for a moment
    /// is what a trip to the options goes back to.
    func pointerMovesOn(at time: TimeInterval) {
        if session.draft == nil || time - pointerMovedAt > 0.15 { rested = session.draft }
        pointerMovedAt = time
    }

    func optionsHovered(_ over: Bool) {
        let rested = rested
        guard session.draft != nil || !over else { return }
        change { over ? $0.waitForOptions(as: rested) : $0.optionsLeft() }
    }

    // MARK: Option tapped

    /// Option, or another modifier, went down or came up.
    func modifiers(_ flags: NSEvent.ModifierFlags, at time: TimeInterval) {
        let down = flags.contains(.option)
        let others = !flags.intersection([.command, .control, .shift, .function]).isEmpty
        if down, !optionWasDown { pressesAtOption = Self.pressesSoFar() }
        optionWasDown = down
        let tapped = optionTap.changed(option: down, others: others, at: time)
        option(down)
        guard tapped, Self.pressesSoFar() == pressesAtOption else { return }
        switch session.tool {
        case .offset: toggleRoundCorners()
        case .bevel: toggleBevelShape()
        case .followPath: toggleSweepHold()
        default: break
        }
    }

    /// The window lost the keyboard with Option perhaps still down.
    func optionLost() {
        optionTap.lost()
        optionWasDown = false
        option(false)
    }

    /// Every key, click and scroll on this Mac so far. One between Option
    /// going down and coming up was a shortcut, whoever it went to: the Mac
    /// takes some before any app sees them. A walk's own keys are not
    /// counted, and the person's are none of its business.
    private static func pressesSoFar() -> [UInt32] {
        #if PHOTONZ_PLAYTEST
        if PlaytestHarness.isDrivingAWalk { return [] }
        #endif
        return [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel].map {
            CGEventSource.counterForEventType(.combinedSessionState, eventType: $0)
        }
    }
}
