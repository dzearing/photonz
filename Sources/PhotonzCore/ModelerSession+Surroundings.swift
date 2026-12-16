import Foundation

// MARK: - The other parts round the body
//
// A model built from parts (`ModelerParts.swift`) is worked on one body at a
// time: the loose body at the top level, or the part a double click opened.
// Everything else is the surroundings. SketchUp's rule for them: you draw ON
// them and snap TO them, but never change them. A shape begun on one of their
// faces lands as a face of its own in that face's plane (a door drawn on a
// wall from outside sits on the wall, it never cuts it), facing the way the
// face it sits on faces; push-pull, offset and erase never reach them.

extension ModelerPicker {
    /// The plane of a flat face; nil for a round one.
    public func plane(of face: Int) -> ModelerPlane? {
        guard case .plane(let p)? = body.faces[face]?.surface else { return nil }
        return p
    }
}

extension ModelerSession {

    /// The other parts round the body, or nil for none. Their triangles are
    /// cut once here, not on every pointer move.
    public mutating func setSurroundings(_ body: ModelerBody?) {
        guard let body, !body.faces.isEmpty || !body.edges.isEmpty else {
            surroundings = nil
            hoverOnSurroundings = false
            return
        }
        if surroundings?.body == body { return }
        surroundings = ModelerPicker(body)
    }

    /// What the pointer is over: the body's own face or the ground, or, when
    /// one of the other parts' faces is nearer, a place in that face's plane
    /// with no face of the body (`face` nil), turned to face the eye.
    mutating func surfaceHit(_ ray: ModelerRay) -> ModelerSurfaceHit? {
        hoverOnSurroundings = false
        let own = picker.surface(along: ray)
        guard let surroundings, let other = surroundings.face(along: ray) else { return own }
        let scale = max(ray.direction.length, 1e-12)
        let ownT = own.map { ($0.point - ray.origin).dot(ray.direction) / (scale * scale) } ?? .infinity
        guard other.t < ownT - 1e-9 else { return own }
        hoverOnSurroundings = true
        let at = ray.point(at: other.t)
        guard var plane = surroundings.plane(of: other.face) else {
            // A round face: nothing to draw on, but it hides what is behind.
            return ModelerSurfaceHit(face: nil, point: at, plane: nil)
        }
        if plane.normal.dot(ray.origin - at) < 0 { plane = plane.flipped }
        return ModelerSurfaceHit(face: nil, point: plane.project(at), plane: plane)
    }

    /// The corner the ray passes nearest: the body's own first, then the
    /// other parts'.
    func corner(along ray: ModelerRay) -> Vec3? {
        picker.corner(along: ray) ?? surroundings?.corner(along: ray)
    }

    /// A rectangle or circle begun on another part's face, as the face it
    /// makes in that face's plane; nil for anything else.
    func inTheAir(_ draft: ModelerDraft) -> [ModelerStep]? {
        guard let air = airPlane else { return nil }
        let tiny = ModelerBody.tolerance * 100
        switch draft {
        case .rectangle(nil, let plane, let a, _) where plane == air:
            let (across, up) = plane.drawingAxes
            let (w, h) = draft.sides
            guard abs(w) > tiny, abs(h) > tiny else { return nil }
            let corners = [a, a + across * w, a + across * w + up * h, a + up * h]
            return [.draw(.polygon(Self.facing(corners, air.normal)), on: .air)]
        case .circle(nil, let plane, let c, let rim) where plane == air:
            let r = (rim - c).length
            guard r > tiny else { return nil }
            // Twenty four sides, SketchUp's circle: a face in the air has no
            // round edge of its own to stand on.
            let d = (rim - c) * (1 / r), e = plane.normal.cross(d).normalized
            let corners = (0..<24).map { i -> Vec3 in
                let t = Double(i) / 24 * 2 * Double.pi
                return c + d * (r * cos(t)) + e * (r * sin(t))
            }
            return [.draw(.polygon(Self.facing(corners, air.normal)), on: .air)]
        default:
            return nil
        }
    }

    /// The corners in the order that turns anticlockwise seen from the side
    /// `normal` points to: a face drawn in the air looks that way.
    static func facing(_ corners: [Vec3], _ normal: Vec3) -> [Vec3] {
        var n = Vec3(0, 0, 0)
        for i in corners.indices {
            let a = corners[i], b = corners[(i + 1) % corners.count]
            n = n + a.cross(b)
        }
        return n.dot(normal) < 0 ? corners.reversed() : corners
    }
}
