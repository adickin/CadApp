import Foundation

/// ROADMAP.md Phase U2: the camera math behind the view controls (UI design
/// doc SS8: "home, standard views, perspective/orthographic toggle"), kept
/// here so it's tested headlessly. The App's turntable camera is Z-up --
/// matching the model, whose "Top" plane is world XY -- with `azimuth`
/// measured around +Z from +X and `elevation` above the XY plane, so the eye
/// sits at `distance * (cos el cos az, cos el sin az, sin el)` from the target.
public enum StandardView: String, CaseIterable, Hashable, Sendable {
    case top, front, right, iso

    /// Looking down -Z; front looks along +Y (from -Y); right looks along -X
    /// (from +X); iso is the front-right-top corner.
    public var angles: (azimuth: Double, elevation: Double) {
        switch self {
        case .top: return (-Double.pi / 2, ViewMath.maxElevation)
        case .front: return (-Double.pi / 2, 0)
        case .right: return (0, 0)
        case .iso: return (-Double.pi / 4, asin(1 / 3.0.squareRoot()))
        }
    }

    public var title: String {
        switch self {
        case .top: return "Top"
        case .front: return "Front"
        case .right: return "Right"
        case .iso: return "Iso"
        }
    }
}

public enum ViewMath {
    /// The turntable never goes quite vertical: looking straight down the up
    /// axis leaves the in-screen rotation undefined.
    public static let maxElevation = Double.pi / 2 - 0.001

    /// Eye offset from the target (unit length) for a view direction.
    public static func eyeDirection(azimuth: Double, elevation: Double) -> Vector3 {
        Vector3(x: cos(elevation) * cos(azimuth), y: cos(elevation) * sin(azimuth), z: sin(elevation))
    }

    /// How far back a camera with vertical field of view `fovY` (radians)
    /// must sit for a sphere of `radius` to fit the shorter screen side, with
    /// `margin` (1.2 = 20% to spare).
    public static func fitDistance(radius: Double, fovY: Double, aspect: Double, margin: Double = 1.2) -> Double {
        let halfY = fovY / 2
        let halfX = atan(tan(halfY) * aspect)
        let half = min(halfX, halfY)
        return max(radius, 1e-3) * margin / sin(half)
    }

    /// The bounding sphere of an axis-aligned box.
    public static func boundingSphere(min lo: Point3, max hi: Point3) -> (center: Point3, radius: Double) {
        let c = Point3(x: (lo.x + hi.x) / 2, y: (lo.y + hi.y) / 2, z: (lo.z + hi.z) / 2)
        let r = 0.5 * ((hi.x - lo.x) * (hi.x - lo.x) + (hi.y - lo.y) * (hi.y - lo.y) + (hi.z - lo.z) * (hi.z - lo.z)).squareRoot()
        return (c, r)
    }

    /// `from` -> `to` the short way round, as a signed delta in (-pi, pi].
    public static func shortestAngleDelta(from: Double, to: Double) -> Double {
        var d = (to - from).truncatingRemainder(dividingBy: 2 * Double.pi)
        if d > Double.pi { d -= 2 * Double.pi }
        if d <= -Double.pi { d += 2 * Double.pi }
        return d
    }

    /// The camera angles that look straight at a plane with outward `normal`
    /// (the eye on the normal's side) -- what "look at this face" animates to
    /// (doc SS2/SS8; Phase U4). A face pointing straight up or down keeps
    /// `currentAzimuth` so the view doesn't spin.
    public static func anglesLooking(along normal: Vector3, currentAzimuth: Double) -> (azimuth: Double, elevation: Double) {
        let n = normal.normalized
        let elevation = min(max(asin(max(-1, min(1, n.z))), -maxElevation), maxElevation)
        let horizontal = (n.x * n.x + n.y * n.y).squareRoot()
        let azimuth = horizontal < 1e-6 ? currentAzimuth : atan2(n.y, n.x)
        return (azimuth, elevation)
    }

    /// The azimuth at which, looking straight down, the in-plane direction
    /// `right` (only its XY part counts) points to the right of the screen --
    /// what a top-down "look at" uses so a sketch's X axis reads left to right
    /// rather than at whatever angle the camera happened to be.
    public static func azimuth(puttingOnScreenRight right: Vector3) -> Double {
        atan2(-right.x, right.y)
    }

    /// Ease-in-out on 0...1 for camera moves.
    public static func smoothstep(_ t: Double) -> Double {
        let x = max(0, min(1, t))
        return x * x * (3 - 2 * x)
    }
}
