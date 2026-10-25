import Foundation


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

// MARK: - Rigid moves (ROADMAP.md Phase U8: rotate on the Move gizmo)

extension Matrix4 {
    /// `a * b`: apply `b` first, then `a`.
    public static func * (a: Matrix4, b: Matrix4) -> Matrix4 {
        var out = [Double](repeating: 0, count: 16)
        for r in 0..<4 {
            for c in 0..<4 {
                var sum = 0.0
                for k in 0..<4 { sum += a.m[r * 4 + k] * b.m[k * 4 + c] }
                out[r * 4 + c] = sum
            }
        }
        return Matrix4(m: out)
    }

    public func apply(_ p: Point3) -> Point3 {
        Point3(x: m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3],
               y: m[4] * p.x + m[5] * p.y + m[6] * p.z + m[7],
               z: m[8] * p.x + m[9] * p.y + m[10] * p.z + m[11])
    }

    /// A direction (or normal, for a rigid matrix) -- the translation left out.
    public func applyDirection(_ v: Vector3) -> Vector3 {
        Vector3(x: m[0] * v.x + m[1] * v.y + m[2] * v.z,
                y: m[4] * v.x + m[5] * v.y + m[6] * v.z,
                z: m[8] * v.x + m[9] * v.y + m[10] * v.z)
    }

    public var translationPart: Vector3 { Vector3(x: m[3], y: m[7], z: m[11]) }

    /// The same matrix with its translation taken out.
    public var rotationPart: Matrix4 {
        var r = self
        r.m[3] = 0; r.m[7] = 0; r.m[11] = 0
        return r
    }

    /// A rotation of `degrees` about `axis` (right-handed) through `centre`.
    public static func rotation(axis: Vector3, degrees: Double, about centre: Point3 = .zero) -> Matrix4 {
        let a = axis.normalized
        let t = degrees * .pi / 180
        let c = cos(t), s = sin(t), k = 1 - c
        let r = Matrix4(m: [
            c + a.x * a.x * k, a.x * a.y * k - a.z * s, a.x * a.z * k + a.y * s, 0,
            a.y * a.x * k + a.z * s, c + a.y * a.y * k, a.y * a.z * k - a.x * s, 0,
            a.z * a.x * k - a.y * s, a.z * a.y * k + a.x * s, c + a.z * a.z * k, 0,
            0, 0, 0, 1,
        ])
        return .translation(dx: centre.x, dy: centre.y, dz: centre.z) * r
            * .translation(dx: -centre.x, dy: -centre.y, dz: -centre.z)
    }

    /// Rotation about X, then Y, then Z (fixed world axes), in degrees -- the
    /// angles the Move panel shows and types.
    public static func rotation(eulerDegrees e: Vector3) -> Matrix4 {
        rotation(axis: Vector3(x: 0, y: 0, z: 1), degrees: e.z)
            * rotation(axis: Vector3(x: 0, y: 1, z: 0), degrees: e.y)
            * rotation(axis: Vector3(x: 1, y: 0, z: 0), degrees: e.x)
    }

    /// The inverse of `rotation(eulerDegrees:)` for this matrix's rotation
    /// part, each angle in -180...180. At Y = +-90 (gimbal lock) X takes the
    /// whole turn and Z reads 0.
    public var eulerDegrees: Vector3 {
        let deg = 180 / Double.pi
        let sy = -m[8]
        if abs(sy) > 1 - 1e-9 {
            let y = sy > 0 ? 90.0 : -90.0
            let x = atan2(sy > 0 ? m[1] : -m[1], m[5]) * deg
            return Vector3(x: x, y: y, z: 0).roundedNoise
        }
        return Vector3(x: atan2(m[9], m[10]) * deg, y: asin(sy) * deg, z: atan2(m[4], m[0]) * deg).roundedNoise
    }

    /// A rotation part that is orthonormal and right-handed (no scale, no
    /// mirror), and a plain last row -- what a Move may be.
    public var isRigid: Bool {
        guard abs(m[12]) < 1e-9, abs(m[13]) < 1e-9, abs(m[14]) < 1e-9, abs(m[15] - 1) < 1e-9 else { return false }
        let cols = (0..<3).map { c in Vector3(x: m[c], y: m[4 + c], z: m[8 + c]) }
        for i in 0..<3 {
            guard abs(cols[i].magnitude - 1) < 1e-6 else { return false }
            for j in (i + 1)..<3 where abs(cols[i].dot(cols[j])) > 1e-6 { return false }
        }
        return cols[0].cross(cols[1]).dot(cols[2]) > 0
    }

    /// The inverse of a rigid matrix (transpose the rotation, rotate the
    /// translation back); nil for anything else.
    public var rigidInverse: Matrix4? {
        guard isRigid else { return nil }
        let t = translationPart
        let r = [m[0], m[4], m[8], m[1], m[5], m[9], m[2], m[6], m[10]]
        return Matrix4(m: [
            r[0], r[1], r[2], -(r[0] * t.x + r[1] * t.y + r[2] * t.z),
            r[3], r[4], r[5], -(r[3] * t.x + r[4] * t.y + r[5] * t.z),
            r[6], r[7], r[8], -(r[6] * t.x + r[7] * t.y + r[8] * t.z),
            0, 0, 0, 1,
        ])
    }

    /// A Move as the panel describes it: rotate by `rotation` about `pivot`,
    /// then carry the pivot along `offset`.
    public static func move(pivot: Point3, offset: Vector3, rotation: Matrix4) -> Matrix4 {
        .translation(dx: pivot.x + offset.x, dy: pivot.y + offset.y, dz: pivot.z + offset.z)
            * rotation.rotationPart
            * .translation(dx: -pivot.x, dy: -pivot.y, dz: -pivot.z)
    }

    /// A reflection in the plane through `origin` square to `normal`
    /// (ROADMAP.md Phase U11: Mirror). Not rigid -- it turns a shape inside
    /// out -- so it's never a Move.
    public static func mirror(origin: Point3, normal: Vector3) -> Matrix4 {
        let n = normal.normalized
        let d = 2 * (origin.x * n.x + origin.y * n.y + origin.z * n.z)
        return Matrix4(m: [
            1 - 2 * n.x * n.x, -2 * n.x * n.y, -2 * n.x * n.z, d * n.x,
            -2 * n.y * n.x, 1 - 2 * n.y * n.y, -2 * n.y * n.z, d * n.y,
            -2 * n.z * n.x, -2 * n.z * n.y, 1 - 2 * n.z * n.z, d * n.z,
            0, 0, 0, 1,
        ])
    }

    /// Where a Move takes `pivot`, relative to where it was -- the panel's X/Y/Z.
    public func offset(ofPivot pivot: Point3) -> Vector3 {
        let p = apply(pivot)
        return Vector3(x: p.x - pivot.x, y: p.y - pivot.y, z: p.z - pivot.z).roundedNoise
    }

    public func isClose(to other: Matrix4, tolerance: Double = 1e-9) -> Bool {
        zip(m, other.m).allSatisfy { abs($0 - $1) <= tolerance }
    }
}

extension Vector3 {
    /// Components within 1e-9 of a whole thousandth snapped to it, so a
    /// rotation's round trip reads 30, not 29.999999999996.
    var roundedNoise: Vector3 {
        func r(_ v: Double) -> Double {
            let k = (v * 1000).rounded() / 1000
            return abs(v - k) < 1e-9 ? (k == 0 ? 0 : k) : v
        }
        return Vector3(x: r(x), y: r(y), z: r(z))
    }
}
