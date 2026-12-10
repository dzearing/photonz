import CoreGraphics
import Foundation
import PhotonzCore

/// A small picture of a real material (`NaturalMaterial`) on a ball, drawn by
/// the real-light renderer, so the row a person picks it from shows the
/// material itself rather than a name alone.
public enum MaterialSwatch {

    /// A ball five centimetres across on a pale floor under one soft box up
    /// on the left, against a mid grey that reads on a light and a dark menu
    /// alike.
    public static func scene(_ material: LitMaterial) -> LitScene {
        let r = 0.025
        return LitScene(
            camera: LitCamera(position: Vec3(0, 0.01, 0.19), target: .zero, fieldOfView: 18),
            lights: [.area(at: Vec3(-0.16, 0.2, 0.18), aimedAt: .zero, size: 0.14, colorHex: "#FFF7EE",
                           intensity: 0.42)],
            solids: [.box(size: Vec3(r * 2, r * 2, r * 2), at: .zero, bevel: r, material: material, name: "Ball"),
                     // A pale floor under it: something bright for a metal to
                     // mirror and for glass to bend.
                     .box(size: Vec3(2, 0.01, 2), at: Vec3(0, -r - 0.005, 0),
                          material: LitMaterial(colorHex: "#C9C6C0", roughness: 0.85), name: "Floor")],
            air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0, exposure: 0),
            backgroundHex: "#8A8A8F", backgroundIntensity: 0.5, ambient: 0.05)
    }

    /// Every material's swatch, `pixels` square, at finished quality. Nil
    /// where the graphics chip could not draw one.
    public static func render(_ materials: [NaturalMaterial] = NaturalMaterial.allCases,
                              pixels: Int) -> [NaturalMaterial: CGImage] {
        guard let lt = LightTransport() else { return [:] }
        var out: [NaturalMaterial: CGImage] = [:]
        let side = CGFloat(max(pixels, 8))
        for material in materials {
            let scene = scene(material.material(tintHex: nil))
            if let frame = lt.render(scene, size: CGSize(width: side, height: side), quality: .export) {
                out[material] = frame.image
            }
        }
        return out
    }
}
