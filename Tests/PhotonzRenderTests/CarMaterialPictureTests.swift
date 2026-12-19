import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// Pictures of the car materials for looking at. Off unless
/// `PHOTONZ_LIGHT_DUMP` names a folder; `PHOTONZ_LIGHT_ONLY` picks one.
@Suite("Car material pictures", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil))
struct CarMaterialPictureTests {

    /// What stood in for each car material before they existed.
    @Test func before() throws {
        let lt = try #require(LightTransport())
        let shots: [(String, NaturalMaterial, String)] = [
            ("paint-as-glossy-plastic", .glossyPlastic, "#8E0A12"), ("chrome-as-polished-steel", .polishedSteel, "#FFFFFF"),
            ("brushed-aluminum", .brushedAluminum, "#FFFFFF"), ("tinted-glass-as-clear-glass", .clearGlass, "#1A1F24"),
            ("rubber-black", .rubber, "#0A0A0A"), ("carbon-as-glossy-plastic", .glossyPlastic, "#121315"),
        ]
        for (name, material, hex) in shots
        where LightTransportDumpTests.only == nil || LightTransportDumpTests.only == name {
            let image = try #require(CarStudio.traced(lt, material, hex: hex, quality: .export))
            LightTransportDumpTests.write(image, "before/\(name).png")
        }
    }
}

extension CarMaterialPictureTests {
    static let finishes: [NaturalMaterial] = [.carPaint, .chrome, .brushedAluminum, .tintedGlass, .rubber, .carbonFiber, .light]

    /// Each car material on the sphere and the body under the studio preset.
    @Test func after() throws {
        let lt = try #require(LightTransport())
        for material in Self.finishes
        where LightTransportDumpTests.only == nil || LightTransportDumpTests.only == material.rawValue {
            let hex = material == .rubber ? "#0A0A0A" : material.defaultColorHex
            let image = try #require(CarStudio.tracedOnSweep(lt, material, hex: hex, quality: .still,
                                                             size: CGSize(width: 1920, height: 960)))
            LightTransportDumpTests.write(image, "after/\(material.rawValue).png")
        }
    }
}

extension CarMaterialPictureTests {
    /// Close up on a 14 cm ball: flakes, tows, a lamp.
    @Test func close() throws {
        typealias T = CarMaterialRenderTests
        let big = CGSize(width: 960, height: 960)
        let shots: [(String, NaturalMaterial, String, MaterialTuning?)] = [
            ("paint", .carPaint, "#0B3C6E", nil),
            ("paint-flake-1mm", .carPaint, "#0B3C6E", MaterialTuning(flake: 1, flakeSize: 0.001)),
            ("paint-solid", .carPaint, "#0B3C6E", MaterialTuning(flake: 0)),
            ("paint-satin", .carPaint, "#0B3C6E", MaterialTuning(gloss: 0)),
            ("carbon", .carbonFiber, "#55575B", MaterialTuning(weave: 0.004)),
            ("glass", .tintedGlass, "#1F262B", nil),
            ("rubber", .rubber, "#050505", nil), ("light", .light, "#FF2A1A", MaterialTuning(brightness: 1.5)),
        ]
        for (name, material, hex, tuning) in shots
        where LightTransportDumpTests.only == nil || LightTransportDumpTests.only == name {
            let shot = try T.ballPicture(material, hex, tuning: tuning, size: big, quality: .still)
            LightTransportDumpTests.write(shot, "close/\(name).png")
        }
    }
}
