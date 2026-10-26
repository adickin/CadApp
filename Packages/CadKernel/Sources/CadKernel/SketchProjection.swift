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

// MARK: - Live projections (ROADMAP.md Phase U12)

/// Projected geometry that follows its body: the node it was projected from,
/// and the entities that projection made, in the order `SketchProjection`
/// produced their curves.
public struct SketchProjectionLink: Codable, Hashable, Sendable {
    public var source: NodeID
    public var entities: [SketchEntityID]

    public init(source: NodeID, entities: [SketchEntityID]) {
        self.source = source
        self.entities = entities
    }
}

extension SketchProjection {
    /// `shape`'s edges flattened onto `datum`. Meshes a copy, so the shape
    /// itself (shared with whoever else holds it) is never touched.
    public static func curves(of shape: Shape, onto datum: Datum) throws -> [Projected] {
        let polylines = try shape.copied().edgePolylines(deflection: 0.05)
        let lines: [[Point3]] = polylines.polylines.map { polyline in
            (0..<polyline.pointCount).map {
                Point3(x: Double(polyline.points[$0 * 3]), y: Double(polyline.points[$0 * 3 + 1]), z: Double(polyline.points[$0 * 3 + 2]))
            }
        }
        return project(lines, onto: datum)
    }

    /// Adds `curves` to `sketch` as fixed construction geometry (ends that
    /// land on one another share a fixed point). Returns the entities, in
    /// the curves' order.
    @discardableResult
    public static func add(_ curves: [Projected], to sketch: inout Sketch) -> [SketchEntityID] {
        func fixedPoint(_ p: Point2) -> SketchPointID {
            if let existing = sketch.points.first(where: {
                $0.value.distance(to: p) < 1e-6 && sketch.constraints.values.contains(.fixed($0.key))
            })?.key {
                return existing
            }
            let id = sketch.addPoint(p)
            sketch.addConstraint(.fixed(id))
            return id
        }
        var ids: [SketchEntityID] = []
        for curve in curves {
            let id: SketchEntityID
            switch curve {
            case .line(let a, let b):
                id = sketch.addEntity(.line(p1: fixedPoint(a), p2: fixedPoint(b)))
            case .circle(let c, let r):
                id = sketch.addEntity(.circle(center: fixedPoint(c), radius: r))
                sketch.addConstraint(.radius(id, r))
            case .arc(let c, let r, let s, let e):
                id = sketch.addEntity(.arc(center: fixedPoint(c), radius: r, startAngle: s, endAngle: e))
                sketch.addConstraint(.coincident(.arcStart(id), .point(fixedPoint(Point2(x: c.x + r * cos(s), y: c.y + r * sin(s))))))
                sketch.addConstraint(.coincident(.arcEnd(id), .point(fixedPoint(Point2(x: c.x + r * cos(e), y: c.y + r * sin(e))))))
            }
            sketch.construction.insert(id)
            ids.append(id)
        }
        return ids
    }

    /// The curve a projected entity draws now, from what's stored.
    static func storedCurve(_ id: SketchEntityID, in sketch: Sketch) -> Projected? {
        switch sketch.entities[id] {
        case .line(let p1, let p2)?:
            guard let a = sketch.points[p1], let b = sketch.points[p2] else { return nil }
            return .line(a, b)
        case .circle(let c, let r)?:
            return sketch.points[c].map { .circle(center: $0, radius: r) }
        case .arc(let c, let r, let s, let e)?:
            return sketch.points[c].map { .arc(center: $0, radius: r, start: s, end: e) }
        case nil:
            return nil
        }
    }

    /// `sketch` with every live projection brought up to date from its
    /// source's shape now (`shapeFor`). Each projected entity is matched to
    /// the new curve of its kind nearest it and its fixed points moved there,
    /// so whatever the user attached to it stays attached; if the curves no
    /// longer match one for one (the body gained or lost edges), that link's
    /// entities are made afresh. A source that can't be evaluated leaves its
    /// geometry where it was.
    public static func refreshed(
        _ sketch: Sketch, datums: [DatumID: Datum], shapeFor: (NodeID) throws -> Shape
    ) -> Sketch {
        guard !sketch.projections.isEmpty,
              let datum = try? SketchPlaneResolver.datum(for: sketch.plane, datums: datums, shapeForNode: shapeFor) else { return sketch }
        var result = sketch
        for (i, link) in sketch.projections.enumerated() {
            guard let shape = try? shapeFor(link.source), let fresh = try? curves(of: shape, onto: datum) else { continue }
            let old = link.entities.map { storedCurve($0, in: result) }
            if let matches = match(old, to: fresh) {
                for (k, id) in link.entities.enumerated() { move(id, onto: fresh[matches[k]], in: &result) }
            } else {
                result.removeEntities(Set(link.entities))
                let ids = add(fresh, to: &result)
                if let j = result.projections.firstIndex(where: { $0.source == link.source }) {
                    result.projections[j].entities = ids
                } else {
                    result.projections.insert(SketchProjectionLink(source: link.source, entities: ids), at: min(i, result.projections.count))
                }
            }
        }
        return result
    }

