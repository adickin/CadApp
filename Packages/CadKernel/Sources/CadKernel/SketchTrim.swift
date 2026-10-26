import Foundation

/// ROADMAP.md Phase U9 item 2 (UI design doc SS5: "offset and trim"): tap a
/// piece of a line, circle or arc between the places other curves cross it,
/// and that piece goes. What's left keeps the entity's id (and its direction
/// constraints); a line or arc cut in the middle becomes two. Each new end is
/// held on the curve that cut it (`pointOnEntity`), or joined to a point
/// already there, so the outline stays closed while the sketch solves.
public enum SketchTrim {
    /// The curve an entity draws, from the solve on screen.
    public static func curve(_ id: SketchEntityID, in sketch: Sketch, solved: SolvedSketch) -> SketchGeometry.Curve? {
        switch sketch.entities[id] {
        case .line(let p1, let p2)?:
            guard let a = solved.points[p1] ?? sketch.points[p1], let b = solved.points[p2] ?? sketch.points[p2] else { return nil }
            return .segment(a, b)
        case .circle(let c, let r)?:
            guard let center = solved.points[c] ?? sketch.points[c] else { return nil }
            return .circle(center: center, radius: solved.radii[id] ?? r)
        case .arc(let c, let r, let s, let e)?:
            guard let center = solved.points[c] ?? sketch.points[c] else { return nil }
            let angles = solved.arcAngles[id]
            return .arc(center: center, radius: solved.radii[id] ?? r, start: angles?.start ?? s, end: angles?.end ?? e)
        case nil:
            return nil
        }
    }

