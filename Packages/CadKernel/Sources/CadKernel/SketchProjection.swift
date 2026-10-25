import Foundation

/// ROADMAP.md Phase U9 item 4 (UI design doc SS6, Sketch group: "project"):
/// a body's edges flattened onto a sketch plane, as sketch curves to snap and
/// dimension against. Edges arrive as the polylines the renderer draws
/// (`EdgePolylines`, world space); each one projected onto the plane is
/// recognised as a line, a circle or an arc when it is one, and kept as a run
/// of short lines otherwise.
public enum SketchProjection {
    public enum Projected: Equatable, Sendable {
        case line(Point2, Point2)
        case circle(center: Point2, radius: Double)
        /// CCW from `start` to `end`.
        case arc(center: Point2, radius: Double, start: Double, end: Double)
    }

    /// `polylines` (world space) projected onto `datum`. An edge seen end-on
    /// (it projects to almost nothing) is dropped, as is an exact repeat of
    /// one already projected -- a box's top and bottom edges land on the same
    /// lines in a top-down sketch.
    public static func project(_ polylines: [[Point3]], onto datum: Datum, tolerance: Double = 0.01) -> [Projected] {
        var result: [Projected] = []
        for polyline in polylines {
            let flat = polyline.map { datum.localCoordinates(of: $0) }
            for curve in classify(flat, tolerance: tolerance) where !result.contains(where: { $0.isClose(to: curve, tolerance: tolerance) }) {
                result.append(curve)
            }
        }
        return result
    }

    /// One flattened edge as curves.
    static func classify(_ points: [Point2], tolerance: Double) -> [Projected] {
        var pts: [Point2] = []
        for p in points where pts.last.map({ $0.distance(to: p) > tolerance / 10 }) ?? true { pts.append(p) }
        guard pts.count >= 2 else { return [] }
        let extent = pts.reduce(0.0) { max($0, $1.distance(to: pts[0])) }
        guard extent > tolerance else { return [] }
        let first = pts.first!, last = pts.last!

        // A straight edge: every point within tolerance of the chord.
        if first.distance(to: last) > tolerance,
           pts.allSatisfy({ distance(from: $0, toLine: first, last) <= tolerance }) {
            return [.line(first, last)]
        }
        // A circle or arc: three spread points fix a circle the rest lie on.
        if pts.count >= 3,
           let (c, r) = SketchGeometry.circle(through: first, pts[pts.count / 2], last == first ? pts[pts.count / 3] : last)
            ?? SketchGeometry.circle(through: first, pts[pts.count / 3], pts[2 * pts.count / 3]),
           pts.allSatisfy({ abs($0.distance(to: c) - r) <= tolerance }) {
            if first.distance(to: last) <= tolerance { return [.circle(center: c, radius: r)] }
            let a0 = SketchGeometry.angle(of: first, around: c), a1 = SketchGeometry.angle(of: last, around: c)
            let am = SketchGeometry.angle(of: pts[pts.count / 2], around: c)
            let ccw = SketchGeometry.ccwSweep(from: a0, to: am) < SketchGeometry.ccwSweep(from: a0, to: a1)
            return [ccw ? .arc(center: c, radius: r, start: a0, end: a1) : .arc(center: c, radius: r, start: a1, end: a0)]
        }
        // Anything else (an ellipse seen at an angle, a spline): its polyline.
        return zip(pts, pts.dropFirst()).compactMap { $0.distance(to: $1) > tolerance ? .line($0, $1) : nil }
    }

    static func distance(from p: Point2, toLine a: Point2, _ b: Point2) -> Double {
        let len = a.distance(to: b)
        guard len > 1e-12 else { return p.distance(to: a) }
        return abs((b.x - a.x) * (a.y - p.y) - (a.x - p.x) * (b.y - a.y)) / len
    }
}

extension SketchProjection.Projected {
    func isClose(to other: SketchProjection.Projected, tolerance: Double) -> Bool {
        switch (self, other) {
        case let (.line(a1, b1), .line(a2, b2)):
            return (a1.distance(to: a2) <= tolerance && b1.distance(to: b2) <= tolerance)
                || (a1.distance(to: b2) <= tolerance && b1.distance(to: a2) <= tolerance)
        case let (.circle(c1, r1), .circle(c2, r2)):
            return c1.distance(to: c2) <= tolerance && abs(r1 - r2) <= tolerance
        case let (.arc(c1, r1, s1, e1), .arc(c2, r2, s2, e2)):
            return c1.distance(to: c2) <= tolerance && abs(r1 - r2) <= tolerance
                && abs(SketchGeometry.ccwSweep(from: s1, to: s2)) < 1e-6 && abs(SketchGeometry.ccwSweep(from: e1, to: e2)) < 1e-6
        default:
            return false
        }
    }
}
