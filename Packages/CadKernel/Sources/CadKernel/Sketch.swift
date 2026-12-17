import Foundation

public struct SketchID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

public struct SketchPointID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

public struct SketchEntityID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

/// ROADMAP.md U13: a block of text in a sketch.
public struct SketchTextID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

/// Text in a sketch (ROADMAP.md U13): real geometry -- its letters are
/// closed shapes (with their holes) that extrude, join and cut like any
/// region. Kept as text, not as the lines it becomes, so it stays editable
/// and follows the circle it's set along. `TextOutline` makes the shapes.
public struct SketchText: Codable, Hashable, Sendable {
    public enum Placement: Codable, Hashable, Sendable {
        /// The baseline's middle at a sketch point, turned `angle` radians
        /// (round 3). The point is solved, dragged and dimensioned like any
        /// other -- that's how text sits 10 mm from an edge.
        case atPoint(SketchPointID, angle: Double)
        /// Round 2's form: the baseline's middle at a fixed position. Only
        /// read from older files -- `Sketch`'s decoder turns it into
        /// `atPoint`.
        case straight(origin: Point2, angle: Double)
        /// Set along a circle or arc, its middle at `centerAngle` (radians,
        /// from the sketch's +X), reading clockwise -- standing on the circle
        /// (`outside`) or hanging just inside it.
        case alongCircle(SketchEntityID, centerAngle: Double, outside: Bool)
    }

    public var string: String
    /// A font's PostScript name; an unknown one falls back to the system font.
    public var fontName: String
    /// The height of a capital letter, mm.
    public var height: Double
    public var placement: Placement
    /// The box round its letters (Adam: "drawing a box around it, then I
    /// can select which line I want to set a constraint on -- the left
    /// letter 3 mm from the left side of a box"): four construction lines
    /// held to the text, so they dimension, line up and centre like any
    /// other. Straight text only; absent in older files until it's fitted
    /// (`Sketch.fitTextBox`).
    public var box: SketchTextBox?

    public init(string: String, fontName: String = TextOutline.defaultFontName, height: Double = 5, placement: Placement) {
        self.string = string
        self.fontName = fontName
        self.height = height
        self.placement = placement
    }
}

public struct SketchConstraintID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

/// A 2D position within a sketch's own plane (cad-app-design.md SS5.1) --
/// distinct from `Point3`/`Vector3`, which live in the document's 3D world
/// space. Transformed to 3D only at evaluation time, via the sketch's
/// `Datum` (see `Evaluator`), never stored in 3D.
public struct Point2: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Point2(x: 0, y: 0)

    public func distance(to other: Point2) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// SS5.1: line, arc, circle, rectangle (spline is v2, not modeled).
/// Rectangle isn't its own case -- SS5.1 specifies it "as four constrained
/// lines," so `SketchConstructionHelpers.rectangle` below just emits 4
/// `.line`s plus the constraints that keep them a rectangle, the same as if
/// the user had drawn each edge by hand.
public enum SketchEntity: Codable, Hashable, Sendable {
    case line(p1: SketchPointID, p2: SketchPointID)
    case circle(center: SketchPointID, radius: Double)
    /// Purely parametric (center/radius/angles) -- an arc's start/end
    /// positions are *derived* from these (planegcs ties them in via its
    /// own ArcRules constraint; see SketchSolver), not independent
    /// `SketchPointID`s. To reference "this arc's start/end point" from a
    /// constraint (e.g. a line meeting an arc), use `SketchPointRef.arcStart`/
    /// `.arcEnd` rather than a stored point ID.
    case arc(center: SketchPointID, radius: Double, startAngle: Double, endAngle: Double)
}

/// A point reference usable in a constraint: either one of `Sketch.points`'
/// own free points, or an arc's derived start/end (SS5.1's parametric arc --
/// see `SketchEntity.arc`'s doc comment).
public enum SketchPointRef: Codable, Hashable, Sendable {
    case point(SketchPointID)
    case arcStart(SketchEntityID)
    case arcEnd(SketchEntityID)
}