    /// Trims `id` at `tap` (a point on or near it). False if there's no such entity.
    @discardableResult
    public static func trim(_ id: SketchEntityID, at tap: Point2, in sketch: inout Sketch, solved: SolvedSketch) -> Bool {
        guard let curve = curve(id, in: sketch, solved: solved) else { return false }
        // Every crossing, with the curve that made it.
        var cuts: [(point: Point2, cutter: SketchEntityID)] = []
        for other in sketch.entities.keys where other != id {
            guard let otherCurve = self.curve(other, in: sketch, solved: solved) else { continue }
            for p in SketchGeometry.intersections(curve, otherCurve) { cuts.append((p, other)) }
        }

        switch (curve, sketch.entities[id]) {
        case (.segment, .line(let p1, let p2)?):
            let t = curve.parameter(of: tap)
            let params = cuts.map { (t: curve.parameter(of: $0.point), cut: $0) }.filter { $0.t > 1e-7 && $0.t < 1 - 1e-7 }
            let lo = params.filter { $0.t < t }.max { $0.t < $1.t }
            let hi = params.filter { $0.t > t }.min { $0.t < $1.t }
            switch (lo, hi) {
            case (nil, nil):
                sketch.removeEntities([id])
            case (let lo?, nil):
                let a = endPoint(at: lo.cut, in: &sketch)
                retarget(line: id, from: (p1, p2), to: (p1, a), in: &sketch)
            case (nil, let hi?):
                let b = endPoint(at: hi.cut, in: &sketch)
                retarget(line: id, from: (p1, p2), to: (b, p2), in: &sketch)
            case (let lo?, let hi?):
                let a = endPoint(at: lo.cut, in: &sketch), b = endPoint(at: hi.cut, in: &sketch)
                // The second piece first: it keeps the far end alive.
                let second = sketch.addEntity(.line(p1: b, p2: p2))
                retarget(line: id, from: (p1, p2), to: (p1, a), in: &sketch)
                copyDirectionConstraints(from: id, to: second, in: &sketch)
                moveEndConstraints(of: p2, from: id, to: second, in: &sketch)
            }

        case (.circle(let center, let radius), .circle(let c, _)?):
            let angles = cuts.map { SketchGeometry.angle(of: $0.point, around: center) }
            let distinct = angles.reduce(into: [Double]()) { acc, a in
                if !acc.contains(where: { SketchGeometry.ccwSweep(from: $0, to: a) < 1e-7 || SketchGeometry.ccwSweep(from: a, to: $0) < 1e-7 }) { acc.append(a) }
            }
            guard distinct.count >= 2 else {
                sketch.removeEntities([id])
                break
            }
            let ta = SketchGeometry.angle(of: tap, around: center)
            // The cuts either side of the tap, going round.
            let hi = distinct.min { SketchGeometry.ccwSweep(from: ta, to: $0) < SketchGeometry.ccwSweep(from: ta, to: $1) }!
            let lo = distinct.min { SketchGeometry.ccwSweep(from: $0, to: ta) < SketchGeometry.ccwSweep(from: $1, to: ta) }!
            // What's left runs from the cut after the tap round to the one before it.
            sketch.entities[id] = .arc(center: c, radius: radius, startAngle: hi, endAngle: lo)
            if let cut = cuts.first(where: { abs(SketchGeometry.angle(of: $0.point, around: center) - hi) < 1e-7 }) {
                attach(.arcStart(id), at: cut, in: &sketch)
            }
            if let cut = cuts.first(where: { abs(SketchGeometry.angle(of: $0.point, around: center) - lo) < 1e-7 }) {
                attach(.arcEnd(id), at: cut, in: &sketch)
            }

        case (.arc(let center, let radius, let start, let end), .arc(let c, _, _, _)?):
            let span = SketchGeometry.ccwSweep(from: start, to: end)
            let u = SketchGeometry.ccwSweep(from: start, to: SketchGeometry.angle(of: tap, around: center))
            let params = cuts.map { (u: curve.parameter(of: $0.point), cut: $0) }.filter { $0.u > 1e-7 && $0.u < span - 1e-7 }
            let lo = params.filter { $0.u < u }.max { $0.u < $1.u }
            let hi = params.filter { $0.u > u }.min { $0.u < $1.u }
            switch (lo, hi) {
            case (nil, nil):
                sketch.removeEntities([id])
            case (let lo?, nil):
                sketch.entities[id] = .arc(center: c, radius: radius, startAngle: start, endAngle: start + lo.u)
                dropConstraints(on: .arcEnd(id), in: &sketch)
                attach(.arcEnd(id), at: lo.cut, in: &sketch)
            case (nil, let hi?):
                sketch.entities[id] = .arc(center: c, radius: radius, startAngle: start + hi.u, endAngle: end)
                dropConstraints(on: .arcStart(id), in: &sketch)
                attach(.arcStart(id), at: hi.cut, in: &sketch)
            case (let lo?, let hi?):
                sketch.entities[id] = .arc(center: c, radius: radius, startAngle: start, endAngle: start + lo.u)
                let second = sketch.addEntity(.arc(center: c, radius: radius, startAngle: start + hi.u, endAngle: end))
                // The far end now belongs to the second piece; both stay one circle.
                sketch.constraints = sketch.constraints.mapValues { $0.replacing(.arcEnd(id), with: .arcEnd(second)) }
                sketch.addConstraint(.equalRadius(id, second))
                attach(.arcEnd(id), at: lo.cut, in: &sketch)
                attach(.arcStart(second), at: hi.cut, in: &sketch)
            }

        default:
            return false
        }
        return true
    }

    // MARK: - Extend (ROADMAP.md Phase U12)