    /// For each old curve, the index of the new curve of the same kind nearest
    /// it -- nil unless that pairs them all one for one.
    static func match(_ old: [Projected?], to fresh: [Projected]) -> [Int]? {
        guard old.count == fresh.count, !old.contains(where: { $0 == nil }) else { return nil }
        var used = Set<Int>()
        var result: [Int] = []
        for curve in old.compactMap({ $0 }) {
            let best = fresh.indices.filter { !used.contains($0) && fresh[$0].kind == curve.kind }
                .min { curve.separation(from: fresh[$0]) < curve.separation(from: fresh[$1]) }
            guard let best else { return nil }
            used.insert(best)
            result.append(best)
        }
        return result
    }

    /// Moves a projected entity's fixed points (and radius, angles) onto `curve`.
    static func move(_ id: SketchEntityID, onto curve: Projected, in sketch: inout Sketch) {
        func setRadius(_ r: Double) {
            for (cid, c) in sketch.constraints {
                if case .radius(id, _) = c { sketch.constraints[cid] = .radius(id, r) }
            }
        }
        func setPoint(_ ref: SketchPointRef, _ p: Point2) {
            for c in sketch.constraints.values {
                if case .coincident(ref, .point(let q)) = c { sketch.points[q] = p }
            }
        }
        switch (sketch.entities[id], curve) {
        case (.line(let p1, let p2)?, .line(let a, let b)):
            // Keep each end with whichever new end is nearer.
            if let o1 = sketch.points[p1], o1.distance(to: b) + (sketch.points[p2]?.distance(to: a) ?? 0)
                < o1.distance(to: a) + (sketch.points[p2]?.distance(to: b) ?? 0) {
                sketch.points[p1] = b; sketch.points[p2] = a
            } else {
                sketch.points[p1] = a; sketch.points[p2] = b
            }
        case (.circle(let c, _)?, .circle(let centre, let r)):
            sketch.points[c] = centre
            sketch.entities[id] = .circle(center: c, radius: r)
            setRadius(r)
        case (.arc(let c, _, _, _)?, .arc(let centre, let r, let s, let e)):
            sketch.points[c] = centre
            sketch.entities[id] = .arc(center: c, radius: r, startAngle: s, endAngle: e)
            setPoint(.arcStart(id), Point2(x: centre.x + r * cos(s), y: centre.y + r * sin(s)))
            setPoint(.arcEnd(id), Point2(x: centre.x + r * cos(e), y: centre.y + r * sin(e)))
        default:
            break
        }
    }
}

extension SketchProjection.Projected {
    var kind: Int {
        switch self {
        case .line: return 0
        case .circle: return 1
        case .arc: return 2
        }
    }

    /// How far apart two curves of the same kind are (ends, or centre and radius).
    func separation(from other: SketchProjection.Projected) -> Double {
        switch (self, other) {
        case let (.line(a1, b1), .line(a2, b2)):
            return min(a1.distance(to: a2) + b1.distance(to: b2), a1.distance(to: b2) + b1.distance(to: a2))
        case let (.circle(c1, r1), .circle(c2, r2)):
            return c1.distance(to: c2) + abs(r1 - r2)
        case let (.arc(c1, r1, s1, e1), .arc(c2, r2, s2, e2)):
            return c1.distance(to: c2) + abs(r1 - r2)
                + r1 * (min(SketchGeometry.ccwSweep(from: s1, to: s2), SketchGeometry.ccwSweep(from: s2, to: s1))
                    + min(SketchGeometry.ccwSweep(from: e1, to: e2), SketchGeometry.ccwSweep(from: e2, to: e1)))
        default:
            return .infinity
        }
    }
}
