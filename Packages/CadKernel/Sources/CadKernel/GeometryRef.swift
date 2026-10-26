import Foundation

/// ROADMAP.md Phase U12: a piece of geometry an operation *refers to* without
/// building on it -- the face Replace Face moves a face onto, the plane a
/// Mirror reflects in, the edge a circular Pattern turns about.
///
/// Named the way every other reference in the document is (`FaceRef`,
/// `JunctionRef.nearPoint`, `FacePoint`): a node plus a point on the face or
/// edge (and a flat face's outward normal), re-found on that node's shape at
/// every evaluation. So the operation follows the geometry when it changes --
/// a mirror plane picked from a face moves when that face does -- where U11
/// stored a snapshot of the plane. It fails loudly, rather than landing on
/// something unrelated, once the geometry is genuinely gone.
///
/// The node is a *reference*, not an input: it joins
/// `Document.dependencies(of:)` (so the operation re-evaluates when it
/// changes) but not `Operation.referencedNodeIDs`, which decides which body a
/// node belongs to -- a mirror plane picked from another body's face doesn't
/// swallow that body the way a boolean's tool is swallowed.
public enum GeometryRef: Codable, Hashable, Sendable {
    /// A face of `node`'s shape: flat (`normal` given) -- a plane -- or round
    /// (`normal` nil) -- an axis.
    case face(node: NodeID, point: Point3, normal: Vector3?)
    /// An edge of `node`'s shape nearest `point`: straight or round -- an axis.
    case edge(node: NodeID, point: Point3)
    /// A construction or world plane.
    case datum(DatumID)

    public var node: NodeID? {
        switch self {
        case .face(let node, _, _), .edge(let node, _): return node
        case .datum: return nil
        }
    }

    /// The same reference naming `new` where it named `old`.
    public func replacingNode(_ old: NodeID, with new: NodeID) -> GeometryRef {
        switch self {
        case .face(old, let p, let n): return .face(node: new, point: p, normal: n)
        case .edge(old, let p): return .edge(node: new, point: p)
        default: return self
        }
    }

    /// A Move on `node` changed in place by `delta`: a reference recorded in
    /// that node's moved coordinates moves with it (as measurements and face
    /// sketches do, `Document.setMove`).
    public func rebased(onNode node: NodeID, by delta: Matrix4) -> GeometryRef {
        switch self {
        case .face(node, let p, let n): return .face(node: node, point: delta.apply(p), normal: n.map(delta.applyDirection))
        case .edge(node, let p): return .edge(node: node, point: delta.apply(p))
        default: return self
        }
    }
}

/// Resolves a `GeometryRef` against evaluated shapes.
public enum GeometryResolver {
    /// The plane a reference stands for: a flat face's (through its centroid,
    /// outward normal) or a datum's.
    public static func plane(
        of ref: GeometryRef, datums: [DatumID: Datum], shapeFor: (NodeID) throws -> Shape
    ) throws -> (origin: Point3, normal: Vector3) {
        switch ref {
        case .face(let node, let point, let normal?):
            let face = try shapeFor(node).planarFace(nearestTo: point, facing: normal)
            return (face.origin, face.normal)
        case .face:
            throw KernelError(message: "the picked face isn't flat, so it isn't a plane")
        case .edge:
            throw KernelError(message: "an edge isn't a plane")
        case .datum(let id):
            guard let datum = datums[id] else { throw EvaluationError.missingDatum(id) }
            return (datum.origin, datum.normal)
        }
    }

    /// The axis a reference stands for: a straight or round edge's, a round
    /// face's, or a datum's normal through its origin.
    public static func axis(
        of ref: GeometryRef, datums: [DatumID: Datum], shapeFor: (NodeID) throws -> Shape
    ) throws -> (origin: Point3, direction: Vector3) {
        switch ref {
        case .edge(let node, let point):
            let shape = try shapeFor(node)
            return try shape.edgeAxis(at: shape.nearestEdge(to: point))
        case .face(let node, let point, nil):
            let shape = try shapeFor(node)
            return try shape.faceAxis(at: shape.faceIndex(nearestTo: point, normal: nil))
        case .face:
            throw KernelError(message: "a flat face has no axis -- pick a straight or round edge, or a round face")
        case .datum(let id):
            guard let datum = datums[id] else { throw EvaluationError.missingDatum(id) }
            return (datum.origin, datum.normal)
        }
    }
}
