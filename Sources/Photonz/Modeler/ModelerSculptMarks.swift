import AppKit
import PhotonzCore
import PhotonzRender
import SceneKit

// MARK: - The balls and the brush's ring
//
// While Balls is in hand each ball is drawn solid with a thin link to the one
// it grows from, the skin clear over them; the picked one is ringed in the
// accent, the one under the pointer in white. With a brush in hand a ring
// lies on the surface where the stroke would go. With symmetry on a fainter one
// lies across from it, and a line on the surface shows where the two sides
// meet. In every viewport, since the scene is one.

extension ModelerStage {

    struct BallsKey: Equatable {
        var skeleton: SculptSkeleton
        var picked: Int?
        var hover: SculptSketch.Spot?
        var forward: Vec3
        var dark: Bool
    }

    func drawSculpting() {
        let sculpting = controller.sculpting
        drawBalls(sculpting)
        drawRing(sculpting)
        let hint = sculpting.middleNearby
        drawMiddle(sculpting.isActive ? sculpting.middle ?? hint : nil, faint: hint != nil, on: sculpting.sculptID)
    }

    private func drawBalls(_ sculpting: ModelerSculpting) {
        let sketch = sculpting.sketch
        guard sculpting.isDrawingBalls, !sketch.isEmpty else {
            if ballsDrawn != nil {
                ballsNode.childNodes.forEach { $0.removeFromParentNode() }
                ballsDrawn = nil
            }
            return
        }
        Self.wearBalls(SculptClays.shared.worn.look)
        let widest = sketch.skeleton.balls.map(\.radius).max() ?? 0
        for ink in [Self.ballMaterial, Self.linkMaterial] { ModelerSculptDrawing.standBack(ink, by: sculpting.drag == .balls ? widest * 2 : 0) }
        let camera = controller.camera(of: controller.pointerPane ?? controller.activePane)
        let key = BallsKey(skeleton: sketch.skeleton, picked: sketch.picked, hover: sculpting.hover?.spot, forward: camera.forward, dark: false)
        guard key != ballsDrawn else { return }
        ballsDrawn = key
        ballsNode.childNodes.forEach { $0.removeFromParentNode() }
        let all = sketch.skeleton.mirroredBalls
        for ball in all {
            let node = SCNNode(geometry: Self.ball)
            node.simdPosition = Self.float(ball.center)
            node.simdScale = SIMD3(repeating: Float(ball.radius))
            ballsNode.addChildNode(node)
            guard let p = ball.parent, all.indices.contains(p) else { continue }
            let from = all[p]
            let run = ball.center - from.center
            guard run.length > 1e-6 else { continue }
            let cone = SCNCone(topRadius: ball.radius * 0.32, bottomRadius: from.radius * 0.32, height: run.length)
            cone.radialSegmentCount = 20
            cone.materials = [Self.linkMaterial]
            let link = SCNNode(geometry: cone)
            link.simdPosition = Self.float((ball.center + from.center) * 0.5)
            link.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(Self.float(run)))
            ballsNode.addChildNode(link)
        }
        func ring(_ i: Int, _ colour: NSColor, _ width: CGFloat, wide: Double = 1.03) {
            guard sketch.skeleton.balls.indices.contains(i) else { return }
            let b = sketch.skeleton.balls[i]
            let sides = sketch.skeleton.hasCopy(i) ? [b.center, sketch.skeleton.plane.over(b.center)] : [b.center]
            for (k, c) in sides.enumerated() {
                let run = Self.circle(at: c, camera.right, camera.up, b.radius * wide)
                Self.ringLines(run, colour, alpha: k == 0 ? 1 : 0.45, width: width * 2).forEach(ballsNode.addChildNode)
            }
        }
        switch sculpting.hover?.spot {
        case .ball(let i)?: if i != sketch.picked { ring(i, .white, 1.5) }
        case .rim(let i)?: ring(i, .white, 2.5, wide: 1.06)
        case .link(let i)?:
            if let p = sketch.skeleton.balls[i].parent, let hit = sculpting.hover {
                var a = sketch.skeleton.balls[p], b = sketch.skeleton.balls[i]
                if hit.flipped {
                    b.center = sketch.skeleton.plane.over(b.center)
                    if sketch.skeleton.hasCopy(p) { a.center = sketch.skeleton.plane.over(a.center) }
                }
                let c = a.center + (b.center - a.center) * hit.along
                let run = Self.circle(at: c, camera.right, camera.up, a.radius + (b.radius - a.radius) * hit.along)
                Self.ringLines(run, width: 3).forEach(ballsNode.addChildNode)
            }
        case nil: break
        }
        if let picked = sketch.picked { ring(picked, .controlAccentColor, 2) }
        ballsNode.enumerateHierarchy { node, _ in node.castsShadow = false }
    }

    /// White, or the accent round a picked ball, on a dark edge, read over any
    /// clay: the white on the dark ones, the edge on Chalk, where white alone
    /// is lost.
    /// The line is drawn after the edge: two lines in one place with no order
    /// between them came out edge over white, a grey ring.
    private static func ringLines(_ run: [Vec3], _ colour: NSColor = .white, alpha: Double = 1, width: CGFloat = 2.5) -> [SCNNode] {
        let edge = ModelerViewport.lines([run], colour: NSColor(white: 0, alpha: 0.65 * alpha), onTop: true, width: width + 3.5)
        let line = ModelerViewport.lines([run], colour: colour.withAlphaComponent(alpha), onTop: true, width: width)
        line?.renderingOrder = ModelerViewport.Order.onTop + 1
        return [edge, line].compactMap(\.self)
    }

    /// The line of an opening as far as it is drawn, and back to its start.
    private func drawEdge(_ sculpting: ModelerSculpting) {
        guard sculpting.edge.count > 1 else {
            openingNode.childNodes.forEach { $0.removeFromParentNode() }
            return
        }
        openingNode.childNodes.forEach { $0.removeFromParentNode() }
        let run = sculpting.edge + [sculpting.edge[0]]
        for line in Self.ringLines(run) {
            line.castsShadow = false
            openingNode.addChildNode(line)
        }
    }

    private func drawRing(_ sculpting: ModelerSculpting) {
        drawEdge(sculpting)
        // Made as the brush is taken up, so the first move over the surface has
        // only to put it in its place.
        if sculpting.isActive, !sculpting.isDrawingBalls, ringNode.childNodes.isEmpty {
            for alpha in [1.0, 0.4] {
                let side = SCNNode()
                let run = Self.circle(at: .zero, Vec3(1, 0, 0), Vec3(0, 1, 0), 1)
                Self.ringLines(run, alpha: alpha).forEach(side.addChildNode)
                // How strong it is, while a drag sets it: a disc that fills
                // the ring at full strength.
                let disc = SCNNode()
                disc.name = Self.strengthDisc
                disc.isHidden = true
                let fill = SCNPlane(width: 2, height: 2)
                fill.cornerRadius = 1
                fill.cornerSegmentCount = 32
                fill.firstMaterial = ModelerViewport.flat(NSColor.controlAccentColor.withAlphaComponent(0.38 * alpha), onTop: true)
                let body = SCNNode(geometry: fill)
                body.renderingOrder = ModelerViewport.Order.onTop - 1
                disc.addChildNode(body)
                if let rim = ModelerViewport.lines([run], colour: NSColor(white: 1, alpha: 0.7 * alpha), onTop: true, width: 1.5) { disc.addChildNode(rim) }
                side.addChildNode(disc)
                ringNode.addChildNode(side)
            }
            ringNode.enumerateHierarchy { node, _ in node.castsShadow = false }
        }
        guard sculpting.isActive, !sculpting.isDrawingBalls, let ring = sculpting.ring else {
            ringNode.isHidden = true
            return
        }
        ringNode.isHidden = false
        func place(_ node: SCNNode, _ at: Vec3, _ normal: Vec3) {
            // A hair off the surface, so it lies on it.
            node.simdPosition = Self.float(at + normal * (ring.radius * 0.02))
            node.simdOrientation = simd_quatf(from: SIMD3(0, 0, 1), to: simd_normalize(Self.float(normal)))
            node.simdScale = SIMD3(repeating: Float(ring.radius))
        }
        let p = ring.hit.point, n = ring.hit.normal
        place(ringNode.childNodes[0], p, n)
        let far = ringNode.childNodes[1]
        let middle = sculpting.middle
        far.isHidden = middle.map { abs($0.distance(p)) < ring.radius * 0.1 } ?? true || sculpting.setting?.onSculpt == false
        for side in ringNode.childNodes {
            guard let disc = side.childNode(withName: Self.strengthDisc, recursively: false) else { continue }
            disc.isHidden = sculpting.setting == nil
            disc.simdScale = SIMD3(repeating: Float(max(sculpting.desk.settings.strength, 0.001)))
        }
        if !far.isHidden, let middle { place(far, middle.over(p), middle.flipped(n)) }
    }

    private static let strengthDisc = "Strength"

    static func circle(at c: Vec3, _ right: Vec3, _ up: Vec3, _ r: Double) -> [Vec3] {
        (0...64).map { k in
            let a = Double(k) / 64 * 2 * .pi
            return c + right * (cos(a) * r) + up * (sin(a) * r)
        }
    }

    private static func float(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }

    private static let ball: SCNGeometry = {
        // A hair inside its own size, so it never fights the skin on it.
        let sphere = SCNSphere(radius: 0.97)
        sphere.segmentCount = 48
        sphere.materials = [ballMaterial]
        return sphere
    }()

    // In the clay picked, as the sculpt they are turned into will be.
    private static var ballsClay = SculptClays.shared.worn.look
    private static let ballMaterial = ModelerSculptDrawing.ballInk(ballsClay)
    private static let linkMaterial = ModelerSculptDrawing.ballInk(ballsClay, shade: 0.8)

    private static func wearBalls(_ clay: SculptClay.Look) {
        guard clay != ballsClay else { return }
        ballsClay = clay
        for ink in [ballMaterial, linkMaterial] { ModelerViewport.changeClay(to: clay, on: ink) }
    }
}
