import CoreGraphics
import PhotonzCore

extension SculptTexture {
    /// `picture` as a brush presses through it: its light places press, its
    /// dark and clear ones do not. A drawing on nothing, all one colour, is
    /// read by how solid it is. Nil when it is all alike, so there is nothing
    /// to press.
    public init?(picture: CGImage, name: String) {
        guard picture.width > 0, picture.height > 0 else { return nil }
        let shrink = min(1, Double(Self.most) / Double(max(picture.width, picture.height)))
        let w = max(Int((Double(picture.width) * shrink).rounded()), 1), h = max(Int((Double(picture.height) * shrink).rounded()), 1)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard isDrawn else { return nil }
        // Light over what is clear, each times how solid it is already.
        var light = [UInt8](repeating: 0, count: w * h), solid = light
        for i in light.indices {
            let r = Double(bytes[4 * i]), g = Double(bytes[4 * i + 1]), b = Double(bytes[4 * i + 2])
            light[i] = UInt8(min(255, (0.2126 * r + 0.7152 * g + 0.0722 * b).rounded()))
            solid[i] = bytes[4 * i + 3]
        }
        // Black ink on nothing has a shape and no light in it.
        let isInk = (light.max() ?? 0) < 26 && (solid.max() ?? 0) > (solid.min() ?? 0)
        self.init(name: name, width: w, height: h, values: isInk ? solid : light)
    }
}
