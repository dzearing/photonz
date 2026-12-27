import CoreGraphics

// MARK: - The sculpting tools' pictures
//
// Two dozen brushes cannot be told apart by system symbols, so each wears a
// small drawing of the mark it leaves, seen from the side: a bump, a stack of
// slabs, a narrow cut. One line, on an 18 point square, drawn by the bar and
// the menus alike.

extension SculptTool {
    /// The side of the square `mark` is drawn on.
    public static let markSide: CGFloat = 18

    /// The mark this tool leaves, as a line to be stroked.
    public var mark: CGPath {
        let p = CGMutablePath()
        func m(_ x: Double, _ y: Double) { p.move(to: CGPoint(x: x, y: y)) }
        func l(_ xy: Double...) { for i in stride(from: 0, to: xy.count - 1, by: 2) { p.addLine(to: CGPoint(x: xy[i], y: xy[i + 1])) } }
        func c(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ x: Double, _ y: Double) {
            p.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
        }
        switch self {
        case .balls:
            for (x, y, r) in [(5.0, 12.0, 3.6), (13.2, 6.0, 2.8)] { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
            m(7.9, 9.9); l(10.9, 7.7)
        case .moveBall:
            // A ball and the four ways it can go.
            p.addEllipse(in: CGRect(x: 6, y: 6, width: 6, height: 6))
            m(7.2, 3.2); l(9, 1.4, 10.8, 3.2); m(7.2, 14.8); l(9, 16.6, 10.8, 14.8)
            m(3.2, 7.2); l(1.4, 9, 3.2, 10.8); m(14.8, 7.2); l(16.6, 9, 14.8, 10.8)
        case .push:
            // An arrow into a hollow.
            m(1, 8); l(3, 8); c(6, 8, 4.5, 15.5, 9, 15.5); c(13.5, 15.5, 12, 8, 15, 8); l(17, 8)
            m(9, 2); l(9, 11); m(6.2, 8.4); l(9, 11.2, 11.8, 8.4)
        case .stretch:
            // Drawn out both ways.
            p.addEllipse(in: CGRect(x: 4.5, y: 6, width: 9, height: 6))
            m(3.4, 6.4); l(1, 9, 3.4, 11.6); m(14.6, 6.4); l(17, 9, 14.6, 11.6)
        case .addClay:
            // A lump on the ground, and a plus.
            m(1, 15.5); l(17, 15.5); m(2.5, 15.5); c(2.5, 5.5, 12.5, 5.5, 12.5, 15.5)
            m(14, 2); l(14, 8); m(11, 5); l(17, 5)
        case .draw:
            m(1, 14); c(5.5, 14, 5.5, 5, 9, 5); c(12.5, 5, 12.5, 14, 17, 14)
        case .clay:
            m(1, 14); c(4, 14, 3.5, 9, 6.5, 9); l(11.5, 9); c(14.5, 9, 14, 14, 17, 14)
        case .clayLayers:
            m(1, 14.5); l(3, 14.5, 3, 10, 6, 10, 6, 5.5, 12, 5.5, 12, 10, 15, 10, 15, 14.5, 17, 14.5)
        case .clayStrips:
            m(1, 14.5); l(3.5, 14.5, 3.5, 11, 14.5, 11, 14.5, 14.5, 17, 14.5)
            m(5, 7.5); l(13, 7.5); m(5, 4); l(13, 4)
        case .inflate:
            m(1, 15); l(5.8, 15); c(1.5, 11, 3.5, 3.5, 9, 3.5); c(14.5, 3.5, 16.5, 11, 12.2, 15); l(17, 15)
        case .horn:
            m(1, 15.5); l(5, 15.5); c(5, 9, 7.5, 4, 15.5, 2); c(12.5, 5.5, 11.5, 10, 12, 15.5); l(17, 15.5)
            m(6.2, 10.4); l(11.6, 12); m(8.3, 6.4); l(12.4, 8.2)
        case .spikes:
            m(1, 15); l(3, 15, 4.6, 5.5, 6.4, 15, 8.2, 3, 10.2, 15, 12.2, 5.5, 14.2, 15, 17, 15)
        case .texturing:
            // A round of clay, half of it covered.
            p.addEllipse(in: CGRect(x: 1.5, y: 1.5, width: 15, height: 15))
            for (x, y) in [(8.6, 4.2), (6.2, 8.0), (10.8, 8.0), (8.4, 11.8)] { m(x, y); c(x, y + 3.6, x + 4.4, y + 3.6, x + 4.4, y) }
        case .grab:
            m(1, 14.5); c(6, 14.5, 5, 4, 12.5, 4); c(9.5, 7.5, 11.5, 14.5, 17, 14.5)
        case .grabConnected:
            m(1, 10.5); c(6, 10.5, 5, 2.5, 12.5, 2.5); c(9.5, 5.5, 11.5, 10.5, 17, 10.5)
            m(1, 14.5); l(17, 14.5)
        case .pull:
            m(1, 15); c(7.5, 15, 7.5, 7, 13.5, 2); c(11, 8, 11.5, 15, 17, 15)
        case .crease:
            m(1, 5.5); l(5, 5.5); c(7.8, 5.5, 8.3, 9, 9, 14); c(9.7, 9, 10.2, 5.5, 13, 5.5); l(17, 5.5)
        case .groove:
            m(1, 6.5); c(3, 6.5, 3.5, 4.5, 6, 4.5); l(6, 13.5, 12, 13.5, 12, 4.5); c(14.5, 4.5, 15, 6.5, 17, 6.5)
        case .chisel:
            m(1, 5); l(2.5, 5, 8, 12, 8, 5, 13.5, 12, 13.5, 5, 17, 5)
        case .rake:
            m(1, 5.5); l(2.5, 5.5, 4.5, 12.5, 6.8, 5.5, 9, 12.5, 11.2, 5.5, 13.5, 12.5, 15.5, 5.5, 17, 5.5)
        case .opening:
            m(1, 9.5); c(4.5, 3, 13, 2, 17, 7.5); c(13.5, 14.5, 5.5, 15.5, 1, 9.5)
            p.addEllipse(in: CGRect(x: 6.2, y: 5.6, width: 6, height: 6))
        case .smooth:
            m(1, 11); c(4, 6.5, 6, 6.5, 9, 9); c(12, 11.5, 14, 11.5, 17, 7)
        case .flatten:
            m(1, 13.5); l(17, 13.5)
            m(9, 3); l(9, 9.8); m(6, 7); l(9, 10, 12, 7)
        case .polish:
            m(1, 15); l(5, 9, 13, 9, 17, 15)
            m(9, 2.5); l(9, 5.5); m(4.6, 4); l(5.8, 6); m(13.4, 4); l(12.2, 6)
        case .trim:
            m(1, 14.5); c(4, 14.5, 3.5, 9.5, 5.5, 9.5); l(12.5, 9.5); c(14.5, 9.5, 14, 14.5, 17, 14.5)
            m(3, 6); l(15, 6)
            m(6.5, 6); c(7.5, 3.4, 10.5, 3.4, 11.5, 6)
        case .pinch:
            m(9, 3); l(9, 15)
            m(1, 9); l(6, 9); m(3.8, 6.6); l(6.2, 9, 3.8, 11.4)
            m(17, 9); l(12, 9); m(14.2, 6.6); l(11.8, 9, 14.2, 11.4)
        case .mask:
            // A ball with a cap laid over half of it.
            p.addEllipse(in: CGRect(x: 2, y: 2, width: 14, height: 14))
            m(9, 2); l(9, 16); m(12, 3.2); l(12, 14.8); m(14.6, 5.2); l(14.6, 12.8)
        case .regions:
            // A ball parted in three.
            p.addEllipse(in: CGRect(x: 2, y: 2, width: 14, height: 14))
            m(9, 9); l(9, 2); m(9, 9); l(3, 12.6); m(9, 9); l(15, 12.6)
        case .insert:
            // A cone put down on the surface.
            m(1, 15); c(4.5, 12.6, 13.5, 12.6, 17, 15)
            m(5.4, 10.4); l(9, 1.8, 12.6, 10.4); c(11.4, 11.4, 6.6, 11.4, 5.4, 10.4)
        case .sliceLasso:
            m(6.2, 12.4); c(-0.5, 9.5, 1.5, 2, 9, 2); c(16.5, 2, 18.5, 9.5, 11, 12); c(8.5, 12.8, 5, 13.2, 5.2, 11.4); c(5.5, 9.6, 8.6, 11.4, 7, 13.6); c(6.4, 14.6, 5, 15.4, 3.4, 15.8)
        case .sliceLine:
            m(1.5, 16.5); l(16.5, 1.5)
            m(3, 8.5); c(4, 4.5, 6.5, 3, 9.5, 3.2)
            m(8.5, 15); c(12.5, 14.4, 15, 12, 15, 8.5)
        case .sliceCurve:
            m(1.5, 14); c(6, 14, 6, 5, 16.5, 4)
            m(3.4, 8.6); c(4.2, 5, 6.4, 3, 9.4, 2.4)
            m(8, 15.6); c(12, 15.6, 14.6, 13, 15.2, 9.4)
        }
        return p
    }
}
