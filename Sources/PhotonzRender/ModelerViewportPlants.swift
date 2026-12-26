import AppKit
import Foundation
import PhotonzCore
import SceneKit
import simd

// MARK: - Plants and lamps in the modelling view
//
// Said of plants below; a lamp part (`LampFixture.swift`) is drawn the same way.
//
// A plant part's body is the box it grows in (`PlantGrowth.swift`). The
// modelling view draws the plant in its place in Shaded, Textured and X-ray,
// as the picture does, and its box only as an outline: in Wireframe, and
// round a plant that is picked (SketchUp's component box).
//
// Many copies cost little. Each plant is grown once per kind, seed, season,
// clip and size into one of `plantShapes` shapes, and every copy of it is a
// node SHARING that shape's geometry (SceneKit's `clone()`): a row of fifty
// trees of one kind is four grown trees drawn fifty times, not fifty meshes.
// The picture and the real light grow each copy its very own plant; the view
// shows which of the four each copy is nearest to, which is what a person
// arranging a garden needs (`ModelerViewportPlantTests`).

extension ModelerViewport {

    /// The name of a plant's box outline (`plants`).
    public static let plantBoxName = "Plant box"

    /// How many shapes the view grows for the copies of one plant.
    public static let plantShapes = 4

    /// One plant part, where its box stands.
    public struct PlantCopy: Equatable, Sendable {
        public var part: UUID
        public var spec: ModelerGrowth
        /// The middle of its box's floor, and the box's size, in metres.
        public var foot: SIMD3<Float>
        public var size: SIMD3<Float>
        /// Which of its box's faces dress its leaves, bark, pot and soil.
        public var faces: PlantFaces?

        public init(part: UUID, spec: ModelerGrowth, foot: SIMD3<Float>, size: SIMD3<Float>, faces: PlantFaces? = nil) {
            self.part = part
            self.spec = spec
            self.foot = foot
            self.size = size
            self.faces = faces
        }

        public init(part: UUID, spec: PlantSpec, foot: SIMD3<Float>, size: SIMD3<Float>, faces: PlantFaces? = nil) {
            self.init(part: part, spec: .plant(spec), foot: foot, size: size, faces: faces)
        }

        /// Which of the view's shapes this copy is drawn as.
        public var shape: Int {
            guard case .plant = spec else { return 0 }
            return Int(PlantSpec.variant(of: part) % UInt64(ModelerViewport.plantShapes))
        }
    }

