import Foundation

/// ROADMAP.md Phase U1: every tool as data -- what selection it accepts, how
/// it ranks, whether it starts on its own (UI design doc SS4, "Ranking tools":
/// `{ id, accepts: SelectionSignature[], priority, isDefault }`).
///
/// The Smart menu (U3) shows the top few tools that accept the current
/// selection; the rail (U2) lists every tool by group. Both read this table,
/// so "every tool reachable by more than one route" can't drift.
public enum ToolID: String, CaseIterable, Codable, Hashable, Sendable {
    // Create (nothing selected)
    case box, cylinder, plane
    // Sketch
    case sketch
    // Modify. Since U13 one tool each for Push/Pull (flat or curved face,
    // was Push/Pull + Offset Face), Fillet (its panel also chamfers) and
    // Combine (join, cut or intersect -- was Union / Subtract / Intersect).
    case pushPull, fillet, combine
    // Modify (U11)
    case mirror, pattern, shell, group
    // HANDOFF 6.6.5: a body in two, for printing in halves
    case split
    // HANDOFF 6.6.7: screw holes on a face
    case hole
    // Modify (U12)
    case replaceFace
    // Arrange
    case move, measure
    // Selection helpers
    case selectBody, hide, delete
    // In a sketch: draw (arc, polygon, point and trim since U9; the arc's
    // three-point and centre forms are one tool since U13)
    case line, rectangle, circle, arc, polygon, point, trim
    // In a sketch: a rounded slot (HANDOFF 6.6.12)
    case slot
    // In a sketch: extend (U12)
    case extend
    // In a sketch: text, as geometry (U13)
    case text
    // In a sketch: build from what's there (U9)
    case offset, project, construction, mirrorSketch
    // In a sketch: act on the selection
    case extrude, revolve, dimension
    case horizontal, vertical, parallel, perpendicular, equal, tangent, coincident, concentric
    // In a sketch: one line on another -- on a face sketch, on the face's edge
    case collinear
    // In a sketch: centre a shape on a circle's centre or a point (U13 round 4)
    case centre
    // In a sketch: line two things up, middle to middle (U13 round 6)
    case lineUpVertical, lineUpHorizontal
    case deleteSketchItems
}

public enum ToolContext: Hashable, Sendable {
    /// No sketch open: the selection holds bodies, faces, edges, planes.
    case model
    /// A sketch is open: regions, lines, circles, points, constraints.
    case sketch
}

/// What the slim rail lists (UI design doc SS3). Since U13 only the tools
/// that start from nothing: the sketch tools (a flat strip while a sketch is
/// open) and Create. Modify and Arrange tools all act on a selection, so the
/// Smart menu offers them -- plus search and hotkeys, as before.
public enum RailGroup: String, CaseIterable, Hashable, Sendable {
    case sketch, create
}

/// How many of a kind a pattern wants.
public enum Arity: Hashable, Sendable {
    case exactly(Int)
    case atLeast(Int)
    /// Zero or more.
    case any

    func accepts(_ n: Int) -> Bool {
        switch self {
        case .exactly(let k): return n == k
        case .atLeast(let k): return n >= k
        case .any: return true
        }
    }

    var requiresOne: Bool {
        switch self {
        case .exactly(let k), .atLeast(let k): return k > 0
        case .any: return false
        }
    }
}

/// One shape of selection a tool accepts: a count per kind, nothing else.
/// The empty pattern matches only the empty selection; any other pattern
/// never matches it.
public struct SelectionPattern: Hashable, Sendable {
    public var kinds: [SelectionKind: Arity]
    /// Every selected face must be flat (sketch on it, push/pull it).
    public var planarFacesOnly: Bool

    public init(_ kinds: [SelectionKind: Arity] = [:], planarFacesOnly: Bool = false) {
        self.kinds = kinds
        self.planarFacesOnly = planarFacesOnly
    }

    public static let nothing = SelectionPattern()

    public func matches(_ selection: Selection) -> Bool {
        let signature = selection.signature
        if kinds.isEmpty { return signature.isEmpty }
        guard !signature.isEmpty else { return false }
        for (kind, count) in signature.counts {
            guard let arity = kinds[kind], arity.accepts(count) else { return false }
        }
        for (kind, arity) in kinds where arity.requiresOne && signature[kind] == 0 {
            return false
        }
        if planarFacesOnly, selection.items.contains(where: { $0.kind == .face && !$0.isPlanarFace }) {
            return false
        }
        return true
    }
}

