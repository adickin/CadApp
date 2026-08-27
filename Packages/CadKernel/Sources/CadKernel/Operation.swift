public enum AxisRef: Codable, Hashable, Sendable {
    case datum(DatumID)
    case explicit(origin: Point3, direction: Vector3)
}

public enum ExtrudeDirection: Codable, Hashable, Sendable {
    case positive
    case negative
    case symmetric
}

public enum BooleanOp: Codable, Hashable, Sendable {
    case union
    case subtract
    case intersect
}

/// Full operation set per cad-app-design.md SS3.3, minus `shell` --
/// ROADMAP.md's backlog explicitly excludes shell/`MakeThickSolid` from
/// every scheduled phase (SS11: high fragility, treat as a research spike),
/// so it isn't in the type at all. Re-add when that spike is scheduled.
///
/// `extrude`/`revolve` type-check now but aren't evaluable until Phase 4
/// vendors planegcs and `Sketch` gets real content -- `Evaluator` throws
/// `.notYetImplemented` for them until then.
public enum Operation: Codable, Hashable, Sendable {
    case box(origin: Point3, size: Vector3, datum: DatumID)
    case cylinder(base: Point3, axis: Vector3, radius: Double, height: Double)
    /// `region` names *which* closed loop of the sketch to build the face
    /// from (ROADMAP.md Phase 6a) -- a sketch can hold several disjoint
    /// regions, each extrudable to its own depth. `nil` means "the sketch's
    /// only region," which is both the pre-Phase-6a behavior and what an
    /// operation decoded from an older document gets, so existing files keep
    /// evaluating unchanged.
    case extrude(sketch: SketchID, region: SketchRegionRef?, distance: Double, direction: ExtrudeDirection)
    case revolve(sketch: SketchID, region: SketchRegionRef?, axis: AxisRef, angle: Double)
    case boolean(op: BooleanOp, target: NodeID, tool: NodeID)
    case fillet(junction: JunctionRef, radius: Double)
    case chamfer(junction: JunctionRef, distance: Double, angle: Double?)
    case transform(node: NodeID, matrix: Matrix4)

    /// Every upstream `NodeID` this operation's evaluation depends on.
    /// `Node.inputs` is derived from this -- see the comment there for why
    /// it isn't a second stored field.
    /// Whether this operation's evaluation can widen a shape's tolerance
    /// (cad-app-design.md SS8.2) -- booleans and fillets/chamfers do, since
    /// they combine or locally rebuild geometry; a fresh primitive or sketch
    /// profile, or a rigid transform, has nothing to have inflated. Gates
    /// `Evaluator`'s tolerance check so it isn't spent on operations that
    /// never need it.
    var canInflateTolerance: Bool {
        switch self {
        case .boolean, .fillet, .chamfer:
            return true
        case .box, .cylinder, .extrude, .revolve, .transform:
            return false
        }
    }

    /// The `SketchID` this operation builds its profile from, if it's a
    /// sketch-based one. Lets `Document.dependencies(of:)` reach the sketch
    /// side table to find a face-seated sketch's base body (ROADMAP.md
    /// Phase 6b) without every caller re-writing the same two-case switch.
    public var referencedSketchID: SketchID? {
        switch self {
        case .extrude(let sketch, _, _, _), .revolve(let sketch, _, _, _):
            return sketch
        case .box, .cylinder, .boolean, .fillet, .chamfer, .transform:
            return nil
        }
    }

    public var referencedNodeIDs: [NodeID] {
        switch self {
        case .box, .cylinder, .extrude, .revolve:
            return []
        case .boolean(_, let target, let tool):
            return [target, tool]
        case .fillet(let junction, _), .chamfer(let junction, _, _):
            switch junction {
            case .between(let a, let b):
                return [a, b]
            case .selection(let node, _):
                return [node]
            }
        case .transform(let node, _):
            return [node]
        }
    }
}
