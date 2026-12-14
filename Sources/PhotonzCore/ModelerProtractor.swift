import Foundation

// MARK: - The protractor
//
// SketchUp's Protractor, in the modelling view. Click a centre on a face or
// the ground (it lands on corners, middles and guides like any point), then
// click a base direction: it snaps to the axes and to edges the way a line
// does, and an arrow key turns the protractor to stand across that axis
// first. Then an angled guide swings round the centre in 15 degree steps,
// landing exactly on a corner or a middle it passes; type an angle (45) or a
// slope as rise:run (1:2) and Return lays the guide line through the centre
// at exactly that angle, the way the pointer swung. The guide is an ordinary
// guide (`ModelerGuides.swift`): kept with the model, snapped to, picked and
// deleted like a tape measure's.

/// Angles as a person types and reads them, shared by the protractor and
/// the rotate tool so both read 45 and 1:2 alike and step alike.
public enum ModelerAngle {

    /// The step a dragged angle keeps to, in degrees.
    public static let step = 15.0

    /// An angle typed in degrees ("45", "45°", "-30", "22,5"), or a slope as
    /// rise:run ("1:2" is atan(1/2), a roof's pitch); nil when it is neither.
    public static func degrees(_ typed: String) -> Double? {
        var text = typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if text.hasSuffix("°") { text.removeLast() }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            guard let v = Double(text.trimmingCharacters(in: .whitespaces)), v.isFinite else { return nil }
            return v
        case 2:
            guard let rise = Double(parts[0].trimmingCharacters(in: .whitespaces)),
                  let run = Double(parts[1].trimmingCharacters(in: .whitespaces)), run != 0 else { return nil }
            return atan(rise / run) * 180 / .pi
        default:
            return nil
        }
    }

    /// `degrees` to the nearest step.
    public static func snapped(_ degrees: Double, step: Double = step) -> Double {
        (degrees / step).rounded() * step
    }

    /// An angle as the readout shows it: "45°", "26.6°", never signed.
    public static func words(_ degrees: Double) -> String {
        var s = String(format: "%.1f", (abs(degrees) * 10).rounded() / 10)
        if s.hasSuffix(".0") { s.removeLast(2) }
        return s + "°"
    }
}

/// The protractor's drawing: where its ticks go, and its direction at an
/// angle.
public enum ModelerProtractor {

    /// `base` turned `degrees` round `plane`'s normal, anticlockwise seen
    /// from the side the normal looks toward.
    public static func direction(base: Vec3, plane: ModelerPlane, degrees: Double) -> Vec3 {
        let a = degrees * .pi / 180
        let side = plane.normal.cross(base).normalized
        return (base * cos(a) + side * sin(a)).normalized
    }

    /// The angle in degrees from `base` to `direction` round `plane`'s
    /// normal, -180 to 180.
    public static func degrees(from base: Vec3, to direction: Vec3, plane: ModelerPlane) -> Double {
        let side = plane.normal.cross(base).normalized
        return atan2(direction.dot(side), direction.dot(base)) * 180 / .pi
    }

    /// The dial: a tick every 15 degrees round `centre` in `plane`, long at
    /// every 90, from `radius` inward.
    public static func dial(centre: Vec3, plane: ModelerPlane, base: Vec3, radius: Double) -> [[Vec3]] {
        stride(from: 0.0, to: 360, by: ModelerAngle.step).map { deg in
            let d = direction(base: base, plane: plane, degrees: deg)
            let inner = deg.truncatingRemainder(dividingBy: 90) == 0 ? 0.72 : 0.86
            return [centre + d * (radius * inner), centre + d * radius]
        }
    }

    /// The wedge between the base and the guide: from the centre out along
    /// the base, round the arc to the angle, and back to the centre.
    public static func wedge(centre: Vec3, plane: ModelerPlane, base: Vec3, degrees: Double, radius: Double) -> [Vec3] {
        let count = max(2, Int(abs(degrees) / 3))
        let arc = (0...count).map { i in
            centre + direction(base: base, plane: plane, degrees: degrees * Double(i) / Double(count)) * radius
        }
        return [centre] + arc + [centre]
    }
}
