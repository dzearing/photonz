import Foundation
import Metal
import PhotonzCore

// MARK: - Sparks over the traced frame
//
// Trails and bursts (`SparksEffect.swift`) are not solids the trace meets:
// they are drawn over its picture as streaks of light, each tested against
// how far that pixel's surface stands, before the brightest parts are
// gathered for the bloom (`SparksShaders`). What they light is found in the
// trace itself, from a few lights standing in for them, one of which each
// place the light lands on asks for (`trace`, `sparkLights`).

extension LightTransport {
    struct GPUSpark { var a, b, color, light: SIMD4<Float> }
    struct GPUSparkHow { var count: SIMD4<UInt32>; var floor, metal: SIMD4<Float> }
    /// Bytes one placed streak takes (`SparkOut`).
    static let sparkOutStride = 5 * MemoryLayout<SIMD4<Float>>.stride

    struct SparkPipes {
        let draw: MTLRenderPipelineState
        let frost: MTLComputePipelineState
        let add: MTLComputePipelineState
    }

    static func sparkPipes(_ device: MTLDevice, _ library: MTLLibrary) -> SparkPipes? {
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "sparkVertex")
        desc.fragmentFunction = library.makeFunction(name: "sparkFragment")
        for i in 0..<2 {
            guard let color = desc.colorAttachments[i] else { return nil }
            color.pixelFormat = .rgba16Float
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one
            color.destinationRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .one
        }
        guard let draw = try? device.makeRenderPipelineState(descriptor: desc),
              let frost = library.makeFunction(name: "frostSparks").flatMap({ try? device.makeComputePipelineState(function: $0) }),
              let add = library.makeFunction(name: "addSparks").flatMap({ try? device.makeComputePipelineState(function: $0) })
        else { return nil }
        return SparkPipes(draw: draw, frost: frost, add: add)
    }

    /// A glow's light for a brightness, as a glowing solid's is.
    static func packed(_ sparks: LitSparks) -> (streaks: [GPUSpark], lights: [SIMD4<Float>]) {
        let streaks = sparks.streaks.prefix(LitSparks.most).map { s in
            let rgb = linear(s.rgb)
            return GPUSpark(a: v4(s.from, max(s.fromRadius, 0)), b: v4(s.to, max(s.toRadius, 0)),
                            color: SIMD4(rgb.x, rgb.y, rgb.z, s.isTrail ? 1 : 0),
                            light: SIMD4(Float(max(s.fromLight, 0) * LitGlow.radianceAtFull),
                                         Float(max(s.toLight, 0) * LitGlow.radianceAtFull), 0, 0))
        }
        let lights = sparks.lights.prefix(LitSparks.mostLights).flatMap { l -> [SIMD4<Float>] in
            let rgb = linear(l.rgb) * Float(max(l.intensity, 0))
            return [v4(l.position, max(l.radius, 0.005)), SIMD4(rgb.x, rgb.y, rgb.z, 0)]
        }
        return (Array(streaks), lights)
    }

    /// How the scene's floor mirrors a spark: its height, how much clear coat
    /// and how rough it is, and what its metal sends back; nil for no floor
    /// or one too rough to show a reflection.
    static func sparkFloor(of scene: LitScene) -> (floor: SIMD4<Float>, metal: SIMD4<Float>)? {
        guard let floor = scene.solids.first(where: { $0.name == LitStage.floorName }) else { return nil }
        let m = floor.material.bounded
        let coat = m.clearcoat
        let rough = coat > 0.2 ? m.surface?.coatRoughness ?? 0.1 : m.roughness
        guard rough < 0.5 else { return nil }
        let base = linear(m.rgb) * Float(m.metalness)
        let f0 = SIMD3<Float>(repeating: Float(0.04 * (1 - m.metalness))) + base
        return (SIMD4(Float(LitStage.floorTop(floor)), Float(coat), Float(rough), 0), SIMD4(f0.x, f0.y, f0.z, 0))
    }
}
