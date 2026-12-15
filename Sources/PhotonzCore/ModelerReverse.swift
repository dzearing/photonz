import Foundation

// MARK: - Reverse Faces: a surface turned over
//
// Every face has a front, the side its normal looks toward, and the modelling
// view draws its back in a cool tint (SketchUp's way). The kernel keeps every
// connected surface's faces agreeing (an edge between two faces is walked one
// way by each, `check`), and keeps every closed solid's faces facing out, so
// one direction is right for a closed solid and nothing is left to orient. A
// surface that is not closed (a flat face drawn on the ground, a few faces
// not yet a solid) has no outside, so which side is its front is the person's
// call: Reverse Faces turns the whole surface a face is part of over, every
// face of it, so its faces still agree.

extension ModelerBody {

    /// Turns over the whole open surface `fid` is part of: each face's plane
    /// faces the other way and its loops run the other way round. Refused for
    /// a closed solid, whose faces already face out, and for a round face.
    /// Returns `fid`.
    @discardableResult
    mutating func reverseFaces(of fid: Int) throws -> Int {
        guard faces[fid] != nil else { throw ModelerError.noSuchFace }
        let surface = ModelerPicking.connected(to: .face(fid), in: self).faces
        if isClosed(surface) { throw ModelerError.wouldBreak("a closed solid's faces already face out") }
        for id in surface {
            guard let f = faces[id] else { continue }
            guard case .plane(let p) = f.surface else { throw ModelerError.notAFlatFace }
            let turned = ModelerPlane(origin: p.origin, normal: p.normal * -1, u: p.u)
            let loops = f.loops.map { loop in loop.reversed().map(\.reversed) }
            faces[id] = Face(surface: .plane(turned), loops: loops)
        }
        return fid
    }

    /// Whether Reverse Faces can turn the surface `fid` is part of over: a
    /// flat face of an open surface.
    public func canReverseFaces(of fid: Int) -> Bool {
        guard faces[fid] != nil else { return false }
        let surface = ModelerPicking.connected(to: .face(fid), in: self).faces
        return !isClosed(surface) && surface.allSatisfy { id in
            if case .plane? = faces[id]?.surface { return true }
            return false
        }
    }

    /// Every edge of `surface` is walked by exactly two of its faces.
    private func isClosed(_ surface: [Int]) -> Bool {
        var uses: [Int: Int] = [:]
        for id in surface {
            for loop in faces[id]?.loops ?? [] { for c in loop { uses[c.edge, default: 0] += 1 } }
        }
        return !uses.isEmpty && uses.values.allSatisfy { $0 == 2 }
    }
}
