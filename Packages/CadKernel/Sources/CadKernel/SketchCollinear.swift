import Foundation

/// Putting one line on another (Adam: "this line should be exactly where
/// the edge of the box is"): `.collinear`, with the moving line's whole
/// shape carried there first -- left to the solver, only the line's own
/// ends would move and a rectangle would stretch to reach the edge.
public enum SketchCollinear {
    /// Adds `.collinear(first, second)`. The first line moves (the thing
    /// tapped first, as Line Up), unless it's held in place -- a projected
    /// edge -- when the second comes to it instead. False when either isn't
    /// a line, or both are held and not already on one line.
    @discardableResult
    public static func apply(_ first: SketchEntityID, _ second: SketchEntityID,
                             in sketch: inout Sketch, solved: SolvedSketch?) -> Bool {
        guard first != second, case .line? = sketch.entities[first], case .line? = sketch.entities[second] else { return false }
        let fixed = fixedPoints(in: sketch)
        let firstShape = shape(of: first, in: sketch), secondShape = shape(of: second, in: sketch)
        let (moving, onto, shapePoints): (SketchEntityID, SketchEntityID, Set<SketchPointID>)
        if firstShape.isDisjoint(with: fixed) {
            (moving, onto, shapePoints) = (first, second, firstShape)
        } else if secondShape.isDisjoint(with: fixed) {
            (moving, onto, shapePoints) = (second, first, secondShape)
        } else {
            (moving, onto, shapePoints) = (first, second, [])
        }
        // A shape already tied to something else (its other end on the other
        // edge) isn't carried off it -- the solve stretches it instead.
        if !shapePoints.isEmpty, !shapePoints.isSuperset(of: points(of: onto, in: sketch)),
           !isTied(shapePoints, in: sketch) {
            carry(shapePoints, of: moving, onto: onto, in: &sketch, solved: solved)
        }
        sketch.addConstraint(.collinear(moving, onto))
        return true
    }

    /// Points held where they're stored.
    static func fixedPoints(in sketch: Sketch) -> Set<SketchPointID> {
        Set(sketch.constraints.values.compactMap { c -> SketchPointID? in
            if case .fixed(let p) = c { return p }; return nil })
    }

    static func points(of id: SketchEntityID, in sketch: Sketch) -> Set<SketchPointID> {
        Set(sketch.entities[id]?.pointIDs ?? [])
    }

    /// Every point joined to `id`'s through shared points and coincident
    /// constraints: the line's whole shape.
    static func shape(of id: SketchEntityID, in sketch: Sketch) -> Set<SketchPointID> {
        var links: [SketchPointID: Set<SketchPointID>] = [:]
        func link(_ ids: [SketchPointID]) {
            for a in ids { for b in ids where a != b { links[a, default: []].insert(b) } }
        }
        for entity in sketch.entities.values { link(entity.pointIDs) }
        for constraint in sketch.constraints.values {
            if case .coincident(.point(let a), .point(let b)) = constraint { link([a, b]) }
            if case .symmetric(.point(let a), .point(let b), about: .point(let m)) = constraint { link([a, b, m]) }
        }
        var seen = points(of: id, in: sketch), queue = Array(seen)
        while let p = queue.popLast() {
            for q in links[p] ?? [] where seen.insert(q).inserted { queue.append(q) }
        }
        return seen
    }

    /// Whether a constraint holds part of the shape to something outside it.
    static func isTied(_ shapePoints: Set<SketchPointID>, in sketch: Sketch) -> Bool {
        let inside = Set(sketch.entities.filter { Set($0.value.pointIDs).isSubset(of: shapePoints) }.keys)
        return sketch.constraints.values.contains { c in
            let es = c.referencedEntityIDs, ps = c.referencedPointIDs
            let touches = !es.isDisjoint(with: inside) || !ps.isDisjoint(with: shapePoints)
            let leaves = !es.isSubset(of: inside) || !ps.isSubset(of: shapePoints)
            return touches && leaves
        }
    }

    /// Slides `shapePoints` across so `moving`'s middle lands on `onto`'s line.
    private static func carry(_ shapePoints: Set<SketchPointID>, of moving: SketchEntityID, onto: SketchEntityID,
                              in sketch: inout Sketch, solved: SolvedSketch?) {
        func at(_ id: SketchPointID) -> Point2? { solved?.points[id] ?? sketch.points[id] }
        guard case .line(let m1, let m2)? = sketch.entities[moving], case .line(let o1, let o2)? = sketch.entities[onto],
              let a = at(m1), let b = at(m2), let p = at(o1), let q = at(o2) else { return }
        let dx = q.x - p.x, dy = q.y - p.y, length = (dx * dx + dy * dy).squareRoot()
        guard length > 1e-12 else { return }
        let nx = -dy / length, ny = dx / length
        let mid = Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let off = (mid.x - p.x) * nx + (mid.y - p.y) * ny
        for id in shapePoints { if let s = at(id) { sketch.points[id] = Point2(x: s.x - off * nx, y: s.y - off * ny) } }
    }
}
