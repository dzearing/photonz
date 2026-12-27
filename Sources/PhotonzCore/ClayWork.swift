import Foundation

// MARK: - Pictures in, clay and a score out
//
// The whole of matching clay to pictures, in order, and nothing of where the
// pictures come from or who reads them: the app gives it the pictures, their
// outlines, and a way to have one read.

/// A picture as it was given, with its colours.
public struct ClayPhoto: Sendable {
    public var shot: ClayShot
    /// Red, green, blue and one spare, a byte each, the top row first.
    public var rgba: [UInt8]
    public init(shot: ClayShot, rgba: [UInt8]) { (self.shot, self.rgba) = (shot, rgba) }
}

public struct ClayWork: Sendable {
    public typealias Reading = (facing: [SIMD3<Float>], near: [Float])
    /// Has a picture read: `ClayReading.side` square, three bytes a pixel.
    public typealias Reader = @Sendable (_ rgb: [UInt8]) async throws -> Reading

    public var photos: [ClayPhoto]
    /// The subject's height as the first level picture shows it, metres.
    public var height: Double
    /// Where its foot's middle stands in the model.
    public var at: SIMD3<Float> = .zero
    public var symmetric = false
    /// The finest triangles, metres; nil: a two hundredth of its longest side.
    public var detail: Double?
    /// Boxes and marks are in the pictures as they were given, 0 to 1.
    public var areas: [ClayArea] = []
    public var marks: [ClayMark] = []

    public struct Made: Sendable {
        public var mesh: SculptMesh
        public var detail: Double
        public var middle: Double?
        public var score: ClayScore
        /// The pictures as they were placed.
        public var pictures: [ClayPicture]
        public var shown: [Shown]
        public var seconds: [String: Double]
    }

    /// A picture and the clay seen the same way in its light, as they were
    /// read: `ClayReading.side` square, four bytes a pixel.
    public struct Shown: Sendable {
        public var picture: [UInt8]
        public var clay: [UInt8]
    }

    public init(photos: [ClayPhoto], height: Double) {
        self.photos = photos
        self.height = height
    }

    /// One picture being worked on.
    private struct Sheet: Sendable {
        var picture: ClayPicture
        var crop: ClayCrop
        var hub: SIMD3<Float>?
        var seen: [UInt8]
        var raw: [SIMD3<Float>]
        var light: ClayLight
    }

    /// Every one of `count` at once: while one picture is read the next is
    /// made ready and the last one worked out.
    private static func all<T: Sendable>(_ count: Int, _ one: @escaping @Sendable (Int) async throws -> T) async throws -> [T] {
        try await withThrowingTaskGroup(of: (Int, T).self) { group in
            for i in 0..<count { group.addTask { (i, try await one(i)) } }
            var out: [Int: T] = [:]
            for try await (i, made) in group { out[i] = made }
            return (0..<count).compactMap { out[$0] }
        }
    }

    private func sheets(_ read: @escaping Reader) async throws -> [Sheet] {
        let shots = try ClayPlacing.placed(photos.map(\.shot), height: Float(height))
        return try await Self.all(photos.count) { i in
            let (shot, photo) = (shots[i], photos[i])
            guard let crop = ClayPlacing.crop(shot) else { throw SculptError("a picture shows nothing to match") }
            var p = ClayPlacing.framed(shot, crop)
            if photo.shot.known == nil {
                let foot = p.at(at), zero = p.at(.zero)
                p.origin.x -= foot.x - zero.x
                p.origin.y -= foot.y - zero.y
            }
            let seen = Self.square(photo, crop, p.mask)
            let (facing, near) = try await read(Self.rgb(seen))
            try Task.checkCancellation()
            p.normals = ClayReading.surface(facing: facing, near: near, mask: p.mask, width: p.width, height: p.height)
            let raw = facing.indices.map { p.mask[$0] >= 0.5 ? ClayReading.unit3(ClayReading.ahead(facing[$0])) : .zero }
            return Sheet(picture: p, crop: crop, hub: shot.hub.map { $0 + at }, seen: seen, raw: raw, light: ClayLight(rgba: seen, facing: raw, mask: p.mask, width: p.width, height: p.height))
        }
    }

