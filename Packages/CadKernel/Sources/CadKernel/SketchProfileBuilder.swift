import Foundation

public enum SketchProfileError: Error, CustomStringConvertible, Sendable {
    case emptySketch
    /// A sketch's entities include a piece that isn't part of any closed
    /// loop -- an open chain, a dangling line, or branching (a point shared
    /// by more than two entities). Regions are only built from closed loops,
    /// so this reports rather than guessing.
    case notAClosedLoop
    /// `buildProfile` (the no-region-reference path) found something other
    /// than exactly one region. Multi-region sketches are supported via
    /// `SketchRegionRef` -- an operation without one has no way to say which
    /// region it meant.
    case notASingleClosedLoop
    /// A `SketchRegionRef`'s seed point doesn't fall inside any of this
    /// sketch's regions any more -- the geometry moved out from under it,
    /// or the loop it named was opened/deleted.
    case noRegionAtPoint(Point2)

    public var description: String {
        switch self {
        case .emptySketch:
            return "sketch has no entities to build a profile from"
        case .notAClosedLoop:
            return "sketch entities don't all form closed loops (no open chains, dangling entities, or branching)"
        case .notASingleClosedLoop:
            return "sketch entities don't form exactly one closed loop, and no region was selected"
        case .noRegionAtPoint(let point):
            return "no closed region contains the selected point (\(point.x), \(point.y)) any more"
        }
    }
}

/// Names one region of a (possibly multi-region) sketch by a point inside
/// it, rather than by index or by the set of entities bounding it
/// (cad-app-design.md SS3.4's fuzzy-reference philosophy, the same reasoning
/// as `JunctionRef.nearPoint`). A seed point survives the edits that
/// actually happen to a sketch -- dragging a corner, re-dimensioning a side,
/// adding an unrelated loop elsewhere -- because the region is re-resolved
/// against the *current* solved geometry every evaluation. It resolves to
/// nothing only when the point genuinely stops being inside any region,
/// which is exactly when the reference has stopped meaning anything.
///
/// Stored in the sketch's own local 2D coordinates, same space as
/// `Sketch.points` and `SolvedSketch`.
public struct SketchRegionRef: Codable, Hashable, Sendable {
    public var seedPoint: Point2
    /// ROADMAP.md U13: the region is a whole text block -- every letter,
    /// holes and all, as one profile. `seedPoint` is unused then.
    public var text: SketchTextID?

    public init(seedPoint: Point2, text: SketchTextID? = nil) {
        self.seedPoint = seedPoint
        self.text = text
    }
}

