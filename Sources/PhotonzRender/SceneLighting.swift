import CoreGraphics
import CoreImage
import PhotonzCore

/// The scene light drawn (`SceneLight`): each piece casts its shadow onto the
/// pieces behind it, cut to exactly the part of each that shows, and grown,
/// softened and lightened by how far in front of it the piece is.
///
/// While the frame is composited it is told about every piece as it is put
/// down (`add`): its depth and its coverage as the camera sees it. From that
/// it keeps, for each depth, the part of the finished picture where that
/// depth is what you see (`tiers`). Once every piece is down, `shadows` throws
/// each piece's shadow at every tier behind it that the shadow can reach, and
/// cuts each tier's shadows to that tier, once: one cut per depth rather than
/// one per shadow, and a piece behind is shaded by one in front whatever order
/// the two are listed in. Where two shadows fall on the same place the darker
/// one wins rather than the two stacking, since a second thing in front of a
/// light it is already hidden from takes no more light away.
///
/// All of it is worked at half size: a piece's coverage is made once, as a
/// half-size picture held for the frame (an intermediate, so the piece is not
/// drawn again for every shadow that reads it), and a wide blur goes down a
/// further step or two before it runs. A shadow is soft, so none of that
/// shows (`SceneLightPerfTests` has the numbers).
///
/// One per frame and thrown away after, so nothing about it outlives the
/// picture it was for. Never made for a document with no light, which draws
/// exactly as it did before the light existed.
final class SceneLighting {
    let light: SceneLight
    /// Drawn pixels per document point.
    let unit: Double
    /// Two pieces closer in depth than this, in drawn pixels, are one tier
    /// and cast nothing on each other.
    let sameDepth: Double
    /// The size coverage and tiers are kept at.
    static let workingScale: CGFloat = 0.5
    /// The widest blur, in working pixels, run at a size before it steps down.
    static let widestBlurAtASize: Double = 4
    /// How far down a blur steps at most: an eighth of the picture.
    static let smallestScale: CGFloat = 0.125
    /// How soft a piece's coverage is made before a blur shrinks it, in
    /// pixels of the smallest copy a blur runs on: enough that what lands on
    /// its pixels no longer depends on where a sharp edge fell between them.
    static let antiAlias: Double = 0.35
    /// That softening in working pixels, made once per piece for every wide
    /// shadow it throws (`Piece.softened`).
    static var softening: Double { antiAlias * Double(workingScale / smallestScale) }

    struct Piece {
        var depth: Double
        var coverage: CIImage
        /// The coverage softened by `softening`, for every shadow wide enough
        /// to be blurred on a smaller copy: made once for the frame, however
        /// many shadows read it.
        var softened: CIImage
    }

    struct Tier {
        var depth: Double
        /// Where this depth is what shows, at working size: the coverage of
        /// everything at it, less whatever has been drawn over it since.
        var shows: CIImage
        /// The boxes of the pieces at this depth, at working size: a shadow
        /// that reaches none of them has nothing here to land on, and is
        /// never blurred for it.
        var boxes: [CGRect]

        func reaches(_ box: CGRect) -> Bool { boxes.contains { $0.intersects(box) } }
    }

    private(set) var pieces: [Piece] = []
    private(set) var tiers: [Tier] = []

    init(light: SceneLight, unit: CGFloat) {
        self.light = light.bounded
        self.unit = Double(max(unit, 0.0001))
        sameDepth = 1 * Double(max(unit, 0.0001))
    }