    /// A picture put where it agrees with the clay: turned, unless it was
    /// taken square on, then slid.
    private static func settled(_ picture: ClayPicture, onto clay: SculptMesh, sure: [ClayPicture], hub: SIMD3<Float>?) -> ClayPicture {
        guard !picture.isSquare, !sure.isEmpty else { return ClayPlacing.nudged(picture, onto: clay.drawn(like: picture).picture) }
        return ClayPlacing.turned(picture, onto: clay, sure: sure, hub: hub)
    }

    /// The clay drawn like a sheet's picture in its light, and read.
    private func own(_ mesh: SculptMesh, _ s: Sheet, _ read: @escaping Reader) async throws -> (really: ClayPicture, read: ClayPicture, lit: [UInt8]) {
        let really = mesh.drawn(like: s.picture).picture
        let lit = s.light.lit(really.normals, mask: really.mask), (facing, _) = try await read(Self.rgb(lit))
        try Task.checkCancellation()
        var said = really
        said.normals = facing.indices.map { really.mask[$0] >= 0.5 ? ClayReading.unit3(ClayReading.ahead(facing[$0])) : .zero }
        return (really, said, lit)
    }

    private func judged(_ sheets: [Sheet], _ made: [ClayPicture], tall: Float) -> ClayScore {
        let wanted = sheets.map { s in
            var p = s.picture
            p.normals = s.raw
            return p
        }
        func across(_ x: Double, _ i: Int) -> Double { (x * Double(photos[i].shot.width) - sheets[i].crop.x) / sheets[i].crop.side }
        func down(_ y: Double, _ i: Int) -> Double { (y * Double(photos[i].shot.height) - sheets[i].crop.y) / sheets[i].crop.side }
        let areas = areas.map { a in
            ClayArea(name: a.name, boxes: a.boxes.filter { sheets.indices.contains($0.key) }.reduce(into: [:]) { out, one in
                let (i, b) = one
                out[i] = ClayArea.Box(x: across(b.x, i), y: down(b.y, i), width: across(b.x + b.width, i) - across(b.x, i), height: down(b.y + b.height, i) - down(b.y, i))
            })
        }
        let marks = marks.filter { sheets.indices.contains($0.picture) }.map { m in
            ClayMark(name: m.name, picture: m.picture, x: across(m.x, m.picture), y: down(m.y, m.picture))
        }
        return ClayJudge(wanted: wanted, made: made, tall: tall).score(areas: areas, marks: marks)
    }

    /// Clay that matches the pictures.
    public func matched(read: @escaping Reader) async throws -> Made {
        var clock = Date(), seconds: [String: Double] = [:]
        func lap(_ name: String) {
            seconds[name, default: 0] += Date().timeIntervalSince(clock)
            clock = Date()
        }
        var sheets = try await sheets(read)
        lap("reading")
        // Pictures taken square on say where they stand; one taken from
        // somewhere between is only roughly there, so it waits for the clay
        // the others make.
        let square = sheets.indices.filter { photos[$0].shot.known != nil || sheets[$0].picture.isSquare }
        let across = square.contains { i in abs(sculptDot(sheets[i].picture.toward, sheets[square[0]].picture.toward)) < 0.5 }
        let sure = across ? square : Array(sheets.indices)
        var matcher = ClayMatcher(pictures: sure.map { sheets[$0].picture }, symmetric: symmetric)
        let share = detail.map { Float($0) / matcher.size } ?? 0.005
        // A first go, coarser: it is only there to be read.
        let first = try matcher.match(detail: max(share, 0.007), isDraft: true)
        lap("matching")
        let before = sheets, front = sure.map { sheets[$0].picture }
        let views = across ? front + (matcher.middle.map { m in front.map { $0.mirrored(middle: m) } } ?? []) : []
        sheets = try await Self.all(before.count) { i in
            var s = before[i]
            // Slid onto the clay that agrees with them all, where nobody said
            // exactly where it stands.
            if photos[i].shot.known == nil, i > 0 { s.picture = Self.settled(s.picture, onto: first, sure: views, hub: s.hub) }
            let (really, said, _) = try await own(first, s, read)
            s.picture.normals = ClayReading.corrected(facing: s.raw, mask: s.picture.mask, own: really.normals, ownRead: said.normals,
                                                      ownMask: really.mask, width: s.picture.width, height: s.picture.height)
            return s
        }
        lap("reading again")
        matcher = ClayMatcher(pictures: sheets.map(\.picture), symmetric: symmetric)
        // Pictures that waited have their outlines to give yet: from the start.
        let mesh = try matcher.match(from: sure.count == sheets.count ? first : nil, detail: share)
        lap("matching")
        let last = sheets, made = try await Self.all(last.count) { try await own(mesh, last[$0], read) }
        let score = judged(sheets, made.map(\.read), tall: Float(height))
        lap("scoring")
        return Made(mesh: mesh, detail: Double(share * matcher.size), middle: matcher.middle.map(Double.init), score: score,
                    pictures: sheets.map(\.picture), shown: zip(last, made).map { Shown(picture: $0.seen, clay: $1.lit) }, seconds: seconds)
    }

