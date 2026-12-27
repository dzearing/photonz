import AppKit
import SceneKit

// MARK: - Show ▸ Ground Shadow
//
// The key light casts the model's shadow, soft, onto a floor that draws
// nothing else. The light's shadows are deferred, read off the depth buffer,
// so that floor writes depth, and whatever lies under it is hidden from an
// eye above. A model standing on the ground has nothing there. One that
// reaches below it is given another floor: it writes no depth and is drawn
// before the model, as the ground's grid is, so the model covers it wherever
// it lies and is seen whole. Its shadow comes from a light of its own in the
// key light's place, which shadows as each point is drawn and so needs no
// depth. The model's faces are lit and shaded by the key light either way.

@MainActor
public final class ModelerGroundShadow {
    /// The view's key light, which lights the model whatever is shown.
    public let key = SCNNode()
    /// The floor under a model that stands on the ground or over it.
    let floor = SCNNode()
    /// The floor a model goes through, and the light its shadow is cast by.
    let openFloor = SCNNode()
    let openKey = SCNNode()
    /// Whether the model reaches below the ground.
    public private(set) var isOpen = false

    /// How far under the ground's lines the floors lie, metres.
    private static let under: Float = 0.0005

    public init() {
        key.light = Self.light(.deferred, intensity: 750, lights: ModelerViewport.Category.castsShadow)
        // Next to no light: it is there for its shadow alone, and what casts
        // that is lit by it too.
        openKey.light = Self.light(.forward, intensity: 0.01,
                                   lights: ModelerViewport.Category.castsShadow | ModelerViewport.Category.openFloor)
        for light in [key, openKey] { light.eulerAngles = SCNVector3(-0.9, 0.55, 0) }
        lay(floor, hides: true, category: ModelerViewport.Category.castsShadow)
        lay(openFloor, hides: false, category: ModelerViewport.Category.openFloor)
        (openFloor.isHidden, openKey.isHidden) = (true, true)
        place(ground: 0, lowest: nil)
    }

    public func add(to root: SCNNode) {
        for node in [key, openKey, floor, openFloor] { root.addChildNode(node) }
    }

    /// Lays the floor just under `ground`, where the ground's lines are, for
    /// a model whose lowest point is at `lowest` (nil when there is none).
    public func place(ground: Float, lowest: Float?) {
        let y = ground - Self.under
        for node in [floor, openFloor] where node.simdPosition.y != y { node.simdPosition = SIMD3(0, y, 0) }
        let goesThrough = lowest.map { $0 < y } ?? false
        guard goesThrough != isOpen else { return }
        isOpen = goesThrough
        // No camera draws the first floor then, but it stays in the key
        // light's reach: what the light takes in is how finely it shadows,
        // and the faces keep the shading they had as they go under.
        floor.categoryBitMask = ModelerViewport.Category.castsShadow | (goesThrough ? 0 : ModelerViewport.Category.floor)
        (openFloor.isHidden, openKey.isHidden) = (!goesThrough, !goesThrough)
    }

    private static func light(_ mode: SCNShadowMode, intensity: CGFloat, lights: Int) -> SCNLight {
        let light = SCNLight()
        light.type = .directional
        light.intensity = intensity
        light.castsShadow = true
        light.shadowMode = mode
        light.shadowRadius = 10
        // At 16 the shadow a round thing casts on itself showed as faint
        // rings over it.
        light.shadowSampleCount = 48
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowColor = NSColor(white: 0, alpha: 0.45)
        // Only the model's faces and its floor, so no line casts a shadow.
        light.categoryBitMask = lights
        return light
    }

    private func lay(_ node: SCNNode, hides: Bool, category: Int) {
        let plane = SCNPlane(width: 400, height: 400)
        let material = SCNMaterial()
        material.lightingModel = .shadowOnly
        material.writesToDepthBuffer = hides
        // Seen from above only: under the ground there is no shadow.
        material.isDoubleSided = false
        plane.materials = [material]
        node.geometry = plane
        node.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        node.renderingOrder = ModelerViewport.Order.floor
        node.castsShadow = false
        node.categoryBitMask = ModelerViewport.Category.floor | category
    }
}