public struct ToolSpec: Identifiable, Hashable, Sendable {
    public let id: ToolID
    public let title: String
    /// SF Symbol name.
    public let icon: String
    public let context: ToolContext
    /// Which rail flyout lists it, if any (selection helpers aren't on the rail).
    public let group: RailGroup?
    public let accepts: [SelectionPattern]
    /// Higher ranks first, before usage is counted.
    public let priority: Int
    /// Starts on its own when it's the best default for the selection (UI
    /// design doc SS4: "selecting a body turns on Move straight away").
    public let isDefault: Bool
    /// Opens a panel or a mode the user then finishes, rather than acting at
    /// once (Union acts at once; Fillet opens a radius panel).
    public let isModal: Bool
    /// Other names command search finds it by (U13: "chamfer" finds Fillet,
    /// "offset face" Push/Pull, "union" Combine).
    public var aliases: [String] = []

    public func accepts(_ selection: Selection) -> Bool {
        accepts.contains { $0.matches(selection) }
    }
}

public enum ToolRegistry {
    private static func p(_ kinds: [SelectionKind: Arity], planar: Bool = false) -> SelectionPattern {
        SelectionPattern(kinds, planarFacesOnly: planar)
    }

    /// Any two sketch things -- shapes, lines, circles, points -- for the
    /// tools that line one up with the other (round 6).
    private static let twoThings: [SelectionPattern] = {
        let kinds: [SelectionKind] = [.region, .line, .circle, .point]
        var patterns: [SelectionPattern] = []
        for (i, a) in kinds.enumerated() {
            patterns.append(p([a: .exactly(2)]))
            for b in kinds[(i + 1)...] { patterns.append(p([a: .exactly(1), b: .exactly(1)])) }
        }
        return patterns
    }()

