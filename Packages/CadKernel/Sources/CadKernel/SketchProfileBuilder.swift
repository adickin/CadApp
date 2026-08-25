public enum SketchProfileError: Error, CustomStringConvertible, Sendable {
    case emptySketch
    /// v1 supports exactly one simple closed loop of line/arc entities, or a
    /// single standalone circle -- no holes, no multiple disjoint loops, no
    /// branching (a point shared by more than two entities). Anything else
    /// (open chain, disconnected pieces, a circle mixed with other
    /// entities) reports this rather than guessing.
    case notASingleClosedLoop

    public var description: String {
        switch self {
        case .emptySketch:
            return "sketch has no entities to build a profile from"
        case .notASingleClosedLoop:
            return "sketch entities don't form exactly one closed loop (v1 doesn't support holes, multiple loops, or branching)"
        }
    }
}

/// Turns a solved sketch's entities into an ordered, closed `[ProfileSegment]`
/// -- what `Shape.face(fromProfile:)` needs. `Sketch.entities` is an
/// unordered dictionary (SS5 has no inherent segment order), so this chains
/// pieces by matching *solved* endpoint positions rather than by shared
/// `SketchPointID` alone -- that also correctly handles an arc whose
/// endpoint was tied to a line's endpoint via an inferred `.coincident`
/// constraint (SketchPointRef.arcStart/.arcEnd) rather than literal ID
/// sharing (SS5.1: an arc's start/end are derived, not stored).
public enum SketchProfileBuilder {
    public static func buildProfile(sketch: Sketch, solved: SolvedSketch) throws -> [ProfileSegment] {
        guard !sketch.entities.isEmpty else { throw SketchProfileError.emptySketch }

        if sketch.entities.count == 1, let (id, entity) = sketch.entities.first, case .circle(let center, _) = entity {
            guard let c = solved.points[center], let r = solved.radii[id] else {
                throw SketchProfileError.notASingleClosedLoop
            }
            return [.circle(center: c, radius: r)]
        }

        struct Piece {
            var start: Point2
            var end: Point2
            var makeSegment: (Bool) -> ProfileSegment // Bool: reversed traversal
        }

        var pieces: [Piece] = []
        for (id, entity) in sketch.entities {
            switch entity {
            case .line(let p1, let p2):
                guard let a = solved.points[p1], let b = solved.points[p2] else {
                    throw SketchProfileError.notASingleClosedLoop
                }
                pieces.append(Piece(start: a, end: b, makeSegment: { reversed in
                    reversed ? .line(p1: b, p2: a) : .line(p1: a, p2: b)
                }))

            case .circle:
                // A circle can only be a profile on its own (handled above).
                throw SketchProfileError.notASingleClosedLoop

            case .arc(let center, _, _, _):
                guard let c = solved.points[center], let r = solved.radii[id], let angles = solved.arcAngles[id],
                      let a = solved.arcStart(id, center: center), let b = solved.arcEnd(id, center: center)
                else {
                    throw SketchProfileError.notASingleClosedLoop
                }
                pieces.append(Piece(start: a, end: b, makeSegment: { reversed in
                    .arc(center: c, radius: r, startAngle: angles.start, endAngle: angles.end, reversed: reversed)
                }))
            }
        }

        let epsilon = 1e-6
        var remaining = pieces
        let first = remaining.removeFirst()
        let loopStart = first.start
        var currentEnd = first.end
        var ordered: [ProfileSegment] = [first.makeSegment(false)]

        while !remaining.isEmpty {
            guard let index = remaining.firstIndex(where: {
                $0.start.distance(to: currentEnd) <= epsilon || $0.end.distance(to: currentEnd) <= epsilon
            }) else {
                throw SketchProfileError.notASingleClosedLoop
            }
            let next = remaining.remove(at: index)
            let reversed = next.start.distance(to: currentEnd) > epsilon
            ordered.append(next.makeSegment(reversed))
            currentEnd = reversed ? next.start : next.end
        }

        guard currentEnd.distance(to: loopStart) <= epsilon else {
            throw SketchProfileError.notASingleClosedLoop
        }

        return ordered
    }
}
