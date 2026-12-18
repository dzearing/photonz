import AppKit
import CoreGraphics
import Foundation
import Metal
import PhotonzCore
import SceneKit

// MARK: - Hidden edges as dots
//
// An edge behind the model is a fine dotted line whose dots are one size on
// the screen: near, far, in any of the four viewports, at any zoom. Until
// 2026-12-18 they were dashes cut in the model's own metres, drawn again when
// a zoom had gone far, so they came out long, longer near than far, and read
// as broken lines (the user, 2026-12-17: "the wireframe occluded edges should
// be more dot dot dot than large dashes").
//
// The dots are laid by the GPU as it draws, so an orbit or a zoom does no work
// here. Each edge is a band; every corner of it walks its edge's points (kept
// in a texture), adds up their length on the screen, and fits a whole number
// of dots to it, one on each end. So a corner is always one dot, a bend in a
// curve neither stretches nor bunches them, and nothing is left over.

extension ModelerViewport {

    /// The most points one dotted run walks: a longer one (a swept path) is
    /// cut into several, which meet on a dot like any two edges.
    static let dottedRunLimit = 32

    /// Points in a row of the texture the runs' points are kept in.
    static let dottedRow = 4096

    /// The hidden edges: every edge as dots, dimmed, drawn whatever stands in
    /// front of it. The edges in front are drawn whole over theirs.
    ///
    /// `keepsAll` leaves in an edge lying on another, so run `n` of two
    /// points is always points 2n and 2n + 1 of the texture
    /// (`moveDottedRun`).
    public static func hiddenEdges(_ runs: [[Vec3]], look: Look, keepsAll: Bool = false) -> SCNNode? {
        var pieces: [ArraySlice<Vec3>] = []
        for run in runs where run.count > 1 {
            var from = 0
            while from < run.count - 1 {
                let to = min(from + dottedRunLimit - 1, run.count - 1)
                pieces.append(run[from...to])
                from = to
            }
        }
        guard !pieces.isEmpty else { return nil }

        // A tenth of a millimetre, so ends that meet are one corner.
        typealias Corner = SIMD3<Int64>
        func corner(_ p: Vec3) -> Corner {
            func k(_ v: Double) -> Int64 { Int64((min(max(v, -1e9), 1e9) * 10_000).rounded()) }
            return Corner(k(p.x), k(p.y), k(p.z))
        }
        // An edge two faces each bring (round a softened corner) is dotted
        // once: twice, its dots came out brighter than the rest. And how many
        // runs end on each corner: their end dots fall on one another, and
        // share out the light of one between them.
        struct Same: Hashable {
            var a: Corner, b: Corner, middle: Corner
        }
        var seen: Set<Same> = []
        seen.reserveCapacity(pieces.count)
        var meeting: [Corner: Int] = [:]
        meeting.reserveCapacity(pieces.count)
        var kept: [(piece: ArraySlice<Vec3>, a: Corner, b: Corner)] = []
        kept.reserveCapacity(pieces.count)
        for piece in pieces {
            guard let first = piece.first, let last = piece.last else { continue }
            let a = corner(first), b = corner(last)
            let i = piece.startIndex + (piece.count - 1) / 2, j = piece.startIndex + piece.count / 2
            let turned = (a.x, a.y, a.z) > (b.x, b.y, b.z)
            guard seen.insert(Same(a: turned ? b : a, b: turned ? a : b, middle: corner((piece[i] + piece[j]) * 0.5))).inserted
                || keepsAll else { continue }
            meeting[a, default: 0] += 1
            meeting[b, default: 0] += 1
            kept.append((piece, a, b))
        }

        var points: [SIMD4<Float>] = []
        var corners: [SCNVector3] = []
        var codes: [CGPoint] = []
        var indices: [UInt32] = []
        for (piece, a, b) in kept {
            let first = min(meeting[a] ?? 1, 7), last = min(meeting[b] ?? 1, 7)
            for (i, p) in piece.enumerated() {
                // Each point carries where it is in its run, how many points
                // the run has, and how many runs meet at its two ends.
                let facts = i + 64 * (piece.count + 64 * (first + 8 * last))
                if i < piece.count - 1 {
                    let next = piece[piece.startIndex + i + 1]
                    let start = UInt32(corners.count), at = CGFloat(points.count)
                    let here = SCNVector3(p.x, p.y, p.z), there = SCNVector3(next.x, next.y, next.z)
                    corners += [here, here, there, there]
                    // Which side of the line, and which end of it.
                    codes += [CGPoint(x: at, y: 0), CGPoint(x: at, y: 1), CGPoint(x: at, y: 3), CGPoint(x: at, y: 2)]
                    indices += [start, start + 1, start + 2, start, start + 2, start + 3]
                }
                points.append(SIMD4(Float(p.x), Float(p.y), Float(p.z), Float(facts)))
            }
        }
        guard let texture = dottedPoints(points) else { return nil }

        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: corners), SCNGeometrySource(textureCoordinates: codes)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let material = flat(look.hiddenColour, onTop: true)
        let held = SCNMaterialProperty(contents: texture)
        held.mipFilter = .none
        material.setValue(held, forKey: "photonzRuns")
        material.shaderModifiers = dottedModifiers(length: Look.dotLength * look.scale, spacing: Look.dotSpacing * look.scale,
                                                   width: look.dotWidth * look.scale,
                                                   alpha: look.hiddenColour.alphaComponent)
        geometry.firstMaterial = material
        let node = SCNNode(geometry: geometry)
        node.renderingOrder = Order.hidden
        return node
    }

    /// Moves run `n` of `node` (`hiddenEdges` of runs of two points, all
    /// kept) to lie from `a` to `b`. Its corners are read from the texture
    /// alone, so nothing else is made again.
    static func moveDottedRun(_ n: Int, of node: SCNNode, from a: Vec3, to b: Vec3) {
        let held = node.geometry?.firstMaterial?.value(forKey: "photonzRuns") as? SCNMaterialProperty
        guard let texture = held?.contents as? MTLTexture, (2 * n + 1) / dottedRow < texture.height else { return }
        let region = MTLRegionMake2D((2 * n) % dottedRow, (2 * n) / dottedRow, 2, 1)
        let stride = 2 * MemoryLayout<SIMD4<Float>>.stride
        var ends = [SIMD4<Float>](repeating: .zero, count: 2)
        ends.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.getBytes(base, bytesPerRow: stride, from: region, mipmapLevel: 0)
        }
        ends[0] = SIMD4(Float(a.x), Float(a.y), Float(a.z), ends[0].w)
        ends[1] = SIMD4(Float(b.x), Float(b.y), Float(b.z), ends[1].w)
        ends.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(region: region, mipmapLevel: 0, withBytes: base, bytesPerRow: stride)
        }
    }

    private static func dottedPoints(_ points: [SIMD4<Float>]) -> MTLTexture? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let rows = (points.count + dottedRow - 1) / dottedRow
        guard rows > 0, rows <= 16_384 else { return nil }
        let made = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: dottedRow, height: rows,
                                                            mipmapped: false)
        made.usage = .shaderRead
        made.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: made) else { return nil }
        let whole = points + Array(repeating: SIMD4<Float>.zero, count: rows * dottedRow - points.count)
        whole.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, dottedRow, rows), mipmapLevel: 0, withBytes: base,
                            bytesPerRow: dottedRow * MemoryLayout<SIMD4<Float>>.stride)
        }
        return texture
    }

    /// The dots' sizes are in pixels.
    private static func dottedModifiers(length: CGFloat, spacing: CGFloat, width: CGFloat,
                                        alpha: CGFloat) -> [SCNShaderModifierEntryPoint: String] {
        // Room past the dot's own edge for its soft rim.
        let half = Float(width) / 2 + 0.5
        let cap = Float(length) / 2 + 0.5
        let short = Float(spacing) * 0.75
        return [
            .geometry: """
            float4 photonzPoint(texture2d<float> runs, uint i) {
                return runs.read(uint2(i % \(dottedRow), i / \(dottedRow)));
            }
            // The stretch from a to b, in the eye's own space, cut off where
            // it passes behind the eye; false when all of it does.
            bool photonzInFront(thread float3 &a, thread float3 &b, bool parallel) {
                if (parallel) { return true; }
                float near = -0.0101;
                if (a.z > near && b.z > near) { return false; }
                if (a.z > near) { a = mix(b, a, (near - b.z) / (a.z - b.z)); }
                else if (b.z > near) { b = mix(a, b, (near - a.z) / (b.z - a.z)); }
                return true;
            }
            float2 photonzOnScreen(float3 p, float4x4 projection, float2 halfSize) {
                float4 c = projection * float4(p, 1.0);
                return c.xy / c.w * halfSize;
            }
            #pragma arguments
            texture2d<float> photonzRuns;
            #pragma varyings
            float4 photonzDot;
            float4 photonzRun;
            #pragma body
            uint photonzAt = uint(_geometry.texcoords[0].x + 0.5);
            uint photonzCode = uint(_geometry.texcoords[0].y + 0.5);
            bool photonzParallel = scn_frame.projectionTransform[3][3] > 0.5;
            float2 photonzHalf = 0.5 / scn_frame.inverseResolution;
            uint photonzFacts = uint(photonzPoint(photonzRuns, photonzAt).w + 0.5);
            uint photonzIndex = photonzFacts % 64, photonzCount = (photonzFacts / 64) % 64;
            uint photonzFirst = photonzAt - photonzIndex;
            float photonzBefore = 0.0, photonzWhole = 0.0, photonzOwn = 0.0;
            float3 photonzA = float3(0.0), photonzB = float3(0.0);
            float2 photonzSeenA = float2(0.0), photonzSeenB = float2(0.0);
            bool photonzShown = false;
            float3 photonzLast = (scn_node.modelViewTransform * float4(photonzPoint(photonzRuns, photonzFirst).xyz, 1.0)).xyz;
            for (uint i = 0; i + 1 < photonzCount; i++) {
                float3 next = (scn_node.modelViewTransform
                    * float4(photonzPoint(photonzRuns, photonzFirst + i + 1).xyz, 1.0)).xyz;
                float3 a = photonzLast, b = next;
                photonzLast = next;
                bool shown = photonzInFront(a, b, photonzParallel);
                float2 sa = float2(0.0), sb = float2(0.0);
                float span = 0.0;
                if (shown) {
                    sa = photonzOnScreen(a, scn_frame.projectionTransform, photonzHalf);
                    sb = photonzOnScreen(b, scn_frame.projectionTransform, photonzHalf);
                    span = length(sb - sa);
                }
                if (i < photonzIndex) { photonzBefore += span; }
                if (i == photonzIndex) {
                    photonzA = a; photonzB = b; photonzSeenA = sa; photonzSeenB = sb;
                    photonzOwn = span; photonzShown = shown;
                }
                photonzWhole += span;
            }
            bool photonzFar = photonzCode >= 2;
            float photonzSide = photonzCode % 2 == 0 ? 1.0 : -1.0;
            float3 photonzHere = photonzFar ? photonzB : photonzA;
            float photonzAlong = photonzFar ? photonzBefore + photonzOwn : photonzBefore;
            float photonzW = photonzParallel ? 1.0 : -photonzHere.z;
            // Too short for a dot on each end: some of these carry one in the
            // middle, as many as their length has room for. The rest, and
            // what is wholly behind the eye, are not drawn at all.
            float photonzTurn = fract(float(photonzFirst) * 0.5 * 0.618034);
            if (!photonzShown || (photonzWhole < \(short) && photonzTurn >= photonzWhole / \(Float(spacing)))) {
                photonzHere = float3(0.0);
                photonzW = 1.0;
            } else {
                float2 run = photonzOwn > 1e-5 ? (photonzSeenB - photonzSeenA) / photonzOwn : float2(1.0, 0.0);
                float2 shift = float2(-run.y, run.x) * photonzSide * \(half);
                // The run's two ends go half a dot further, so the dot on
                // each is whole.
                if (photonzFar && photonzIndex + 2 == photonzCount) { shift += run * \(cap); photonzAlong += \(cap); }
                if (!photonzFar && photonzIndex == 0) { shift -= run * \(cap); photonzAlong -= \(cap); }
                shift = shift / photonzHalf * photonzW;
                photonzHere.x += shift.x / scn_frame.projectionTransform[0][0];
                photonzHere.y += shift.y / scn_frame.projectionTransform[1][1];
            }
            // Measured on the screen, not in the model: carried times the
            // depth, and divided by it again at each pixel.
            out.photonzDot = float4(photonzAlong * photonzW, photonzSide * \(half) * photonzW, photonzW, 0.0);
            out.photonzRun = float4(photonzWhole, float((photonzFacts / 4096) % 8), float((photonzFacts / 32768) % 8), 0.0);
            _geometry.position = scn_node.inverseModelViewTransform * float4(photonzHere, 1.0);
            """,
            // `transparent` has SceneKit blend by what this hands back. Left
            // out, it blends by the material's own alpha and the gaps come
            // out as a dark band along the line.
            .fragment: """
            #pragma transparent
            #pragma body
            float photonzS = in.photonzDot.x / in.photonzDot.z;
            float photonzT = in.photonzDot.y / in.photonzDot.z;
            float photonzWhole = in.photonzRun.x;
            float photonzFromDot;
            float photonzShare = 1.0;
            if (photonzWhole < \(short)) {
                photonzFromDot = photonzS - photonzWhole * 0.5;
            } else {
                float photonzDots = max(round(photonzWhole / \(Float(spacing))), 1.0);
                float photonzStep = photonzWhole / photonzDots;
                float photonzNth = clamp(round(photonzS / photonzStep), 0.0, photonzDots);
                photonzFromDot = photonzS - photonzNth * photonzStep;
                float photonzMeet = photonzNth < 0.5 ? in.photonzRun.y : photonzNth > photonzDots - 0.5 ? in.photonzRun.z : 1.0;
                if (photonzMeet > 1.5) {
                    photonzShare = (1.0 - pow(1.0 - \(Float(alpha)), 1.0 / photonzMeet)) / \(Float(alpha));
                }
            }
            float photonzRound = \(Float(min(width, length)) / 2);
            float2 photonzOut = float2(max(abs(photonzFromDot) - (\(Float(length) / 2) - photonzRound), 0.0), photonzT);
            _output.color *= saturate(0.5 + photonzRound - length(photonzOut)) * photonzShare;
            """,
        ]
    }
}