/// SS5.3's v1 set. Concentric isn't a separate case -- it's just `.coincident`
/// applied to two circle/arc centers (matches planegcs, which has no
/// dedicated concentric constraint class either; see SketchBridge.h).
public enum SketchConstraint: Codable, Hashable, Sendable {
    case coincident(SketchPointRef, SketchPointRef)
    case horizontal(SketchEntityID)
    case vertical(SketchEntityID)
    case parallel(SketchEntityID, SketchEntityID)
    case perpendicular(SketchEntityID, SketchEntityID)
    case tangent(SketchEntityID, SketchEntityID)
    case equalLength(SketchEntityID, SketchEntityID)
    case equalRadius(SketchEntityID, SketchEntityID)
    case distance(SketchPointRef, SketchPointRef, Double)
    case angle(SketchEntityID, SketchEntityID, Double)
    case radius(SketchEntityID, Double)
    /// ROADMAP.md Phase U4: a point's distance from a line (through it,
    /// unbounded) -- the dimension between two parallel lines is one of
    /// these from the second line's start point.
    case pointLineDistance(SketchPointRef, SketchEntityID, Double)
    /// ROADMAP.md Phase U9: a point held where it's stored (`Sketch.points`)
    /// -- projected geometry doesn't move when the sketch solves.
    case fixed(SketchPointID)
    /// ROADMAP.md Phase U9: a point on a line (unbounded), circle, or an
    /// arc's circle -- a trimmed end held on the curve that cut it.
    case pointOnEntity(SketchPointRef, SketchEntityID)
    /// ROADMAP.md U13 round 4: the first two points mirror each other through
    /// the third -- a rectangle's diagonal corners about a circle's centre
    /// keep the rectangle centred on it.
    case symmetric(SketchPointRef, SketchPointRef, about: SketchPointRef)
    /// ROADMAP.md U13 round 6 (Adam: "text 15mm above the hole, lined up
    /// with it, but not centred on it"): two points one above the other --
    /// the same x, on one vertical line.
    case alignedVertically(SketchPointRef, SketchPointRef)
    /// Two points side by side -- the same y, on one horizontal line.
    case alignedHorizontally(SketchPointRef, SketchPointRef)
    /// Two lines on one (unbounded) line -- Adam: "if I sketch on the top
    /// face of a box, I can't align using a constraint to say this line
    /// should be exactly where the edge of the box is." Solved as both ends
    /// of the first held on the second.
    case collinear(SketchEntityID, SketchEntityID)
}

/// A fuzzy reference to a planar face of an evaluated body -- which node
/// produced the body, plus a 3D point on the face (ROADMAP.md Phase 6b).
///
/// The design doc's SS15 open question 5 pushed sketch-on-face out of v1
/// because it "reintroduces the topological-naming problem the whole
/// document model was designed to avoid." It doesn't have to: naming the
/// face by a *point* rather than by a persistent topological ID is the same
/// answer `JunctionRef.nearPoint` (SS3.4) already gives for edges and
/// `SketchRegionRef` gives for sketch regions. Nothing stores "face 4 of the
/// box"; every evaluation re-runs `Shape.planarFace(nearestTo:)` against the
/// body as it exists *now*, and the reference fails loudly -- rather than
/// silently landing on some unrelated face -- only when the body genuinely
/// no longer has a flat face near that point.
///
/// `point` is the face's centre of mass at the moment the user picked it.
/// A centroid is used rather than the raw tap position because it's a
/// property of the face itself, so it stays near the middle of the same face
/// under the edits that actually happen (the body growing, an adjacent
/// feature being added) instead of drifting toward a neighbour's territory.
///
/// `normal` is stored alongside it because position alone is not enough to
/// re-find a face: growing a 20mm box to 35mm leaves the old top-face
/// centroid exactly equidistant from the new top face and two side faces, and
/// which one won that tie decided whether a boss stayed on top or jumped onto
/// the side of the part. A face's direction barely moves under the edits this
/// reference has to survive, so it's matched first and distance only breaks
/// ties among faces already pointing the right way.
public struct FaceRef: Codable, Hashable, Sendable {
    /// The node whose evaluated shape owns the face.
    public var node: NodeID
    /// A point on the face, in world space -- re-resolved every evaluation.
    public var point: Point3
    /// The face's outward normal when it was picked.
    public var normal: Vector3

