import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import simd
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A pattern made by code laid on a material, drawn by the real-light
/// renderer: it shows, it lies the way its placement turns it, its size is in
/// real units, and its relief catches a low sun
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Material patterns, rendered", .serialized)
struct MaterialPatternRenderTests {

    static let size = CGSize(width: 320, height: 240)
    static let quality = LightTransport.Quality(samples: 8, airSteps: 4, bounces: 1, samplesPerPass: 8)
    nonisolated(unsafe) static let renderer = LightTransport()

    static let camera = LitCamera(position: Vec3(0, 1.1, 0.75), target: Vec3(0, 0.1, 0), fieldOfView: 40)
    /// The top of the slab, where everything is read.
    static let top = 0.1

    static func scene(_ material: LitMaterial, sun: Vec3 = Vec3(0.3, 1, 0.5)) -> LitScene {
        let slab = LitSolid.box(size: Vec3(0.7, 0.2, 0.7), at: .zero, material: material, name: "slab")
        return LitScene(camera: camera, lights: [.sun(from: sun, intensity: 3)], solids: [slab], ambient: 0.15)
    }

    static func lumas(_ material: LitMaterial, sun: Vec3 = Vec3(0.3, 1, 0.5),
                      along: (Double) -> Vec3) throws -> [Double] {
        let lt = try #require(renderer)
        let frame = try #require(lt.render(scene(material, sun: sun), size: size, quality: quality))
        keep(frame.image)
        let shot = NaturalMaterialRenderTests.Shot(frame.image)
        return try stride(from: -0.25, through: 0.25, by: 0.0025).map { t in
            let at = try #require(camera.project(along(t), in: size))
            return NaturalMaterialRenderTests.Shot.luma(shot.at(Int(at.x.rounded()), Int(at.y.rounded())))
        }
    }

