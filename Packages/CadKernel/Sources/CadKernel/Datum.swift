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

    public var normal: Vector3 { xAxis.cross(yAxis).normalized }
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