    public init(node: NodeID, point: Point3, normal: Vector3) {
        self.node = node
        self.point = point
        self.normal = normal
    }
}

/// Where a sketch lives: on one of the document's datum planes (every
/// sketch through Phase 6a), or on a planar face of an already-evaluated
/// body (ROADMAP.md Phase 6b).
///
/// The face case is what makes a sketch *depend on a node*, which nothing
/// about a sketch did before -- see `Document.dependencies(of:)`, which is
/// where that dependency joins the evaluation graph so a change to the base
/// body correctly re-evaluates everything sketched on it.
public enum SketchPlaneRef: Codable, Hashable, Sendable {
    case datum(DatumID)
    case face(FaceRef)

    /// The node this plane depends on, if any -- `nil` for a datum plane,
    /// which is fixed document data and depends on no evaluation.
    public var referencedNodeID: NodeID? {
        switch self {
        case .datum: return nil
        case .face(let ref): return ref.node
        }
    }
}

/// SS5: "entirely kernel-independent... a self-contained 2D subsystem."
/// Points are the shared atoms -- entities reference them by `SketchPointID`
/// rather than storing coordinates inline, so two entities sharing a point
/// ID are structurally coincident with no constraint needed (mirrors how
/// planegcs's own KPointRef sharing works in SketchBridge.h/SketchSolver).
/// `Hashable` since Phase 6b -- `Evaluator` folds the whole sketch into a
/// sketch-based node's content hash. Before that only the `Operation` was
/// hashed, so re-dimensioning a profile without also changing the extrude's
/// own parameters produced an identical hash and served the *previous*
/// solid from cache.
public struct Sketch: Codable, Hashable, Sendable {
    /// Where this sketch sits (ROADMAP.md Phase 6b) -- a datum plane, as
    /// every sketch did through Phase 6a, or a face of an evaluated body.
    public var plane: SketchPlaneRef
    public var points: [SketchPointID: Point2]
    public var entities: [SketchEntityID: SketchEntity]
    public var constraints: [SketchConstraintID: SketchConstraint]
    /// ROADMAP.md Phase U9: construction geometry -- drawn dashed, snapped
    /// and dimensioned against, never part of a region. Absent in older files.
    public var construction: Set<SketchEntityID> = []
    /// ROADMAP.md Phase U9: constraints switched off without deleting them
    /// (the Constraints panel); the solver leaves them out.
    public var suppressed: Set<SketchConstraintID> = []
    /// ROADMAP.md Phase U12: projected geometry that follows its body --
    /// each link names the node it was projected from and the entities it
    /// made (`SketchProjection.refreshed`). Absent in older files, whose
    /// projections stay snapshots.
    public var projections: [SketchProjectionLink] = []
    /// ROADMAP.md U13: text, as geometry. Absent in older files.
    public var texts: [SketchTextID: SketchText] = [:]

    public init(
        plane: SketchPlaneRef,
        points: [SketchPointID: Point2] = [:],
        entities: [SketchEntityID: SketchEntity] = [:],
        constraints: [SketchConstraintID: SketchConstraint] = [:]
    ) {
        self.plane = plane
        self.points = points
        self.entities = entities
        self.constraints = constraints
    }

