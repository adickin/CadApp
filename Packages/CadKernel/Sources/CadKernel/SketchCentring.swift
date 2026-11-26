import Foundation

/// ROADMAP.md U13 round 4 (Adam: "make it so the rectangle is centred on
/// the middle of the cylinder -- I can't find the button"): what holds a
/// shape centred on a point. A real constraint, so it stays centred when
/// either is resized.
public enum SketchCentring {
    /// The constraint that centres `entities` (a shape's edges, one line, or
    /// one circle or arc) on `centre`; nil when there's no middle to hold.
    ///
    /// - A circle or arc: its centre on the point.
    /// - A line: its ends mirror each other through the point (its middle).
    /// - A closed shape of lines with an even number of corners -- a
    ///   rectangle, a hexagon: its two farthest-apart corners (a diagonal)
    ///   mirror each other through the point. A rectangle's own constraints
    ///   keep the rest square to it.
    public static func constraint(centring entities: Set<SketchEntityID>, on centre: SketchPointRef,
                                  in sketch: Sketch, solved: SolvedSketch?) -> SketchConstraint? {
        let shapes = entities.compactMap { id in sketch.entities[id].map { (id, $0) } }
        if shapes.count == 1 {
            switch shapes[0].1 {
            case .circle(let c, _), .arc(let c, _, _, _):
                return .coincident(.point(c), centre)
            case .line(let p1, let p2):
                return .symmetric(.point(p1), .point(p2), about: centre)
            }
        }
        var corners: [SketchPointID] = []
        for (_, entity) in shapes {
            guard case .line(let p1, let p2) = entity else { return nil }
            for p in [p1, p2] where !corners.contains(p) { corners.append(p) }
        }
        guard corners.count >= 4, corners.count % 2 == 0 else { return nil }
        func at(_ p: SketchPointID) -> Point2? { solved?.points[p] ?? sketch.points[p] }
        var best: (SketchPointID, SketchPointID, Double)?
        for i in corners.indices {
            for j in corners.indices where j > i {
                guard let a = at(corners[i]), let b = at(corners[j]) else { continue }
                let d = a.distance(to: b)
                if best == nil || d > best!.2 { best = (corners[i], corners[j], d) }
            }
        }
        return best.map { .symmetric(.point($0.0), .point($0.1), about: centre) }
    }
}
