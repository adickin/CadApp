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
            // `tolerance` isn't enforced as a hard cutoff -- the bridge
            // always returns *a* nearest edge, not a distance to check it
            // against. Matches SS3.4's own framing ("a heuristic, but it
            // degrades gracefully").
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
