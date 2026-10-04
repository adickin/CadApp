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

    /// A pure translation (ROADMAP.md Phase 6i: moving a body).
    public static func translation(dx: Double, dy: Double, dz: Double) -> Matrix4 {
        Matrix4(m: [
            1, 0, 0, dx,
            0, 1, 0, dy,
            0, 0, 1, dz,
            0, 0, 0, 1,
        ])
    }

    /// The translation part, if this matrix is *only* a translation (identity
    /// rotation/scale) -- nil for anything else, so callers never mistake a
    /// rotated placement for a plain move and overwrite it.
    public var pureTranslation: Vector3? {
        let identityPart: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let rot = [m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10]]
        guard rot == identityPart, m[12] == 0, m[13] == 0, m[14] == 0, m[15] == 1 else { return nil }
        return Vector3(x: m[3], y: m[7], z: m[11])
    }
}