    /// Convenience for the overwhelmingly common datum-plane case -- the
    /// only kind of sketch that existed before Phase 6b.
    public init(
        datum: DatumID,
        points: [SketchPointID: Point2] = [:],
        entities: [SketchEntityID: SketchEntity] = [:],
        constraints: [SketchConstraintID: SketchConstraint] = [:]
    ) {
        self.init(plane: .datum(datum), points: points, entities: entities, constraints: constraints)
    }

    private enum CodingKeys: String, CodingKey {
        case plane, datum, points, entities, constraints, construction, suppressed, projections, texts
    }

    /// Hand-written purely for backward compatibility: through Phase 6a a
    /// sketch stored a bare `"datum": <DatumID>`, and existing `.icad` files
    /// and autosaves are full of them. A document written before Phase 6b
    /// therefore has no `plane` key at all, and decodes to `.datum(...)` --
    /// exactly what it meant. New documents write `plane` only.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let plane = try container.decodeIfPresent(SketchPlaneRef.self, forKey: .plane) {
            self.plane = plane
        } else {
            self.plane = .datum(try container.decode(DatumID.self, forKey: .datum))
        }
        points = try container.decode([SketchPointID: Point2].self, forKey: .points)
        entities = try container.decode([SketchEntityID: SketchEntity].self, forKey: .entities)
        constraints = try container.decode([SketchConstraintID: SketchConstraint].self, forKey: .constraints)
        construction = try container.decodeIfPresent(Set<SketchEntityID>.self, forKey: .construction) ?? []
        suppressed = try container.decodeIfPresent(Set<SketchConstraintID>.self, forKey: .suppressed) ?? []
        projections = try container.decodeIfPresent([SketchProjectionLink].self, forKey: .projections) ?? []
        texts = try container.decodeIfPresent([SketchTextID: SketchText].self, forKey: .texts) ?? [:]
        // Round 2 text sat at a fixed position; it hangs off a point now.
        for (id, text) in texts {
            if case .straight(let origin, let angle) = text.placement {
                let point = addPoint(origin)
                texts[id]?.placement = .atPoint(point, angle: angle)
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(plane, forKey: .plane)
        try container.encode(points, forKey: .points)
        try container.encode(entities, forKey: .entities)
        try container.encode(constraints, forKey: .constraints)
        if !construction.isEmpty { try container.encode(construction, forKey: .construction) }
        if !suppressed.isEmpty { try container.encode(suppressed, forKey: .suppressed) }
        if !projections.isEmpty { try container.encode(projections, forKey: .projections) }
        if !texts.isEmpty { try container.encode(texts, forKey: .texts) }
    }

    @discardableResult
    public mutating func addPoint(_ point: Point2) -> SketchPointID {
        let id = SketchPointID()
        points[id] = point
        return id
    }

    @discardableResult
    public mutating func addEntity(_ entity: SketchEntity) -> SketchEntityID {
        let id = SketchEntityID()
        entities[id] = entity
        return id
    }

    @discardableResult
    public mutating func addConstraint(_ constraint: SketchConstraint) -> SketchConstraintID {
        let id = SketchConstraintID()
        constraints[id] = constraint
        return id
    }
}

/// SS5.1: "rectangle (as four constrained lines)" -- not a stored entity
/// kind, just a convenience that emits the same lines/constraints a user
/// drawing four individual edges (with horizontal/vertical inference
/// accepted on each) would have produced.
public enum SketchConstructionHelpers {
    /// Adds a rectangle spanning `corner` to `corner + (width, height)`,
    /// built from 4 lines sharing corner points (structurally coincident)
    /// plus horizontal/vertical constraints on each edge.
    @discardableResult
    public static func rectangle(in sketch: inout Sketch, corner: Point2, width: Double, height: Double) -> [SketchEntityID] {
        let p0 = sketch.addPoint(corner)
        let p1 = sketch.addPoint(Point2(x: corner.x + width, y: corner.y))
        let p2 = sketch.addPoint(Point2(x: corner.x + width, y: corner.y + height))
        let p3 = sketch.addPoint(Point2(x: corner.x, y: corner.y + height))

        let bottom = sketch.addEntity(.line(p1: p0, p2: p1))
        let right = sketch.addEntity(.line(p1: p1, p2: p2))
        let top = sketch.addEntity(.line(p1: p2, p2: p3))
        let left = sketch.addEntity(.line(p1: p3, p2: p0))

        sketch.addConstraint(.horizontal(bottom))
        sketch.addConstraint(.vertical(right))
        sketch.addConstraint(.horizontal(top))
        sketch.addConstraint(.vertical(left))

        return [bottom, right, top, left]
    }

