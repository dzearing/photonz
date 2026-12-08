import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// The modern set (task `transitions-that-feel-expensive-a-modern-set-wit`):
/// whip pan, zoom through, spin, flash, light leak, light sweep, circle reveal
/// and slide, each the move a launch film makes at a join, with an easing that
/// has energy and, where something moves, motion blur on by default.
///
/// What they look like, frame by frame through the real renderer, is
/// `ModernTransitionRenderTests`; this is the model: what each kind says about
/// itself and where it puts the two shots.
@Suite("The modern transitions")
struct ModernTransitionTests {

    static let size = CGSize(width: 1920, height: 1080)

    static func shot(_ name: String, frame: CGRect = CGRect(origin: .zero, size: size)) -> Layer {
        Layer(name: name, content: .image(ImageRef(id: UUID(), pixelSize: frame.size)), frame: frame)
    }

    /// Where a layer's own picture (the shot, not the window round it) is
    /// drawn on the canvas, at `p`.
    static func placed(_ id: UUID, in pictures: [Layer]) -> CGRect? {
        func find(_ list: [Layer], offset: CGPoint) -> CGRect? {
            for layer in list {
                if layer.id == id { return layer.frame.offsetBy(dx: offset.x, dy: offset.y) }
                if let group = layer.group,
                   let found = find(group.children, offset: CGPoint(x: offset.x + layer.frame.minX,
                                                                    y: offset.y + layer.frame.minY)) {
                    return found
                }
            }
            return nil
        }
        return find(pictures, offset: .zero)
    }

    static func opacity(_ id: UUID, in pictures: [Layer]) -> Double? {
        func find(_ list: [Layer], carried: Double) -> Double? {
            for layer in list {
                if layer.id == id { return carried * layer.style.opacity }
                if let group = layer.group,
                   let found = find(group.children, carried: carried * layer.style.opacity) { return found }
            }
            return nil
        }
        return find(pictures, carried: 1)
    }

    // MARK: - What each one says about itself