    public static let all: [ToolSpec] = [
        // Create
        ToolSpec(id: .box, title: "Box", icon: "cube", context: .model, group: .create,
                 accepts: [.nothing], priority: 50, isDefault: false, isModal: true),
        ToolSpec(id: .cylinder, title: "Cylinder", icon: "cylinder", context: .model, group: .create,
                 accepts: [.nothing], priority: 45, isDefault: false, isModal: true),
        ToolSpec(id: .plane, title: "Plane", icon: "square.on.square.dashed", context: .model, group: .create,
                 accepts: [.nothing, p([.face: .exactly(1)], planar: true), p([.plane: .exactly(1)])],
                 priority: 30, isDefault: false, isModal: true),

        // Sketch
        ToolSpec(id: .sketch, title: "Sketch", icon: "pencil.and.outline", context: .model, group: .sketch,
                 accepts: [.nothing, p([.face: .exactly(1)], planar: true), p([.plane: .exactly(1)])],
                 priority: 90, isDefault: false, isModal: true),

        // Modify
        // U13: any one face -- a flat one pushes or pulls (adding or cutting
        // material), a curved one is offset. Not a default any more: selecting
        // a face only selects it (UI design doc SS4 deviation, ROADMAP U13).
        ToolSpec(id: .pushPull, title: "Push/Pull", icon: "arrow.up.and.down.square", context: .model, group: nil,
                 accepts: [p([.face: .exactly(1)])], priority: 85, isDefault: false, isModal: true,
                 aliases: ["offset face", "offset"]),
        ToolSpec(id: .fillet, title: "Fillet", icon: "rectangle.roundedtop", context: .model, group: nil,
                 accepts: [p([.edge: .atLeast(1)]), p([.body: .exactly(1)])], priority: 80, isDefault: false, isModal: true,
                 aliases: ["chamfer", "round", "bevel"]),
        ToolSpec(id: .combine, title: "Combine", icon: "square.on.square.squareshape.controlhandles", context: .model, group: nil,
                 accepts: [p([.body: .atLeast(2)])], priority: 80, isDefault: false, isModal: true,
                 aliases: ["union", "join", "subtract", "cut", "intersect", "boolean"]),

        ToolSpec(id: .mirror, title: "Mirror", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", context: .model,
                 group: nil, accepts: [p([.body: .exactly(1)])], priority: 55, isDefault: false, isModal: true),
        ToolSpec(id: .hole, title: "Hole", icon: "circle.circle", context: .model, group: nil,
                 accepts: [p([.face: .exactly(1)])], priority: 57, isDefault: false, isModal: true,
                 aliases: ["drill", "counterbore", "countersink", "screw hole"]),
        ToolSpec(id: .split, title: "Split", icon: "square.split.2x1", context: .model, group: nil,
                 accepts: [p([.body: .exactly(1)])], priority: 40, isDefault: false, isModal: true,
                 aliases: ["cut in half", "halve", "slice"]),
        ToolSpec(id: .pattern, title: "Pattern", icon: "square.grid.3x1.below.line.grid.1x2", context: .model, group: nil,
                 accepts: [p([.body: .exactly(1)])], priority: 50, isDefault: false, isModal: true),
        ToolSpec(id: .shell, title: "Shell", icon: "shippingbox", context: .model, group: nil,
                 accepts: [p([.face: .atLeast(1)])], priority: 58, isDefault: false, isModal: true),
        // U12: two faces (UI design doc SS4: "two faces on different bodies
        // suggests ... Replace Face"), or a face and a plane. The first face
        // moves onto the second.
        ToolSpec(id: .replaceFace, title: "Replace Face", icon: "square.2.layers.3d.top.filled", context: .model,
                 group: nil, accepts: [p([.face: .exactly(2)]), p([.face: .exactly(1), .plane: .exactly(1)])],
                 priority: 70, isDefault: false, isModal: true),
        ToolSpec(id: .group, title: "Group", icon: "folder.badge.plus", context: .model, group: nil,
                 accepts: [p([.body: .atLeast(1)])], priority: 12, isDefault: false, isModal: false),

        // Arrange
        // U13: not a default -- selecting a body no longer puts the gizmo on it.
        ToolSpec(id: .move, title: "Move", icon: "arrow.up.and.down.and.arrow.left.and.right", context: .model, group: nil,
                 accepts: [p([.body: .exactly(1)])], priority: 95, isDefault: false, isModal: true,
                 aliases: ["copy", "rotate"]),
        // Its own button on the rail (U13): it starts from nothing.
        ToolSpec(id: .measure, title: "Measure", icon: "ruler", context: .model, group: nil,
                 accepts: [.nothing, p([.face: .exactly(2)]), p([.edge: .exactly(2)]), p([.face: .exactly(1), .edge: .exactly(1)]),
                           p([.body: .exactly(2)])],
                 priority: 65, isDefault: false, isModal: true),

        // Selection helpers
        ToolSpec(id: .selectBody, title: "Select Body", icon: "cube.transparent", context: .model, group: nil,
                 // 40 since U11: above Plane, so a face's top five keep it
                 // now Offset Face and Shell also take a face.
                 accepts: [p([.face: .any, .edge: .any])], priority: 40, isDefault: false, isModal: false),
        ToolSpec(id: .hide, title: "Hide", icon: "eye.slash", context: .model, group: nil,
                 accepts: [p([.body: .atLeast(1)])], priority: 15, isDefault: false, isModal: false),
        ToolSpec(id: .delete, title: "Delete", icon: "trash", context: .model, group: nil,
                 accepts: [p([.body: .atLeast(1)])], priority: 10, isDefault: false, isModal: false),

        // Sketch: draw (rail only -- they act on nothing)
        ToolSpec(id: .line, title: "Line", icon: "line.diagonal", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 90, isDefault: false, isModal: true),
        ToolSpec(id: .rectangle, title: "Rect", icon: "rectangle", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 85, isDefault: false, isModal: true),
        ToolSpec(id: .circle, title: "Circle", icon: "circle", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 80, isDefault: false, isModal: true),
        // Three-point or centre, chosen in its panel (U13).
        ToolSpec(id: .arc, title: "Arc", icon: "arrow.uturn.up", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 78, isDefault: false, isModal: true,
                 aliases: ["centre arc", "center arc", "three point arc"]),
        ToolSpec(id: .polygon, title: "Polygon", icon: "hexagon", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 74, isDefault: false, isModal: true),
        ToolSpec(id: .slot, title: "Slot", icon: "capsule", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 73, isDefault: false, isModal: true, aliases: ["obround", "oblong"]),
        ToolSpec(id: .point, title: "Point", icon: "circle.fill", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 70, isDefault: false, isModal: true),
        ToolSpec(id: .trim, title: "Trim", icon: "scissors", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 68, isDefault: false, isModal: true),
        ToolSpec(id: .extend, title: "Extend", icon: "arrow.right.to.line", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 66, isDefault: false, isModal: true),
        // U13: tap to place; with a circle or arc selected, set along it.
        ToolSpec(id: .text, title: "Text", icon: "textformat", context: .sketch, group: .sketch,
                 accepts: [.nothing, p([.circle: .exactly(1)])], priority: 62, isDefault: false, isModal: true,
                 aliases: ["letters", "engrave", "emboss", "label"]),
        ToolSpec(id: .project, title: "Project", icon: "square.stack.3d.down.right", context: .sketch, group: .sketch,
                 accepts: [.nothing], priority: 60, isDefault: false, isModal: false),
        ToolSpec(id: .offset, title: "Offset", icon: "square.dashed", context: .sketch, group: .sketch,
                 accepts: [p([.region: .exactly(1)]), p([.line: .atLeast(1), .circle: .any]), p([.circle: .exactly(1)])],
                 priority: 63, isDefault: false, isModal: false),
        ToolSpec(id: .mirrorSketch, title: "Mirror", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                 context: .sketch, group: nil,
                 accepts: [p([.line: .atLeast(2), .circle: .any]), p([.line: .exactly(1), .circle: .atLeast(1)])],
                 priority: 45, isDefault: false, isModal: false),
        ToolSpec(id: .construction, title: "Construction", icon: "pencil.and.ruler", context: .sketch, group: nil,
                 accepts: [p([.line: .atLeast(1), .circle: .any]), p([.circle: .atLeast(1)])],
                 priority: 40, isDefault: false, isModal: false),

        // Sketch: act on the selection
        ToolSpec(id: .extrude, title: "Extrude", icon: "arrow.up.to.line", context: .sketch, group: nil,
                 accepts: [p([.region: .exactly(1)])], priority: 95, isDefault: true, isModal: true),
        ToolSpec(id: .revolve, title: "Revolve", icon: "arrow.triangle.2.circlepath", context: .sketch, group: nil,
                 accepts: [p([.region: .exactly(1)])], priority: 60, isDefault: false, isModal: true),
        ToolSpec(id: .dimension, title: "Dimension", icon: "arrow.left.and.right", context: .sketch, group: nil,
                 accepts: [p([.line: .exactly(1)]), p([.circle: .exactly(1)]), p([.point: .exactly(2)]), p([.line: .exactly(2)])],
                 priority: 95, isDefault: true, isModal: true),
        ToolSpec(id: .horizontal, title: "Horizontal", icon: "arrow.left.and.right.square", context: .sketch, group: nil,
                 accepts: [p([.line: .atLeast(1)])], priority: 60, isDefault: false, isModal: false),
        ToolSpec(id: .vertical, title: "Vertical", icon: "arrow.up.and.down.square", context: .sketch, group: nil,
                 accepts: [p([.line: .atLeast(1)])], priority: 58, isDefault: false, isModal: false),
        ToolSpec(id: .parallel, title: "Parallel", icon: "equal", context: .sketch, group: nil,
                 accepts: [p([.line: .exactly(2)])], priority: 70, isDefault: false, isModal: false),
        ToolSpec(id: .perpendicular, title: "Perpendicular", icon: "angle", context: .sketch, group: nil,
                 accepts: [p([.line: .exactly(2)])], priority: 68, isDefault: false, isModal: false),
        ToolSpec(id: .equal, title: "Equal", icon: "equal.square", context: .sketch, group: nil,
                 accepts: [p([.line: .atLeast(2)]), p([.circle: .atLeast(2)])], priority: 66, isDefault: false, isModal: false),
        ToolSpec(id: .tangent, title: "Tangent", icon: "circle.and.line.horizontal", context: .sketch, group: nil,
                 accepts: [p([.line: .exactly(1), .circle: .exactly(1)]), p([.circle: .exactly(2)])],
                 priority: 64, isDefault: false, isModal: false),
        // U13 round 4: a shape (rectangle, line, circle, text) and a circle or
        // point -- the shape's middle on the circle's centre / the point.
        // Round 6: any two things, the first's middle on the second's.
        ToolSpec(id: .centre, title: "Centre", icon: "plus.viewfinder", context: .sketch, group: nil,
                 accepts: twoThings, priority: 62, isDefault: false, isModal: false,
                 aliases: ["center", "middle", "symmetric", "align"]),
        // Round 6 (Adam: "text above the hole, lined up with it but not
        // centred on it"): middles one above the other, or side by side.
        ToolSpec(id: .lineUpVertical, title: "Line Up Vertically", icon: "align.horizontal.center", context: .sketch, group: nil,
                 accepts: twoThings, priority: 61, isDefault: false, isModal: false,
                 aliases: ["align", "vertical", "above", "below", "stack", "centre horizontally", "center horizontally"]),
        ToolSpec(id: .lineUpHorizontal, title: "Line Up Horizontally", icon: "align.vertical.center", context: .sketch, group: nil,
                 accepts: twoThings, priority: 60, isDefault: false, isModal: false,
                 aliases: ["align", "horizontal", "level", "side by side", "centre vertically", "center vertically"]),
        // Adam: "I can't align using a constraint to say this line should
        // be exactly where the edge of the box is." Two lines on one line,
        // and (Coincident) a point on a line or circle.
        ToolSpec(id: .collinear, title: "Collinear", icon: "line.diagonal", context: .sketch, group: nil,
                 accepts: [p([.line: .exactly(2)])], priority: 69, isDefault: false, isModal: false,
                 aliases: ["on line", "on edge", "same line", "in line", "align", "edge"]),
        ToolSpec(id: .coincident, title: "Coincident", icon: "smallcircle.filled.circle", context: .sketch, group: nil,
                 accepts: [p([.point: .exactly(2)]), p([.point: .exactly(1), .line: .exactly(1)]),
                           p([.point: .exactly(1), .circle: .exactly(1)])], priority: 62, isDefault: false, isModal: false,
                 aliases: ["on line", "on edge", "on curve", "join"]),
        ToolSpec(id: .concentric, title: "Concentric", icon: "circle.circle", context: .sketch, group: nil,
                 accepts: [p([.circle: .exactly(2)])], priority: 62, isDefault: false, isModal: false),
        ToolSpec(id: .deleteSketchItems, title: "Delete", icon: "trash", context: .sketch, group: nil,
                 accepts: [p([.region: .any, .line: .any, .circle: .any, .point: .any, .constraint: .any])],
                 priority: 10, isDefault: false, isModal: false),
    ]

