public enum AxisRef: Codable, Hashable, Sendable {
    case datum(DatumID)
    case explicit(origin: Point3, direction: Vector3)
}

public enum ExtrudeDirection: Codable, Hashable, Sendable {
    case positive
    case negative
    case symmetric
    /// ROADMAP.md U13 round 5 (Adam: "a cut that makes a hole through the
    /// object it's on"): into the body a face sketch sits on, all the way
    /// through it -- however the body changes later. The stored distance is
    /// ignored. On a plane sketch (no body under it) it's `.negative` by the
    /// distance.
    case through
}

public enum BooleanOp: Codable, Hashable, Sendable {
    case union
    case subtract
    case intersect
}

/// Full operation set per cad-app-design.md SS3.3, plus what the UI phases
/// added (push/pull U5; mirror, pattern, shell, offset face U11). `shell`
/// came in only after ROADMAP.md U11's spike (SS11: MakeThickSolid is
/// fragile) -- it's guarded in the bridge and refuses the cases the spike
/// found it gets wrong (`ShellSpikeTests`).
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
    /// U12: with a `reference` (a picked flat face or plane) the plane is
    /// re-found from it at every evaluation -- origin/normal are only where it
    /// was when picked -- so the mirror follows the face. Absent in U11 files.
    case mirror(node: NodeID, origin: Point3, normal: Vector3, keepOriginal: Bool, reference: GeometryRef? = nil)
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
    /// ROADMAP.md Phase U12 (UI design doc SS6: "Replace Face"): the flat face
    /// of `node` at `point` facing `normal` moved onto `target`'s plane or
    /// surface -- what it sweeps through outward is added, inward cut away.
    /// Offset Face (U11) moves a face along its own normal; this moves it onto
    /// other geometry, tilted or curved, and follows that geometry.
    case replaceFace(node: NodeID, point: Point3, normal: Vector3, target: GeometryRef)

    /// HANDOFF 6.6.5 (printing in halves): the part of `node` on the side of
    /// the plane through `origin` that `normal` points to. Split makes two
    /// bodies, one with each side (`Document.splitBody`).
    case split(node: NodeID, origin: Point3, normal: Vector3)

    /// HANDOFF 6.6.7: a hole into `node` at `point`, down against `normal`
    /// (the face's outward normal) -- plain, counterbored or countersunk.
    case hole(node: NodeID, point: Point3, normal: Vector3, spec: HoleSpec)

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
        case .boolean, .fillet, .chamfer, .pushPull, .mirror, .pattern, .shell, .offsetFace, .replaceFace, .split, .hole:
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
        case .box, .cylinder, .boolean, .fillet, .chamfer, .transform, .pushPull, .mirror, .pattern, .shell, .offsetFace,
             .replaceFace, .split, .hole:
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
        case .transform(let node, _), .pushPull(let node, _, _, _), .mirror(let node, _, _, _, _), .pattern(let node, _),
             .shell(let node, _, _), .offsetFace(let node, _, _, _), .replaceFace(let node, _, _, _), .split(let node, _, _),
             .hole(let node, _, _, _):
            return [node]
        }
    }

    /// ROADMAP.md Phase U12: nodes this operation *refers to* (`GeometryRef`)
    /// without building on them -- folded into `Document.dependencies(of:)`
    /// for evaluation order and hashing, kept out of `referencedNodeIDs` so
    /// they never count as part of this node's body.
    public var referenceNodeIDs: [NodeID] {
        switch self {
        case .mirror(_, _, _, _, let ref?): return ref.node.map { [$0] } ?? []
        case .pattern(_, .circular(_, _, _, _, let ref?)): return ref.node.map { [$0] } ?? []
        case .replaceFace(_, _, _, let target): return target.node.map { [$0] } ?? []
        default: return []
        }
    }

    /// Every `GeometryRef` this operation carries.
    public var geometryRefs: [GeometryRef] {
        switch self {
        case .mirror(_, _, _, _, let ref?): return [ref]
        case .pattern(_, .circular(_, _, _, _, let ref?)): return [ref]
        case .replaceFace(_, _, _, let target): return [target]
        default: return []
        }
    }

    /// The same operation with each `GeometryRef` passed through `transform`.
    public func mappingGeometryRefs(_ transform: (GeometryRef) -> GeometryRef) -> Operation {
        switch self {
        case .mirror(let node, let o, let n, let keep, let ref?):
            return .mirror(node: node, origin: o, normal: n, keepOriginal: keep, reference: transform(ref))
        case .pattern(let node, .circular(let o, let a, let count, let angle, let ref?)):
            return .pattern(node: node, pattern: .circular(origin: o, axis: a, count: count, angle: angle, reference: transform(ref)))
        case .replaceFace(let node, let p, let n, let target):
            return .replaceFace(node: node, point: p, normal: n, target: transform(target))
        default:
            return self
        }
    }
}