    @Test("There are eight, after the flat ones and the ones in depth, each with a name and a line saying what you see")
    func theSet() {
        #expect(ClipTransitionKind.modern == [.whipPan, .zoomThrough, .spin, .flash, .lightLeak, .lightSweep,
                                              .circleReveal, .slide])
        for kind in ClipTransitionKind.modern {
            #expect(kind.isModern)
            #expect(!kind.isInDepth)
            #expect(!kind.title.isEmpty && kind.title.count <= 14, "\(kind): \(kind.title)")
            let seen = kind.seen
            #expect(!seen.isEmpty && seen.count <= 30, "\(kind): \(seen)")
            #expect(!seen.contains("A ") && !seen.contains(" B"), "\(kind): \(seen) names the editor's A and B")
        }
        // Every kind says what you see, the old ones too, so no tile reads
        // "A pushed out".
        for kind in ClipTransitionKind.allCases { #expect(!kind.seen.isEmpty, "\(kind)") }
    }

    @Test("Each is quick, a quarter to six tenths of a second, the length a launch film gives a join")
    func usualLengths() {
        for kind in ClipTransitionKind.modern {
            #expect((250...600).contains(kind.defaultLengthMS), "\(kind): \(kind.defaultLengthMS)")
            #expect(ClipTransition(kind: kind).lengthMS == kind.defaultLengthMS)
        }
    }

    @Test("Each runs on a curve with energy, never straight")
    func energeticCurves() {
        for kind in ClipTransitionKind.modern where kind != .flash {
            let curve = kind.defaultCurve
            #expect(curve != .linear, "\(kind)")
            // Fast out of its rest or fast through its middle: somewhere the
            // curve moves at least twice as fast as a straight line would.
            let fastest = stride(from: 0.0, to: 1.0, by: 0.02).map {
                (curve.value(at: $0 + 0.02) - curve.value(at: $0)) / 0.02
            }.max() ?? 0
            #expect(fastest >= 2, "\(kind) peaks at \(fastest) times a straight line")
        }
    }

    @Test("What moves is smeared by default, and what only lights or uncovers is not")
    func motionBlurByDefault() {
        // ...and the match cut's element flying across (`MatchCutTransitionTests`).
        let moves: Set<ClipTransitionKind> = [.whipPan, .zoomThrough, .spin, .slide, .matchCut]
        for kind in ClipTransitionKind.allCases {
            #expect(kind.defaultMotionBlur == moves.contains(kind), "\(kind)")
            #expect(ClipTransition(kind: kind).motionBlur == moves.contains(kind), "\(kind)")
        }
        // Asked for off, it is off.
        #expect(!ClipTransition(kind: .whipPan, motionBlur: false).motionBlur)
    }

    @Test("A modern one survives saving: its blur, on or off, comes back as it was, and an old one still writes what it wrote")
    func codable() throws {
        for transition in [ClipTransition(kind: .whipPan), ClipTransition(kind: .whipPan, motionBlur: false),
                           ClipTransition(kind: .slide, direction: .up), ClipTransition(kind: .flash)] {
            let data = try JSONEncoder().encode(transition)
            #expect(try JSONDecoder().decode(ClipTransition.self, from: data) == transition)
        }
        let plain = String(decoding: try JSONEncoder().encode(ClipTransition(kind: .dissolve)), as: UTF8.self)
        #expect(!plain.contains("motionBlur"))
        let whip = String(decoding: try JSONEncoder().encode(ClipTransition(kind: .whipPan)), as: UTF8.self)
        #expect(!whip.contains("motionBlur"), "on by default, so nothing to write: \(whip)")
        let old = #"{"kind":"push","lengthMS":400}"#
        #expect(try JSONDecoder().decode(ClipTransition.self, from: Data(old.utf8)).motionBlur == false)
    }

    @Test("Whip pan, slide, light sweep and spin go one way or another")
    func directions() {
        for kind in [ClipTransitionKind.whipPan, .slide, .lightSweep, .spin] { #expect(kind.hasDirection, "\(kind)") }
        for kind in [ClipTransitionKind.zoomThrough, .flash, .lightLeak, .circleReveal] { #expect(!kind.hasDirection, "\(kind)") }
    }

    // MARK: - Flash

    @Test("A flash needs no spare frames: it is a cut under a burst of light that adds to the picture")
    func flashIsALightBurst() {
        let flash = ClipTransitionKind.flash
        #expect(!flash.needsOverlap)
        #expect(flash.dipColorHex == "#FFFFFF")
        #expect(flash.dipBlend == .add)
        #expect(ClipTransitionKind.dipToWhite.dipBlend == .normal)
        let t = ClipTransition(kind: .flash)
        let cut = 1000
        let start = cut - t.beforeMS, end = cut + t.afterMS
        #expect(ClipTransition.shownDipAmount(atMS: cut, cutAtMS: cut, t) == 1)
        // It builds late and goes fast: a quarter of the way in there is
        // hardly any light, and a quarter of the way out most of it is gone.
        let quarterIn = start + t.beforeMS / 2
        let quarterOut = cut + t.afterMS / 2
        #expect(ClipTransition.shownDipAmount(atMS: quarterIn, cutAtMS: cut, t) < 0.4)
        #expect(ClipTransition.shownDipAmount(atMS: quarterOut, cutAtMS: cut, t) < 0.3)
        #expect(ClipTransition.shownDipAmount(atMS: end, cutAtMS: cut, t) == 0)
        // Its panel adds light rather than covering.
        let panel = Self.shot("Shot").dipPanel(hex: "#FFFFFF", amount: 0.5, blend: .add)
        #expect(panel.style.blendMode == .add)
    }

    // MARK: - Where the shots go

    @Test("Every one starts on the outgoing shot where it was and ends on the incoming one where it is", arguments: [
        ClipTransitionKind.whipPan, .zoomThrough, .spin, .lightLeak, .lightSweep, .circleReveal, .slide,
    ])
    func endsAreTheShots(kind: ClipTransitionKind) {
        let out = Self.shot("Out"), into = Self.shot("In")
        let first = Layer.transitionDrawn(kind, progress: 0, outgoing: out, incoming: into)
        let last = Layer.transitionDrawn(kind, progress: 1, outgoing: out, incoming: into)
        #expect(Self.placed(out.id, in: first) == out.frame, "\(kind) at 0: \(String(describing: Self.placed(out.id, in: first)))")
        #expect((Self.opacity(out.id, in: first) ?? 0) > 0.99, "\(kind)")
        #expect((Self.opacity(into.id, in: first) ?? 0) < 0.01, "\(kind) shows the incoming shot at 0")
        #expect(Self.placed(into.id, in: last) == into.frame, "\(kind) at 1: \(String(describing: Self.placed(into.id, in: last)))")
        #expect((Self.opacity(into.id, in: last) ?? 0) > 0.99, "\(kind)")
        #expect((Self.opacity(out.id, in: last) ?? 0) < 0.01, "\(kind) still shows the outgoing shot at 1")
    }

    @Test("A whip pan carries both shots across together, half a frame along at its middle, inside the frame they share")
    func whipPanMiddle() {
        let out = Self.shot("Out"), into = Self.shot("In")
        let middle = Layer.transitionDrawn(.whipPan, progress: 0.5, outgoing: out, incoming: into)
        #expect(middle.count == 1, "one window round both")
        #expect(middle.first?.frame == out.frame)
        #expect(Self.placed(out.id, in: middle)?.minX == -960)
        #expect(Self.placed(into.id, in: middle)?.minX == 960)
        let up = Layer.transitionDrawn(.whipPan, progress: 0.5, outgoing: out, incoming: into, direction: .up)
        #expect(Self.placed(out.id, in: up)?.minY == -540)
        #expect(Self.placed(into.id, in: up)?.minY == 540)
    }

    @Test("A slide brings the incoming shot over the outgoing one, which moves a third as far and darkens")
    func slideParallax() {
        let out = Self.shot("Out"), into = Self.shot("In")
        let middle = Layer.transitionDrawn(.slide, progress: 0.5, outgoing: out, incoming: into)
        let outAt = Self.placed(out.id, in: middle)?.minX ?? 0
        let inAt = Self.placed(into.id, in: middle)?.minX ?? 0
        #expect(abs(outAt - (-1920 * 0.5 / 3)) < 1, "\(outAt)")
        #expect(inAt == 960)
        let names = middle.first?.group?.children.map(\.name) ?? []
        #expect(names.count == 3 && names.last == "In", "\(names)")
    }

    @Test("A zoom through grows the outgoing shot into the camera and lands the incoming one from closer still")
    func zoomThrough() {
        let out = Self.shot("Out"), into = Self.shot("In")
        let early = Layer.transitionDrawn(.zoomThrough, progress: 0.3, outgoing: out, incoming: into)
        let late = Layer.transitionDrawn(.zoomThrough, progress: 0.7, outgoing: out, incoming: into)
        let grown = Self.placed(out.id, in: early)?.width ?? 0
        #expect(grown > 1920 * 1.4, "\(grown)")
        #expect(abs((Self.placed(out.id, in: early)?.midX ?? 0) - 960) < 0.5)
        let landing = Self.placed(into.id, in: late)?.width ?? 0
        #expect(landing > 1920 * 1.2, "\(landing)")
        // Not mirror images: the incoming shot at 0.6 is closer than the
        // outgoing one at 0.4, so the frames either side of the middle differ.
        let before = Layer.transitionDrawn(.zoomThrough, progress: 0.4, outgoing: out, incoming: into)
        let after = Layer.transitionDrawn(.zoomThrough, progress: 0.6, outgoing: out, incoming: into)
        #expect((Self.placed(into.id, in: after)?.width ?? 0) > (Self.placed(out.id, in: before)?.width ?? 0) * 1.05)
    }

    @Test("A spin turns the outgoing shot away and the incoming one in from the other side, never leaving a corner bare")
    func spin() {
        let out = Self.shot("Out"), into = Self.shot("In")
        let early = Layer.transitionDrawn(.spin, progress: 0.3, outgoing: out, incoming: into)
        let late = Layer.transitionDrawn(.spin, progress: 0.7, outgoing: out, incoming: into)
        func layer(_ id: UUID, _ list: [Layer]) -> Layer? {
            list.flatMap { [$0] + ($0.group?.children ?? []) }.first { $0.id == id }
        }
        let turnedOut = layer(out.id, early)?.transform.rotation ?? 0
        let turnedIn = layer(into.id, late)?.transform.rotation ?? 0
        #expect(turnedOut > 0.3, "\(turnedOut)")
        #expect(turnedIn < -0.3, "\(turnedIn)")
        // Big enough that the turned picture covers the frame it turns in.
        let size = Self.placed(out.id, in: early)?.size ?? .zero
        let c = abs(cos(Double(turnedOut))), s = abs(sin(Double(turnedOut)))
        #expect(Double(size.width) >= (1920 * c + 1080 * s) - 1, "\(size) at \(turnedOut)")
        #expect(Double(size.height) >= (1920 * s + 1080 * c) - 1, "\(size) at \(turnedOut)")
    }

    @Test("A circle reveal opens the incoming shot from the middle in a circle that ends past the corners")
    func circleReveal() {
        let out = Self.shot("Out"), into = Self.shot("In")
        let middle = Layer.transitionDrawn(.circleReveal, progress: 0.5, outgoing: out, incoming: into)
        let window = middle.last
        #expect(window?.group?.children.first?.id == into.id)
        let box = window?.frame ?? .zero
        #expect(abs(box.width - box.height) < 0.5)
        #expect(abs(box.midX - 960) < 0.5 && abs(box.midY - 540) < 0.5)
        #expect(abs((window?.style.cornerRadius ?? 0) - box.width / 2) < 0.5)
        // The incoming shot stays where it is, whatever the window does.
        #expect(Self.placed(into.id, in: middle) == into.frame)
        let near = Layer.transitionDrawn(.circleReveal, progress: 0.999, outgoing: out, incoming: into)
        #expect((near.last?.frame.width ?? 0) / 2 >= hypot(960, 540))
    }

    @Test("A light sweep uncovers the incoming shot behind a band of light that rides the line")
    func lightSweep() {
        let out = Self.shot("Out"), into = Self.shot("In")
        let middle = Layer.transitionDrawn(.lightSweep, progress: 0.5, outgoing: out, incoming: into)
        let light = middle.filter { $0.style.blendMode == .add }
        #expect(!light.isEmpty, "a band of light")
        #expect(light.allSatisfy { abs($0.frame.midX - 960) < 2 }, "\(light.map(\.frame))")
        #expect(Self.opacity(into.id, in: middle) ?? 0 > 0.99)
    }

    @Test("A light leak lays warm light over a dissolve, brightest on the cut")
    func lightLeak() {
        let out = Self.shot("Out"), into = Self.shot("In")
        func glow(_ p: Double) -> Double {
            Layer.transitionDrawn(.lightLeak, progress: p, outgoing: out, incoming: into)
                .filter { $0.style.blendMode == .screen || $0.style.blendMode == .add }
                .map(\.style.opacity).max() ?? 0
        }
        #expect(glow(0.5) > 0.6)
        #expect(glow(0.5) > glow(0.2) && glow(0.5) > glow(0.8))
        #expect(glow(0.02) < 0.1)
    }

    @Test("Two framed cards in different places: the move stays inside the box the two of them make")
    func framedCards() {
        let out = Self.shot("Out", frame: CGRect(x: 200, y: 100, width: 800, height: 500))
        let into = Self.shot("In", frame: CGRect(x: 900, y: 400, width: 800, height: 500))
        for kind in [ClipTransitionKind.whipPan, .slide, .zoomThrough, .spin] {
            let middle = Layer.transitionDrawn(kind, progress: 0.5, outgoing: out, incoming: into)
            let reach = out.turnedReach.union(into.turnedReach)
            for window in middle where window.isGroup {
                #expect(reach.insetBy(dx: -1, dy: -1).contains(window.frame), "\(kind): \(window.frame) outside \(reach)")
            }
        }
    }
}
