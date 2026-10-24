import simd
import CadKernel

/// Turntable camera driven by fingers only (cad-app-design.md SS7.1 -- "Pencil
/// draws and selects. Fingers move the camera. Never both.").
///
/// ROADMAP.md Phase U2: **Z-up**, matching the model -- boxes extrude along +Z
/// and the "Top" plane is world XY. Before U2 the turntable spun around +Y,
/// so "Top (XY)" faced the viewer like a wall and a standard Top view would
/// have looked at the Front plane. `azimuth` is around +Z from +X, `elevation`
/// above the XY plane (`CadKernel.ViewMath` has the same convention and the
/// standard views). Orthographic projection is a flag here so every caller
/// that projects or un-projects goes through `projection(aspect:)`.
struct Camera: Equatable {
    var target = SIMD3<Float>(0, 0, 0)
    var azimuth: Float = Float(StandardView.iso.angles.azimuth)
    var elevation: Float = Float(StandardView.iso.angles.elevation)
    var distance: Float = 150          // mm -- fits a ~40mm box comfortably
    var isOrthographic = false

    static let fovY: Float = .pi / 4
    static let up = SIMD3<Float>(0, 0, 1)

    private static let minElevation = -Float(ViewMath.maxElevation)
    private static let maxElevation = Float(ViewMath.maxElevation)
    private static let minDistance: Float = 5
    private static let maxDistance: Float = 5000

    var eye: SIMD3<Float> {
        target + distance * SIMD3<Float>(cos(elevation) * cos(azimuth), cos(elevation) * sin(azimuth), sin(elevation))
    }

    var viewMatrix: float4x4 {
        MathUtils.lookAt(eye: eye, center: target, up: Self.up)
    }

    /// Perspective, or an orthographic box whose height matches what the
    /// perspective frustum shows at the target -- so toggling keeps the model
    /// the same size on screen. The orthographic box reaches far behind the
    /// eye: in orthographic the eye is only a direction, and geometry the
    /// turntable distance happens to put "behind" it must still draw.
    func projection(aspect: Float) -> float4x4 {
        if isOrthographic {
            let halfHeight = distance * tan(Self.fovY / 2)
            return MathUtils.orthographic(halfWidth: halfHeight * aspect, halfHeight: halfHeight, near: -10000, far: 10000)
        }
        return MathUtils.perspective(fovYRadians: Self.fovY, aspect: aspect, near: 1, far: 10000)
    }

    mutating func orbit(deltaAzimuth: Float, deltaElevation: Float) {
        azimuth -= deltaAzimuth
        elevation = min(max(elevation + deltaElevation, Self.minElevation), Self.maxElevation)
    }

    mutating func zoom(factor: Float) {
        distance = min(max(distance / factor, Self.minDistance), Self.maxDistance)
    }

    mutating func pan(deltaX: Float, deltaY: Float) {
        // Pan in the camera's local right/up plane, matching what the
        // finger drag looks like on screen.
        let forward = normalize(target - eye)
        let right = normalize(cross(forward, Self.up))
        let up = cross(right, forward)
        target += right * deltaX + up * deltaY
    }

    /// `self` moved toward `other` by `t` (0...1): angles the short way
    /// round, distance geometrically (a zoom feels even), projection switched
    /// at once.
    func interpolated(to other: Camera, t: Float) -> Camera {
        var c = other
        c.target = target + (other.target - target) * t
        c.azimuth = azimuth + Float(ViewMath.shortestAngleDelta(from: Double(azimuth), to: Double(other.azimuth))) * t
        c.elevation = elevation + (other.elevation - elevation) * t
        c.distance = distance * pow(other.distance / max(distance, 1e-3), t)
        return c
    }

    /// The camera that frames a bounding sphere from the given angles.
    static func framing(center: SIMD3<Float>, radius: Float, azimuth: Float, elevation: Float,
                        aspect: Float, orthographic: Bool) -> Camera {
        var c = Camera()
        c.target = center
        c.azimuth = azimuth
        c.elevation = min(max(elevation, minElevation), maxElevation)
        c.isOrthographic = orthographic
        c.distance = min(max(Float(ViewMath.fitDistance(radius: Double(radius), fovY: Double(fovY), aspect: Double(aspect))),
                             minDistance), maxDistance)
        return c
    }
}
