import Foundation

/// ROADMAP.md Phase U9: the plane geometry behind the new sketch tools --
/// arcs from three points or a centre, curve intersections (Trim), and
/// offsetting a chain of lines and arcs (Offset). Pure `Point2` maths, no
/// solver or kernel, so all of it is headlessly tested.
public enum SketchGeometry {
    /// The convex hull of `points`, counter-clockwise, no point repeated
    /// (Andrew's monotone chain). Fewer than three distinct points come back
    /// as they are.
    public static func convexHull(_ points: [Point2]) -> [Point2] {
        let sorted = Array(Set(points)).sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count >= 3 else { return sorted }
        func cross(_ o: Point2, _ a: Point2, _ b: Point2) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [Point2] = [], upper: [Point2] = []
        for p in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        for p in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }

    /// A curve as Trim and Offset see it: a segment, or a circle/arc as
    /// centre, radius and (for an arc) its CCW span from `start` to `end`.
    public enum Curve: Equatable, Sendable {
        case segment(Point2, Point2)
        case circle(center: Point2, radius: Double)
        case arc(center: Point2, radius: Double, start: Double, end: Double)
    }

    static let epsilon = 1e-9

    // MARK: - Arcs

    /// The circle through three points, nil if they're (nearly) in a line.
    public static func circle(through a: Point2, _ b: Point2, _ c: Point2) -> (center: Point2, radius: Double)? {
        let d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
        let scale = max(a.distance(to: b), b.distance(to: c), a.distance(to: c))
        guard scale > epsilon, abs(d) > 1e-9 * scale * scale else { return nil }
        let a2 = a.x * a.x + a.y * a.y, b2 = b.x * b.x + b.y * b.y, c2 = c.x * c.x + c.y * c.y
        let center = Point2(x: (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d,
                            y: (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d)
        return (center, center.distance(to: a))
    }

    /// The arc from `start` to `end` passing through `through`, as an arc
    /// entity stores it: centre, radius, and the CCW span. When the arc runs
    /// clockwise from start to end, the span is stored from end to start
    /// (`reversed` true) -- the same curve.
    public static func arc(start: Point2, through: Point2, end: Point2)
        -> (center: Point2, radius: Double, startAngle: Double, endAngle: Double, reversed: Bool)? {
        guard let (c, r) = circle(through: start, through, end) else { return nil }
        let a0 = angle(of: start, around: c), am = angle(of: through, around: c), a1 = angle(of: end, around: c)
        let ccw = ccwSweep(from: a0, to: am) < ccwSweep(from: a0, to: a1)
        return ccw ? (c, r, a0, a1, false) : (c, r, a1, a0, true)
    }

    /// The arc about `center` from `start` round (anticlockwise) to the
    /// direction of `end`; its radius is `start`'s distance.
    public static func arc(center: Point2, start: Point2, towards end: Point2)
        -> (radius: Double, startAngle: Double, endAngle: Double)? {
        let r = center.distance(to: start)
        guard r > epsilon, center.distance(to: end) > epsilon else { return nil }
        return (r, angle(of: start, around: center), angle(of: end, around: center))
    }

    public static func angle(of p: Point2, around c: Point2) -> Double { atan2(p.y - c.y, p.x - c.x) }

    /// How far anticlockwise from `a` to `b`, in [0, 2pi).
    public static func ccwSweep(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 2 * .pi)
        if d < 0 { d += 2 * .pi }
        return d
    }

    /// Whether angle `t` is on the CCW span `start`...`end` (ends included).
    static func onArc(_ t: Double, start: Double, end: Double, tolerance: Double = 1e-9) -> Bool {
        ccwSweep(from: start, to: t) <= ccwSweep(from: start, to: end) + tolerance
            || ccwSweep(from: t, to: start) <= tolerance
    }

    // MARK: - Intersections

    /// Where two curves cross (segments within their ends, arcs within their spans).
    public static func intersections(_ p: Curve, _ q: Curve) -> [Point2] {
        let raw: [Point2]
        switch (p.underlying, q.underlying) {
        case let (.line(a1, b1), .line(a2, b2)):
            raw = lineLine(a1, b1, a2, b2).map { [$0] } ?? []
        case let (.line(a, b), .round(c, r)), let (.round(c, r), .line(a, b)):
            raw = lineCircle(a, b, c, r)
        case let (.round(c1, r1), .round(c2, r2)):
            raw = circleCircle(c1, r1, c2, r2)
        }
        return raw.filter { p.contains($0) && q.contains($0) }
    }

    fileprivate enum Underlying { case line(Point2, Point2), round(Point2, Double) }

    static func lineLine(_ a1: Point2, _ b1: Point2, _ a2: Point2, _ b2: Point2) -> Point2? {
        let d1 = Point2(x: b1.x - a1.x, y: b1.y - a1.y), d2 = Point2(x: b2.x - a2.x, y: b2.y - a2.y)
        let denom = d1.x * d2.y - d1.y * d2.x
        guard abs(denom) > 1e-12 else { return nil }
        let t = ((a2.x - a1.x) * d2.y - (a2.y - a1.y) * d2.x) / denom
        return Point2(x: a1.x + d1.x * t, y: a1.y + d1.y * t)
    }

    static func lineCircle(_ a: Point2, _ b: Point2, _ c: Point2, _ r: Double) -> [Point2] {
        let d = Point2(x: b.x - a.x, y: b.y - a.y)
        let f = Point2(x: a.x - c.x, y: a.y - c.y)
        let A = d.x * d.x + d.y * d.y
        guard A > 1e-18 else { return [] }
        let B = 2 * (f.x * d.x + f.y * d.y), C = f.x * f.x + f.y * f.y - r * r
        var disc = B * B - 4 * A * C
        if disc < 0, disc > -1e-9 * A * r * r { disc = 0 }
        guard disc >= 0 else { return [] }
        let s = disc.squareRoot()
        let ts = s == 0 ? [-B / (2 * A)] : [(-B - s) / (2 * A), (-B + s) / (2 * A)]
        return ts.map { Point2(x: a.x + d.x * $0, y: a.y + d.y * $0) }
    }

    static func circleCircle(_ c1: Point2, _ r1: Double, _ c2: Point2, _ r2: Double) -> [Point2] {
        let d = c1.distance(to: c2)
        guard d > epsilon, d <= r1 + r2 + 1e-9, d >= abs(r1 - r2) - 1e-9 else { return [] }
        let a = (r1 * r1 - r2 * r2 + d * d) / (2 * d)
        let h = max(0, r1 * r1 - a * a).squareRoot()
        let ux = (c2.x - c1.x) / d, uy = (c2.y - c1.y) / d
        let m = Point2(x: c1.x + ux * a, y: c1.y + uy * a)
        if h < 1e-9 { return [m] }
        return [Point2(x: m.x - uy * h, y: m.y + ux * h), Point2(x: m.x + uy * h, y: m.y - ux * h)]
    }

    // MARK: - Offset

    /// A piece of an offset result -- the same shape `ProfileSegment` has,
    /// without the kernel's reversed-arc flag: arcs here run from `from` to
    /// `to` the way the chain does (`ccw` false means clockwise).
    public enum Piece: Equatable, Sendable {
        case line(from: Point2, to: Point2)
        case arc(center: Point2, radius: Double, from: Point2, to: Point2, ccw: Bool)
        case circle(center: Point2, radius: Double)

        public var start: Point2 {
            switch self {
            case .line(let a, _), .arc(_, _, let a, _, _): return a
            case .circle(let c, let r): return Point2(x: c.x + r, y: c.y)
            }
        }

        public var end: Point2 {
            switch self {
            case .line(_, let b), .arc(_, _, _, let b, _): return b
            case .circle(let c, let r): return Point2(x: c.x + r, y: c.y)
            }
        }
    }

    public enum OffsetError: Error, Equatable, Sendable {
        case empty
        /// An arc would shrink to nothing (offset inward past its centre).
        case collapsed
        /// Two pieces don't meet again after offsetting.
        case noJoin
    }

    /// `chain` (consecutive pieces sharing ends; closed when the last ends
    /// where the first starts) offset by `distance`: to the left of the
    /// direction of travel for an open chain, outward for a closed loop
    /// (whichever way it runs), negative the other side. Each piece moves
    /// square to itself -- a line slides, an arc's radius changes -- and
    /// neighbours are extended or cut back to meet again.
    public static func offset(_ chain: [Piece], by distance: Double) throws -> [Piece] {
        guard !chain.isEmpty else { throw OffsetError.empty }
        if chain.count == 1, case .circle(let c, let r) = chain[0] {
            guard r + distance > epsilon else { throw OffsetError.collapsed }
            return [.circle(center: c, radius: r + distance)]
        }
        let closed = chain.first!.start.distance(to: chain.last!.end) < 1e-6
        // Left of travel is outward for a clockwise loop, inward for an anticlockwise one.
        let left = closed ? (signedArea(chain) < 0 ? distance : -distance) : distance

        var moved: [Piece] = try chain.map { piece in
            switch piece {
            case .line(let a, let b):
                let len = a.distance(to: b)
                guard len > epsilon else { throw OffsetError.collapsed }
                let n = Point2(x: -(b.y - a.y) / len * left, y: (b.x - a.x) / len * left)
                return .line(from: Point2(x: a.x + n.x, y: a.y + n.y), to: Point2(x: b.x + n.x, y: b.y + n.y))
            case .arc(let c, let r, let a, let b, let ccw):
                // Travelling anticlockwise, left is toward the centre.
                let nr = ccw ? r - left : r + left
                guard nr > epsilon else { throw OffsetError.collapsed }
                func scaled(_ p: Point2) -> Point2 {
                    Point2(x: c.x + (p.x - c.x) * nr / r, y: c.y + (p.y - c.y) * nr / r)
                }
                return .arc(center: c, radius: nr, from: scaled(a), to: scaled(b), ccw: ccw)
            case .circle(let c, let r):
                return .circle(center: c, radius: r + distance)
            }
        }

        // Re-join each neighbouring pair at the crossing nearest where they met.
        let joints = closed ? moved.count : moved.count - 1
        for i in 0..<joints {
            let j = (i + 1) % moved.count
            let original = chain[i].end
            let p = moved[i], q = moved[j]
            let meet: Point2
            if p.end.distance(to: q.start) < 1e-9 {
                meet = p.end // still touching (tangent pieces)
            } else {
                let candidates = extendedIntersections(p, q)
                guard let best = candidates.min(by: { $0.distance(to: original) < $1.distance(to: original) }) else {
                    throw OffsetError.noJoin
                }
                meet = best
            }
            moved[i] = moved[i].withEnd(meet)
            moved[j] = moved[j].withStart(meet)
        }
        return closed ? moved : removingLoops(moved)
    }

    /// ROADMAP.md Phase U12: an open chain offset inward past a short piece
    /// or a tight bend comes back crossing itself -- a little loop (often a
    /// piece running backwards) between two pieces that now cross. Each such
    /// loop is cut out at the crossing, earliest first, until none is left.
    static func removingLoops(_ chain: [Piece]) -> [Piece] {
        var pieces = chain
        var changed = true
        while changed {
            changed = false
            search: for i in pieces.indices {
                for j in pieces.indices.reversed() where j > i + 1 {
                    guard let p = pieces[i].curve, let q = pieces[j].curve else { continue }
                    let crossings = intersections(p, q).filter {
                        $0.distance(to: pieces[i].start) > 1e-7 && $0.distance(to: pieces[j].end) > 1e-7
                    }
                    // The crossing nearest the first piece's start keeps the most of it.
                    guard let x = crossings.min(by: { p.parameter(of: $0) < p.parameter(of: $1) }) else { continue }
                    let kept = [pieces[i].withEnd(x)] + [pieces[j].withStart(x)]
                    pieces.replaceSubrange(i...j, with: kept)
                    changed = true
                    break search
                }
            }
        }
        return pieces
    }

    /// The pieces' underlying lines and circles crossing, ends ignored.
    private static func extendedIntersections(_ p: Piece, _ q: Piece) -> [Point2] {
        func underlying(_ piece: Piece) -> Underlying {
            switch piece {
            case .line(let a, let b): return .line(a, b)
            case .arc(let c, let r, _, _, _), .circle(let c, let r): return .round(c, r)
            }
        }
        switch (underlying(p), underlying(q)) {
        case let (.line(a1, b1), .line(a2, b2)):
            if let x = lineLine(a1, b1, a2, b2) { return [x] }
            // Collinear neighbours: they already meet where one ends.
            return [p.end]
        case let (.line(a, b), .round(c, r)), let (.round(c, r), .line(a, b)):
            return lineCircle(a, b, c, r)
        case let (.round(c1, r1), .round(c2, r2)):
            return circleCircle(c1, r1, c2, r2)
        }
    }

    /// Twice the signed area of the chain's outline (positive anticlockwise).
    static func signedArea(_ chain: [Piece]) -> Double {
        var points: [Point2] = []
        for piece in chain {
            switch piece {
            case .line(let a, _):
                points.append(a)
            case .arc(let c, let r, let a, let b, let ccw):
                let a0 = angle(of: a, around: c), a1 = angle(of: b, around: c)
                let sweep = ccw ? ccwSweep(from: a0, to: a1) : -ccwSweep(from: a1, to: a0)
                for k in 0..<16 {
                    let t = a0 + sweep * Double(k) / 16
                    points.append(Point2(x: c.x + r * cos(t), y: c.y + r * sin(t)))
                }
            case .circle:
                return 1
            }
        }
        var area = 0.0
        for i in points.indices {
            let p = points[i], q = points[(i + 1) % points.count]
            area += p.x * q.y - q.x * p.y
        }
        return area
    }
}

extension SketchGeometry.Curve {
    fileprivate var underlying: SketchGeometry.Underlying {
        switch self {
        case .segment(let a, let b): return .line(a, b)
        case .circle(let c, let r), .arc(let c, let r, _, _): return .round(c, r)
        }
    }

