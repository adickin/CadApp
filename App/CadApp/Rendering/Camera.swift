import simd

/// Turntable camera driven by fingers only (cad-app-design.md SS7.1 -- "Pencil
/// draws and selects. Fingers move the camera. Never both."). Phase 1 only
/// wires up finger orbit/pan/zoom; Pencil selection/hover is renderer-polish
/// phase work (SS7.3).
struct Camera {
    var target = SIMD3<Float>(0, 0, 0)
    var azimuth: Float = .pi / 4       // radians, around Y
    var elevation: Float = .pi / 6     // radians, above the XZ plane
    var distance: Float = 150          // mm -- fits a ~40mm box comfortably

    private let minElevation: Float = -.pi / 2 + 0.05
    private let maxElevation: Float = .pi / 2 - 0.05
    private let minDistance: Float = 5
    private let maxDistance: Float = 5000

    var eye: SIMD3<Float> {
        let x = distance * cos(elevation) * sin(azimuth)
        let y = distance * sin(elevation)
        let z = distance * cos(elevation) * cos(azimuth)
        return target + SIMD3<Float>(x, y, z)
    }

    var viewMatrix: float4x4 {
        MathUtils.lookAt(eye: eye, center: target, up: SIMD3<Float>(0, 1, 0))
    }

    mutating func orbit(deltaAzimuth: Float, deltaElevation: Float) {
        azimuth -= deltaAzimuth
        elevation = min(max(elevation + deltaElevation, minElevation), maxElevation)
    }

    mutating func zoom(factor: Float) {
        distance = min(max(distance / factor, minDistance), maxDistance)
    }

    mutating func pan(deltaX: Float, deltaY: Float) {
        // Pan in the camera's local right/up plane, matching what the
        // finger drag looks like on screen.
        let forward = normalize(target - eye)
        let right = normalize(cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = cross(right, forward)
        target += right * deltaX + up * deltaY
    }
}
