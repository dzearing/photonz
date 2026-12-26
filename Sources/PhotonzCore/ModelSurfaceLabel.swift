import Foundation

/// How a model's surface is named where a person reads it. A file's surfaces
/// go by the names the file gives them. A modelled solid's are stored as
/// `Face<id>`, `Round<id>`, `Sculpt<id>`: the renderer, saved documents,
/// scripts and agents keep those, and the id means nothing to anyone else. So
/// a face reads as the modelling view names it (`ModelerPickFacts.faceNames`:
/// Top, Front, Front 2), anything else by what it is, numbered in the order
/// it was made where there are several, a part's after the part's own name.
public enum ModelSurfaceLabel {

    /// What each of `names` reads as. `body` is the whole model they are of
    /// (nil for a file), `parts` its parts' names in order.
    public static func labels(_ names: [String], in body: ModelerBody?, parts: [String] = []) -> [String: String] {
        let faces = body.map(ModelerPickFacts.faceNames) ?? [:]
        struct Counted: Hashable { var word: String, part: Int }
        var count: [Counted: Int] = [:]
        var out: [String: String] = [:]
        let split = names.map { (name: $0, id: number($0)) }.sorted { ($0.id ?? 0) < ($1.id ?? 0) }
        for (name, id) in split {
            guard let id, let word = word(name, id, in: body) else {
                out[name] = name
                continue
            }
            let block = id / ModelerAssembly.block, part = parts.indices.contains(block - 1) ? block : 0
            var label: String
            if name.hasPrefix("Face"), let own = faces[id] {
                label = own
            } else {
                let n = (count[Counted(word: word, part: part)] ?? 0) + 1
                count[Counted(word: word, part: part)] = n
                label = n == 1 ? word : "\(word) \(n)"
            }
            if part > 0 { label = "\(parts[part - 1]): \(label)" }
            out[name] = label
        }
        return out
    }

    /// One surface's label where only the names are at hand.
    public static func label(_ name: String, in all: [String]) -> String {
        labels(all.contains(name) ? all : all + [name], in: nil)[name] ?? name
    }

    /// Whether naming `names` takes the model itself: a face is named by the
    /// way it looks, a softened edge by its shape.
    public static func needsBody(_ names: [String]) -> Bool {
        names.contains { number($0) != nil && ($0.hasPrefix("Face") || $0.hasPrefix("Round") || $0.hasPrefix("Corner")) }
    }

    /// The number a modelled surface's stored name ends in.
    private static func number(_ name: String) -> Int? {
        let kind = name.prefix { !$0.isNumber }
        return words[String(kind)] == nil ? nil : Int(name.dropFirst(kind.count))
    }

    private static let words = ["Face": "Face", "Round": "Rounded Edge", "Corner": "Rounded Corner", "Sculpt": "Sculpt",
                                "Sweep": "Sweep", "Cage": "Smooth Body", "Surface": "Surface", "Panel": "Panel",
                                "Shape": "Shape", "Blend": "Blend"]

    /// What the surface `name`, numbered `id`, is; nil for a file's own.
    private static func word(_ name: String, _ id: Int, in body: ModelerBody?) -> String? {
        switch name.prefix(while: { !$0.isNumber }) {
        case "Face":
            // Without the body a file's own "Face1" is as good a name as any.
            guard let body else { return nil }
            if case .cylinder? = body.faces[id]?.surface { return "Round Face" }
            return "Slanted Face"
        case "Round":
            guard let body else { return nil }
            return body.softenings?[id]?.shape == .bevel ? "Bevelled Edge" : words["Round"]
        case "Corner":
            guard let body else { return nil }
            let shapes = (body.softenings ?? [:]).filter { edge, _ in
                body.edges[edge].map { $0.start == id || $0.end == id } ?? false
            }.values.map(\.shape)
            return !shapes.isEmpty && shapes.allSatisfy { $0 == .bevel } ? "Bevelled Corner" : words["Corner"]
        case let kind: return words[String(kind)]
        }
    }
}
