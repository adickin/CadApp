import Foundation

public struct DatumID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

/// A plane frame -- origin plus two in-plane axes (not just a normal) so it
/// can later seat a sketch plane (Phase 4) as well as place a primitive
/// (SS3.3's `box(origin:size:datum:)`).
public struct Datum: Codable, Equatable, Sendable {
    public var origin: Point3
    public var xAxis: Vector3
    public var yAxis: Vector3

    public init(origin: Point3, xAxis: Vector3, yAxis: Vector3) {
        self.origin = origin
        self.xAxis = xAxis
        self.yAxis = yAxis
    }

    /// A plane frame from an origin and a normal, with the in-plane axes
    /// chosen *deterministically* from the normal alone (ROADMAP.md Phase
    /// 6b: seating a sketch on a face of an evaluated body).
    ///
    /// The face's own surface parametrization is deliberately not used as
    /// the X axis: it's an OCCT implementation detail that doesn't survive
    /// the face being re-created by a rebuild, and a sketch whose X axis
    /// silently rotated between evaluations would move every 2D point stored
    /// against it. This picks the world axis least parallel to `normal`
    /// (checked in a fixed X, Y, Z order, so the choice is a pure function of
    /// the normal) and projects it into the plane instead. The one
    /// discontinuity is the changeover between candidate axes, which needs
    /// the plane to tilt through ~26 degrees of the |dot| < 0.9 boundary --
    /// far past any rebuild that merely resizes the body the face belongs to.
    public init(origin: Point3, normal: Vector3) {
        let n = normal.normalized
        let candidates = [
            Vector3(x: 1, y: 0, z: 0),
            Vector3(x: 0, y: 1, z: 0),
            Vector3(x: 0, y: 0, z: 1),
        ]
        let reference = candidates.first { abs($0.dot(n)) < 0.9 } ?? candidates[0]
        // Gram-Schmidt: strip the out-of-plane component off the reference.
        let projected = Vector3(
            x: reference.x - n.x * reference.dot(n),
            y: reference.y - n.y * reference.dot(n),
            z: reference.z - n.z * reference.dot(n)
        ).normalized
        self.origin = origin
        self.xAxis = projected
        self.yAxis = n.cross(projected)
    }

    public var normal: Vector3 { xAxis.cross(yAxis).normalized }

    /// `point` projected onto this datum's plane. Used to re-anchor a
    /// face-seated sketch's origin onto the plane its face currently sits on
    /// (see `SketchPlaneResolver`).
    public func projecting(_ point: Point3) -> Point3 {
        let n = normal
        let d = Vector3(x: point.x - origin.x, y: point.y - origin.y, z: point.z - origin.z).dot(n)
        return Point3(x: point.x - n.x * d, y: point.y - n.y * d, z: point.z - n.z * d)
    }

    /// This same plane pushed `distance` mm along its own normal, keeping
    /// both in-plane axes. Local (u, v) coordinates are *unchanged* by this
    /// -- `localCoordinates(of:)` subtracts the origin and dots against
    /// axes perpendicular to the normal, so a purely normal-ward origin
    /// shift cancels out. That's what lets the App layer draw a face-seated
    /// sketch a hair above the surface it sits on (killing the z-fighting
    /// between coincident strokes and face triangles) while the document and
    /// `Evaluator` keep using the true, un-offset plane for the actual
    /// geometry -- the same 2D point means the same thing in both frames.
    public func offsetAlongNormal(by distance: Double) -> Datum {
        let n = normal
        return Datum(
            origin: Point3(x: origin.x + n.x * distance, y: origin.y + n.y * distance, z: origin.z + n.z * distance),
            xAxis: xAxis,
            yAxis: yAxis
        )
    }

    /// Projects a 3D world point onto this datum's plane and expresses it
    /// in the plane's own local (u, v) coordinates -- ROADMAP.md Phase 4:
    /// the App layer un-projects a screen touch onto a sketch's datum plane
    /// in world space, then needs this to turn it into a `Point2` for
    /// `Sketch.points`.
    public func localCoordinates(of point: Point3) -> Point2 {
        let x = xAxis.normalized
        let y = yAxis.normalized
        let relative = Vector3(x: point.x - origin.x, y: point.y - origin.y, z: point.z - origin.z)
        return Point2(x: relative.dot(x), y: relative.dot(y))
    }

    /// Inverse of `localCoordinates(of:)` -- turns a sketch-plane-local
    /// point back into 3D world space, for rendering solved sketch
    /// geometry alongside the 3D model.
    public func worldPoint(from local: Point2) -> Point3 {
        let x = xAxis.normalized
        let y = yAxis.normalized
        return Point3(
            x: origin.x + x.x * local.x + y.x * local.y,
            y: origin.y + x.y * local.x + y.y * local.y,
            z: origin.z + x.z * local.x + y.z * local.y
        )
    }
}

/// Fixed, built-in world-plane datums. Per design doc SS15 open question 5
/// ("datum-planes-only" default for v1), there's no general "create a custom
/// datum" UX -- every `Document` seeds these three at stable, well-known IDs.
public enum BuiltInDatum {
    public static let worldXY = DatumID(uuid: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
    public static let worldXZ = DatumID(uuid: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
    public static let worldYZ = DatumID(uuid: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!)

    public static let all: [DatumID: Datum] = [
        worldXY: Datum(origin: .zero, xAxis: Vector3(x: 1, y: 0, z: 0), yAxis: Vector3(x: 0, y: 1, z: 0)),
        worldXZ: Datum(origin: .zero, xAxis: Vector3(x: 1, y: 0, z: 0), yAxis: Vector3(x: 0, y: 0, z: 1)),
        worldYZ: Datum(origin: .zero, xAxis: Vector3(x: 0, y: 1, z: 0), yAxis: Vector3(x: 0, y: 0, z: 1)),
    ]
}
