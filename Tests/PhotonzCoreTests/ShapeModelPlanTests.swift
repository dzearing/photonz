import Foundation
@testable import PhotonzCore
import Testing

@Suite("The model that reads the shape in pictures")
struct ShapeModelPlanTests {

    @Test("Its weights are pinned files with sizes, in its own folder")
    func pinned() {
        for f in ShapeModelPlan.modelFiles {
            #expect(f.bytes > 0 && f.name.hasPrefix(ShapeModelPlan.id + "/") && f.url.host() == "huggingface.co")
            #expect(f.url.path().split(separator: "/").contains { $0.count == 40 }, "\(f.url)")
        }
        #expect(ShapeModelPlan.downloadBytes(hasTools: false) - ShapeModelPlan.downloadBytes(hasTools: true) == AskPictureModelPlan.toolsBytes)
        #expect(AskBuiltInModels.sizeWords(ShapeModelPlan.downloadBytes(hasTools: true)) == "3.7 GB")
    }

    @Test("It keeps off the other models' ports, and runs offline")
    func runs() {
        let folder = URL(fileURLWithPath: "/tmp/Models"), all = ShapeModelPlan.serverEnvironment(in: folder, port: 20_800)
        #expect(!ShapeModelPlan.ports.overlaps(AskPictureModelPlan.ports))
        #expect(all["PHOTONZ_SHAPE_PORT"] == "20800" && all["PHOTONZ_SHAPE_MODEL"] == "/tmp/Models/picture-shape")
        #expect(all["PHOTONZ_PICTURE_MODEL"] == nil && all["HF_HUB_OFFLINE"] == "1")
        #expect(ShapeModelPlan.fits(memoryGigabytes: 16) && !ShapeModelPlan.fits(memoryGigabytes: 8))
    }

    @Test("What it answers is read whole or not at all")
    func readings() {
        let floats: [Float] = [0, 0, 1, 1, 0, 0, 0, 1, 0, 0, 0, 1, 5, 6, 7, 8], bytes = floats.withUnsafeBytes { Data($0) }
        let r = ShapeModelPlan.readings(bytes, side: 2)
        #expect(r?.facing[1] == SIMD3(1, 0, 0) && r?.near == [5, 6, 7, 8])
        #expect(ShapeModelPlan.readings(bytes.dropLast(), side: 2) == nil)
    }
}
