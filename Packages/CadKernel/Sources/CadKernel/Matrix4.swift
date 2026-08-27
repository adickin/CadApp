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

    /// The transform taking a shape built in `datum`'s own local frame
    /// (in-plane x/y, z along the plane normal) into world space -- i.e.
    /// `placement` with the datum's *own* origin as the translation.
    ///
    /// This is what a sketch profile needs: a sketch's local (0, 0) is the
    /// datum's origin by definition (`Datum.worldPoint(from:)`). Through
    /// Phase 6a every sketch sat on a built-in datum, all three of which are
    /// at the world origin, so `placement(origin: .zero, datum:)` happened to
    /// be right and the distinction never surfaced. A face-seated sketch
    /// (Phase 6b) has an origin out on the face, and dropping it would build
    /// the solid back at the world origin with only the rotation applied.
    public static func placement(datum: Datum) -> Matrix4 {
        placement(origin: datum.origin, datum: datum)
    }
}