    /// A slot (HANDOFF 6.6.12): rounded ends round `a` and `b`, `width`
    /// across -- two lines and two half-circle arcs, joined end to end and
    /// tangent, the arcs equal. What a screw slides along. Returns its
    /// entities: the two sides, then the two ends.
    @discardableResult
    public static func slot(in sketch: inout Sketch, from a: Point2, to b: Point2, width: Double) -> [SketchEntityID] {
        let length = a.distance(to: b)
        guard length > 1e-9, width > 1e-9 else { return [] }
        let r = width / 2
        let d = Point2(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        let n = Point2(x: -d.y, y: d.x)
        let theta = atan2(d.y, d.x)
        func at(_ c: Point2, _ s: Double) -> Point2 { Point2(x: c.x + n.x * r * s, y: c.y + n.y * r * s) }
        let ca = sketch.addPoint(a), cb = sketch.addPoint(b)
        let l1a = sketch.addPoint(at(a, 1)), l1b = sketch.addPoint(at(b, 1))
        let l2b = sketch.addPoint(at(b, -1)), l2a = sketch.addPoint(at(a, -1))
        let side1 = sketch.addEntity(.line(p1: l1a, p2: l1b))
        let side2 = sketch.addEntity(.line(p1: l2b, p2: l2a))
        // Counter-clockwise: round `b` from -n through +d to +n; round `a`
        // from +n through -d to -n.
        let endB = sketch.addEntity(.arc(center: cb, radius: r, startAngle: theta - .pi / 2, endAngle: theta + .pi / 2))
        let endA = sketch.addEntity(.arc(center: ca, radius: r, startAngle: theta + .pi / 2, endAngle: theta + 3 * .pi / 2))
        sketch.addConstraint(.coincident(.point(l1b), .arcEnd(endB)))
        sketch.addConstraint(.coincident(.point(l2b), .arcStart(endB)))
        sketch.addConstraint(.coincident(.point(l1a), .arcStart(endA)))
        sketch.addConstraint(.coincident(.point(l2a), .arcEnd(endA)))
        // Each end's diameter (construction) square to the sides, its arc's
        // centre on it: the ends are half circles and the sides tangent.
        // (planegcs's line-arc tangency on top of joined ends is degenerate:
        // the slot solved as drawn and failed when resized.)
        let diameterA = sketch.addEntity(.line(p1: l1a, p2: l2a))
        let diameterB = sketch.addEntity(.line(p1: l1b, p2: l2b))
        sketch.construction.formUnion([diameterA, diameterB])
        sketch.addConstraint(.perpendicular(diameterA, side1))
        sketch.addConstraint(.perpendicular(diameterB, side1))
        sketch.addConstraint(.pointOnEntity(.point(ca), diameterA))
        sketch.addConstraint(.pointOnEntity(.point(cb), diameterB))
        sketch.addConstraint(.equalRadius(endA, endB))
        return [side1, side2, endB, endA]
    }
}

// MARK: - Removal

extension SketchEntity {
    /// Every `Sketch.points` entry this entity is built on. An arc's start/end
    /// are derived, not stored (see `SketchEntity.arc`), so only its centre.
    public var pointIDs: [SketchPointID] {
        switch self {
        case .line(let p1, let p2): return [p1, p2]
        case .circle(let center, _): return [center]
        case .arc(let center, _, _, _): return [center]
        }
    }
}

extension SketchPointRef {
    fileprivate var pointID: SketchPointID? {
        if case .point(let id) = self { return id }
        return nil
    }

