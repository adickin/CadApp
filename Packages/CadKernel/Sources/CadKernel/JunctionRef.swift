/// cad-app-design.md SS3.4, "the single most important design decision in
/// the document format": junctions are stored in terms of stable NodeIDs
/// (and, for `.selection`, a geometric predicate), never persisted edge
/// indices -- the translator resolves this into concrete OCCT edges at
/// evaluation time; those handles never touch the document.
public enum JunctionRef: Codable, Hashable, Sendable {
    /// All edges shared between the boundaries of nodes A and B.
    ///
    /// Modeling decision (not specified by the design doc): `fillet`/
    /// `chamfer` has no separate "input shape" field beyond the
    /// `JunctionRef` itself, so `.between(a, b)` is resolved by fusing
    /// shape(a) and shape(b) as part of resolving the junction -- i.e. this
    /// case is "join A and B, then round the seam" in one node, not a
    /// reference to some other node that already joined them. See
    /// `JunctionResolver`.
    case between(NodeID, NodeID)

    /// All edges of node A satisfying a geometric predicate.
    case selection(node: NodeID, filter: EdgeFilter)
}

public enum EdgeFilter: Codable, Hashable, Sendable {
    case all
    case convex
    case concave
    case parallelTo(Vector3)
    /// Resolved at translate time: nearest edge to this 3D point. Records
    /// where the user tapped, not an edge index -- degrades gracefully as
    /// upstream parameters change (SS3.4).
    case nearPoint(Point3, tolerance: Double)
    case tangentChainFrom(seedPoint: Point3)
    /// ROADMAP.md Phase U3: the nearest edge to each point -- several edges
    /// tapped into one selection, filleted as one feature.
    case nearPoints([Point3])
}
