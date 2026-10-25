import Foundation

/// ROADMAP.md Phase 6j: dimensions between things in the 3D model.
///
/// A measurement joins two references. Each names a *body* (by a node in its
/// chain) and a place on it. When the two places are on the same body the
/// measurement is **fixed** -- it reports a property of the part and can't be
/// edited. When they're on different bodies it is **editable**: changing the
/// value moves the second body so the distance comes out right.
public struct MeasurementID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
}

public enum MeasureKind: String, Codable, Hashable, Sendable {
    /// A flat face: `point` is a point on it, `normal` its outward normal.
    case face
    /// A point: an edge's midpoint (there is no vertex picking yet).
    case point
}

/// A place on a body, recorded in the coordinates of `node`'s own shape at
/// the moment it was picked. Later moves of that body are accounted for by
/// `MeasurementResolver` (the translations downstream of `node`), so the
/// reference follows the body instead of being left behind.
public struct MeasureRef: Codable, Hashable, Sendable {
    public var node: NodeID
    public var kind: MeasureKind
    public var point: Point3
    public var normal: Vector3?

    public init(node: NodeID, kind: MeasureKind, point: Point3, normal: Vector3? = nil) {
        self.node = node
        self.kind = kind
        self.point = point
        self.normal = normal
    }
}

public struct ModelMeasurement: Codable, Hashable, Sendable, Identifiable {
    public let id: MeasurementID
    public var a: MeasureRef
    public var b: MeasureRef

    public init(id: MeasurementID = MeasurementID(), a: MeasureRef, b: MeasureRef) {
        self.id = id
        self.a = a
        self.b = b
    }
}

public struct ResolvedMeasurement: Equatable, Sendable {
    /// World-space ends of the dimension line (the second is `a`'s end moved
    /// along `direction` when a face is involved, so the line is perpendicular).
    public let start: Point3
    public let end: Point3
    public let value: Double
    /// Unit vector from `a` towards `b` along which the value is measured.
    public let direction: Vector3
    public let bodyA: NodeID
    public let bodyB: NodeID
    public var isFixed: Bool { bodyA == bodyB }
}

public enum MeasurementResolver {
    /// The node that is this body's current state: follows the chain forward
    /// through every node that continues it (a transform, fillet, chamfer, or a
    /// boolean that takes it as its target *or* swallows it as its tool).
    /// Merging two bodies therefore makes them one body.
    public static func head(of node: NodeID, in document: Document) -> NodeID {
        var current = node
        var seen: Set<NodeID> = [node]
        while let next = successor(of: current, in: document), seen.insert(next).inserted {
            current = next
        }
        return current
    }

    private static func successor(of node: NodeID, in document: Document) -> NodeID? {
        document.nodes.values
            .filter { candidate in
                if FeatureTimeline.primaryInput(of: candidate.operation) == node { return true }
                if case .boolean(_, _, let tool) = candidate.operation, tool == node { return true }
                return false
            }
            .map(\.id)
            .min { $0.uuid.uuidString < $1.uuid.uuidString }
    }

    /// Every Move applied between `node` and its head, composed (ROADMAP.md
    /// Phase U8: a Move can rotate, so this is a matrix, not a summed offset).
    public static func placement(of node: NodeID, in document: Document) -> Matrix4 {
        var total = Matrix4.identity
        var current = node
        var seen: Set<NodeID> = [node]
        while let next = successor(of: current, in: document), seen.insert(next).inserted {
            if case .transform(_, let matrix) = document.nodes[next]?.operation, matrix.isRigid {
                total = matrix * total
            }
            current = next
        }
        return total
    }

    /// The reference's spot in world space, following any moves of its body.
    public static func worldPoint(_ ref: MeasureRef, in document: Document) -> Point3 {
        placement(of: ref.node, in: document).apply(ref.point)
    }

    /// The reference's face normal in world space, turned with its body.
    static func worldNormal(_ ref: MeasureRef, in document: Document) -> Vector3? {
        ref.normal.map { placement(of: ref.node, in: document).applyDirection($0) }
    }

    public static func resolve(_ m: ModelMeasurement, in document: Document) -> ResolvedMeasurement? {
        let pa = worldPoint(m.a, in: document), pb = worldPoint(m.b, in: document)
        let d = Vector3(x: pb.x - pa.x, y: pb.y - pa.y, z: pb.z - pa.z)

        // A face contributes its plane: the distance is perpendicular to it.
        // Two faces count only if parallel; otherwise fall back to the plain
        // distance between the picked points.
        var axis: Vector3?
        let normalA = worldNormal(m.a, in: document)?.normalized
        let normalB = worldNormal(m.b, in: document)?.normalized
        if let na = normalA, m.a.kind == .face {
            if m.b.kind == .face, let nb = normalB {
                axis = abs(na.dot(nb)) > 0.999 ? na : nil
            } else {
                axis = na
            }
        } else if m.b.kind == .face, let nb = normalB {
            axis = nb
        }

        let direction: Vector3
        let value: Double
        if var u = axis {
            let along = d.dot(u)
            if along < 0 { u = Vector3(x: -u.x, y: -u.y, z: -u.z) }
            direction = u
            value = abs(along)
        } else {
            let length = d.magnitude
            direction = length > 1e-9 ? d.normalized : Vector3(x: 1, y: 0, z: 0)
            value = length
        }
        let end = Point3(x: pa.x + direction.x * value, y: pa.y + direction.y * value, z: pa.z + direction.z * value)
        return ResolvedMeasurement(
            start: pa, end: end, value: value, direction: direction,
            bodyA: head(of: m.a.node, in: document), bodyB: head(of: m.b.node, in: document))
    }

    /// What it takes to make `measurement` read `newValue`: the body to move
    /// (the second one) and by how much. `nil` for a fixed measurement.
    public static func edit(
        _ measurement: ModelMeasurement, to newValue: Double, in document: Document
    ) -> (body: NodeID, delta: Vector3)? {
        guard let resolved = resolve(measurement, in: document), !resolved.isFixed, newValue >= 0 else { return nil }
        let change = newValue - resolved.value
        let u = resolved.direction
        return (resolved.bodyB, Vector3(x: u.x * change, y: u.y * change, z: u.z * change))
    }
}

extension Document {
    /// A Move on `node` changed in place from `old` to `new`: references
    /// recorded in that node's own (moved) coordinates move with it, or the
    /// measurement would keep pointing where the body used to be.
    public mutating func rebaseMeasurements(onNode node: NodeID, from old: Matrix4, to new: Matrix4) {
        guard let inverse = old.rigidInverse, !old.isClose(to: new) else { return }
        let delta = new * inverse
        func shifted(_ ref: MeasureRef) -> MeasureRef {
            guard ref.node == node else { return ref }
            var r = ref
            r.point = delta.apply(ref.point)
            r.normal = ref.normal.map { delta.applyDirection($0) }
            return r
        }
        for (id, m) in measurements {
            measurements[id] = ModelMeasurement(id: m.id, a: shifted(m.a), b: shifted(m.b))
        }
    }
}
