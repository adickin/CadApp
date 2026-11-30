/// Resolves a `JunctionRef` (cad-app-design.md SS3.4) into a concrete shape
/// plus a list of edge indices on that shape -- the last step before calling
/// `Shape.filleted`/`chamfered`. Never persisted; purely a translation-time
/// concern.
public enum JunctionResolver {
    /// `shapeFor` looks up the already-evaluated `Shape` for an upstream
    /// `NodeID` (backed by `Evaluator`'s memoized cache).
    public static func resolve(
        _ junction: JunctionRef,
        shapeFor: (NodeID) throws -> Shape
    ) throws -> (shape: Shape, edgeIndices: [Int]) {
        switch junction {
        case .between(let a, let b):
            let shapeA = try shapeFor(a)
            let shapeB = try shapeFor(b)
            let (combined, sectionEdges, _) = try Shape.boolean(.union, target: shapeA, tool: shapeB)
            guard !sectionEdges.isEmpty else {
                throw KernelError(message: "JunctionRef.between found no seam between these two nodes -- do they actually overlap?")
            }
            return (combined, sectionEdges)

        case .selection(let node, let filter):
            let shape = try shapeFor(node)
            return (shape, try resolveFilter(filter, on: shape))
        }
    }

    /// How far a remembered edge point may be from the edge it finds before
    /// that's reported: the edge it named has gone (or moved a long way).
    public static let defaultEdgeTolerance = 1.0

    /// The remembered points of a point-based junction that found no edge
    /// within their tolerance -- each still resolves to the nearest edge
    /// (SS3.4: "it degrades gracefully": a box made taller moves its top
    /// edges, and the fillet should follow them), but the step says so
    /// instead of rounding some other edge in silence (HANDOFF 6.1.6).
    public static func strays(of junction: JunctionRef, shapeFor: (NodeID) throws -> Shape) throws -> [(point: Point3, distance: Double)] {
        guard case .selection(let node, let filter) = junction else { return [] }
        let points: [(Point3, Double)]
        switch filter {
        case .nearPoint(let p, let tolerance): points = [(p, tolerance)]
        case .nearPoints(let ps): points = ps.map { ($0, defaultEdgeTolerance) }
        case .tangentChainFrom(let p): points = [(p, defaultEdgeTolerance)]
        case .all, .convex, .concave, .parallelTo: return []
        }
        let shape = try shapeFor(node)
        return try points.compactMap { point, tolerance in
            let found = try shape.nearestEdgeAndDistance(to: point)
            return found.distance > tolerance ? (point, found.distance) : nil
        }
    }

    static func resolveFilter(_ filter: EdgeFilter, on shape: Shape) throws -> [Int] {
        switch filter {
        case .all:
            return Array(0..<shape.edgeCount)
        case .convex:
            return try shape.classifyEdgeConvexity().convex
        case .concave:
            return try shape.classifyEdgeConvexity().concave
        case .parallelTo(let direction):
            return try shape.edges(parallelTo: direction)
        case .nearPoint(let point, _):
            // `tolerance` isn't a hard cutoff: the nearest edge is used
            // (SS3.4, "a heuristic, but it degrades gracefully"), and `strays`
            // reports a point that found nothing within it.
            return [try shape.nearestEdge(to: point)]
        case .nearPoints(let points):
            var seen: Set<Int> = []
            return try points.map { try shape.nearestEdge(to: $0) }.filter { seen.insert($0).inserted }
        case .tangentChainFrom(let seedPoint):
            let seed = try shape.nearestEdge(to: seedPoint)
            return try shape.tangentChain(from: seed)
        }
    }
}
