// A stage's name for the film (`film.mjs`): white words with a soft shadow on a
// clear 1920 by 1080 frame, low on the left.
//
//   swift Scripts/sculpt-by-hand/label.swift OUT.png "Block out"
import AppKit

let args = CommandLine.arguments
let size = NSSize(width: 1920, height: 1080)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1920, pixelsHigh: 1080, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                           isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.7)
shadow.shadowBlurRadius = 10
(args[2] as NSString).draw(at: NSPoint(x: 80, y: 72), withAttributes: [
    .font: NSFont.systemFont(ofSize: 48, weight: .semibold), .foregroundColor: NSColor.white, .shadow: shadow])
NSGraphicsContext.current?.flushGraphics()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
