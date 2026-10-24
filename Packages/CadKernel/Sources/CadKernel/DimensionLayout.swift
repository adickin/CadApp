import Foundation

/// Where a sketch dimension's label goes and which strokes draw it
/// (ROADMAP.md Phase 6l), in sketch-plane coordinates.
///
/// Everything is sized in *screen points* and converted with
/// `unitsPerPoint` (sketch mm per screen point at the current zoom). The
/// arrowheads and end ticks used to be fixed millimetres, so a 3mm circle
/// was buried under a 2.5mm arrow and a label pill centred on its edge,
/// while a 300mm part had arrowheads too small to see. The label itself is
/// a SwiftUI pill of fixed on-screen size, so whether it *fits* inside the
/// geometry is a screen-space question too.
///
/// Two layouts per kind, standard drafting practice:
/// - fits: `|<---12.0--->|` inline, and `+---R5.0-->` from a circle's centre;
/// - doesn't fit: arrows outside pointing in (`->| |<-`), label moved clear
///   -- beside a short line on the side away from `awayFrom` (the sketch's
///   centroid, so it lands outside a small closed loop rather than over it),
///   and out past a small circle's edge on a leader.
///
/// Pure geometry so it is tested headlessly; the App layer only maps the
/// result into world space.
public enum DimensionLayout {
    public struct Annotation: Equatable {
        public let label: Point2
        public let polylines: [[Point2]]
    }

    /// On-screen sizes, in points.
    public static let arrowLengthPoints = 9.0
    public static let tickHalfLengthPoints = 6.0
    public static let gapPoints = 6.0
    public static let labelHeightPoints = 18.0
    static let arrowHalfAngle = 20 * Double.pi / 180

    /// The label pill's on-screen width for `text` -- caption2 digits plus
    /// the pill's horizontal padding. An estimate, kept generous: erring wide
    /// only moves a label outside a little early.
    public static func labelWidthPoints(for text: String) -> Double {
        Double(text.count) * 6.5 + 14
    }

    /// A length between `a` and `b`. `offset` is the user's perpendicular
    /// drag (0 = inline) and `alongFraction` where the label sits along the
    /// dimension line -- both only honoured when the label fits.
    public static func linear(
        a: Point2, b: Point2, offset: Double = 0, alongFraction: Double = 0.5,
        labelWidthPoints: Double, unitsPerPoint s: Double, awayFrom: Point2? = nil
    ) -> Annotation? {
        let length = a.distance(to: b)
        guard length > 1e-9, s > 0 else { return nil }
        let u = (x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        let n = (x: -u.y, y: u.x)
        let arrow = arrowLengthPoints * s
        let tick = tickHalfLengthPoints * s
        let fits = length / s >= labelWidthPoints + 2 * arrowLengthPoints + 2 * gapPoints

        let lineA = Point2(x: a.x + n.x * offset, y: a.y + n.y * offset)
        let lineB = Point2(x: b.x + n.x * offset, y: b.y + n.y * offset)
        var polylines: [[Point2]] = []
        if offset == 0 {
            polylines.append(perpendicularTick(at: a, normal: n, halfLength: tick))
            polylines.append(perpendicularTick(at: b, normal: n, halfLength: tick))
        } else {
            // Extension lines out to the offset dimension line read as the ticks.
            polylines += [[a, lineA], [b, lineB]]
        }

        if fits {
            polylines.append([lineA, lineB])
            polylines += arrowhead(at: lineA, pointing: (-u.x, -u.y), length: arrow)
            polylines += arrowhead(at: lineB, pointing: u, length: arrow)
            let label = Point2(x: lineA.x + (lineB.x - lineA.x) * alongFraction,
                               y: lineA.y + (lineB.y - lineA.y) * alongFraction)
            return Annotation(label: label, polylines: polylines)
        }

        // Too short: arrows outside pointing in, each on a short tail.
        let tail = 2 * arrow
        polylines.append([Point2(x: lineA.x - u.x * tail, y: lineA.y - u.y * tail), lineA])
        polylines.append([lineB, Point2(x: lineB.x + u.x * tail, y: lineB.y + u.y * tail)])
        polylines += arrowhead(at: lineA, pointing: u, length: arrow)
        polylines += arrowhead(at: lineB, pointing: (-u.x, -u.y), length: arrow)

        // Label beside the line. The plane can sit at any rotation on screen,
        // so clear the pill's larger half-extent, not just its height.
        let mid = Point2(x: (lineA.x + lineB.x) / 2, y: (lineA.y + lineB.y) / 2)
        var side = 1.0
        if offset != 0 {
            side = offset > 0 ? 1 : -1
        } else if let awayFrom {
            let toMid = (x: mid.x - awayFrom.x, y: mid.y - awayFrom.y)
            side = toMid.x * n.x + toMid.y * n.y < 0 ? -1 : 1
        }
        let clearance = (max(labelWidthPoints, labelHeightPoints) / 2 + gapPoints) * s
        let label = Point2(x: mid.x + n.x * side * clearance, y: mid.y + n.y * side * clearance)
        return Annotation(label: label, polylines: polylines)
    }

    /// A circle or arc's radius, measured along +x from `center`.
    public static func radial(
        center c: Point2, radius r: Double, labelWidthPoints: Double, unitsPerPoint s: Double
    ) -> Annotation {
        let arrow = arrowLengthPoints * s
        let edge = Point2(x: c.x + r, y: c.y)
        let fits = s > 0 && r / s >= labelWidthPoints + arrowLengthPoints + 2 * gapPoints
        if fits {
            return Annotation(
                label: Point2(x: c.x + r / 2, y: c.y),
                polylines: [[c, edge]] + arrowhead(at: edge, pointing: (1, 0), length: arrow))
        }
        // Too small: the arrow points in at the edge from outside, and the
        // label sits on a leader past it -- nothing drawn over the circle
        // but the radius line itself.
        let labelX = c.x + r + (labelWidthPoints / 2 + gapPoints + arrowLengthPoints) * s
        let label = Point2(x: labelX, y: c.y)
        return Annotation(
            label: label,
            polylines: [[c, edge], [edge, label]] + arrowhead(at: edge, pointing: (-1, 0), length: arrow))
    }

    /// Two short strokes forming a chevron with its point at `tip`, pointing
    /// along the unit vector `direction`.
    static func arrowhead(at tip: Point2, pointing direction: (x: Double, y: Double), length: Double) -> [[Point2]] {
        let back = (x: -direction.x, y: -direction.y)
        return [arrowHalfAngle, -arrowHalfAngle].map { angle in
            let c = cos(angle), sn = sin(angle)
            let v = (x: back.x * c - back.y * sn, y: back.x * sn + back.y * c)
            return [tip, Point2(x: tip.x + v.x * length, y: tip.y + v.y * length)]
        }
    }

    static func perpendicularTick(at p: Point2, normal n: (x: Double, y: Double), halfLength: Double) -> [Point2] {
        [Point2(x: p.x - n.x * halfLength, y: p.y - n.y * halfLength),
         Point2(x: p.x + n.x * halfLength, y: p.y + n.y * halfLength)]
    }
}
