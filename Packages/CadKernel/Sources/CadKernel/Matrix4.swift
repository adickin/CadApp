/// Row-major 4x4 affine transform (16 doubles, row r / col c at
/// `m[r*4+c]`). General, not just rigid, per cad-app-design.md SS3.3's
/// `transform(node:matrix:)` -- backed by `BRepBuilderAPI_GTransform` in the
/// bridge, which also handles box/cylinder datum placement so there's no
/// separate bespoke placement path.
public struct Matrix4: Codable, Hashable, Sendable {
    public var m: [Double]

    public init(m: [Double]) {
        precondition(m.count == 16, "Matrix4 requires exactly 16 elements")
        self.m = m
    }

    public static let identity = Matrix4(m: [
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    ])

    /// A rigid placement matrix: `datum`'s frame as the rotation, `origin`
    /// as the translation. Used to place a box/cylinder at `origin` on
    /// `datum` by reusing `k_transform_shape` rather than a dedicated
    /// placement bridge call.
    public static func placement(origin: Point3, datum: Datum) -> Matrix4 {
        let x = datum.xAxis.normalized
        let y = datum.yAxis.normalized
        let z = x.cross(y)
        return Matrix4(m: [
            x.x, y.x, z.x, origin.x,
            x.y, y.y, z.y, origin.y,
            x.z, y.z, z.z, origin.z,
            0, 0, 0, 1,
        ])
    }
}
