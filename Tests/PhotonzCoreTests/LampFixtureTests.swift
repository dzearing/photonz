import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Lamps built by rules as parts of a model (`LampFixture`).
@Suite("Lamps in a model")
struct LampFixtureTests {

    @Test("Every lamp fills the box it is given", arguments: LampKind.allCases)
    func fillsItsBox(kind: LampKind) {
        for (facing, up) in [(0.0, false), (90, false), (180, true), (270, true)] {
            let spec = LampSpec(kind: kind, facing: facing, up: up)
            let (_, size) = spec.box(at: .zero, size: kind.standardSize)
            let mesh = spec.grow(size: size), (lo, hi) = mesh.bounds
            #expect(mesh.triangleCount > 20)
            for (a, b) in [(lo.x, -size.x / 2), (hi.x, size.x / 2), (lo.y, 0), (hi.y, size.y), (lo.z, -size.z / 2), (hi.z, size.z / 2)] {
                #expect(abs(Double(a) - b) < 0.004, "\(kind) facing \(facing): \(lo) \(hi) in \(size)")
            }
            #expect(mesh.surfaceNames.contains(LampSpec.bulb))
            #expect(mesh.surfaceNames.contains(LampSpec.metal))
            for n in mesh.normals { #expect(abs(meshLength(n) - 1) < 0.01) }
        }
    }

    /// All the light a lamp gives, in lumens, summed over its lights.
    static func lumens(_ lights: [LitLight]) -> Double {
        lights.reduce(0) { sum, l in
            let c = LitColor.linear(l.rgb), candela = l.intensity * 1000 * (0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z)
            switch l.kind {
            case .omni: return sum + candela * 4 * .pi
            case .area: return sum + candela * .pi
            default:
                // Its cone, soft edge and all, added up ring by ring.
                var total = 0.0
                let steps = 2000
                for i in 0..<steps {
                    let a = (Double(i) + 0.5) / Double(steps) * .pi / 2
                    let to = l.position + l.direction * cos(a) + l.direction.cross(Vec3(1, 0, 0)).normalized * sin(a)
                    total += l.coneFactor(toward: to) * 2 * .pi * sin(a) * (.pi / 2 / Double(steps))
                }
                return sum + candela * total
            }
        }
    }

    @Test("Its lights give its lumens, dimmed by its level, and none when it is off", arguments: LampKind.allCases)
    func givesItsLumens(kind: LampKind) {
        var spec = LampSpec(kind: kind, lumens: 800)
        let (foot, size) = spec.box(at: Vec3(1, 2, 3), size: kind.standardSize)
        let lo = Vec3(foot.x - size.x / 2, foot.y, foot.z - size.z / 2), hi = Vec3(foot.x + size.x / 2, foot.y + size.y, foot.z + size.z / 2)
        let full = spec.lights(lo, hi)
        #expect(abs(Self.lumens(full) - 800) < 80, "\(kind): \(Self.lumens(full))")
        for l in full {
            #expect(l.position.x > lo.x - 0.01 && l.position.x < hi.x + 0.01)
            #expect(l.position.y > lo.y - 0.01 && l.position.y < hi.y + 0.01)
            #expect(l.position.z > lo.z - 0.01 && l.position.z < hi.z + 0.01)
        }
        spec.level = 0.25
        #expect(abs(Self.lumens(spec.lights(lo, hi)) - 200) < 20)
        spec.level = 0
        #expect(spec.lights(lo, hi).isEmpty)
        #expect(!spec.isOn)
    }

    @Test("A hung lamp hangs from its point, a wall light stands off its wall the way it faces")
    func standsWhereSaid() {
        let pendant = LampSpec(kind: .pendant).box(at: Vec3(0, 2.7, 0), size: Vec3(0.4, 1, 0.4))
        #expect(abs(pendant.foot.y - 1.7) < 1e-9)
        let sconce = LampSpec(kind: .sconce, facing: 90).box(at: Vec3(-2, 1.7, 0), size: Vec3(0.1, 0.24, 0.13))
        #expect(abs(sconce.foot.x - (-2 + 0.065)) < 1e-9)
        #expect(abs(sconce.size.x - 0.13) < 1e-9 && abs(sconce.size.z - 0.1) < 1e-9)
        #expect(LampSpec(kind: .table).box(at: Vec3(1, 0.7, 2), size: Vec3(0.3, 0.5, 0.3)).foot == Vec3(1, 0.7, 2))
    }

    @Test("Said loosely, saved, and a lamp from a later version still opens")
    func words() throws {
        #expect(LampKind(named: "Recessed downlight") == .downlight)
        #expect(LampKind(named: "wall light") == .sconce)
        #expect(LampKind(named: "LED strip") == .strip)
        #expect(LampKind(named: "chair") == nil)
        let spec = LampSpec(kind: .sconce, lumens: 420, kelvin: 3000, level: 0.5, facing: 90)
        #expect(try JSONDecoder().decode(LampSpec.self, from: JSONEncoder().encode(spec)) == spec)
        #expect(try JSONDecoder().decode(LampSpec.self, from: Data(#"{"kind":"chandelier"}"#.utf8)).kind == .table)
        #expect(LampSpec(kind: .strip, lumens: .nan, kelvin: 100, level: 7, facing: -90).bounded
            == LampSpec(kind: .strip, lumens: 900, kelvin: 1800, level: 1, facing: 270))
    }

    static func solid() -> (ModeledSolid, lamp: UUID, group: UUID, wall: UUID) {
        var lamp = ModelerPart(name: "Lamp", body: ModelRef(fileExtension: "pzsolid"))
        lamp.lamp = LampSpec(kind: .table, level: 0.6)
        let group = ModelerPart(group: "Lights", children: [lamp])
        let wall = ModelerPart(name: "Wall", body: ModelRef(fileExtension: "pzsolid"))
        var solid = ModeledSolid(body: ModelRef(fileExtension: "pzsolid"), colorHex: "#FFFFFF")
        solid.partTree = ModelerPartTree([group, wall])
        return (solid, lamp.id, group.id, wall.id)
    }

    @Test("Its dimmer is keyed on it or on a group round it, and rests where it was set")
    func keyedDimmer() {
        var (solid, lamp, group, _) = Self.solid()
        #expect(solid.partValue(lamp, .light, atMS: 0, cycleMS: 4000) == 60)
        solid.settingPartKey(group, .light, atMS: 0, value: 0)
        solid.settingPartKey(group, .light, atMS: 2000, value: 100)
        var dawn = solid, dusk = solid
        dawn.dimLamps(atMS: 0, cycleMS: 4000)
        dusk.dimLamps(atMS: 2000, cycleMS: 4000)
        #expect(dawn.lamps[lamp]?.level == 0)
        #expect(dusk.lamps[lamp]?.level == 1)
        // Its own keys win over its group's.
        solid.settingPartKey(lamp, .light, atMS: 0, value: 30)
        solid.dimLamps(atMS: 0, cycleMS: 4000)
        #expect(solid.lamps[lamp]?.level == 0.3)
        // Light moves nothing.
        #expect(solid.partPoses(atMS: 1000, cycleMS: 4000).isEmpty)
    }

    @Test("A copy of a lamp is a lamp")
    func copies() throws {
        let (solid, lamp, _, _) = Self.solid()
        var tree = solid.partTree
        let copy = try #require(tree.duplicate(lamp) { _ in true })
        #expect(tree.node(copy)?.lamp == LampSpec(kind: .table, level: 0.6))
    }
}
