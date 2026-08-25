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
}

/// SS5: "entirely kernel-independent... a self-contained 2D subsystem."
/// Points are the shared atoms -- entities reference them by `SketchPointID`
/// rather than storing coordinates inline, so two entities sharing a point
/// ID are structurally coincident with no constraint needed (mirrors how
/// planegcs's own KPointRef sharing works in SketchBridge.h/SketchSolver).
public struct Sketch: Codable, Equatable, Sendable {
    public var datum: DatumID
    public var points: [SketchPointID: Point2]
    public var entities: [SketchEntityID: SketchEntity]
    public var constraints: [SketchConstraintID: SketchConstraint]

    public init(
        datum: DatumID,
        points: [SketchPointID: Point2] = [:],
        entities: [SketchEntityID: SketchEntity] = [:],
        constraints: [SketchConstraintID: SketchConstraint] = [:]
    ) {
        self.datum = datum
        self.points = points
        self.entities = entities
        self.constraints = constraints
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