    /// Extends the end of line or arc `id` nearer `tap` to where it next
    /// crosses another curve, holding the new end on that curve. False when
    /// nothing lies ahead, or that end is shared with another entity (it
    /// would drag its neighbour along).
    @discardableResult
    public static func extend(_ id: SketchEntityID, at tap: Point2, in sketch: inout Sketch, solved: SolvedSketch) -> Bool {
        guard let curve = curve(id, in: sketch, solved: solved) else { return false }
        func crossings(with probe: SketchGeometry.Curve) -> [(point: Point2, cutter: SketchEntityID)] {
            var result: [(Point2, SketchEntityID)] = []
            for other in sketch.entities.keys where other != id {
                guard let otherCurve = self.curve(other, in: sketch, solved: solved) else { continue }
                for p in SketchGeometry.intersections(probe, otherCurve) { result.append((p, other)) }
            }
            return result
        }
        switch (curve, sketch.entities[id]) {
        case (.segment(let a, let b), .line(let p1, let p2)?):
            // The end nearer the tap moves; `from` is the end that stays.
            let movingFirst = tap.distance(to: a) < tap.distance(to: b)
            let (from, to, moving) = movingFirst ? (b, a, p1) : (a, b, p2)
            guard !isShared(moving, besides: id, in: sketch) else { return false }
            let len = from.distance(to: to)
            guard len > 1e-9 else { return false }
            // A long probe straight on past the end.
            let reach = 1e4 + 100 * len
            let far = Point2(x: to.x + (to.x - from.x) / len * reach, y: to.y + (to.y - from.y) / len * reach)
            let probe = SketchGeometry.Curve.segment(to, far)
            guard let next = crossings(with: probe)
                .filter({ $0.point.distance(to: to) > 1e-6 })
                .min(by: { $0.point.distance(to: to) < $1.point.distance(to: to) }) else { return false }
            dropConstraints(on: .point(moving), in: &sketch, keepingDimensions: true)
            sketch.points[moving] = next.point
            sketch.addConstraint(.pointOnEntity(.point(moving), next.cutter))
            revalueLength(of: id, p1: p1, p2: p2, in: &sketch)

        case (.arc(let center, let radius, let start, let end), .arc(let c, _, _, _)?):
            let ta = SketchGeometry.angle(of: tap, around: center)
            let span = SketchGeometry.ccwSweep(from: start, to: end)
            let pS = Point2(x: center.x + radius * cos(start), y: center.y + radius * sin(start))
            let pE = Point2(x: center.x + radius * cos(end), y: center.y + radius * sin(end))
            let movingEnd = Point2(x: center.x + radius * cos(ta), y: center.y + radius * sin(ta)).distance(to: pE)
                < Point2(x: center.x + radius * cos(ta), y: center.y + radius * sin(ta)).distance(to: pS)
            // The rest of the circle, beyond that end.
            let probe = SketchGeometry.Curve.arc(center: center, radius: radius, start: end, end: start)
            let ahead = crossings(with: probe).map { cut -> (cut: (point: Point2, cutter: SketchEntityID), sweep: Double) in
                let a = SketchGeometry.angle(of: cut.point, around: center)
                let sweep = movingEnd ? SketchGeometry.ccwSweep(from: end, to: a) : SketchGeometry.ccwSweep(from: a, to: start)
                return (cut, sweep)
            }.filter { $0.sweep > 1e-7 && $0.sweep < 2 * .pi - span - 1e-7 }
            guard let next = ahead.min(by: { $0.sweep < $1.sweep }) else { return false }
            let a = SketchGeometry.angle(of: next.cut.point, around: center)
            if movingEnd {
                sketch.entities[id] = .arc(center: c, radius: radius, startAngle: start, endAngle: a)
                dropConstraints(on: .arcEnd(id), in: &sketch)
                attach(.arcEnd(id), at: next.cut, in: &sketch)
            } else {
                sketch.entities[id] = .arc(center: c, radius: radius, startAngle: a, endAngle: end)
                dropConstraints(on: .arcStart(id), in: &sketch)
                attach(.arcStart(id), at: next.cut, in: &sketch)
            }

        default:
            return false
        }
        return true
    }

    /// Whether another entity uses `point`, or it's joined to one by a coincidence.
    private static func isShared(_ point: SketchPointID, besides id: SketchEntityID, in sketch: Sketch) -> Bool {
        if sketch.entities.contains(where: { $0.key != id && $0.value.pointIDs.contains(point) }) { return true }
        return sketch.constraints.values.contains { c in
            switch c {
            case .coincident(let a, let b): return a == .point(point) || b == .point(point)
            case .fixed(let p): return p == point
            default: return false
            }
        }
    }

    /// A line's length dimension, if it has one, set to the length it now has.
    private static func revalueLength(of id: SketchEntityID, p1: SketchPointID, p2: SketchPointID, in sketch: inout Sketch) {
        guard let a = sketch.points[p1], let b = sketch.points[p2] else { return }
        for (key, c) in sketch.constraints {
            if case .distance(.point(let x), .point(let y), _) = c, Set([x, y]) == Set([p1, p2]) {
                sketch.constraints[key] = .distance(.point(p1), .point(p2), a.distance(to: b))
            }
            if case .equalLength(let x, let y) = c, x == id || y == id { sketch.constraints[key] = nil }
        }
    }

    // MARK: - Helpers

    /// A point for a new end at a crossing: the existing point there if there
    /// is one, else a new point held on the cutting curve.
    private static func endPoint(at cut: (point: Point2, cutter: SketchEntityID), in sketch: inout Sketch) -> SketchPointID {
        if let existing = sketch.points.first(where: { $0.value.distance(to: cut.point) < 1e-6 })?.key { return existing }
        let p = sketch.addPoint(cut.point)
        sketch.addConstraint(.pointOnEntity(.point(p), cut.cutter))
        return p
    }

