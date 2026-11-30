import Foundation

/// How the open sketch's plane lies on screen where a touch landed: the
/// plane offsets that one screen point right (`ex`) and one point down
/// (`ey`) make there. Picking measures distances with it, in screen points.
///
/// A single millimetres-per-point scale, taken across the middle of the
/// screen, was right only looking straight down at the plane. Seen at an
/// angle the plane is foreshortened -- a millimetre away from the eye is
/// fewer points than one across -- so a side the finger was right on could
/// measure further than the one beside it, and the tap picked the wrong side
/// (Adam: "drop a rectangle onto a plane, then try to select the top edge
/// along the x axis -- it selects a different edge").
public struct SketchScreenMetric: Equatable, Sendable {
    public let ex: Point2
    public let ey: Point2

    public init(ex: Point2, ey: Point2) {
        self.ex = ex
        self.ey = ey
    }

    public static func isotropic(_ unitsPerPoint: Double) -> SketchScreenMetric {
        SketchScreenMetric(ex: Point2(x: unitsPerPoint, y: 0), ey: Point2(x: 0, y: unitsPerPoint))
    }

    /// A plane offset as a screen offset, in points.
    public func screen(_ d: Point2) -> Point2 {
        let det = ex.x * ey.y - ey.x * ex.y
        guard abs(det) > 1e-18 else {
            let s = max((ex.x * ex.x + ex.y * ex.y).squareRoot(), 1e-12)
            return Point2(x: d.x / s, y: d.y / s)
        }
        return Point2(x: (d.x * ey.y - ey.x * d.y) / det, y: (ex.x * d.y - d.x * ex.y) / det)
    }

    /// A screen offset (points) as a plane offset.
    public func plane(_ s: Point2) -> Point2 {
        Point2(x: ex.x * s.x + ey.x * s.y, y: ex.y * s.x + ey.y * s.y)
    }

    /// How long a plane offset looks, in points.
    public func length(_ d: Point2) -> Double {
        let s = screen(d)
        return (s.x * s.x + s.y * s.y).squareRoot()
    }

    /// How far `p` is from the segment `a`-`b` on screen, in points.
    public func distance(from p: Point2, toSegment a: Point2, _ b: Point2) -> Double {
        let sa = screen(Point2(x: a.x - p.x, y: a.y - p.y)), sb = screen(Point2(x: b.x - p.x, y: b.y - p.y))
        let dx = sb.x - sa.x, dy = sb.y - sa.y
        let l2 = dx * dx + dy * dy
        let t = l2 > 1e-18 ? max(0, min(1, -(sa.x * dx + sa.y * dy) / l2)) : 0
        let x = sa.x + dx * t, y = sa.y + dy * t
        return (x * x + y * y).squareRoot()
    }
}