    /// With PHOTONZ_PATTERN_SHOTS naming a folder, every picture read is
    /// kept there to look at.
    static func keep(_ image: CGImage) {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_PATTERN_SHOTS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("pattern-\(Int(Date().timeIntervalSince1970 * 1000)).png")
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, image, nil)
        CGImageDestinationFinalize(d)
    }

    static func spread(_ v: [Double]) -> Double {
        let m = v.reduce(0, +) / Double(v.count)
        return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot()
    }

    /// How much the reading changes from end to end, step by step.
    static func change(_ v: [Double]) -> Double {
        zip(v.dropFirst(), v).map { abs($0 - $1) }.reduce(0, +)
    }

    /// The reading averaged over five samples, so the trace's grain is not
    /// counted as change.
    static func smoothed(_ v: [Double]) -> [Double] {
        stride(from: 0, to: v.count - 4, by: 5).map { i in v[i..<(i + 5)].reduce(0, +) / 5 }
    }

    static func ceramic(_ pattern: MaterialPattern?, _ place: MaterialPlacement? = nil) -> LitMaterial {
        NaturalMaterial.ceramic.material(tintHex: "#E8E4DC").laid(pattern, placement: place)
    }

    static func acrossZ(_ t: Double) -> Vec3 { Vec3(0.02, top, t) }
    static func acrossX(_ t: Double) -> Vec3 { Vec3(t, top, 0.02) }

    // MARK: It shows

    @Test func aPatternShowsWhereThePlainMaterialIsEven() throws {
        let plain = Self.spread(try Self.lumas(Self.ceramic(nil), along: Self.acrossZ))
        let striped = MaterialPattern(kind: .stripes, size: 0.05, colorHex: "#2A2420", contrast: 0.8, stretch: 200,
                                      relief: 0)
        let banded = Self.spread(try Self.lumas(Self.ceramic(striped), along: Self.acrossZ))
        #expect(banded > plain * 4, "striped spread \(banded) against plain \(plain)")
        #expect(banded > 0.05)
    }

    @Test func everyKindShows() throws {
        let plain = Self.spread(try Self.lumas(Self.ceramic(nil), along: Self.acrossZ))
        for kind in MaterialPattern.Kind.made {
            var p = MaterialPattern(kind: kind, colorHex: "#20201E", contrast: 0.9)
            p.relief = 0
            if kind == .noise { p.size = 0.04 }
            if kind == .cells { p.size = 0.08 }
            if kind == .rings { p.size = 0.01 }
            let s = Self.spread(try Self.lumas(Self.ceramic(p), along: Self.acrossZ))
            #expect(s > plain * 3, "\(kind) spread \(s) against plain \(plain)")
        }
    }

    @Test func aSpeciesShowsInTheRealLightPicture() throws {
        // A wood compiles into the trace and lights its own pale wood with
        // its own grain (`realistic-wood-species-grain-cuts-and-finishes-p`).
        var change = MaterialPattern.Change()
        change.species = .walnut
        change.relief = 0
        let walnut = change.applied(to: nil, on: .rawWood)
        let plain = try Self.lumas(Self.ceramic(nil), along: Self.acrossZ)
        let wood = try Self.lumas(Self.ceramic(walnut), along: Self.acrossZ)
        let mean = { (v: [Double]) in v.reduce(0, +) / Double(v.count) }
        #expect(Self.spread(wood) > Self.spread(plain) * 3, "walnut spread \(Self.spread(wood))")
        // Walnut's own dark brown, not the pale ceramic it lies on.
        #expect(mean(wood) < mean(plain) * 0.6, "walnut \(mean(wood)) against ceramic \(mean(plain))")
    }

    // MARK: Real units and the way it runs

    @Test func itsSizeIsInMetres() throws {
        // Each band is its own shade, so the reading steps at every band's
        // edge: bands 5 cm wide step about twice as often over 50 cm as
        // bands 10 cm wide, whatever shades they drew. Summed over three
        // seeds so no one draw of shades decides it.
        func steps(_ size: Double) throws -> Double {
            try (0..<3).map { seed -> Double in
                let p = MaterialPattern(kind: .stripes, size: size, colorHex: "#000000", contrast: 0.9,
                                        sharpness: 1, warp: 0, stretch: 200, relief: 0, seed: seed)
                return Self.change(Self.smoothed(try Self.lumas(Self.ceramic(p), along: Self.acrossZ)))
            }.reduce(0, +)
        }
        let five = try steps(0.05), ten = try steps(0.1)
        #expect(five > ten * 1.4, "5 cm bands changed by \(five), 10 cm by \(ten)")
    }

    @Test func aTurnSwingsTheBandsRound() throws {
        let p = MaterialPattern(kind: .stripes, size: 0.05, colorHex: "#000000", contrast: 0.9, sharpness: 1,
                                warp: 0, stretch: 200, relief: 0)
        // Level, the bands lie along x: reading across z crosses them, along
        // x does not.
        let flatZ = Self.spread(try Self.lumas(Self.ceramic(p), along: Self.acrossZ))
        let flatX = Self.spread(try Self.lumas(Self.ceramic(p), along: Self.acrossX))
        #expect(flatZ > flatX * 3, "level: across z \(flatZ), along x \(flatX)")
        let turned = MaterialPlacement(turn: 90)
        let turnZ = Self.spread(try Self.lumas(Self.ceramic(p, turned), along: Self.acrossZ))
        let turnX = Self.spread(try Self.lumas(Self.ceramic(p, turned), along: Self.acrossX))
        #expect(turnX > turnZ * 3, "turned: along x \(turnX), across z \(turnZ)")
    }

    @Test func aShiftMovesTheBands() throws {
        let p = MaterialPattern(kind: .stripes, size: 0.1, colorHex: "#000000", contrast: 0.9, sharpness: 1,
                                warp: 0, stretch: 200, relief: 0)
        let a = try Self.lumas(Self.ceramic(p), along: Self.acrossZ)
        let b = try Self.lumas(Self.ceramic(p, MaterialPlacement(shiftAcross: 0.05)), along: Self.acrossZ)
        let diff = zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Double(a.count)
        #expect(diff > 0.05, "half a band's shift changed the reading by \(diff)")
    }

    // MARK: Relief

    @Test func reliefCatchesALowSun() throws {
        // No colour at all: only the joints' relief can make the top uneven.
        let low = Vec3(1, 0.18, 0.15)
        let flat = MaterialPattern(kind: .cells, size: 0.08, contrast: 0, relief: 0)
        var deep = flat
        deep.relief = 0.004
        let without = Self.spread(try Self.lumas(Self.ceramic(flat), sun: low, along: Self.acrossX))
        let with = Self.spread(try Self.lumas(Self.ceramic(deep), sun: low, along: Self.acrossX))
        #expect(with > without * 2, "relief spread \(with) against none \(without)")
    }

    // MARK: The model's own metres

    @Test func aModelDrawnSmallerKeepsItsPatternToItsOwnMetres() {
        let p = MaterialPattern(kind: .stripes, size: 0.15)
        let full = MaterialPatternShader.entries(p, placement: nil, scale: 1)
        let tenth = MaterialPatternShader.entries(p, placement: nil, scale: 0.1)
        #expect(full.count == MaterialPatternShader.stride)
        #expect(abs(full[1].x - 0.15) < 1e-6)
        #expect(abs(tenth[1].x - 0.015) < 1e-6)
        #expect(abs(tenth[2].z - Float(p.bounded.relief * 0.1)) < 1e-7)
    }

    @Test func aModelsMiddleIsWherePatternsAreMeasuredFrom() {
        // A point q in the drawn frame is q / scale + middle in the model:
        // the pattern starts where the model's origin is, not its middle.
        let place = MaterialPlacement(shiftAlong: 0.2)
        let middle = Vec3(1, 0, 0)
        let e = MaterialPatternShader.entries(MaterialPattern(kind: .stripes), placement: place, scale: 0.5,
                                              middle: middle)
        // Along x: (q.x - start) / size must equal (q.x / 0.5 + 1 - 0.2) / size_model.
        let start = Double(e[5].x)
        let q = 0.3
        let inShader = (q - start) / Double(e[1].x)
        let inModel = (q / 0.5 + 1 - 0.2) / 0.15
        #expect(abs(inShader - inModel) < 1e-5)
    }

    @Test func noPatternIsAllZero() {
        #expect(MaterialPatternShader.entries(nil, placement: nil).allSatisfy { $0 == .zero })
    }
}
