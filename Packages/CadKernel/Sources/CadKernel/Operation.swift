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
    /// ROADMAP.md Phase U5 (UI design doc SS6/SS9: "Direct edits: users can
    /// move or offset any face of any body ... without a history"): the flat
    /// face of `node` nearest `point` facing `normal` -- re-found that way at
    /// every evaluation, like `FaceRef` -- pushed out (`distance` > 0, adding
    /// material) or pulled in (< 0, removing it) along its own normal.
    case pushPull(node: NodeID, point: Point3, normal: Vector3, distance: Double)
    /// ROADMAP.md Phase U11: `node` reflected in the plane through `origin`
    /// square to `normal`; with `keepOriginal` the reflection joins the body
    /// (a symmetric part from half of it), else the body is replaced by it.
    case mirror(node: NodeID, origin: Point3, normal: Vector3, keepOriginal: Bool)
    /// ROADMAP.md Phase U11: `node` repeated `pattern.count` times (the
    /// original first), every copy joined into the body.
    case pattern(node: NodeID, pattern: PatternSpec)
    /// ROADMAP.md Phase U11 (spike, see `ShellSpikeTests`): `node` hollowed
    /// to walls `thickness` thick, open where the faces at `openFaces` were
    /// (each a face's centroid and outward normal, re-found every evaluation
    /// like push/pull's face).
    case shell(node: NodeID, openFaces: [FacePoint], thickness: Double)
    /// ROADMAP.md Phase U11: the face of `node` at `point` -- flat (`normal`
    /// given) or curved -- moved `distance` along its own normal, following
    /// its curvature: out adds material, in removes it. Push/pull for any face.
    case offsetFace(node: NodeID, point: Point3, normal: Vector3?, distance: Double)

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
        case .boolean, .fillet, .chamfer, .pushPull, .mirror, .pattern, .shell, .offsetFace:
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
        case .box, .cylinder, .boolean, .fillet, .chamfer, .transform, .pushPull, .mirror, .pattern, .shell, .offsetFace:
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
        case .transform(let node, _), .pushPull(let node, _, _, _), .mirror(let node, _, _, _), .pattern(let node, _),
             .shell(let node, _, _), .offsetFace(let node, _, _, _):
            return [node]
        }
    }
}

/// How a Pattern repeats a body (ROADMAP.md Phase U11).
public enum PatternSpec: Codable, Hashable, Sendable {
    /// `count` copies `spacing` mm apart along `direction`.
    case linear(direction: Vector3, spacing: Double, count: Int)
    /// `count` copies turned about the axis through `origin` along `axis`,
    /// spread evenly over `angle` degrees -- a full turn leaves no copy on
    /// top of the first.
    case circular(origin: Point3, axis: Vector3, count: Int, angle: Double)

    public var count: Int {
        switch self {
        case .linear(_, _, let n), .circular(_, _, let n, _): return n
        }
    }

    /// Where copy `i` (0 is the original) goes.
    public func placement(_ i: Int) -> Matrix4 {
        switch self {
        case .linear(let d, let spacing, _):
            let u = d.normalized
            let t = spacing * Double(i)
            return .translation(dx: u.x * t, dy: u.y * t, dz: u.z * t)
        case .circular(let origin, let axis, let n, let angle):
            let full = abs(abs(angle) - 360) < 1e-9
            let step = n <= 1 ? 0 : angle / Double(full ? n : n - 1)
            return .rotation(axis: axis, degrees: step * Double(i), about: origin)
        }
    }
}

/// A face named by a point on it and (for a flat face) its outward normal --
/// what Shell remembers its open faces by.
public struct FacePoint: Codable, Hashable, Sendable {
    public var point: Point3
    public var normal: Vector3?
    public init(point: Point3, normal: Vector3?) {
        self.point = point
        self.normal = normal
    }
}