/// How a Pattern repeats a body (ROADMAP.md Phase U11).
public enum PatternSpec: Codable, Hashable, Sendable {
    /// `count` copies `spacing` mm apart along `direction`.
    case linear(direction: Vector3, spacing: Double, count: Int)
    /// `count` copies turned about the axis through `origin` along `axis`,
    /// spread evenly over `angle` degrees -- a full turn leaves no copy on
    /// top of the first. U12: with a `reference` (a picked edge, round face
    /// or plane) the axis is re-found from it each evaluation; origin/axis
    /// are where it was when picked. Absent in U11 files.
    case circular(origin: Point3, axis: Vector3, count: Int, angle: Double, reference: GeometryRef? = nil)

    public var count: Int {
        switch self {
        case .linear(_, _, let n), .circular(_, _, let n, _, _): return n
        }
    }

    /// Where copy `i` (0 is the original) goes.
    public func placement(_ i: Int) -> Matrix4 {
        switch self {
        case .linear(let d, let spacing, _):
            let u = d.normalized
            let t = spacing * Double(i)
            return .translation(dx: u.x * t, dy: u.y * t, dz: u.z * t)
        case .circular(let origin, let axis, let n, let angle, _):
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

/// A hole's shape (HANDOFF 6.6.7). Sizes in mm; `depth` 0 means through.
public struct HoleSpec: Codable, Hashable, Sendable {
    public enum Head: String, Codable, Hashable, Sendable, CaseIterable {
        case plain, counterbore, countersink
    }
    public var diameter: Double
    public var depth: Double
    public var head: Head
    /// The counterbore's or countersink's diameter at the face.
    public var headDiameter: Double
    /// The counterbore's depth.
    public var headDepth: Double
    /// The countersink's included angle, degrees (90 for metric flat heads).
    public var sinkAngle: Double

    public init(diameter: Double, depth: Double = 0, head: Head = .plain, headDiameter: Double = 0,
                headDepth: Double = 0, sinkAngle: Double = 90) {
        self.diameter = diameter
        self.depth = depth
        self.head = head
        self.headDiameter = headDiameter
        self.headDepth = headDepth
        self.sinkAngle = sinkAngle
    }

    /// Clearance holes for metric screws, with a socket-head counterbore or
    /// a flat-head countersink (ISO 4762 / 10642 heads, printable clearances).
    public static func metric(_ size: String, head: Head) -> HoleSpec? {
        let table: [String: (clear: Double, boreD: Double, boreH: Double, sinkD: Double)] = [
            "M2.5": (2.9, 5.0, 2.7, 5.5), "M3": (3.4, 6.0, 3.3, 6.3), "M4": (4.5, 8.0, 4.4, 8.4),
            "M5": (5.5, 9.5, 5.4, 10.4), "M6": (6.6, 11.0, 6.5, 12.6),
        ]
        guard let t = table[size] else { return nil }
        switch head {
        case .plain: return HoleSpec(diameter: t.clear)
        case .counterbore: return HoleSpec(diameter: t.clear, head: .counterbore, headDiameter: t.boreD, headDepth: t.boreH)
        case .countersink: return HoleSpec(diameter: t.clear, head: .countersink, headDiameter: t.sinkD, sinkAngle: 90)
        }
    }
    public static let metricSizes = ["M2.5", "M3", "M4", "M5", "M6"]
}

