import Foundation

// MARK: - Where a person finds what an agent can do to a model
//
// Every step model_solid takes, every value that changes what a step makes,
// every arrange word and every way of looking has a place in the modelling
// window. `ModelerReachTests` reads the tool's own schema and fails for one
// that is not here, and checks that every place named is really there: a new
// agent step is not done until a person can reach it too.

/// A place in the window.
public enum ModelerPlace: Hashable, Sendable {
    /// The tool bar and the Model menu.
    case tool(ModelerTool)
    /// A Model menu row, by its title.
    case menu(String)
    /// A row of a right-click menu.
    case rightClick(String)
    /// A control in the Properties pane, by its label.
    case panel(String)
    /// The Layers list: its padlock, its eye, a row dragged or renamed.
    case layers(String)

    public var words: String {
        switch self {
        case .tool(let tool): "Tool bar: \(tool.title)"
        case .menu(let title): "Model menu: \(title)"
        case .rightClick(let title): "Right-click: \(title)"
        case .panel(let label): "Properties: \(label)"
        case .layers(let what): "Layers: \(what)"
        }
    }
}

public enum ModelerReach {

    /// model_solid's steps, by the key that names each, and the choices
    /// inside one as "key.choice".
    public static let steps: [String: [ModelerPlace]] = [
        "draw.rectangle": [.tool(.rectangle)],
        "draw.circle": [.tool(.circle)],
        "draw.polygon": [.tool(.line)],
        "line": [.tool(.line)],
        "split": [.tool(.line)],
        "erase": [.tool(.eraser)],
        "delete": [.rightClick("Delete"), .tool(.eraser)],
        "divide": [.menu("Divide"), .rightClick("Divide")],
        "pushPull": [.tool(.pushPull), .rightClick("Push Pull")],
        "offset": [.tool(.offset), .rightClick("Offset")],
        "move": [.tool(.move)],
        "rotate": [.tool(.rotate)],
        "scale": [.tool(.scale)],
        "followPath": [.tool(.followPath), .rightClick("Follow Path")],
        "blend": [.menu("Even"), .rightClick("Blend")],
        "drawPath": [.tool(.path), .tool(.pen), .tool(.helix)],
        "erasePath": [.tool(.eraser)],
        "movePoint": [.tool(.select)],
        "reverse": [.menu("Reverse Faces"), .rightClick("Reverse Faces")],
        "soften.round": [.tool(.bevel), .rightClick("Round")],
        "soften.bevel": [.tool(.bevel), .rightClick("Bevel")],
        "soften.sharp": [.menu("Make Sharp"), .rightClick("Make Sharp")],
        "smooth": [.menu("Make Smooth"), .rightClick("Make Smooth")],
        "surface": [.menu("Surface"), .rightClick("Surface")],
        "eraseSurface": [.rightClick("Delete")],
        "trim": [.menu("Trim"), .rightClick("Trim")],
        "join": [.menu("Join"), .rightClick("Join")],
        "unjoin": [.menu("Separate"), .rightClick("Separate")],
        "cutPanel": [.menu("Cut Panel"), .rightClick("Cut Panel")],
        "panel": [.menu("Put Panels Back"), .menu("Keep Only This Panel"), .rightClick("Delete")],
        "thicken": [.menu("Thicken"), .rightClick("Thicken"), .panel("Thickness")],
        "shell": [.menu("Shell"), .rightClick("Shell")],
        "cage.move": [.tool(.move), .tool(.select)],
        "cage.rotate": [.tool(.rotate)],
        "cage.scale": [.tool(.scale)],
        "cage.extrude": [.menu("Extrude"), .rightClick("Extrude")],
        "cage.inset": [.menu("Inset"), .rightClick("Inset")],
        "cage.loopCut": [.menu("Loop Cut"), .rightClick("Loop Cut")],
        "cage.slide": [.menu("Slide"), .rightClick("Slide")],
        "cage.bridge": [.menu("Bridge"), .rightClick("Bridge")],
        "cage.merge": [.menu("Merge"), .rightClick("Merge")],
        "cage.dissolve": [.menu("Dissolve"), .rightClick("Dissolve")],
        "cage.crease": [.menu("Crease"), .rightClick("Crease")],
        "cage.levels": [.menu("View 2"), .menu("Render 2"), .panel("Smoothness")],
        "cage.delete": [.rightClick("Delete")],
        "skeleton": [.menu("Balls"), .menu("Turn into Clay")],
        "stroke": [.menu("Draw"), .tool(.sculpt)],
        "remesh": [.menu("Remesh"), .rightClick("Remesh"), .panel("Remesh")],
        "symmetry": [.menu("Symmetry"), .panel("Symmetry")],
        "copySide": [.menu("Copy Left to Right"), .menu("Copy Right to Left")],
        "mask": [.menu("Invert Mask"), .menu("Blur Mask"), .menu("Clear Mask"), .rightClick("Clear Mask"), .panel("Mask")],
        "regions": [.menu("Show Only Region"), .menu("Hide Region"), .menu("Show All Regions"), .menu("Mask Region"), .menu("Region from Mask"), .menu("Clear Regions"),
                    .rightClick("Hide Region"), .panel("Show Only")],
        "extract": [.menu("Extract"), .rightClick("Extract"), .panel("Extract")],
        "slice": [.menu("Lasso Slice"), .menu("Line Slice"), .menu("Curve Slice")],
    ]