    fileprivate var entityID: SketchEntityID? {
        switch self {
        case .point: return nil
        case .arcStart(let id), .arcEnd(let id): return id
        }
    }
}

extension SketchConstraint {
    /// Every entity this constraint constrains (including an arc named by an
    /// `arcStart`/`arcEnd` point reference).
    public var referencedEntityIDs: Set<SketchEntityID> {
        switch self {
        case .coincident(let a, let b), .distance(let a, let b, _),
             .alignedVertically(let a, let b), .alignedHorizontally(let a, let b):
            return Set([a.entityID, b.entityID].compactMap { $0 })
        case .horizontal(let e), .vertical(let e), .radius(let e, _):
            return [e]
        case .pointLineDistance(let p, let line, _), .pointOnEntity(let p, let line):
            return Set([p.entityID, line].compactMap { $0 })
        case .symmetric(let a, let b, let c):
            return Set([a.entityID, b.entityID, c.entityID].compactMap { $0 })
        case .fixed:
            return []
        case .parallel(let a, let b), .perpendicular(let a, let b), .tangent(let a, let b),
             .equalLength(let a, let b), .equalRadius(let a, let b), .angle(let a, let b, _),
             .collinear(let a, let b):
            return [a, b]
        }
    }

    /// Every free point this constraint pins (only the point-to-point kinds).
    public var referencedPointIDs: Set<SketchPointID> {
        switch self {
        case .coincident(let a, let b), .distance(let a, let b, _),
             .alignedVertically(let a, let b), .alignedHorizontally(let a, let b):
            return Set([a.pointID, b.pointID].compactMap { $0 })
        case .pointLineDistance(let p, _, _), .pointOnEntity(let p, _):
            return Set([p.pointID].compactMap { $0 })
        case .fixed(let p):
            return [p]
        case .symmetric(let a, let b, let c):
            return Set([a.pointID, b.pointID, c.pointID].compactMap { $0 })
        default:
            return []
        }
    }
}

extension Sketch {
    /// Deletes `ids` and everything that only existed for them: constraints
    /// that mention a removed entity, then any point no remaining entity
    /// uses, and constraints that mention *those*. A point still shared with
    /// a surviving entity stays -- deleting one side of a rectangle leaves
    /// its neighbours' corners where they were.
    public mutating func removeEntities(_ ids: Set<SketchEntityID>) {
        guard !ids.isEmpty else { return }
        // Only the removed entities' own points can be orphaned: a point
        // placed on its own (U9's Point tool) has no entity and stays.
        let theirPoints = Set(ids.compactMap { entities[$0] }.flatMap(\.pointIDs))
        for id in ids { entities.removeValue(forKey: id) }
        construction.subtract(ids)
        constraints = constraints.filter { $0.value.referencedEntityIDs.isDisjoint(with: ids) }

        let used = Set(entities.values.flatMap(\.pointIDs))
        let orphans = theirPoints.subtracting(used)
        constraints = constraints.filter { $0.value.referencedPointIDs.isDisjoint(with: orphans) }
        for id in orphans { points.removeValue(forKey: id) }
        suppressed.formIntersection(constraints.keys)
        projections = projections.compactMap { link in
            var l = link
            l.entities.removeAll { ids.contains($0) }
            return l.entities.isEmpty ? nil : l
        }
        dropBrokenTextBoxes()
    }

    /// Removes standalone points (no entity uses them) and what constrains them.
    /// The points texts hang off (round 3).
    public var textAnchors: Set<SketchPointID> {
        Set(texts.values.compactMap { text in
            if case .atPoint(let p, _) = text.placement { return p }
            return nil
        })
    }