    /// An arc end placed at a crossing: joined to a point already there, else
    /// held on the cutting curve.
    private static func attach(_ ref: SketchPointRef, at cut: (point: Point2, cutter: SketchEntityID), in sketch: inout Sketch) {
        if let existing = sketch.points.first(where: { $0.value.distance(to: cut.point) < 1e-6 })?.key {
            sketch.addConstraint(.coincident(ref, .point(existing)))
        } else {
            sketch.addConstraint(.pointOnEntity(ref, cut.cutter))
        }
    }

    /// Points a line at new ends, dropping its length (it no longer means the
    /// same thing) and any point that no longer has an entity.
    private static func retarget(line id: SketchEntityID, from old: (SketchPointID, SketchPointID),
                                 to new: (SketchPointID, SketchPointID), in sketch: inout Sketch) {
        sketch.entities[id] = .line(p1: new.0, p2: new.1)
        // A length dimension stays when one end stayed put (ROADMAP.md U12),
        // re-valued to the new length; cut at both ends it no longer means
        // anything, and an equal-length partner would drag the line back.
        let oneEndKept = new.0 == old.0 || new.1 == old.1
        let newLength = sketch.points[new.0].flatMap { a in sketch.points[new.1].map { a.distance(to: $0) } }
        for (key, c) in sketch.constraints {
            switch c {
            case .distance(.point(let a), .point(let b), _) where Set([a, b]) == Set([old.0, old.1]):
                if oneEndKept, let newLength {
                    sketch.constraints[key] = .distance(.point(new.0), .point(new.1), newLength)
                } else {
                    sketch.constraints[key] = nil
                }
            case .equalLength(let a, let b) where a == id || b == id:
                sketch.constraints[key] = nil
            default:
                break
            }
        }
        let used = Set(sketch.entities.values.flatMap(\.pointIDs))
        for p in [old.0, old.1] where !used.contains(p) {
            sketch.points[p] = nil
            sketch.constraints = sketch.constraints.filter { !$0.value.referencedPointIDs.contains(p) }
        }
    }

    /// The second piece of a cut line points the same way as the first.
    private static func copyDirectionConstraints(from id: SketchEntityID, to other: SketchEntityID, in sketch: inout Sketch) {
        for c in sketch.constraints.values {
            switch c {
            case .horizontal(id): sketch.addConstraint(.horizontal(other))
            case .vertical(id): sketch.addConstraint(.vertical(other))
            case .parallel(id, let x), .parallel(let x, id): sketch.addConstraint(.parallel(other, x))
            case .perpendicular(id, let x), .perpendicular(let x, id): sketch.addConstraint(.perpendicular(other, x))
            default: break
            }
        }
    }

    /// Constraints that held the cut line's far end by naming the line itself
    /// (point-on-line, tangency) move to the piece that keeps that end.
    private static func moveEndConstraints(of point: SketchPointID, from id: SketchEntityID, to other: SketchEntityID,
                                           in sketch: inout Sketch) {
        _ = point
        for (key, c) in sketch.constraints {
            if case .pointLineDistance(let p, id, let d) = c, p == .point(point) {
                sketch.constraints[key] = .pointLineDistance(p, other, d)
            }
        }
    }

    private static func dropConstraints(on ref: SketchPointRef, in sketch: inout Sketch, keepingDimensions: Bool = false) {
        sketch.constraints = sketch.constraints.filter { _, c in
            switch c {
            case .coincident(let a, let b): return a != ref && b != ref
            case .distance(let a, let b, _): return keepingDimensions || (a != ref && b != ref)
            case .pointOnEntity(let a, _), .pointLineDistance(let a, _, _): return a != ref
            default: return true
            }
        }
    }
}

extension SketchConstraint {
    /// The same constraint with every use of the point reference `old` naming `new`.
    func replacing(_ old: SketchPointRef, with new: SketchPointRef) -> SketchConstraint {
        func r(_ x: SketchPointRef) -> SketchPointRef { x == old ? new : x }
        switch self {
        case .coincident(let a, let b): return .coincident(r(a), r(b))
        case .distance(let a, let b, let d): return .distance(r(a), r(b), d)
        case .pointLineDistance(let a, let l, let d): return .pointLineDistance(r(a), l, d)
        case .pointOnEntity(let a, let e): return .pointOnEntity(r(a), e)
        default: return self
        }
    }
}