    /// Values that change what a step makes, more than where or how big.
    public static let choices: [String: [ModelerPlace]] = [
        "newFace": [.menu("Leave the Outline")],
        "round": [.menu("Round Corners")],
        "whole": [.menu("Pick Whole Solid")],
        "copies": [.menu("Leave a Copy")],
        "between": [.menu("Leave a Copy")],
        "ease": [.menu("Ease In"), .rightClick("Blend")],
        "turn": [.menu("Turn Seam Left"), .menu("Turn Seam Right")],
        "meet": [.menu("Curvature"), .rightClick("Meet"), .panel("Meets")],
        "ends": [.menu("Solid from Sections")],
        "keepHeight": [.menu("Keep Section Height")],
        "with": [.menu("Remove Trim"), .menu("Remove Cut")],
        "gap": [.menu("Cut Panel"), .panel("Gap")],
        "roll": [.panel("Roll")],
        "depth": [.panel("Depth")],
        "thickness": [.menu("Thicken"), .panel("Thickness")],
        "radii": [.panel("Radius")],
        "open": [.rightClick("Delete"), .menu("Put Panels Back")],
        "only": [.menu("Keep Only This Panel")],
        "mirror": [.panel("Symmetry")],
        "texture": [.panel("Texture")],
        "textureSize": [.panel("Texture Size")],
        "region": [.menu("Regions"), .panel("Regions")],
        "detail": [.panel("Detail")],
        "strength": [.panel("Strength")],
        "falloff": [.panel("Falloff")],
        "wide": [.panel("Width")],
        "length": [.panel("Length")],
        "spacing": [.panel("Spacing")],
        "ridges": [.panel("Rings")],
        "flutes": [.panel("Lines")],
        "root": [.panel("Root")],
        "flat": [.panel("Flatness")],
        "vary": [.panel("Variety")],
        "over": [.panel("On Top")],
        "swell": [.panel("Swell")],
    ]

    /// Values the pointer or a typed number gives while the tool or command
    /// is in hand, and what a person picks instead of naming.
    public static let given: Set<String> = [
        "on", "center", "width", "height", "radius", "points", "point", "to", "from", "by", "axis", "angle", "factor",
        "distance", "into", "hole", "size", "segments", "profile", "shape", "count", "weight", "view", "render",
        "edges", "edge", "corners", "faces", "curves", "rails", "keep", "closed", "reshape", "do",
        // Sculpting: the sculpt under the brush, the drag itself, Option held
        // and how hard a pen presses.
        "sculpt", "path", "invert", "pressure",
        // A slice: Option takes the other side; Layers names what Extract made.
        "away", "name",
    ]

    /// Values a person is not asked for, and what stands in for each.
    public static let workedOut: [String: String] = [
        "as": "a person picks a thing instead of naming it for a later step",
        "along": "a curve is cast square to the plane it was drawn in",
        "through": "Cut Panel goes through both sides when one parts nothing; a slice goes the way it is looked at",
        "paths": "a person lays one stroke beside another",
        "lean": "spikes lean the way the stroke goes",
        "ball": "the ball under the line drawn is the one the lids go over",
        "seed": "each stroke by hand takes its own from where it begins",
        "density": "Make Smooth lays 8 faces along each edge of a surface; Smoothness rounds them",
    ]

    /// Steps and values an agent has before a person does, each naming the
    /// OPEN queue task that gives it a place in the window. Allowed only while
    /// that task is open: `ModelerReachTests` fails the moment it is done or
    /// dropped with the step still here, so this is a debt with a name on it,
    /// never a way round the rule.
    public static let owed: [String: String] = [:]

    /// arrange's words, on parts and groups.
    public static let arrange: [String: [ModelerPlace]] = [
        "hide": [.layers("Visible")],
        "show": [.layers("Visible")],
        "solo": [.menu("Show Only This"), .layers("Show Only This")],
        "showAll": [.menu("Show Only This")],
        "lock": [.layers("Lock Part")],
        "unlock": [.layers("Unlock Part")],
        "group": [.menu("Group"), .layers("Group")],
        "ungroup": [.menu("Ungroup"), .layers("Ungroup")],
        "regroup": [.layers("regroupDrag")],
        "rename": [.layers("Rename")],
        "move": [.tool(.move)],
        "rotate": [.tool(.rotate)],
        "scale": [.tool(.scale)],
        "copy": [.menu("Leave a Copy")],
        "insert": [.menu("Insert"), .panel("Part")],
        "component": [.menu("Make Component"), .layers("Make Component")],
        "unique": [.menu("Make Unique"), .layers("Make Unique")],
    ]
}