    public mutating func removePoints(_ ids: Set<SketchPointID>) {
        let used = Set(entities.values.flatMap(\.pointIDs))
        let gone = ids.subtracting(used)
        guard !gone.isEmpty else { return }
        for id in gone { points.removeValue(forKey: id) }
        constraints = constraints.filter { $0.value.referencedPointIDs.isDisjoint(with: gone) }
        suppressed.formIntersection(constraints.keys)
    }

    /// Points no entity uses -- the Point tool's, drawn as small crosses.
    public var standalonePoints: [SketchPointID] {
        var used = Set(entities.values.flatMap(\.pointIDs))
        // A text's anchor belongs to the text (round 3): no marker of its own.
        used.formUnion(textAnchors)
        // A joint where only arcs meet has no entity but isn't a placed point.
        for case .coincident(let a, let b) in constraints.values {
            switch (a, b) {
            case (.point(let p), .arcStart), (.point(let p), .arcEnd), (.arcStart, .point(let p)), (.arcEnd, .point(let p)):
                used.insert(p)
            default: break
            }
        }
        return points.keys.filter { !used.contains($0) }.sorted { $0.uuid.isOrdered(before: $1.uuid) }
    }

    /// The constraints the solver uses: all but the suppressed ones.
    public var activeConstraints: [SketchConstraintID: SketchConstraint] {
        suppressed.isEmpty ? constraints : constraints.filter { !suppressed.contains($0.key) }
    }
}

// MARK: - Building from pieces (ROADMAP.md Phase U9)

extension SketchConstructionHelpers {
    /// A regular polygon: `sides` lines around `center`, its first corner at
    /// `corner` (`circumscribed` false), or the middle of its first side there
    /// (true). It stays regular whatever is dragged: construction spokes from
    /// the centre to every corner are all equal, and so are the sides -- size
    /// and turn stay free. Returns the side lines.
    @discardableResult
    public static func polygon(in sketch: inout Sketch, center: Point2, corner: Point2, sides: Int,
                               circumscribed: Bool = false) -> [SketchEntityID] {
        let n = max(3, sides)
        var r = center.distance(to: corner)
        var a0 = atan2(corner.y - center.y, corner.x - center.x)
        if circumscribed {
            r /= cos(Double.pi / Double(n))
            a0 -= Double.pi / Double(n)
        }
        let c = sketch.addPoint(center)
        let corners = (0..<n).map { i -> SketchPointID in
            let t = a0 + 2 * Double.pi * Double(i) / Double(n)
            return sketch.addPoint(Point2(x: center.x + r * cos(t), y: center.y + r * sin(t)))
        }
        let lines = (0..<n).map { sketch.addEntity(.line(p1: corners[$0], p2: corners[($0 + 1) % n])) }
        let spokes = corners.map { sketch.addEntity(.line(p1: c, p2: $0)) }
        sketch.construction.formUnion(spokes)
        for i in 1..<n {
            sketch.addConstraint(.equalLength(lines[0], lines[i]))
            sketch.addConstraint(.equalLength(spokes[0], spokes[i]))
        }
        return lines
    }