    /// `drawn`, a piece's finished picture at `depth`, put down: it covers
    /// what it covers at every other depth, joins its own, and will throw its
    /// shadow on whatever ends up behind it.
    func add(_ drawn: CIImage, atDepth depth: Double) {
        let extent = drawn.extent
        guard depth.isFinite, !extent.isInfinite, !extent.isNull, extent.width >= 1, extent.height >= 1
        else { return }
        let scale = Self.workingScale
        let coverage = drawn
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .insertingIntermediate(cache: false)
        let softened = coverage.applyingGaussianBlur(sigma: Self.softening).insertingIntermediate(cache: false)
        pieces.append(Piece(depth: depth, coverage: coverage, softened: softened))
        for index in tiers.indices {
            tiers[index].shows = tiers[index].shows
                .applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: coverage])
        }
        if let index = tiers.firstIndex(where: { abs($0.depth - depth) <= sameDepth }) {
            tiers[index].shows = coverage.composited(over: tiers[index].shows)
            tiers[index].boxes.append(coverage.extent)
        } else {
            tiers.append(Tier(depth: depth, shows: coverage, boxes: [coverage.extent]))
        }
    }

    /// Every shadow every piece throws, each on the tiers behind it and cut
    /// to them, at full size, to lay over the finished picture; nil where
    /// nothing throws one. `tint` paints a coverage picture in a shadow's
    /// colour at its opacity, the way the renderer paints every shadow.
    func shadows(tint: (CIImage, _ colorHex: String, _ opacity: Double) -> CIImage) -> CIImage? {
        guard light.strength > 0 else { return nil }
        let scale = Self.workingScale
        var all: CIImage?
        for tier in tiers {
            var onTier: CIImage?
            for piece in pieces where piece.depth > tier.depth + sameDepth {
                for shadow in light.cast(gap: piece.depth - tier.depth, unit: unit) {
                    // Where it falls, soft edge and all, at working size.
                    let reach = CGFloat(shadow.blur) * scale * 3 + 1
                    let falls = piece.coverage.extent
                        .offsetBy(dx: shadow.offset.width * scale, dy: -shadow.offset.height * scale)
                        .insetBy(dx: -reach, dy: -reach)
                    guard tier.reaches(falls) else { continue }
                    let sigma = shadow.blur * Double(scale)
                    // A wide shadow is blurred on a smaller copy, so it starts
                    // from the softened coverage (`blurred`).
                    let wide = sigma > Self.widestBlurAtASize
                    let thrown = blurred(tint(wide ? piece.softened : piece.coverage, light.shadowColorHex,
                                              shadow.opacity),
                                         sigma: sigma, softenedBy: wide ? Self.softening : 0)
                        .transformed(by: CGAffineTransform(translationX: shadow.offset.width * scale,
                                                           y: -shadow.offset.height * scale))
                    onTier = onTier.map {
                        thrown.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0])
                    } ?? thrown
                }
            }
            guard let onTier else { continue }
            let cut = onTier.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: tier.shows])
            all = all.map { cut.composited(over: $0) } ?? cut
        }
        let up = 1 / scale
        return all?.transformed(by: CGAffineTransform(scaleX: up, y: up))
    }

    /// A blur of `sigma` working pixels, run on a smaller copy where it is
    /// wide, and brought back to working size. `image` has already been
    /// blurred by `softenedBy`, which is taken out of what runs here, so the
    /// whole is still `sigma` (Gaussians add in quadrature).
    ///
    /// A copy is only ever shrunk from a softened picture. Shrunk hard, a
    /// piece's sharp edge lands on the small copy's pixels differently as the
    /// piece creeps over a fraction of a pixel, and its shadow stepped and
    /// breathed under a slow camera drift: steps of 0.23 to 0.99 px where the
    /// piece moved 0.6, its darkness wobbling 1.3 percent a frame
    /// (`SceneLightGlideTests`).
    private func blurred(_ image: CIImage, sigma: Double, softenedBy: Double) -> CIImage {
        let owed = (max(0, sigma * sigma - softenedBy * softenedBy)).squareRoot()
        guard owed > 0.3 else { return image }
        var step: CGFloat = 1
        var rest = sigma
        while rest > Self.widestBlurAtASize, step * 0.5 >= Self.smallestScale / Self.workingScale {
            step *= 0.5
            rest *= 0.5
        }
        guard step < 1, softenedBy > 0 else { return image.applyingGaussianBlur(sigma: owed) }
        return image
            .transformed(by: CGAffineTransform(scaleX: step, y: step))
            .applyingGaussianBlur(sigma: owed * Double(step))
            .transformed(by: CGAffineTransform(scaleX: 1 / step, y: 1 / step))
    }
}