    /// The plants of `assembly` (built with only its plant parts in it),
    /// each where its box stands.
    public static func plantCopies(_ assembly: ModelerAssembly) -> [PlantCopy] {
        guard assembly.parts.contains(where: { $0.growth != nil }), !assembly.body.faces.isEmpty else { return [] }
        let mesh = assembly.body.mesh(detail: .coarse)
        var out: [PlantCopy] = []
        for (part, box) in mesh.splitting(by: { assembly.part(ofSurface: $0)?.id }) where box.triangleCount > 0 {
            guard let part, let spec = assembly.parts.first(where: { $0.id == part })?.growth else { continue }
            let (lo, hi) = box.bounds
            out.append(PlantCopy(part: part, spec: spec, foot: SIMD3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2),
                                 size: hi - lo, faces: PlantFaces(box: box)))
        }
        return out.sorted { $0.part.uuidString < $1.part.uuidString }
    }

    /// A plant as the view grows it: what it is and which of its shapes, at
    /// a size rounded to 5 cm (each copy is scaled the last hair to its box).
    struct PlantShapeKey: Hashable {
        var spec: ModelerGrowth
        var shape: Int
        var size: SIMD3<Int32>
        /// Metres to a step of `size`: a lamp is small, so its is finer.
        var step: Float

        init(_ copy: PlantCopy) {
            shape = copy.shape
            switch copy.spec {
            case .plant(var plant):
                plant.wind = nil
                spec = .plant(plant)
                step = 0.05
            case .lamp(let lamp):
                // Its light changes nothing about its shape.
                spec = .lamp(LampSpec(kind: lamp.kind, facing: lamp.facing, up: lamp.up))
                step = 0.002
            }
            size = SIMD3<Int32>((simd_max(copy.size, SIMD3(repeating: step)) / step).rounded(.toNearestOrAwayFromZero))
        }

        var metres: SIMD3<Float> { SIMD3<Float>(size) * step }
    }

    /// Grown plants kept for the view, the last few dozen.
    final class PlantShapeMemo: @unchecked Sendable {
        static let shared = PlantShapeMemo()
        private let lock = NSLock()
        private var kept: [PlantShapeKey: Shape] = [:]
        private var order: [PlantShapeKey] = []
        static let most = 48
        /// How many plants it has grown, for the tests.
        private(set) var grown = 0

        func shape(_ key: PlantShapeKey) -> Shape {
            if let hit = lock.withLock({ kept[key] }) { return hit }
            let s = key.metres
            let mesh = key.spec.grow(size: Vec3(Double(s.x), Double(s.y), Double(s.z)), variant: UInt64(key.shape))
            let made = Shape(mesh: mesh, runs: [])
            lock.withLock {
                grown += 1
                kept[key] = made
                order.append(key)
                while order.count > Self.most { kept.removeValue(forKey: order.removeFirst()) }
            }
            return made
        }
    }

    /// The plants `copies` drawn as `look` draws a model: grown in the modes
    /// that show faces, every copy of one shape sharing its geometry; their
    /// boxes outlined in Wireframe, and in the accent round the `picked`.
    public static func plants(_ copies: [PlantCopy], look: Look, picked: Set<UUID> = []) -> SCNNode {
        let node = SCNNode()
        node.name = "Plants"
        var made: [PrototypeKey: SCNNode] = [:]
        let showsFaces = look.display != .wireframe
        for copy in copies {
            if showsFaces {
                let key = PlantShapeKey(copy)
                let worn = wornByPlant(look.dress.worn, faces: copy.faces, own: copy.spec)
                let wanted = PrototypeKey(shape: key, worn: worn)
                let prototype: SCNNode
                if let hit = made[wanted] {
                    prototype = hit
                } else {
                    var plantLook = look
                    plantLook.lit = []
                    plantLook.asked = []
                    plantLook.showsEdges = false
                    plantLook.dress.worn = worn
                    plantLook.dress.pictures = [:]
                    let drawn = model(PlantShapeMemo.shared.shape(key), look: plantLook)
                    let holder = SCNNode()
                    for part in [drawn.faces, drawn.depth].compactMap({ $0 }) { holder.addChildNode(part) }
                    made[wanted] = holder
                    prototype = holder
                }
                let placed = prototype.clone()
                placed.name = "Plant \(copy.part.uuidString)"
                placed.simdPosition = copy.foot
                placed.simdScale = copy.size / simd_max(key.metres, SIMD3(repeating: 1e-4))
                node.addChildNode(placed)
            }
            let isPicked = picked.contains(copy.part)
            if isPicked || !showsFaces,
               let outline = lines(boxEdges(copy), colour: isPicked ? .controlAccentColor : look.edgeColour,
                                   width: look.edgeWidth * look.scale) {
                outline.renderingOrder = Order.edges
                outline.name = plantBoxName
                node.addChildNode(outline)
            }
        }
        return node
    }

    struct PrototypeKey: Hashable {
        var shape: PlantShapeKey
        var worn: [ModelWorn]
    }

    /// What the model wears on a plant's box faces, said of the grown
    /// plant's own surfaces (`PlantFaces.generic`), and what it wears whole;
    /// a surface with nothing worn on its face wears its kind's own leaves,
    /// bark, pot or soil (`PlantSpec.dress`), as a newly grown plant does.
    static func wornByPlant(_ worn: [ModelWorn], faces: PlantFaces?, own spec: ModelerGrowth) -> [ModelWorn] {
        let generic = PlantFaces.generic
        var out = worn.filter { $0.surface == nil }
        let pairs = faces.map { [($0.leaves, generic.leaves), ($0.bark, generic.bark), ($0.pot, generic.pot),
                                 ($0.soil, generic.soil)] } ?? []
        for (own, grown) in pairs {
            guard var w = worn.first(where: { $0.surface == own }) else { continue }
            w.surface = grown
            out.append(w)
        }
        for w in spec.dress(generic) where !out.contains(where: { $0.surface == w.surface }) { out.append(w) }
        return out
    }

    /// The twelve edges of a copy's box.
    static func boxEdges(_ copy: PlantCopy) -> [[Vec3]] {
        let h = copy.size / 2
        let lo = SIMD3<Double>(Double(copy.foot.x - h.x), Double(copy.foot.y), Double(copy.foot.z - h.z))
        let hi = SIMD3<Double>(Double(copy.foot.x + h.x), Double(copy.foot.y + copy.size.y), Double(copy.foot.z + h.z))
        func c(_ x: Bool, _ y: Bool, _ z: Bool) -> Vec3 { Vec3(x ? hi.x : lo.x, y ? hi.y : lo.y, z ? hi.z : lo.z) }
        var runs: [[Vec3]] = []
        for y in [false, true] {
            runs.append([c(false, y, false), c(true, y, false), c(true, y, true), c(false, y, true), c(false, y, false)])
        }
        for x in [false, true] { for z in [false, true] { runs.append([c(x, false, z), c(x, true, z)]) } }
        return runs
    }
}