    /// Adds a chain of pieces (an offset's result) as entities: lines sharing
    /// corner points, arcs with their ends joined to them, a circle alone.
    /// Returns the new entities.
    @discardableResult
    public static func add(_ pieces: [SketchGeometry.Piece], to sketch: inout Sketch) -> [SketchEntityID] {
        guard !pieces.isEmpty else { return [] }
        if pieces.count == 1, case .circle(let c, let r) = pieces[0] {
            return [sketch.addEntity(.circle(center: sketch.addPoint(c), radius: r))]
        }
        let closed = pieces.first!.start.distance(to: pieces.last!.end) < 1e-6
        // One point per joint (and the two free ends of an open chain).
        var joints = [sketch.addPoint(pieces[0].start)]
        for (i, piece) in pieces.enumerated() {
            if closed && i == pieces.count - 1 { joints.append(joints[0]) } else { joints.append(sketch.addPoint(piece.end)) }
        }
        var ids: [SketchEntityID] = []
        for (i, piece) in pieces.enumerated() {
            switch piece {
            case .line:
                ids.append(sketch.addEntity(.line(p1: joints[i], p2: joints[i + 1])))
            case .arc(let c, let r, let from, let to, let ccw):
                let a = SketchGeometry.angle(of: from, around: c), b = SketchGeometry.angle(of: to, around: c)
                let id = sketch.addEntity(.arc(center: sketch.addPoint(c), radius: r,
                                               startAngle: ccw ? a : b, endAngle: ccw ? b : a))
                sketch.addConstraint(.coincident(ccw ? .arcStart(id) : .arcEnd(id), .point(joints[i])))
                sketch.addConstraint(.coincident(ccw ? .arcEnd(id) : .arcStart(id), .point(joints[i + 1])))
                ids.append(id)
            case .circle(let c, let r):
                ids.append(sketch.addEntity(.circle(center: sketch.addPoint(c), radius: r)))
            }
        }
        // A joint only arcs meet at is a free point with no entity of its own.
        return ids
    }
}

// MARK: - Copying (ROADMAP.md Phase U11: Mirror in a sketch)

extension Sketch {
    /// Copies `ids` with every point moved by `transform` (from the solve on
    /// screen). `mirrored` says the transform turns things inside out, which
    /// flips which way an arc runs. Construction stays construction; the
    /// copies share no points with the originals. Returns the copies.
    @discardableResult
    public mutating func copyEntities(_ ids: [SketchEntityID], solved: SolvedSketch, mirrored: Bool,
                                      transform: (Point2) -> Point2) -> [SketchEntityID] {
        var pointMap: [SketchPointID: SketchPointID] = [:]
        func copied(_ p: SketchPointID) -> SketchPointID {
            if let existing = pointMap[p] { return existing }
            let id = addPoint(transform(solved.points[p] ?? points[p] ?? .zero))
            pointMap[p] = id
            return id
        }
        var result: [SketchEntityID] = []
        for id in ids {
            let new: SketchEntity
            switch entities[id] {
            case .line(let p1, let p2)?:
                new = .line(p1: copied(p1), p2: copied(p2))
            case .circle(let c, let r)?:
                new = .circle(center: copied(c), radius: solved.radii[id] ?? r)
            case .arc(let c, let r, let s, let e)?:
                let radius = solved.radii[id] ?? r
                let angles = solved.arcAngles[id]
                let start = angles?.start ?? s, end = angles?.end ?? e
                guard let centre = solved.points[c] ?? points[c] else { continue }
                let a = transform(Point2(x: centre.x + radius * cos(start), y: centre.y + radius * sin(start)))
                let b = transform(Point2(x: centre.x + radius * cos(end), y: centre.y + radius * sin(end)))
                let tc = transform(centre)
                let ta = atan2(a.y - tc.y, a.x - tc.x), tb = atan2(b.y - tc.y, b.x - tc.x)
                new = .arc(center: copied(c), radius: radius, startAngle: mirrored ? tb : ta, endAngle: mirrored ? ta : tb)
            case nil:
                continue
            }
            let newID = addEntity(new)
            if construction.contains(id) { construction.insert(newID) }
            result.append(newID)
        }
        return result
    }

    /// Mirrors `ids` about the line through `a` and `b`.
    @discardableResult
    public mutating func mirrorEntities(_ ids: [SketchEntityID], solved: SolvedSketch, aboutLineThrough a: Point2, _ b: Point2)
        -> [SketchEntityID] {
        let len = a.distance(to: b)
        guard len > 1e-9 else { return [] }
        let ux = (b.x - a.x) / len, uy = (b.y - a.y) / len
        return copyEntities(ids, solved: solved, mirrored: true) { p in
            let t = (p.x - a.x) * ux + (p.y - a.y) * uy
            let foot = Point2(x: a.x + ux * t, y: a.y + uy * t)
            return Point2(x: 2 * foot.x - p.x, y: 2 * foot.y - p.y)
        }
    }
}
