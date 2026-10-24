import simd

/// Small matrix helpers -- no external math library per cad-app-design.md's
/// minimal-dependency spirit. Column-major, matching Metal's convention.
enum MathUtils {
    static func perspective(fovYRadians: Float, aspect: Float, near: Float, far: Float) -> float4x4 {
        let y = 1 / tan(fovYRadians * 0.5)
        let x = y / aspect
        let z = far / (near - far)
        return float4x4(
            SIMD4<Float>(x, 0, 0, 0),
            SIMD4<Float>(0, y, 0, 0),
            SIMD4<Float>(0, 0, z, -1),
            SIMD4<Float>(0, 0, z * near, 0)
        )
    }

    /// Orthographic projection (ROADMAP.md Phase U2) with Metal's [0, 1]
    /// depth range, looking down view-space -Z like `perspective`.
    static func orthographic(halfWidth: Float, halfHeight: Float, near: Float, far: Float) -> float4x4 {
        float4x4(
            SIMD4<Float>(1 / halfWidth, 0, 0, 0),
            SIMD4<Float>(0, 1 / halfHeight, 0, 0),
            SIMD4<Float>(0, 0, -1 / (far - near), 0),
            SIMD4<Float>(0, 0, -near / (far - near), 1)
        )
    }

    static func lookAt(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> float4x4 {
        let z = normalize(eye - center)
        let x = normalize(cross(up, z))
        let y = cross(z, x)
        return float4x4(
            SIMD4<Float>(x.x, y.x, z.x, 0),
            SIMD4<Float>(x.y, y.y, z.y, 0),
            SIMD4<Float>(x.z, y.z, z.z, 0),
            SIMD4<Float>(-dot(x, eye), -dot(y, eye), -dot(z, eye), 1)
        )
    }

    static func translation(_ t: SIMD3<Float>) -> float4x4 {
        float4x4(
            SIMD4<Float>(1, 0, 0, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(t.x, t.y, t.z, 1)
        )
    }

    /// Un-projects a view-coordinate screen point (origin top-left, y down
    /// -- matching `UIGestureRecognizer.location(in:)`/raw `UITouch`) into a
    /// world-space ray. ROADMAP.md Phase 4: raw Pencil/finger input needs
    /// this to place a sketch stroke onto a plane, not a screen -- `perspective`'s
    /// Metal-style NDC z range is [0, 1], so the near/far probe points below
    /// use z = 0 / z = 1, not the OpenGL-style [-1, 1] convention.
    static func unprojectRay(
        screenPoint: SIMD2<Float>, viewSize: SIMD2<Float>,
        viewMatrix: float4x4, projectionMatrix: float4x4
    ) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let ndcX = viewSize.x > 0 ? (2 * screenPoint.x / viewSize.x) - 1 : 0
        let ndcY = viewSize.y > 0 ? 1 - (2 * screenPoint.y / viewSize.y) : 0

        let inverseVP = (projectionMatrix * viewMatrix).inverse
        let near4 = inverseVP * SIMD4<Float>(ndcX, ndcY, 0, 1)
        let far4 = inverseVP * SIMD4<Float>(ndcX, ndcY, 1, 1)
        let near = SIMD3<Float>(near4.x, near4.y, near4.z) / near4.w
        let far = SIMD3<Float>(far4.x, far4.y, far4.z) / far4.w
        return (origin: near, direction: normalize(far - near))
    }

    /// Ray/plane intersection (plane given as a point on it plus its
    /// normal). Nil if the ray is parallel to the plane or the plane is
    /// entirely behind the ray's origin.
    static func intersectRayPlane(
        rayOrigin: SIMD3<Float>, rayDirection: SIMD3<Float>,
        planeOrigin: SIMD3<Float>, planeNormal: SIMD3<Float>
    ) -> SIMD3<Float>? {
        let denom = dot(rayDirection, planeNormal)
        guard abs(denom) > 1e-6 else { return nil }
        let t = dot(planeOrigin - rayOrigin, planeNormal) / denom
        guard t > 0 else { return nil }
        return rayOrigin + rayDirection * t
    }
}
