import Foundation

/// How a model's surface is named where a person reads it. A sculpt is
/// stored as `Sculpt<id>`, and the id means nothing to anyone, so it reads
/// "Sculpt", or "Sculpt 2", "Sculpt 3" in the order the sculpts were made
/// when there are several. Every other surface keeps its own name.
public enum ModelSurfaceLabel {
    public static func label(_ name: String, in all: [String]) -> String {
        guard let id = sculptID(name) else { return name }
        let ids = Set(all.compactMap(sculptID)).union([id]).sorted()
        guard let place = ids.firstIndex(of: id), place > 0 else { return "Sculpt" }
        return "Sculpt \(place + 1)"
    }

    static func sculptID(_ name: String) -> Int? {
        guard name.hasPrefix("Sculpt") else { return nil }
        return Int(name.dropFirst(6))
    }
}
