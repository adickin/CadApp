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
        case plane, datum, points, entities, constraints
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
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(plane, forKey: .plane)
        try container.encode(points, forKey: .points)
        try container.encode(entities, forKey: .entities)
        try container.encode(constraints, forKey: .constraints)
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
        case .coincident(let a, let b), .distance(let a, let b, _):
            return Set([a.entityID, b.entityID].compactMap { $0 })
        case .horizontal(let e), .vertical(let e), .radius(let e, _):
            return [e]
        case .pointLineDistance(let p, let line, _):
            return Set([p.entityID, line].compactMap { $0 })
        case .parallel(let a, let b), .perpendicular(let a, let b), .tangent(let a, let b),
             .equalLength(let a, let b), .equalRadius(let a, let b), .angle(let a, let b, _):
            return [a, b]
        }
    }

    /// Every free point this constraint pins (only the point-to-point kinds).
    public var referencedPointIDs: Set<SketchPointID> {
        switch self {
        case .coincident(let a, let b), .distance(let a, let b, _):
            return Set([a.pointID, b.pointID].compactMap { $0 })
        case .pointLineDistance(let p, _, _):
            return Set([p.pointID].compactMap { $0 })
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
        for id in ids { entities.removeValue(forKey: id) }
        constraints = constraints.filter { $0.value.referencedEntityIDs.isDisjoint(with: ids) }

        let used = Set(entities.values.flatMap(\.pointIDs))
        let orphans = Set(points.keys).subtracting(used)
        constraints = constraints.filter { $0.value.referencedPointIDs.isDisjoint(with: orphans) }
        for id in orphans { points.removeValue(forKey: id) }
    }
}
