import Foundation

/// ROADMAP.md Phase U1: the one typed, multi-item selection every tool reads
/// (UI design doc SS4, "selection is the main input").
///
/// Before U1 the app kept a separate slot per tool -- `selectedFace`,
/// `pickedEdgePoints`, `moveTarget`, `measureFirst`, `selectedSketchEntity`,
/// `selectedRegion` -- each with its own rules for what a tap did. Now a tap
/// toggles an item in or out of one selection, a tap on empty canvas clears
/// it, and a tool asks the selection what it holds (`signature`).
///
/// Model items name their body by its *base* node (`BodySummary.base`), the
/// body's identity that survives appending steps. Faces and edges are
/// remembered by a point on them -- a face's centroid, an edge's midpoint --
/// the same fuzzy-reference idea `FaceRef` and `EdgeFilter.nearPoint` use,
/// because a face index means nothing after the next rebuild.
public enum SelectionItem: Hashable, Sendable {
    case body(NodeID)
    /// `normal` is the outward normal of a *planar* face, nil for a curved one.
    case face(body: NodeID, point: Point3, normal: Vector3?)
    case edge(body: NodeID, point: Point3)
    case plane(DatumID)
    case sketchRegion(SketchRegionRef)
    /// `shape` lets a tool tell a line from a circle without the sketch.
    case sketchEntity(SketchEntityID, SketchEntityShape)
    case sketchPoint(SketchPointID)
    case sketchConstraint(SketchConstraintID)

    public var kind: SelectionKind {
        switch self {
        case .body: return .body
        case .face: return .face
        case .edge: return .edge
        case .plane: return .plane
        case .sketchRegion: return .region
        case .sketchEntity(_, let shape): return shape == .line ? .line : .circle
        case .sketchPoint: return .point
        case .sketchConstraint: return .constraint
        }
    }

    /// Sketch items and model items never share a selection: a sketch is
    /// edited on its own, with the model as a backdrop.
    public var isSketchItem: Bool {
        switch self {
        case .sketchRegion, .sketchEntity, .sketchPoint, .sketchConstraint: return true
        case .body, .face, .edge, .plane: return false
        }
    }

    /// The body a model item belongs to.
    public var body: NodeID? {
        switch self {
        case .body(let b), .face(let b, _, _), .edge(let b, _): return b
        default: return nil
        }
    }

    public var isPlanarFace: Bool {
        if case .face(_, _, let normal) = self { return normal != nil }
        return false
    }

    /// Same item, allowing for floating-point noise in the reference point
    /// (two taps on one face resolve to the same centroid, give or take).
    public func matches(_ other: SelectionItem) -> Bool {
        switch (self, other) {
        case let (.face(b1, p1, n1), .face(b2, p2, n2)):
            // The normal too: a point names a face, and a flat face and the
            // curved one beside it can be named by points that are close.
            guard b1 == b2, p1.isClose(to: p2) else { return false }
            switch (n1, n2) {
            case (nil, nil): return true
            case let (a?, b?): return a.x * b.x + a.y * b.y + a.z * b.z > 0.999
            default: return false
            }
        case let (.edge(b1, p1), .edge(b2, p2)):
            return b1 == b2 && p1.isClose(to: p2)
        case let (.sketchRegion(r1), .sketchRegion(r2)):
            return r1 == r2
        default:
            return self == other
        }
    }
}

public enum SelectionKind: String, CaseIterable, Hashable, Sendable {
    case face, edge, body, plane
    /// Sketch items. `circle` covers arcs too: both have a radius.
    case region, line, circle, point, constraint
}

public enum SketchEntityShape: String, Hashable, Sendable {
    case line, circle, arc
}

extension SketchEntity {
    public var selectionShape: SketchEntityShape {
        switch self {
        case .line: return .line
        case .circle: return .circle
        case .arc: return .arc
        }
    }
}

/// How many of each kind a selection holds -- what a tool's `accepts`
/// patterns are matched against (UI design doc SS4, "Ranking tools").
public struct SelectionSignature: Hashable, Sendable {
    public var counts: [SelectionKind: Int]

    public init(_ counts: [SelectionKind: Int] = [:]) {
        self.counts = counts.filter { $0.value > 0 }
    }

    public subscript(kind: SelectionKind) -> Int { counts[kind] ?? 0 }
    public var isEmpty: Bool { counts.isEmpty }
    public var total: Int { counts.values.reduce(0, +) }
}

