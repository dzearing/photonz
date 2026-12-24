import Foundation
import Testing
@testable import PhotonzCore

/// The textures Texturing lays: each closed, each its own, each found by its
/// name, and the four that were brushes just as they were.
@Suite("Texturing")
struct SculptTextureKindTests {

    static let ball = SculptBrushTests.ball

    static let radius = 0.022

    static func stroke(_ kind: SculptTextureKind, _ brush: SculptBrush = .texturing) -> SculptStroke {
        var s = SculptBrushTests.stroke(brush, [Vec3(0, 0.0995, -0.01), Vec3(0, 0.1, 0), Vec3(0, 0.0995, 0.01)], radius: radius, strength: 0.6, detail: nil)
        if brush == .texturing { s.shape.kind = kind }
        s.shape.size = kind.size(radius: radius) * 1.25
        // The suite runs unoptimized: half as many triangles again would do.
        s.detail = s.target(detail: nil) * 1.4
        return s
    }

    /// Every texture on the ball, laid once and asked about by several tests.
    static let laid: [SculptTextureKind: SculptMesh] = {
        let kinds = SculptTextureKind.allCases
        return Dictionary(uniqueKeysWithValues: zip(kinds, sculptMap(kinds.count, least: 1) { try? ball.stroked(stroke(kinds[$0]), detail: 0.015) }).compactMap { k, m in m.map { (k, $0) } })
    }()

    /// The most it stands over the ball, on a grid of squares under the
    /// stroke.
    static func heights(_ m: SculptMesh) -> [Double] {
        var out = [Double](repeating: -1, count: 400)
        for p in m.positions where p.y > 0.05 {
            let i = Int(((p.x + 0.015) / 0.0015).rounded(.down)), j = Int(((p.z + 0.015) / 0.0015).rounded(.down))
            if (0..<20).contains(i), (0..<20).contains(j) { out[j * 20 + i] = max(out[j * 20 + i], Double(sculptLength(p)) - 0.1) }
        }
        return out.map { max($0, 0) }
    }

    @Test("Each stays one closed, well shaped skin", arguments: SculptTextureKind.allCases)
    func closed(_ kind: SculptTextureKind) throws {
        let q = try #require(Self.laid[kind], "\(kind) lays nothing").quality
        #expect(q.closed && q.pieces == 1 && q.smallestAngle >= 14.9, "\(kind): \(q)")
    }