    public static func spec(_ id: ToolID) -> ToolSpec {
        all.first { $0.id == id }!
    }

    /// How much a tool's use count weighs against its priority: a tool used
    /// a lot climbs, but by log so one habit can't bury everything else.
    public static let usageWeight = 8.0

    public static func score(_ tool: ToolSpec, usage: [ToolID: Int]) -> Double {
        Double(tool.priority) + usageWeight * log2(1 + Double(usage[tool.id] ?? 0))
    }

    /// Every tool that accepts `selection` in `context`, best first.
    public static func ranked(
        for selection: Selection, context: ToolContext, usage: [ToolID: Int] = [:],
        among tools: [ToolSpec] = all
    ) -> [ToolSpec] {
        tools
            .filter { $0.context == context && $0.accepts(selection) }
            .map { (tool: $0, score: score($0, usage: usage)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.tool.priority > $1.tool.priority }
            .map(\.tool)
    }

    /// The Smart menu: the top `limit` tools for a non-empty selection, the
    /// rest under "More" (UI design doc SS4: "show the top 4-6").
    public static func smartMenu(
        for selection: Selection, context: ToolContext, usage: [ToolID: Int] = [:], limit: Int = 5
    ) -> (shown: [ToolSpec], more: [ToolSpec]) {
        guard !selection.isEmpty else { return ([], []) }
        let ranked = ranked(for: selection, context: context, usage: usage)
        return (Array(ranked.prefix(limit)), Array(ranked.dropFirst(limit)))
    }

    /// The tool that starts on its own for this selection, if any: the
    /// highest-*priority* default that accepts it. Usage doesn't pick the
    /// default -- a tool starting by itself has to be predictable.
    public static func defaultTool(for selection: Selection, context: ToolContext) -> ToolID? {
        guard !selection.isEmpty else { return nil }
        return all
            .filter { $0.context == context && $0.isDefault && $0.accepts(selection) }
            .max { $0.priority < $1.priority }?.id
    }

    /// A rail flyout's tools, in priority order.
    public static func tools(in group: RailGroup, context: ToolContext) -> [ToolSpec] {
        all.filter { $0.group == group && $0.context == context }.sorted { $0.priority > $1.priority }
    }
}
