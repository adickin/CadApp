import Foundation

public struct NodeID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

public struct Vector3: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }
}

/// Phase 1 scope only: box -> fillet. The full Operation enum (extrude,
/// revolve, boolean, chamfer, shell, transform -- cad-app-design.md SS3.3)
/// is Phase 2.
public enum Operation: Codable, Equatable {
    case box(size: Vector3)
    case filletAllEdges(input: NodeID, radius: Double)
}

public struct Node: Codable, Equatable {
    public let id: NodeID
    public var operation: Operation

    public init(id: NodeID = NodeID(), operation: Operation) {
        self.id = id
        self.operation = operation
    }
}

/// Phase 1 shortcut: `nodes` is an ordered array, not the `[NodeID: Node]`
/// side table cad-app-design.md SS3.1 specifies -- a two-node box->fillet
/// chain doesn't need dictionary lookup, and avoiding a custom
/// CodingKeyRepresentable conformance keeps this simple to get right now.
/// Phase 2 upgrades this to the real multi-root DAG.
public struct Document: Codable, Equatable {
    public var formatVersion: Int
    public var nodes: [Node]
    public var root: NodeID?

    public init(formatVersion: Int = 1, nodes: [Node] = [], root: NodeID? = nil) {
        self.formatVersion = formatVersion
        self.nodes = nodes
        self.root = root
    }

    public func node(_ id: NodeID) -> Node? {
        nodes.first { $0.id == id }
    }
}