/// Turns a solved sketch's entities into ordered, closed `[ProfileSegment]`
/// loops -- what `Shape.face(fromProfile:)` needs. `Sketch.entities` is an
/// unordered dictionary (SS5 has no inherent segment order), so this chains
/// pieces by matching *solved* endpoint positions rather than by shared
/// `SketchPointID` alone -- that also correctly handles an arc whose
/// endpoint was tied to a line's endpoint via an inferred `.coincident`
/// constraint (SketchPointRef.arcStart/.arcEnd) rather than literal ID
/// sharing (SS5.1: an arc's start/end are derived, not stored).
///
/// A sketch may contain several disjoint closed loops, each of which is an
/// independently extrudable region (ROADMAP.md Phase 6a). Nesting is
/// interpreted (HANDOFF 6.6.1): a loop drawn inside another is a region of
/// its own *and* a hole in the one round it -- a point between them means the
/// outer shape, which then extrudes as a plate with a hole (`holes(of:in:)`);
/// a point inside the inner loop means the inner shape.
public enum SketchProfileBuilder {
    /// Every closed region in the sketch, in no meaningful order (callers
    /// address a region by `SketchRegionRef`, never by index). Throws if
    /// any entity isn't part of a closed loop -- a half-drawn sketch has no
    /// well-defined regions, and silently ignoring the stray piece would
    /// hide a mistake.
    public static func buildRegions(sketch: Sketch, solved: SolvedSketch) throws -> [[ProfileSegment]] {
        // Construction geometry (U9) is never part of a region.
        let outline = sketch.entities.filter { !sketch.construction.contains($0.key) }
        guard !outline.isEmpty else { throw SketchProfileError.emptySketch }

        struct Piece {
            var start: Point2
            var end: Point2
            var makeSegment: (Bool) -> ProfileSegment // Bool: reversed traversal
        }

        var regions: [[ProfileSegment]] = []
        var pieces: [Piece] = []

        for (id, entity) in outline {
            switch entity {
            case .line(let p1, let p2):
                guard let a = solved.points[p1], let b = solved.points[p2] else {
                    throw SketchProfileError.notAClosedLoop
                }
                pieces.append(Piece(start: a, end: b, makeSegment: { reversed in
                    reversed ? .line(p1: b, p2: a) : .line(p1: a, p2: b)
                }))

            case .circle(let center, _):
                // A circle is closed on its own, so it's always exactly one
                // region and never chains with anything else.
                guard let c = solved.points[center], let r = solved.radii[id] else {
                    throw SketchProfileError.notAClosedLoop
                }
                regions.append([.circle(center: c, radius: r)])

            case .arc(let center, _, _, _):
                guard let c = solved.points[center], let r = solved.radii[id], let angles = solved.arcAngles[id],
                      let a = solved.arcStart(id, center: center), let b = solved.arcEnd(id, center: center)
                else {
                    throw SketchProfileError.notAClosedLoop
                }
                pieces.append(Piece(start: a, end: b, makeSegment: { reversed in
                    .arc(center: c, radius: r, startAngle: angles.start, endAngle: angles.end, reversed: reversed)
                }))
            }
        }

        // Repeatedly walk one loop out of the remaining pieces. Each pass
        // is the single-loop chaining Phase 4 already did; the only new
        // part is that finishing a loop starts another instead of demanding
        // the pieces be exhausted.
        let epsilon = 1e-6
        var remaining = pieces
        while !remaining.isEmpty {
            let first = remaining.removeFirst()
            let loopStart = first.start
            var currentEnd = first.end
            var ordered: [ProfileSegment] = [first.makeSegment(false)]

            while currentEnd.distance(to: loopStart) > epsilon {
                guard let index = remaining.firstIndex(where: {
                    $0.start.distance(to: currentEnd) <= epsilon || $0.end.distance(to: currentEnd) <= epsilon
                }) else {
                    throw SketchProfileError.notAClosedLoop
                }
                let next = remaining.remove(at: index)
                let reversed = next.start.distance(to: currentEnd) > epsilon
                ordered.append(next.makeSegment(reversed))
                currentEnd = reversed ? next.start : next.end
            }

            regions.append(ordered)
        }

        guard !regions.isEmpty else { throw SketchProfileError.notAClosedLoop }
        return regions
    }

    /// The sketch's one and only region -- for operations that predate
    /// region references (`Operation.extrude`'s `region: nil`). Throws
    /// `.notASingleClosedLoop` when the sketch has more than one, since
    /// there's no way to tell which was meant.
    public static func buildProfile(sketch: Sketch, solved: SolvedSketch) throws -> [ProfileSegment] {
        let regions: [[ProfileSegment]]
        do {
            regions = try buildRegions(sketch: sketch, solved: solved)
        } catch SketchProfileError.notAClosedLoop {
            // Preserve the pre-Phase-6a error for this path: callers (and
            // tests) treat "not one closed loop" as the single failure mode
            // of a sketch that can't be extruded without a region choice.
            throw SketchProfileError.notASingleClosedLoop
        }
        guard regions.count == 1, let only = regions.first else {
            throw SketchProfileError.notASingleClosedLoop
        }
        return only
    }

    /// The region containing `ref`'s seed point. Throws
    /// `.noRegionAtPoint` when the point has fallen outside every region --
    /// see `SketchRegionRef` for why that's the right failure rather than a
    /// nearest-region guess.
    public static func buildProfile(
        sketch: Sketch, solved: SolvedSketch, region ref: SketchRegionRef
    ) throws -> [ProfileSegment] {
        let regions = try buildRegions(sketch: sketch, solved: solved)
        guard let match = region(containing: ref.seedPoint, in: regions) else {
            throw SketchProfileError.noRegionAtPoint(ref.seedPoint)
        }
        return match
    }

