// Renders one transparent PNG of words for the reel, set in the system font.
// usage: swift card.swift out.png width height  "line|size|weight|r,g,b,a|x|y" ...
// x,y are the line's left baseline in pixels from the top left; weight is
// regular, medium, semibold or bold; x may be "c" to centre.
import AppKit
let a = CommandLine.arguments
let out = a[1]; let w = Int(a[2])!; let h = Int(a[3])!
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
for spec in a.dropFirst(4) {
    let p = spec.components(separatedBy: "|")
    let size = CGFloat(Double(p[1])!)
    let weight: NSFont.Weight = ["regular": .regular, "medium": .medium, "semibold": .semibold, "bold": .bold, "light": .light][p[2]] ?? .regular
    let c = p[3].split(separator: ",").map { CGFloat(Double($0)!) }
    var font = NSFont.systemFont(ofSize: size, weight: weight)
    if p.count > 6, p[6] == "mono" { font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) }
    let para = NSMutableParagraphStyle()
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3]),
                                                .kern: size * -0.01, .paragraphStyle: para]
    let s = NSAttributedString(string: p[0], attributes: attrs)
    let width = s.size().width
    let x = p[4] == "c" ? (CGFloat(w) - width) / 2 : CGFloat(Double(p[4])!)
    let y = CGFloat(Double(p[5])!)
    s.draw(at: CGPoint(x: x, y: y - font.ascender))
}
let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
