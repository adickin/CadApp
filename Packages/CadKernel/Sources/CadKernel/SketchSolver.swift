import CSketchBridge
import Foundation

public enum SketchSolveStatus: Sendable, Equatable {
    case success
    case converged
    case failed
    case successfulSolutionInvalid
}

public struct SolvedSketch: Sendable {
    public struct ArcAngles: Sendable {
        public var start: Double
        public var end: Double
    }

    /// Every `Sketch.points` ID, resolved to its solved position.
    public var points: [SketchPointID: Point2]
    /// Solved radius for every `.circle`/`.arc` entity (a radius can move
    /// under an equal-radius or radius constraint).
    public var radii: [SketchEntityID: Double]
    /// Solved start/end angle for every `.arc` entity.
    public var arcAngles: [SketchEntityID: ArcAngles]
    public var dof: Int
    public var status: SketchSolveStatus
    /// Constraints planegcs found can't all hold with the rest, and ones the
    /// rest already imply (HANDOFF 6.4.4) -- empty when solved cleanly.
    public var conflicting: Set<SketchConstraintID> = []
    public var redundant: Set<SketchConstraintID> = []
    /// Nothing left free: every point and size is pinned by a constraint.
    public var isFullyConstrained: Bool { dof == 0 && status != .failed }

    /// Positions taken as solved as they stand -- for a preview of geometry
    /// that hasn't been through the solver (ROADMAP.md Phase U4's
    /// in-stroke constraint glyphs).
    public init(unsolved sketch: Sketch) {
        points = sketch.points
        var radii: [SketchEntityID: Double] = [:]
        var arcs: [SketchEntityID: ArcAngles] = [:]
        for (id, entity) in sketch.entities {
            switch entity {
            case .circle(_, let r): radii[id] = r
            case .arc(_, let r, let a, let b): radii[id] = r; arcs[id] = ArcAngles(start: a, end: b)
            case .line: break
            }
        }
        self.radii = radii
        arcAngles = arcs
        dof = 0
        status = .success
    }

    init(points: [SketchPointID: Point2], radii: [SketchEntityID: Double], arcAngles: [SketchEntityID: ArcAngles],
         dof: Int, status: SketchSolveStatus) {
        self.points = points
        self.radii = radii
        self.arcAngles = arcAngles
        self.dof = dof
        self.status = status
    }

    /// An arc's solved 3D-plane-local start point, from center + radius +
    /// startAngle (SS5.1: an arc's endpoints are derived, not stored --
    /// see `SketchEntity.arc`'s doc comment).
    public func arcStart(_ id: SketchEntityID, center: SketchPointID) -> Point2? {
        guard let c = points[center], let r = radii[id], let angles = arcAngles[id] else { return nil }
        return Point2(x: c.x + r * cos(angles.start), y: c.y + r * sin(angles.start))
    }

    public func arcEnd(_ id: SketchEntityID, center: SketchPointID) -> Point2? {
        guard let c = points[center], let r = radii[id], let angles = arcAngles[id] else { return nil }
        return Point2(x: c.x + r * cos(angles.end), y: c.y + r * sin(angles.end))
    }
}

public enum SketchSolverError: Error, CustomStringConvertible, Sendable {
    case bridgeFailure(String)
    /// `conflicting`: the constraints that can't all hold (HANDOFF 6.4.4),
    /// when planegcs could tell.
    case solveFailed(status: SketchSolveStatus, dof: Int, conflicting: Set<SketchConstraintID> = [])

    public var description: String {
        switch self {
        case .bridgeFailure(let message):
            return message
        case .solveFailed(let status, let dof, let conflicting):
            return "sketch solve did not converge (status: \(status), dof: \(dof), conflicting: \(conflicting.count))"
        }
    }

    /// The constraints at fault, if a failed solve could name them.
    public var conflicting: Set<SketchConstraintID> {
        if case .solveFailed(_, _, let c) = self { return c }
        return []
    }
}

/// `KSketchResult`'s own check -- separate from `KernelBridge`'s `check(_:)`
/// (which decodes a `KResult`, a distinct C type from a different bridge
/// target) even though the fallible-transaction convention is identical.
private func check(_ result: KSketchResult) throws {
    if result.ok { return }
    var copy = result
    let message = withUnsafeBytes(of: &copy.errorMessage) { raw -> String in
        raw.bindMemory(to: CChar.self).baseAddress.map { String(cString: $0) } ?? "(no message)"
    }
    throw SketchSolverError.bridgeFailure(message)
}