    /// The loops directly inside `region` -- its holes: each wholly inside
    /// it, and not inside another loop that is (an island in a hole is the
    /// hole's own business, not a second hole in the plate).
    public static func holes(of region: [ProfileSegment], in regions: [[ProfileSegment]]) -> [[ProfileSegment]] {
        let outerArea = area(region)
        let inside = regions.filter { other in
            other != region && area(other) < outerArea && isInside(other, region)
        }
        return inside.filter { candidate in
            !inside.contains { other in other != candidate && area(other) > area(candidate) && isInside(candidate, other) }
        }
    }

    /// Whether loop `a` lies inside loop `b` (every flattened point of it).
    private static func isInside(_ a: [ProfileSegment], _ b: [ProfileSegment]) -> Bool {
        let points = flattened(a, curveSteps: 16)
        return !points.isEmpty && points.allSatisfy { contains(point: $0, region: b) }
    }

    /// The region containing `ref`'s seed point, with its holes.
    public static func buildProfileWithHoles(
        sketch: Sketch, solved: SolvedSketch, region ref: SketchRegionRef
    ) throws -> (outer: [ProfileSegment], holes: [[ProfileSegment]]) {
        let regions = try buildRegions(sketch: sketch, solved: solved)
        guard let match = region(containing: ref.seedPoint, in: regions) else {
            throw SketchProfileError.noRegionAtPoint(ref.seedPoint)
        }
        return (match, holes(of: match, in: regions))
    }

    /// The region a point is in: the smallest that contains it (U13 round 4).
    /// A rectangle drawn inside a circle is two regions, and a point inside
    /// the rectangle is in both -- it means the rectangle. Taking the first
    /// one found picked either, so selecting or extruding the inner shape
    /// could pick the outer one.
    public static func region(containing point: Point2, in regions: [[ProfileSegment]]) -> [ProfileSegment]? {
        regions.filter { contains(point: point, region: $0) }.min { area($0) < area($1) }
    }

    /// A region's area, from its flattened outline.
    public static func area(_ region: [ProfileSegment]) -> Double {
        let p = flattened(region)
        guard p.count >= 3 else { return 0 }
        var sum = 0.0
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// Whether `point` is inside the closed loop, by even-odd ray casting
    /// against the loop's flattened boundary. Curves are flattened first
    /// (`flattened(_:)`), so an arc/circle boundary is tested against its
    /// polygonal approximation -- accurate to the flattening tolerance,
    /// which is far finer than the touch target that produces these points.
    public static func contains(point: Point2, region: [ProfileSegment]) -> Bool {
        let polygon = flattened(region)
        guard polygon.count >= 3 else { return false }

        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let a = polygon[i], b = polygon[j]
            if (a.y > point.y) != (b.y > point.y) {
                let t = (point.y - a.y) / (b.y - a.y)
                if point.x < a.x + t * (b.x - a.x) { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// A closed loop's boundary as a dense point list, in the sketch's own
    /// 2D coordinates -- shared by `contains(point:region:)` and by the App
    /// layer's region-outline rendering, so a tap and the highlight it
    /// produces are always testing and drawing the exact same polygon.
    public static func flattened(_ region: [ProfileSegment], curveSteps: Int = 32) -> [Point2] {
        var points: [Point2] = []
        for segment in region {
            switch segment {
            case .line(let p1, let p2):
                points.append(p1)
                points.append(p2)
            case .arc(let center, let radius, let startAngle, let endAngle, let reversed):
                // `reversed` only marks traversal order for chaining into
                // the loop -- it does NOT renegotiate start/end angle
                // (`ProfileSegment.arc`'s own doc comment) -- so the sampled
                // points must be flipped here, or a reversed arc segment
                // flattens walking the wrong physical direction and the loop
                // comes out bowtied.
                let sampled = arcPoints(
                    center: center, radius: radius, start: startAngle, end: endAngle, steps: curveSteps)
                points += reversed ? sampled.reversed() : sampled
            case .circle(let center, let radius):
                points += arcPoints(
                    center: center, radius: radius, start: 0, end: 2 * Double.pi, steps: curveSteps)
            }
        }
        return points
    }

    private static func arcPoints(
        center: Point2, radius: Double, start: Double, end: Double, steps: Int
    ) -> [Point2] {
        var sweep = end - start
        while sweep < 0 { sweep += 2 * Double.pi }
        return (0...steps).map { i in
            let angle = start + sweep * Double(i) / Double(steps)
            return Point2(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
    }
}
