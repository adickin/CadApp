public enum EvaluationError: Error, CustomStringConvertible, Sendable {
    case missingNode(NodeID)
    case missingDatum(DatumID)
    case notYetImplemented(String)
    case cycleDetected(NodeID)
    /// Wraps a real kernel-side failure (e.g. `KernelError` from an OCCT
    /// call) -- distinct from `.notYetImplemented` so an actual "radius too
    /// large" diagnostic doesn't get relabeled as a missing feature.
    case kernelFailure(String)

    public var description: String {
        switch self {
        case .missingNode(let id):
            return "document has no node with id \(id.uuid.uuidString)"
        case .missingDatum(let id):
            return "document has no datum with id \(id.uuid.uuidString)"
        case .notYetImplemented(let what):
            return "\(what) isn't implemented yet"
        case .cycleDetected(let id):
            return "cycle detected while evaluating node \(id.uuid.uuidString)"
        case .kernelFailure(let message):
            return message
        }
    }
}

/// Per-node evaluation outcome, keyed by `NodeID` -- not just the roots --
/// so later phases' renderer/failure-UX work has per-node state to draw on,
/// and one node's failure doesn't block evaluating the rest of the document.
public struct EvaluationResult: Sendable {
    public var shapes: [NodeID: Result<Shape, EvaluationError>]

    public func shape(for id: NodeID) -> Shape? {
        if case .success(let shape) = shapes[id] {
            return shape
        }
        return nil
    }
}

/// Translates a `Document` into evaluated geometry (cad-app-design.md SS2,
/// SS4.6). An actor rather than Phase 1's stateless `enum`: evaluation runs
/// off the main thread by construction, and the per-node shape cache is
/// actor-isolated state.
///
/// Memoization (SS4.6: "a node re-evaluates iff its own params or any
/// ancestor's output changed"): each node's content hash folds its own
/// operation with the *hashes* of every node it depends on -- a Merkle-style
/// chain. A leaf's parameter change changes its own hash, which changes
/// every descendant's hash transitively, so the dirty subtree re-evaluates
/// without a separate marking pass, while unrelated siblings keep their
/// cached `Shape`.
public actor Evaluator {
    private var cache: [NodeID: (contentHash: Int, shape: Shape)] = [:]

    public init() {}

    public func evaluate(_ document: Document) -> EvaluationResult {
        var contentHashes: [NodeID: Int] = [:]
        var shapes: [NodeID: Result<Shape, EvaluationError>] = [:]
        var inProgress: Set<NodeID> = []

        func hash(of id: NodeID) throws -> Int {
            if let cached = contentHashes[id] { return cached }
            guard let node = document.node(id) else { throw EvaluationError.missingNode(id) }
            var hasher = Hasher()
            hasher.combine(node.operation)
            hasher.combine(node.isSuppressed)
            for dependency in node.operation.referencedNodeIDs {
                hasher.combine(try hash(of: dependency))
            }
            let result = hasher.finalize()
            contentHashes[id] = result
            return result
        }

        func evaluateNode(_ id: NodeID) -> Result<Shape, EvaluationError> {
            if let existing = shapes[id] { return existing }

            guard inProgress.insert(id).inserted else {
                let result: Result<Shape, EvaluationError> = .failure(.cycleDetected(id))
                shapes[id] = result
                return result
            }
            defer { inProgress.remove(id) }

            let result = evaluateUncached(id)
            shapes[id] = result
            if case .success(let shape) = result, let contentHash = try? hash(of: id) {
                cache[id] = (contentHash, shape)
            }
            return result
        }

        func evaluateUncached(_ id: NodeID) -> Result<Shape, EvaluationError> {
            guard let node = document.node(id) else { return .failure(.missingNode(id)) }

            if let contentHash = try? hash(of: id), let cached = cache[id], cached.contentHash == contentHash {
                return .success(cached.shape)
            }

            do {
                let shape = try evaluateOperation(node.operation, document: document, resolve: evaluateNode)
                return .success(shape)
            } catch let error as EvaluationError {
                return .failure(error)
            } catch {
                return .failure(.kernelFailure("\(error)"))
            }
        }

        for root in document.roots {
            _ = evaluateNode(root)
        }

        return EvaluationResult(shapes: shapes)
    }

    /// Convenience for evaluating a single node outside the full-document
    /// pass (e.g. tests) -- not memoized across calls.
    public func evaluate(_ document: Document, node: NodeID) throws -> Shape {
        let result = evaluate(withRoots: [node], in: document)
        switch result.shapes[node] {
        case .success(let shape): return shape
        case .failure(let error): throw error
        case nil: throw EvaluationError.missingNode(node)
        }
    }

    private func evaluate(withRoots roots: [NodeID], in document: Document) -> EvaluationResult {
        var scoped = document
        scoped.roots = roots
        return evaluate(scoped)
    }
}

/// Translates one node's `Operation` given already-evaluated (or lazily
/// resolved, via `resolve`) upstream shapes. `resolve` returns a `Result`
/// (not throwing) so a failed dependency surfaces as a normal
/// `EvaluationError` rather than an uncaught throw from inside a closure.
private func evaluateOperation(
    _ operation: Operation,
    document: Document,
    resolve: (NodeID) -> Result<Shape, EvaluationError>
) throws -> Shape {
    func shape(for id: NodeID) throws -> Shape {
        switch resolve(id) {
        case .success(let shape): return shape
        case .failure(let error): throw error
        }
    }

    switch operation {
    case .box(let origin, let size, let datumID):
        guard let datum = document.datums[datumID] else { throw EvaluationError.missingDatum(datumID) }
        let local = Shape.box(dx: size.x, dy: size.y, dz: size.z)
        return try local.transformed(by: .placement(origin: origin, datum: datum))

    case .cylinder(let base, let axis, let radius, let height):
        return try Shape.cylinder(base: base, axis: axis, radius: radius, height: height)

    case .extrude:
        throw EvaluationError.notYetImplemented("extrude (sketches land in Phase 4)")

    case .revolve:
        throw EvaluationError.notYetImplemented("revolve (sketches land in Phase 4)")

    case .boolean(let op, let target, let tool):
        let targetShape = try shape(for: target)
        let toolShape = try shape(for: tool)
        return try Shape.boolean(op, target: targetShape, tool: toolShape).shape

    case .fillet(let junction, let radius):
        let (baseShape, edgeIndices) = try JunctionResolver.resolve(junction, shapeFor: shape(for:))
        return try baseShape.filleted(edges: edgeIndices, radius: radius)

    case .chamfer(let junction, let distance, let angle):
        let (baseShape, edgeIndices) = try JunctionResolver.resolve(junction, shapeFor: shape(for:))
        return try baseShape.chamfered(edges: edgeIndices, distance: distance, angle: angle)

    case .transform(let node, let matrix):
        let inputShape = try shape(for: node)
        return try inputShape.transformed(by: matrix)
    }
}