/// Builds a planegcs `GCS::System` from a `Sketch` (SS5.2), solves it, and
/// reads solved positions back out. Kernel-independent in the sense SS5
/// means (a self-contained 2D subsystem) -- this is the only file that
/// touches `CSketchBridge`.
public enum SketchSolver {
    /// `dragging`: points pulled toward where a finger has them (HANDOFF
    /// 6.3), as far as the sketch's constraints allow -- a rectangle's
    /// corner dragged keeps its sides square and joined, instead of coming
    /// apart until the finger lifts.
    public static func solve(_ sketch: Sketch, isFine: Bool = true, dragging: [SketchPointID: Point2] = [:]) throws -> SolvedSketch {
        guard let sys = k_sketch_create() else {
            throw SketchSolverError.bridgeFailure("k_sketch_create returned nil")
        }
        defer { k_sketch_release(sys) }

        // Built in id order, not dictionary order (HANDOFF 6.4.4): that
        // changes every launch, and an under-constrained sketch solved
        // differently each time -- which of two things a dimension moved.
        var pointIndex: [SketchPointID: UInt32] = [:]
        for (id, point) in sketch.points.sorted(by: { $0.key.uuid.isOrdered(before: $1.key.uuid) }) {
            pointIndex[id] = k_sketch_add_point(sys, point.x, point.y)
        }

        enum EntityKind { case line, circle, arc }
        var entityIndex: [SketchEntityID: (kind: EntityKind, index: UInt32)] = [:]

        func freePointRef(_ id: SketchPointID) throws -> KPointRef {
            guard let idx = pointIndex[id] else {
                throw SketchSolverError.bridgeFailure("sketch entity references a point not in Sketch.points")
            }
            return KPointRef(kind: K_POINT_FREE, index: idx)
        }

        func resolvePointRef(_ ref: SketchPointRef) throws -> KPointRef {
            switch ref {
            case .point(let id):
                return try freePointRef(id)
            case .arcStart(let entityID):
                guard let entry = entityIndex[entityID], entry.kind == .arc else {
                    throw SketchSolverError.bridgeFailure("arcStart reference does not name an arc entity")
                }
                return KPointRef(kind: K_POINT_ARC_START, index: entry.index)
            case .arcEnd(let entityID):
                guard let entry = entityIndex[entityID], entry.kind == .arc else {
                    throw SketchSolverError.bridgeFailure("arcEnd reference does not name an arc entity")
                }
                return KPointRef(kind: K_POINT_ARC_END, index: entry.index)
            }
        }

        // Entity creation order among themselves doesn't matter -- a
        // constraint can only reference an entity already present in the
        // sketch, but two entities never depend on each other's bridge
        // index at creation time.
        for (id, entity) in sketch.entities.sorted(by: { $0.key.uuid.isOrdered(before: $1.key.uuid) }) {
            switch entity {
            case .line(let p1, let p2):
                var index: UInt32 = 0
                try check(k_sketch_add_line(sys, try freePointRef(p1), try freePointRef(p2), &index))
                entityIndex[id] = (.line, index)

            case .circle(let center, let radius):
                var index: UInt32 = 0
                try check(k_sketch_add_circle(sys, try freePointRef(center), radius, &index))
                entityIndex[id] = (.circle, index)

            case .arc(let center, let radius, let startAngle, let endAngle):
                var index: UInt32 = 0
                try check(k_sketch_add_arc(sys, try freePointRef(center), radius, startAngle, endAngle, &index))
                entityIndex[id] = (.arc, index)
            }
        }

        func lineIndex(_ id: SketchEntityID) throws -> UInt32 {
            guard let entry = entityIndex[id], entry.kind == .line else {
                throw SketchSolverError.bridgeFailure("constraint expected a line entity")
            }
            return entry.index
        }

        func radiusEntityRef(_ id: SketchEntityID) throws -> KRadiusEntityRef {
            guard let entry = entityIndex[id] else {
                throw SketchSolverError.bridgeFailure("constraint references an unknown entity")
            }
            switch entry.kind {
            case .circle: return KRadiusEntityRef(kind: K_RADIUS_ENTITY_CIRCLE, index: entry.index)
            case .arc: return KRadiusEntityRef(kind: K_RADIUS_ENTITY_ARC, index: entry.index)
            case .line: throw SketchSolverError.bridgeFailure("constraint expected a circle or arc entity")
            }
        }

        func addTangent(_ a: SketchEntityID, _ b: SketchEntityID) throws {
            guard let entryA = entityIndex[a], let entryB = entityIndex[b] else {
                throw SketchSolverError.bridgeFailure("tangent constraint references an unknown entity")
            }
            switch (entryA.kind, entryB.kind) {
            case (.line, .arc):
                try check(k_sketch_add_constraint_tangent_line_arc(sys, entryA.index, entryB.index))
            case (.arc, .line):
                try check(k_sketch_add_constraint_tangent_line_arc(sys, entryB.index, entryA.index))
            case (.arc, .arc):
                try check(k_sketch_add_constraint_tangent_arc_arc(sys, entryA.index, entryB.index))
            case (.line, .circle):
                try check(k_sketch_add_constraint_tangent_line_circle(sys, entryA.index, entryB.index))
            case (.circle, .line):
                try check(k_sketch_add_constraint_tangent_line_circle(sys, entryB.index, entryA.index))
            case (.circle, .circle):
                try check(k_sketch_add_constraint_tangent_circle_circle(sys, entryA.index, entryB.index))
            case (.circle, .arc):
                try check(k_sketch_add_constraint_tangent_circle_arc(sys, entryA.index, entryB.index))
            case (.arc, .circle):
                try check(k_sketch_add_constraint_tangent_circle_arc(sys, entryB.index, entryA.index))
            case (.line, .line):
                throw SketchSolverError.bridgeFailure("two lines can't be tangent")
            }
        }

        func onEntity(_ id: SketchEntityID) throws -> (KOnEntityKind, UInt32) {
            guard let entry = entityIndex[id] else {
                throw SketchSolverError.bridgeFailure("point-on constraint references an unknown entity")
            }
            switch entry.kind {
            case .line: return (K_ON_LINE, entry.index)
            case .circle: return (K_ON_CIRCLE, entry.index)
            case .arc: return (K_ON_ARC, entry.index)
            }
        }

        let ordered = sketch.activeConstraints.sorted { $0.key.uuid.isOrdered(before: $1.key.uuid) }
        for (ordinal, (_, constraint)) in ordered.enumerated() {
            k_sketch_set_tag(sys, Int32(ordinal + 1))
            switch constraint {
            case .coincident(let a, let b):
                try check(k_sketch_add_constraint_coincident(sys, try resolvePointRef(a), try resolvePointRef(b)))
            case .horizontal(let entity):
                try check(k_sketch_add_constraint_horizontal(sys, try lineIndex(entity)))
            case .vertical(let entity):
                try check(k_sketch_add_constraint_vertical(sys, try lineIndex(entity)))
            case .parallel(let a, let b):
                try check(k_sketch_add_constraint_parallel(sys, try lineIndex(a), try lineIndex(b)))
            case .perpendicular(let a, let b):
                try check(k_sketch_add_constraint_perpendicular(sys, try lineIndex(a), try lineIndex(b)))
            case .tangent(let a, let b):
                try addTangent(a, b)
            case .equalLength(let a, let b):
                try check(k_sketch_add_constraint_equal_length(sys, try lineIndex(a), try lineIndex(b)))
            case .equalRadius(let a, let b):
                try check(k_sketch_add_constraint_equal_radius(sys, try radiusEntityRef(a), try radiusEntityRef(b)))
            case .distance(let a, let b, let value):
                try check(k_sketch_add_constraint_distance(sys, try resolvePointRef(a), try resolvePointRef(b), value))
            case .angle(let a, let b, let value):
                try check(k_sketch_add_constraint_angle(sys, try lineIndex(a), try lineIndex(b), value))
            case .radius(let entity, let value):
                try check(k_sketch_add_constraint_radius(sys, try radiusEntityRef(entity), value))
            case .pointLineDistance(let p, let line, let value):
                try check(k_sketch_add_constraint_point_line_distance(sys, try resolvePointRef(p), try lineIndex(line), value))
            case .fixed(let p):
                guard let at = sketch.points[p] else { throw SketchSolverError.bridgeFailure("fixed point not in Sketch.points") }
                try check(k_sketch_add_constraint_fixed(sys, try freePointRef(p), at.x, at.y))
            case .pointOnEntity(let p, let entity):
                let (kind, index) = try onEntity(entity)
                try check(k_sketch_add_constraint_point_on(sys, try resolvePointRef(p), kind, index))
            case .alignedVertically(let a, let b):
                try check(k_sketch_add_constraint_points_vertical(sys, try resolvePointRef(a), try resolvePointRef(b)))
            case .alignedHorizontally(let a, let b):
                try check(k_sketch_add_constraint_points_horizontal(sys, try resolvePointRef(a), try resolvePointRef(b)))
            case .collinear(let a, let b):
                guard case .line(let p1, let p2)? = sketch.entities[a] else {
                    throw SketchSolverError.bridgeFailure("collinear constraint needs two lines")
                }
                let on = try lineIndex(b)
                try check(k_sketch_add_constraint_point_on(sys, try resolvePointRef(.point(p1)), K_ON_LINE, on))
                try check(k_sketch_add_constraint_point_on(sys, try resolvePointRef(.point(p2)), K_ON_LINE, on))
            case .symmetric(let a, let b, let center):
                try check(k_sketch_add_constraint_symmetric(sys, try resolvePointRef(a), try resolvePointRef(b),
                                                           try resolvePointRef(center)))
            }
        }

        k_sketch_set_tag(sys, 0)
        for (id, target) in dragging {
            try check(k_sketch_add_drag_target(sys, try freePointRef(id), target.x, target.y))
        }

        var dof: Int32 = 0
        var rawStatus = K_SKETCH_SOLVE_FAILED
        try check(k_sketch_solve(sys, isFine, &dof, &rawStatus))

        let status: SketchSolveStatus
        switch rawStatus {
        case K_SKETCH_SOLVE_SUCCESS: status = .success
        case K_SKETCH_SOLVE_CONVERGED: status = .converged
        case K_SKETCH_SOLVE_SUCCESSFUL_SOLUTION_INVALID: status = .successfulSolutionInvalid
        default: status = .failed
        }

        func constraints(_ read: (OpaquePointer?, UnsafeMutablePointer<Int32>?, UInt32) -> UInt32) -> Set<SketchConstraintID> {
            let count = read(sys, nil, 0)
            guard count > 0 else { return [] }
            var tags = [Int32](repeating: 0, count: Int(count))
            _ = tags.withUnsafeMutableBufferPointer { read(sys, $0.baseAddress, count) }
            return Set(tags.compactMap { tag in tag >= 1 && Int(tag) <= ordered.count ? ordered[Int(tag) - 1].key : nil })
        }
        var conflicting = constraints(k_sketch_conflicting)
        let redundant = constraints(k_sketch_redundant)
        // "Converged" is planegcs's least-squares best, not a solution: it
        // can leave a constraint unmet and move "fixed" points to get there
        // (two held edges made collinear moved the box's edges). What it
        // left unmet conflicts.
        if status == .converged, conflicting.isEmpty {
            let maxTag = Int32(ordered.count)
            conflicting = constraints { sys, out, capacity in k_sketch_unmet(sys, maxTag, 1e-6, out, capacity) }
        }

        // Conflicting constraints are a failed solve even when planegcs
        // solved what's left without them: the edit asked for something that
        // can't hold (before tags it couldn't tell which, and failed).
        guard status == .success || status == .converged, conflicting.isEmpty else {
            throw SketchSolverError.solveFailed(status: status == .success || status == .converged ? .failed : status,
                                                dof: Int(dof), conflicting: conflicting)
        }

        var solvedPoints: [SketchPointID: Point2] = [:]
        for (id, idx) in pointIndex {
            var x = 0.0, y = 0.0
            try check(k_sketch_point_position(sys, KPointRef(kind: K_POINT_FREE, index: idx), &x, &y))
            solvedPoints[id] = Point2(x: x, y: y)
        }

        var radii: [SketchEntityID: Double] = [:]
        var arcAngles: [SketchEntityID: SolvedSketch.ArcAngles] = [:]
        for (id, entry) in entityIndex {
            switch entry.kind {
            case .circle:
                var r = 0.0
                try check(k_sketch_radius(sys, KRadiusEntityRef(kind: K_RADIUS_ENTITY_CIRCLE, index: entry.index), &r))
                radii[id] = r
            case .arc:
                var r = 0.0
                try check(k_sketch_radius(sys, KRadiusEntityRef(kind: K_RADIUS_ENTITY_ARC, index: entry.index), &r))
                radii[id] = r
                var startAngle = 0.0, endAngle = 0.0
                try check(k_sketch_arc_angles(sys, entry.index, &startAngle, &endAngle))
                arcAngles[id] = SolvedSketch.ArcAngles(start: startAngle, end: endAngle)
            case .line:
                break
            }
        }

        var solved = SolvedSketch(points: solvedPoints, radii: radii, arcAngles: arcAngles, dof: Int(dof), status: status)
        solved.conflicting = conflicting
        solved.redundant = redundant
        return solved
    }
}
