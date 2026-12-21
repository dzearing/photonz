import Foundation
import Testing
@testable import PhotonzCore

/// A person's own photo of a surface becomes a material: its light evened
/// out, its relief and polish read from its light and dark, laid on the model
/// by box projection (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Photo materials")
struct PhotoMaterialTests {

    /// A photo of nothing in particular that does not tile: a ramp left to
    /// right and top to bottom, with speckle, so its last column is far from
    /// its first.
    static func ramp(_ w: Int = 64, _ h: Int = 48, seed: UInt64 = 7) -> PhotoPixels {
        var rng = seed
        func next() -> Float {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Float((rng >> 33) % 1000) / 1000
        }
        var rgb: [Float] = []
        for y in 0..<h {
            for x in 0..<w {
                let fx = Float(x) / Float(w - 1), fy = Float(y) / Float(h - 1)
                let s = next() * 0.08
                rgb += [0.2 + 0.6 * fx + s, 0.3 + 0.4 * fy + s, 0.5 - 0.3 * fx + s]
            }
        }
        return PhotoPixels(width: w, height: h, rgb: rgb)
    }

    /// Light tiles with dark joints between them every `pitch` pixels, as a
    /// tiled floor photographed from above.
    static func tiles(_ w: Int = 64, _ h: Int = 64, pitch: Int = 16) -> PhotoPixels {
        var rgb: [Float] = []
        for y in 0..<h {
            for x in 0..<w {
                let joint = x % pitch < 2 || y % pitch < 2
                rgb += joint ? [0.08, 0.08, 0.08] : [0.8, 0.78, 0.74]
            }
        }
        return PhotoPixels(width: w, height: h, rgb: rgb)
    }

    // MARK: A photo is a kind of pattern

    @Test func aPhotoIsAPatternKindAPersonReads() {
        #expect(MaterialPattern.Kind.photo.title == "Photo")
        #expect(MaterialPattern.Kind(named: "photo") == .photo)
        #expect(MaterialPattern.Kind(named: "picture") == .photo)
        #expect(MaterialPattern.Kind.made.contains(.photo) == false)
        #expect(MaterialPattern.Kind.made == [.noise, .cells, .stripes, .rings])
    }

    @Test func aPhotoPatternNamesItsFileAndStartsAsTheWholePhoto() {
        let p = MaterialPattern(kind: .photo, photo: "/Users/someone/Pictures/oak.jpg")
        #expect(p.photo == "/Users/someone/Pictures/oak.jpg")
        // A photo shows itself in full: contrast is how much of its colour
        // the surface takes.
        #expect(p.contrast == 1)
        // One tile is a sensible piece of a surface: well under a room, well
        // over a tile joint.
        #expect(p.size >= 0.2 && p.size <= 2)
        #expect(p.bounded == p)
    }

    @Test func aPhotoPathIsKeptAsSaidAndAnEmptyOneIsNone() {
        #expect(MaterialPattern(kind: .photo, photo: "  /tmp/a.png ").bounded.photo == "/tmp/a.png")
        #expect(MaterialPattern(kind: .photo, photo: "   ").bounded.photo == nil)
        // A pattern made by code carries no photo.
        #expect(MaterialPattern(kind: .cells, photo: "/tmp/a.png").bounded.photo == nil)
    }

    @Test func aChangeSaysThePhoto() {
        var change = MaterialPattern.Change()
        change.kind = .photo
        change.photo = "/tmp/oak.jpg"
        change.size = 0.9
        let p = change.applied(to: MaterialPattern(kind: .stripes))
        #expect(p.kind == .photo)
        #expect(p.photo == "/tmp/oak.jpg")
        #expect(p.size == 0.9)
        #expect(MaterialPattern.Change.names.contains("photo"))
        // Changing a photo pattern's size keeps its photo.
        var bigger = MaterialPattern.Change()
        bigger.size = 1.2
        #expect(bigger.applied(to: p).photo == "/tmp/oak.jpg")
    }

    @Test func anOlderDocumentWithoutAPhotoStillReads() throws {
        let old = ##"{"kind":"cells","size":0.3,"colorHex":"#000000","contrast":0.25,"sharpness":0.85,"warp":0.1,"stretch":1,"relief":0.002,"seed":0}"##
        let p = try JSONDecoder().decode(MaterialPattern.self, from: Data(old.utf8))
        #expect(p.kind == .cells)
        #expect(p.photo == nil)
        let photo = MaterialPattern(kind: .photo, photo: "/tmp/oak.jpg")
        let back = try JSONDecoder().decode(MaterialPattern.self, from: JSONEncoder().encode(photo))
        #expect(back == photo)
    }

    // MARK: Its own light taken away