public struct Selection: Equatable, Sendable {
    public private(set) var items: [SelectionItem]

    public init(_ items: [SelectionItem] = []) {
        self.items = []
        for item in items where !contains(item) { self.items.append(item) }
    }

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    public var signature: SelectionSignature {
        var counts: [SelectionKind: Int] = [:]
        for item in items { counts[item.kind, default: 0] += 1 }
        return SelectionSignature(counts)
    }

    public func contains(_ item: SelectionItem) -> Bool {
        items.contains { $0.matches(item) }
    }

    /// A tap on canvas (`nil` = empty canvas): toggles `item` in or out, or
    /// clears everything. An item from the other context (sketch vs model)
    /// starts a fresh selection, as does a part of a body that's selected
    /// whole -- picking a face of it means "this face", not "the body plus
    /// one of its own faces".
    public mutating func tap(_ item: SelectionItem?) {
        guard let item else {
            items = []
            return
        }
        if let index = items.firstIndex(where: { $0.matches(item) }) {
            items.remove(at: index)
            return
        }
        if let first = items.first, first.isSketchItem != item.isSketchItem {
            items = []
        }
        if item.kind == .face || item.kind == .edge, let body = item.body {
            items.removeAll { $0 == .body(body) }
        }
        if case .body(let body) = item {
            items.removeAll { $0.body == body }
        }
        items.append(item)
    }

    /// Selects upward (UI design doc SS4: "double-tap selects face -> body"):
    /// `item`'s body replaces every selected part of that body.
    public mutating func promote(_ item: SelectionItem) {
        guard let body = item.body else { return }
        let at = items.firstIndex { $0.body == body } ?? items.count
        items.removeAll { $0.body == body }
        if let first = items.first, first.isSketchItem { items = [] }
        items.insert(.body(body), at: min(at, items.count))
    }

    /// Replaces the whole selection.
    public mutating func set(_ newItems: [SelectionItem]) {
        self = Selection(newItems)
    }

    public mutating func clear() { items = [] }

    public mutating func remove(where shouldRemove: (SelectionItem) -> Bool) {
        items.removeAll(where: shouldRemove)
    }

    /// Re-points an item in place (a face whose centroid moved after a
    /// rebuild), keeping its position in the selection order.
    public mutating func replace(_ old: SelectionItem, with new: SelectionItem) {
        guard let index = items.firstIndex(where: { $0.matches(old) }) else { return }
        items[index] = new
    }

    // MARK: Typed views

    /// Every body the selection touches -- selected whole, or through a face
    /// or edge -- in selection order.
    public var bodies: [NodeID] {
        var seen: Set<NodeID> = []
        return items.compactMap(\.body).filter { seen.insert($0).inserted }
    }

    /// Bodies selected *whole*.
    public var wholeBodies: [NodeID] {
        items.compactMap { if case .body(let b) = $0 { return b } else { return nil } }
    }

    public var faces: [(body: NodeID, point: Point3, normal: Vector3?)] {
        items.compactMap { if case .face(let b, let p, let n) = $0 { return (b, p, n) } else { return nil } }
    }

    public var edges: [(body: NodeID, point: Point3)] {
        items.compactMap { if case .edge(let b, let p) = $0 { return (b, p) } else { return nil } }
    }

    public var regions: [SketchRegionRef] {
        items.compactMap { if case .sketchRegion(let r) = $0 { return r } else { return nil } }
    }

    public var entities: [SketchEntityID] {
        items.compactMap { if case .sketchEntity(let e, _) = $0 { return e } else { return nil } }
    }

    public var points: [SketchPointID] {
        items.compactMap { if case .sketchPoint(let p) = $0 { return p } else { return nil } }
    }

    public var constraints: [SketchConstraintID] {
        items.compactMap { if case .sketchConstraint(let c) = $0 { return c } else { return nil } }
    }

    public var planes: [DatumID] {
        items.compactMap { if case .plane(let d) = $0 { return d } else { return nil } }
    }

    public var hasSketchItems: Bool { items.contains { $0.isSketchItem } }
    public var hasModelItems: Bool { items.contains { !$0.isSketchItem } }
}

extension Point3 {
    func isClose(to other: Point3, tolerance: Double = 1e-4) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance && abs(z - other.z) <= tolerance
    }
}