    /// How far off `mesh` is from the pictures, and why. Nothing is changed.
    public func scored(_ mesh: SculptMesh, read: @escaping Reader) async throws -> (score: ClayScore, pictures: [ClayPicture], shown: [Shown]) {
        var work = self
        if let piece = ClayPlacing.piece(of: mesh, shownBy: photos.map(\.shot)) { (work.height, work.at) = (Double(piece.height), piece.at) }
        return try await work.scoredAsPlaced(mesh, read: read)
    }

    private func scoredAsPlaced(_ mesh: SculptMesh, read: @escaping Reader) async throws -> (score: ClayScore, pictures: [ClayPicture], shown: [Shown]) {
        var sheets = try await sheets(read)
        // Every side of a sculpt somebody made counts.
        let views = sheets.map(\.picture).filter(\.isSquare)
        for i in sheets.indices where photos[i].shot.known == nil {
            sheets[i].picture = Self.settled(sheets[i].picture, onto: mesh, sure: views, hub: sheets[i].hub)
        }
        let last = sheets, made = try await Self.all(last.count) { try await own(mesh, last[$0], read) }
        return (judged(sheets, made.map(\.read), tall: Float(height)), last.map(\.picture), zip(last, made).map { Shown(picture: $0.seen, clay: $1.lit) })
    }

    // MARK: Pixels

    private static func rgb(_ rgba: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: rgba.count / 4 * 3)
        for k in 0..<rgba.count / 4 { for a in 0..<3 { out[k * 3 + a] = rgba[k * 4 + a] } }
        return out
    }

    /// The square of the picture that is read, on plain grey.
    private static func square(_ photo: ClayPhoto, _ crop: ClayCrop, _ mask: [Float]) -> [UInt8] {
        let side = ClayReading.side, w = photo.shot.width, h = photo.shot.height, step = crop.side / Double(side), n = max(1, Int(step.rounded(.up)))
        var out = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let k = (y * side + x) * 4
                guard mask[y * side + x] >= 0.5 else {
                    for a in 0..<3 { out[k + a] = ClayLight.ground }
                    continue
                }
                var sum = SIMD3<Float>.zero
                for j in 0..<n {
                    for i in 0..<n {
                        let X = min(max(crop.x + (Double(x) + (Double(i) + 0.5) / Double(n)) * step - 0.5, 0), Double(w - 1) - 0.001)
                        let Y = min(max(crop.y + (Double(y) + (Double(j) + 0.5) / Double(n)) * step - 0.5, 0), Double(h - 1) - 0.001)
                        let x0 = Int(X), y0 = Int(Y), a = Float(X - Double(x0)), b = Float(Y - Double(y0))
                        func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
                            let q = (y * w + x) * 4
                            return SIMD3(Float(photo.rgba[q]), Float(photo.rgba[q + 1]), Float(photo.rgba[q + 2]))
                        }
                        sum += (at(x0, y0) * (1 - a) + at(x0 + 1, y0) * a) * (1 - b) + (at(x0, y0 + 1) * (1 - a) + at(x0 + 1, y0 + 1) * a) * b
                    }
                }
                sum /= Float(n * n)
                for a in 0..<3 { out[k + a] = UInt8(min(max(sum[a], 0), 255).rounded()) }
            }
        }
        return out
    }
}