    @Test func theLightItWasTakenInIsEvenedOut() {
        // Speckle under a lamp: one side three times as bright as the other.
        var lit = Self.speckle(96, 64)
        for y in 0..<64 {
            for x in 0..<96 {
                let gain = exp(1.1 * (Float(x) / 95 - 0.5))
                for c in 0..<3 { lit.rgb[(y * 96 + x) * 3 + c] *= gain }
            }
        }
        func sides(_ p: PhotoPixels) -> Double {
            let l = p.luminance
            var left = 0.0, right = 0.0
            for y in 0..<64 { for x in 0..<96 { if x < 24 { left += Double(l[y * 96 + x]) } else if x >= 72 { right += Double(l[y * 96 + x]) } } }
            return right / left
        }
        let even = TileablePhoto.evened(lit)
        #expect(sides(lit) > 2)
        #expect(abs(sides(even) - 1) < 0.08, "right over left \(sides(even))")
        // Its average and its own speckle stay.
        #expect(abs(TileablePhoto.mean(even).x - TileablePhoto.mean(lit).x) < 0.01)
        #expect(TileablePhoto.spread(even) > TileablePhoto.spread(Self.speckle(96, 64)) * 0.85)
    }

    @Test func aPhotoTakenInEvenLightIsLeftAlone() {
        let photo = Self.speckle(96, 64), even = TileablePhoto.evened(photo)
        let worst = zip(photo.rgb, even.rgb).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 0.06, "moved by \(worst)")
        let bad = PhotoPixels(width: 4, height: 4, rgb: [0.1])
        #expect(TileablePhoto.evened(bad) == bad)
    }

    @Test func aPhotoTakenAsItIsShowsASeamWhereItRepeats() {
        // The ramp's last column is far from its first: repeated, the edge
        // shows as a line many times stronger than any two neighbours inside.
        #expect(TileablePhoto.seamScore(Self.ramp()) > 5)
        #expect(TileablePhoto.seamScore(PhotoPixels(width: 1, height: 1, rgb: [0.5, 0.5, 0.5])) == 0)
    }

    /// Grain with no light falling across it: a surface's own texture.
    static func speckle(_ w: Int = 64, _ h: Int = 48) -> PhotoPixels {
        var rng: UInt64 = 11
        var rgb: [Float] = []
        for _ in 0..<(w * h) {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let v = 0.2 + Float((rng >> 33) % 1000) / 1000 * 0.5
            rgb += [v, v * 0.9, v * 0.7]
        }
        return PhotoPixels(width: w, height: h, rgb: rgb)
    }

    // MARK: Relief and polish read from it

    @Test func reliefIsLowInTheDarkJointsAndHighOnTheLightTiles() {
        let relief = TileablePhoto.relief(Self.tiles())
        #expect(relief.count == 64 * 64)
        let onTile = relief[24 * 64 + 24], inJoint = relief[24 * 64 + 32]
        #expect(onTile > 0.6, "tile \(onTile)")
        #expect(inJoint < 0.3, "joint \(inJoint)")
        #expect(relief.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    @Test func anEvenPhotoHasNoRelief() {
        let flat = PhotoPixels(width: 8, height: 8, rgb: Array(repeating: 0.4, count: 8 * 8 * 3))
        #expect(TileablePhoto.relief(flat).allSatisfy { abs($0 - 0.5) < 1e-4 })
    }

    @Test func reliefFollowsDetailNotTheLightFallingAcrossThePhoto() {
        // A ramp of light across a photo is how it was lit, not its shape:
        // its relief stays near level apart from the speckle.
        let relief = TileablePhoto.relief(TileablePhoto.evened(Self.ramp()))
        var left: Float = 0, right: Float = 0
        for y in 0..<48 {
            left += relief[y * 64 + 8] / 48
            right += relief[y * 64 + 56] / 48
        }
        #expect(abs(left - right) < 0.15, "left \(left) right \(right)")
    }

    @Test func jointsAreRougherThanTheTilesFaces() {
        let relief = TileablePhoto.relief(Self.tiles())
        let rough = TileablePhoto.roughness(relief: relief)
        #expect(rough[24 * 64 + 32] > rough[24 * 64 + 24])
        #expect(rough.allSatisfy { $0 >= 0 && $0 <= 1 })
        // Level relief leaves the material's own polish: the middle value.
        #expect(abs(TileablePhoto.roughness(relief: [0.5])[0] - 0.5) < 1e-6)
    }

    // MARK: Box projection

    @Test func eachFaceTakesThePhotoFromTheAxisItFacesMost() {
        let top = TileablePhoto.boxWeights(Vec3(0, 1, 0))
        #expect(abs(top.y - 1) < 1e-9 && top.x < 1e-9 && top.z < 1e-9)
        let side = TileablePhoto.boxWeights(Vec3(-1, 0, 0))
        #expect(abs(side.x - 1) < 1e-9)
    }

    @Test func atACornerTheProjectionsBlendSoNoSeamShows() {
        // Half way round a rounded corner, two projections share the point.
        let w = TileablePhoto.boxWeights(Vec3(1, 1, 0).normalized)
        #expect(abs(w.x - 0.5) < 1e-9 && abs(w.y - 0.5) < 1e-9)
        #expect(abs(w.x + w.y + w.z - 1) < 1e-9)
        // A little off square, the face it faces wins almost outright: the
        // blend is narrow, so a flat face shows one clean copy.
        let near = TileablePhoto.boxWeights(Vec3(0.2, 1, 0).normalized)
        #expect(near.y > 0.99)
    }
}