    /// Whether a point already known to be on the underlying curve is on this piece of it.
    func contains(_ p: Point2) -> Bool {
        switch self {
        case .segment(let a, let b):
            let len2 = (b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)
            guard len2 > 1e-18 else { return false }
            let t = ((p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y)) / len2
            return t >= -1e-9 && t <= 1 + 1e-9
        case .circle:
            return true
        case .arc(let c, _, let s, let e):
            return SketchGeometry.onArc(SketchGeometry.angle(of: p, around: c), start: s, end: e, tolerance: 1e-7)
        }
    }

    /// Where along this curve `p` sits: 0...1 along a segment, the angle on a
    /// circle, the CCW distance from the start on an arc.
    public func parameter(of p: Point2) -> Double {
        switch self {
        case .segment(let a, let b):
            let len2 = (b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)
            return len2 > 0 ? ((p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y)) / len2 : 0
        case .circle(let c, _):
            return SketchGeometry.angle(of: p, around: c)
        case .arc(let c, _, let s, _):
            return SketchGeometry.ccwSweep(from: s, to: SketchGeometry.angle(of: p, around: c))
        }
    }
}

extension SketchGeometry.Piece {
    /// The piece as `intersections` takes it (nil for a whole circle).
    var curve: SketchGeometry.Curve? {
        switch self {
        case .line(let a, let b): return .segment(a, b)
        case .arc(let c, let r, let a, let b, let ccw):
            let s = SketchGeometry.angle(of: a, around: c), e = SketchGeometry.angle(of: b, around: c)
            return ccw ? .arc(center: c, radius: r, start: s, end: e) : .arc(center: c, radius: r, start: e, end: s)
        case .circle: return nil
        }
    }

    func withEnd(_ p: Point2) -> SketchGeometry.Piece {
        switch self {
        case .line(let a, _): return .line(from: a, to: p)
        case .arc(let c, let r, let a, _, let ccw): return .arc(center: c, radius: r, from: a, to: p, ccw: ccw)
        case .circle: return self
        }
    }

    func withStart(_ p: Point2) -> SketchGeometry.Piece {
        switch self {
        case .line(_, let b): return .line(from: p, to: b)
        case .arc(let c, let r, _, let b, let ccw): return .arc(center: c, radius: r, from: p, to: b, ccw: ccw)
        case .circle: return self
        }
    }
}
