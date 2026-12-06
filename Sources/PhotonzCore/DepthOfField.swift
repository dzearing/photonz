import CoreGraphics
import Foundation

// Depth of field across a turned layer
// (task depth-of-field-softens-a-turned-window-toward-it).
//
// A layer turned in space is a plane at many depths at once. A real lens holds
// the line where that plane crosses the focus depth sharp and lets the rest go
// soft with distance from it, so a window swung away is sharp where the eye is
// sent and melts toward its far edge, and a focus pull moves that sharp line
// across it. One radius for the whole layer, taken at its middle, made a
// turned window soft or sharp all at once.

/// How soft each point of one flat layer is under the camera's depth of field:
/// its depth is a straight function of where on the canvas it was drawn,
/// because a turn in space is a plane-to-plane move, so the softness is the
/// distance of that depth from the focus, times the amount.
public struct FocusField: Hashable, Sendable {
    /// Depth toward the viewer at the canvas's top-left corner, and how much
    /// it changes per point right and per point down, all in the document's
    /// own top-left space before the camera.
    public var depthAtOrigin: Double
    public var depthPerX: Double
    public var depthPerY: Double
    /// The depth held sharp, and the blur per hundred points away from it.
    public var focus: CameraFocus

    public init(depthAtOrigin: Double, depthPerX: Double, depthPerY: Double, focus: CameraFocus) {
        self.depthAtOrigin = depthAtOrigin
        self.depthPerX = depthPerX
        self.depthPerY = depthPerY
        self.focus = focus
    }

    /// The depth the point drawn at `p` ends up at.
    public func depth(at p: CGPoint) -> Double {
        depthAtOrigin + depthPerX * Double(p.x) + depthPerY * Double(p.y)
    }

    /// The blur radius at the point drawn at `p`, in points.
    public func radius(at p: CGPoint) -> Double {
        focus.blurRadius(atDepth: depth(at: p))
    }

    /// The least and the most blur anywhere in `rect`. The depth is a plane,
    /// so the most is at a corner, and the least is nought wherever the focus
    /// line crosses the rect.
    public func radii(over rect: CGRect) -> ClosedRange<Double> {
        guard focus.amount > 0, !rect.isNull, !rect.isInfinite else { return 0...0 }
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        let away = corners.map { depth(at: $0) - focus.depth }
        guard away.allSatisfy(\.isFinite), let nearest = away.min(), let furthest = away.max() else { return 0...0 }
        let scale = focus.amount / 100
        let most = max(abs(nearest), abs(furthest)) * scale
        let least = nearest <= 0 && furthest >= 0 ? 0 : min(abs(nearest), abs(furthest)) * scale
        return least...most
    }

    /// Whether `rect` is soft by noticeably different amounts in different
    /// places: a quarter of a point of blur is the least anybody can see, the
    /// same threshold the renderer blurs at all.
    public func varies(over rect: CGRect) -> Bool {
        let range = radii(over: rect)
        return range.upperBound - range.lowerBound > Self.leastVisibleRadius
    }

    /// Blur under this many points draws nothing a person could see.
    public static let leastVisibleRadius: Double = 0.25
}

extension CameraFocus {

    /// The softness of every point of a layer carried into space by `turn`
    /// (its own move with any group's that keeps it in space folded in).
    public func field(through turn: Affine3D) -> FocusField {
        let origin = turn.apply(Point3D(x: 0, y: 0, z: 0)).z
        let right = turn.apply(Point3D(x: 1, y: 0, z: 0)).z - origin
        let down = turn.apply(Point3D(x: 0, y: 1, z: 0)).z - origin
        return FocusField(depthAtOrigin: origin, depthPerX: right, depthPerY: down, focus: self)
    }
}

extension PhotonzDocument {

    /// The depth the middle of a layer sits at as this document is drawn, in
    /// points toward the viewer: the number to give the camera's focus to hold
    /// it sharp. Nil for a layer depth of field does not reach, one drawn flat
    /// under a camera that never moved.
    ///
    /// Not the depth keyed on the layer: inside a group grown to three times
    /// its size a piece lifted 43 points sits 129 points up (a group's growth
    /// grows its depth too, `LayerRescaling.swift`), and a piece on a card
    /// that is turned as one picture is as deep as the card is where the piece
    /// lands on it, since the card is what the lens sees.
    public func focusDepth(of id: UUID) -> Double? {
        guard let layer = layer(id: id), let chain = spaceChain(of: id) else { return nil }
        // The outermost step carried in space is the plane depth of field is
        // taken on (`DocumentRenderer.placement`): any card further out is
        // only turned flat, which moves no depth.
        guard let last = chain.steps.lastIndex(where: { !$0.turn.isIdentity || !$0.projection.leavesTheCanvasAlone })
        else { return nil }
        let box = layer.isGroup ? layer.localBounds : layer.frame
        var point = CGPoint(x: box.midX + chain.offset.x, y: box.midY + chain.offset.y)
        for index in 0..<last {
            let step = chain.steps[index]
            if let flat = step.flatTurn { point = point.applying(flat) }
            guard let landed = step.projection.project(step.turn.apply(Point3D(point))) else { return nil }
            point = landed
        }
        if let flat = chain.steps[last].flatTurn { point = point.applying(flat) }
        let depth = chain.steps[last].turn.apply(Point3D(point)).z
        return depth.isFinite ? depth : nil
    }
}

extension PhotonzDocument {

    /// Every layer depth of field reaches, by id, with the depth its middle is
    /// drawn at `ms` along the document's clock (a picture's loop for a
    /// picture): what read_document lists and set_camera's focusOn takes.
    public func focusDepths(atMS ms: Int) -> [UUID: Double] {
        let posed = drawn(atTimeMS: ms)
        guard posed.isSeenInSpace else { return [:] }
        var depths: [UUID: Double] = [:]
        posed.forEachLayer { layer in
            if let depth = posed.focusDepth(of: layer.id) { depths[layer.id] = depth }
        }
        return depths
    }
}
