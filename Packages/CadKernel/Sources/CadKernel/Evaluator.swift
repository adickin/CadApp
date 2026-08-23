public enum EvaluationError: Error, CustomStringConvertible {
    case missingNode(NodeID)
    case noRoot

    public var description: String {
        switch self {
        case .missingNode(let id):
            return "document has no node with id \(id.uuid.uuidString)"
        case .noRoot:
            return "document has no root node set"
        }
    }
}

/// Translates a Document into evaluated geometry. Per cad-app-design.md
/// SS2/SS4.6, this is meant to be a pure function of the document; Phase 1
/// re-evaluates the whole chain every call with no memoization -- fine at
/// two-node scale. Phase 2 adds the per-node dirty-subtree cache.
public enum Evaluator {
    public static func evaluate(_ document: Document, root: NodeID) throws -> Shape {
        guard let node = document.node(root) else {
            throw EvaluationError.missingNode(root)
        }
        switch node.operation {
        case .box(let size):
            return Shape.box(dx: size.x, dy: size.y, dz: size.z)
        case .filletAllEdges(let input, let radius):
            let inputShape = try evaluate(document, root: input)
            return try inputShape.filletingAllEdges(radius: radius)
        }
    }

    public static func evaluateRoot(_ document: Document) throws -> Shape {
        guard let root = document.root else {
            throw EvaluationError.noRoot
        }
        return try evaluate(document, root: root)
    }
}
