import Foundation

public struct SketchID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

/// Placeholder. Entities/constraints (cad-app-design.md SS5) land in Phase 4
/// once planegcs is vendored. This exists now only so `Operation.extrude`/
/// `.revolve` and `Document.sketches` type-check -- `Evaluator` throws
/// `.notYetImplemented` for any node that references a sketch until then.
public struct Sketch: Codable, Equatable, Sendable {
    public init() {}
}
