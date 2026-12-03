// Writes a plain, unbranded laptop as a USDZ: a base, an open lid, a dark
// bezel and a surface named "Screen" for a picture or a recording to play on.
// Made of boxes here, so it is ours to use anywhere (no licence to name).
//
//   swift Scripts/models/make-plain-laptop.swift Scripts/playtest/fixtures/models/plain-laptop.usdz
import Foundation
import SceneKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "plain-laptop.usdz")

func material(_ name: String, gray: CGFloat, metal: CGFloat, rough: CGFloat) -> SCNMaterial {
    let m = SCNMaterial()
    m.name = name
    m.lightingModel = .physicallyBased
    m.diffuse.contents = CGColor(gray: gray, alpha: 1)
    m.metalness.contents = metal
    m.roughness.contents = rough
    return m
}

func part(_ geometry: SCNGeometry, _ m: SCNMaterial, _ name: String, at p: SCNVector3) -> SCNNode {
    geometry.materials = [m]
    let node = SCNNode(geometry: geometry)
    node.name = name
    node.position = p
    return node
}

let shell = material("Shell", gray: 0.78, metal: 0.85, rough: 0.32)
let deck = material("Deck", gray: 0.16, metal: 0.1, rough: 0.7)
let bezel = material("Bezel", gray: 0.04, metal: 0, rough: 0.25)
let screen = material("Screen", gray: 0.02, metal: 0, rough: 0.15)

let width: CGFloat = 3.0, depth: CGFloat = 2.05, base: CGFloat = 0.08, lidThick: CGFloat = 0.05, lidHeight: CGFloat = 1.95

let scene = SCNScene()
let root = SCNNode()
root.name = "Laptop"
scene.rootNode.addChildNode(root)
// The base lies flat, its back edge at z = -depth / 2.
root.addChildNode(part(SCNBox(width: width, height: base, length: depth, chamferRadius: 0.04), shell, "Base",
                       at: SCNVector3(0, base / 2, 0)))
root.addChildNode(part(SCNBox(width: width * 0.86, height: 0.004, length: depth * 0.42, chamferRadius: 0.01), deck,
                       "Keyboard", at: SCNVector3(0, base + 0.002, -depth * 0.12)))
root.addChildNode(part(SCNBox(width: width * 0.36, height: 0.004, length: depth * 0.3, chamferRadius: 0.01), deck,
                       "Trackpad", at: SCNVector3(0, base + 0.002, depth * 0.3)))
// The lid hinges at the back edge, opened to 105 degrees.
let hinge = SCNNode()
hinge.name = "Hinge"
hinge.position = SCNVector3(0, base, -depth / 2 + lidThick / 2)
hinge.eulerAngles = SCNVector3(-15 * CGFloat.pi / 180, 0, 0)
root.addChildNode(hinge)
hinge.addChildNode(part(SCNBox(width: width, height: lidHeight, length: lidThick, chamferRadius: 0.03), shell, "Lid",
                        at: SCNVector3(0, lidHeight / 2, 0)))
hinge.addChildNode(part(SCNPlane(width: width * 0.97, height: lidHeight * 0.95), bezel, "Bezel",
                        at: SCNVector3(0, lidHeight / 2, lidThick / 2 + 0.002)))
hinge.addChildNode(part(SCNPlane(width: width * 0.92, height: width * 0.92 * 10 / 16), screen, "Display",
                        at: SCNVector3(0, lidHeight / 2 + 0.01, lidThick / 2 + 0.004)))

guard scene.write(to: out, options: nil, delegate: nil, progressHandler: nil) else {
    FileHandle.standardError.write("could not write \(out.path)\n".data(using: .utf8)!)
    exit(1)
}
print("wrote \(out.path)")