    @Test("Each stands up by itself, and no two are the same surface")
    func distinct() throws {
        let all = try SculptTextureKind.allCases.map { ($0, Self.heights(try #require(Self.laid[$0]))) }
        for (i, (kind, h)) in all.enumerated() {
            let low = h.min() ?? 0, high = h.max() ?? 0, size = kind.size(radius: Self.radius) * 1.25
            #expect(high - low > size * 0.03, "\(kind) is flat: \(high - low)")
            for (other, g) in all[..<i] {
                let apart = zip(h, g).map { abs($0 - $1) }.reduce(0, +) / Double(h.count)
                #expect(apart > (high - low) * 0.05, "\(kind) and \(other)")
            }
        }
    }

    @Test("The four that were brushes are laid just as their own brushes laid them", arguments: [SculptTextureKind.scales, .pebbles, .wrinkles, .grain])
    func asBefore(_ kind: SculptTextureKind) throws {
        let own = try #require(SculptBrush(rawValue: kind.rawValue))
        let was = try Self.ball.stroked(Self.stroke(kind, own), detail: 0.015)
        #expect(Self.laid[kind]?.positions == was.positions && kind.wasBrush)
    }

    /// Everything a stroke seats on the ball.
    static func seats(_ s: SculptStroke) -> [SculptHide.Seat] {
        guard let target = s.detail, let first = s.path.first else { return [] }
        var edit = SculptEditMesh(ball), run = SculptBrushRun(stroke: s, target: Float(target))
        run.setFrames(edit, at: SIMD3(Float(first.x), Float(first.y), Float(first.z)), reach: Float(s.radius))
        run.dabs(&edit)
        return run.hide?.seats ?? []
    }

    @Test("Courses on the mirrored side run as those under the hand do, mirrored", arguments: [SculptTextureKind.brick, .knit])
    func mirrored(_ kind: SculptTextureKind) throws {
        // Slantwise, so one side steered by the other's way shows at once.
        let path = (0...8).map { i in
            let t = Double(i) / 8, at = Vec3(0.03 + 0.035 * t, 0.08 - 0.05 * t, 0.02 + 0.02 * t)
            return at * (0.1 / at.length)
        }
        var s = SculptBrushTests.stroke(.texturing, path, radius: 0.02, strength: 0.6, symmetry: .x, detail: nil)
        s.shape.kind = kind
        s.shape.size = kind.size(radius: 0.02) * 1.25
        s.detail = s.target(detail: nil) * 1.6
        let seats = Self.seats(s)
        func way(_ side: Float) -> SIMD3<Float> {
            // A course has no front and back: all are turned one way round.
            let these = seats.filter { $0.at.x * side > 0.02 }.map { $0.along * SIMD3(side, 1, 1) }
            let sum = these.reduce(SIMD3<Float>.zero) { $0 + (sculptDot($1, these[0]) < 0 ? -$1 : $1) }
            return sum / max(sculptLength(sum), 1e-9)
        }
        let right = way(1), left = way(-1)
        #expect(abs(sculptDot(right, left)) > 0.995, "\(right) and \(left)")
    }

    @Test("An old brush's name written down still opens")
    func saved() throws {
        let old = try JSONDecoder().decode(SculptBrush.self, from: Data(#""scales""#.utf8))
        #expect(SculptStroke(brush: old, path: [.zero], radius: 0.1).texturing == .scales)
    }

    @Test("Names are short, plain and lead to one texture each, whatever the case or spaces")
    func names() {
        var seen: Set<String> = []
        for kind in SculptTextureKind.allCases {
            #expect(kind.title.count <= 12, "\(kind.title)")
            for name in [kind.rawValue, kind.title] + kind.also {
                #expect(SculptTextureKind.named(name) == kind && SculptTextureKind.named(name.uppercased()) == kind, "\(name)")
                #expect(!name.contains("\u{2014}"))
            }
            #expect(Set(([kind.title] + kind.also).map { $0.lowercased() }).isDisjoint(with: seen))
            seen.formUnion(([kind.title] + kind.also).map { $0.lowercased() })
        }
        #expect(SculptTextureKind.named("cracked mud") == .mud && SculptTextureKind.named("lava") == nil)
    }

    @Test("Every name a brush went by still takes something up, and every texture does by its own")
    func commandNames() {
        for kind in SculptTextureKind.allCases {
            let took = SculptTool.named(kind.rawValue)
            #expect(took?.tool == .texturing && took?.texture == kind)
            #expect(SculptTool.names.contains(kind.rawValue))
        }
        #expect(SculptTool.named("texturing")?.tool == .texturing && SculptTool.named("draw")?.texture == nil && SculptTool.named("skin") == nil)
        #expect(Set(SculptTool.names).count == SculptTool.names.count)
    }

    // MARK: In hand

    private static let leaf = SculptTexture(name: "Leaf", width: 2, height: 1, values: [0, 255])!

    @Test("Size, depth and variety are set the same way for every texture; the rest only where it means something")
    func settings() {
        var d = SculptDesk()
        d.take(.texturing)
        for texture in SculptTextureKind.allCases.map(SculptTextureChoice.made) + [.own(Self.leaf)] {
            d.texture = texture
            #expect(d.extras.first == .size && d.extras.contains(.vary), "\(texture.title)")
            for extra in d.extras { #expect(extra.range(texture).contains(d.settings[extra]), "\(texture.title) \(extra)") }
            let more = Set(d.extras).subtracting([.size, .vary, .over])
            #expect(more == (texture == .made(.scales) ? [.width] : texture == .made(.pebbles) ? [.width, .point, .flat, .lines] : []), "\(texture.title)")
        }
        #expect(SculptTool.texturing.strengthTitle == "Depth" && SculptTool.draw.strengthTitle == "Strength")
    }

    @Test("Each texture keeps its own settings; the ring stays as wide as it is")
    func kept() {
        var d = SculptDesk()
        d.take(.texturing)
        d.texture = .made(.bark)
        d.settings[.size] = 0.5
        d.settings.strength = 0.9
        d.settings.size = 140
        d.texture = .made(.knit)
        #expect(d.settings.size == 140 && d.settings.strength == 0.6 && d.settings[.size] != 0.5)
        d.settings.size = 80
        d.take(.draw)
        #expect(d.settings.size == 30, "another brush's ring is its own")
        d.take(.texturing)
        d.texture = .made(.bark)
        #expect(d.settings.size == 80 && d.settings.strength == 0.9 && d.settings[.size] == 0.5)
    }

    @Test("A stroke lays the texture in hand, as big as it is set and as fine as it needs")
    func strokes() throws {
        var d = SculptDesk()
        d.take(.texturing)
        for kind in SculptTextureKind.allCases {
            d.texture = .made(kind)
            d.settings[.size] = 0.4
            let s = try #require(d.stroke(metresPerPoint: 0.001, detail: 0.02))
            #expect(s.brush == .texturing && s.texturing == kind && abs((s.shape.size ?? 0) - 0.04) < 1e-9)
            #expect((s.detail ?? 1) < 0.02 && (s.detail ?? 0) >= s.radius / 100, "\(kind): \(s.radius / (s.detail ?? 1)) to a radius")
            // As small as it goes there are still triangles to show it.
            d.settings[.size] = 0
            let small = try #require(d.stroke(metresPerPoint: 0.001, detail: 0.02))
            #expect((small.shape.size ?? 0) / (small.detail ?? 1) >= 5, "\(kind)")
        }
        #expect(d.stroke(metresPerPoint: 0.001, shift: true)?.brush == .smooth)
    }

    @Test("A picture of one's own is a texture too: whole up to its corners, and as deep for its size")
    func own() throws {
        var d = SculptDesk()
        d.take(.texturing)
        d.texture = .own(Self.leaf)
        #expect(d.settings.falloff == .flat && d.settings[.size] == 1 && d.settings[.vary] == 0 && d.texture.title == "Leaf")
        let whole = try #require(d.stroke(metresPerPoint: 0.001))
        #expect(whole.brush == .draw && whole.shape.texture == Self.leaf && whole.shape.textureSize == 1 && whole.shape.kind == nil)
        d.settings[.size] = 0.25
        let small = try #require(d.stroke(metresPerPoint: 0.001))
        #expect(small.shape.textureSize == 0.25 && abs(small.strength - whole.strength / 4) < 1e-9)
        d.settings[.size] = 9
        #expect(d.stroke(metresPerPoint: 0.001)?.shape.textureSize == 1, "never wider than the ring")
        // Another picture is set as the last one was; a made one as it was.
        d.texture = .own(SculptTexture(name: "Star", width: 1, height: 2, values: [0, 9])!)
        #expect(d.settings[.size] == 1.5, "kept as set")
        d.texture = .made(.scales)
        #expect(d.settings.falloff == .smooth)
        #expect(d.stroke(metresPerPoint: 0.001, shift: true)?.shape.texture == nil)
    }

    @Test("Shift and its letter go through the textures and round to the first")
    func cycles() {
        var d = SculptDesk()
        d.take(.texturing)
        var seen: [SculptTextureKind?] = []
        for _ in SculptTextureKind.allCases { d.nextTexture(); seen.append(d.texture.kind) }
        #expect(Set(seen).count == SculptTextureKind.allCases.count && d.texture == .made(.scales))
        d.texture = .own(Self.leaf)
        d.nextTexture()
        #expect(d.texture == .made(.scales))
        #expect(d.cycled(forLetter: "e") == .texturing && SculptGroup.texture.cycleLine == "\u{21E7}E cycles")
    }

    @Test("The gallery shows each by the mark it makes: none empty, and no two alike")
    func pictures() throws {
        let shown = SculptTextureKind.allCases.map(SculptTextureChoice.made) + [.own(SculptTextureTests.corner)]
        let made = sculptMap(shown.count, least: 1) { SculptSample.picture(shown[$0], width: 32, height: 24, coarse: 3)?.bytes ?? [] }
        for i in shown.indices {
            #expect(made[i].contains { $0 > 100 }, "\(shown[i].title) is blank")
            for j in 0..<i {
                let apart = Double(zip(made[i], made[j]).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(max(made[i].count, 1))
                #expect(apart > 2, "\(shown[i].title) and \(shown[j].title): \(apart)")
            }
        }
    }

    // MARK: Asked for by an agent

    private static func asked(_ json: String) throws -> SculptStroke? {
        guard case .sculpt(.stroke(let s, _))? = try AgentModelerTests.call(#"{"steps": [\#(json)]}"#).steps.first else { return nil }
        return s
    }

    @Test("An agent lays every texture by its name, and the old brushes by theirs")
    func byName() throws {
        for kind in SculptTextureKind.allCases {
            let s = try Self.asked(#"{"stroke": "texturing", "texture": "\#(kind.rawValue)", "path": [[0,0,1]], "radius": 0.1, "size": 0.02, "vary": 0.3}"#)
            #expect(s?.brush == .texturing && s?.texturing == kind && s?.shape.size == 0.02 && s?.shape.vary == 0.3 && s?.shape.textureFrom == nil)
            #expect(s?.falloff == .smooth)
        }
        for name in ["scales", "pebbles", "wrinkles", "grain"] {
            #expect(try Self.asked(#"{"stroke": "\#(name)", "path": [[0,0,1]], "radius": 0.1}"#)?.texturing?.rawValue == name)
        }
        #expect(try Self.asked(#"{"stroke": "texturing", "texture": "Cracked Mud", "path": [[0,0,1]], "radius": 0.1}"#)?.texturing == .mud)
    }

    @Test("An agent's own picture is laid by the same brush, its size in metres")
    func ownByAgent() throws {
        let s = try #require(try Self.asked(#"{"stroke": "texturing", "texture": "leaf.png", "path": [[0,0,1]], "radius": 0.1, "size": 0.05, "strength": 0.8}"#))
        #expect(s.brush == .draw && s.shape.textureFrom == "leaf.png" && s.shape.textureSize == 0.25 && s.falloff == .flat && abs(s.strength - 0.2) < 1e-9)
        #expect(s.shape.size == nil)
    }

    @Test("Refusals say what there is", arguments: [
        (#"{"stroke": "texturing", "path": [[0,0,1]], "radius": 0.1}"#, "needs \"texture\": one of scales"),
        (#"{"stroke": "texturing", "texture": "lava", "path": [[0,0,1]], "radius": 0.1}"#, "there is no texture lava"),
        (#"{"stroke": "draw", "texture": "bark", "path": [[0,0,1]], "radius": 0.1}"#, "\"stroke\": \"texturing\""),
        (#"{"stroke": "scales", "texture": "a.png", "path": [[0,0,1]], "radius": 0.1}"#, "takes no texture"),
    ])
    func refusals(_ json: String, _ words: String) throws {
        let said = try AgentModelerTests.refusal(#"{"steps": [\#(json)]}"#)
        #expect(said?.contains(words) == true, "\(json): \(said ?? "accepted")")
    }
}
