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

/// ROADMAP.md U13 round 6 (Adam: "text 15mm above the hole -- line it up
/// with it, but not centre it on it"; "a point I line up with something,
/// then line something else up with it"): any two things lined up, middle
/// to middle -- on top of each other (Centre), one above the other, or side
/// by side.
public enum SketchAlignment {
    public enum Axis: Sendable {
        /// Middle on middle.
        case centre
        /// Middles on one vertical line (the same x).
        case vertical
        /// Middles on one horizontal line (the same y).
        case horizontal
    }

    /// One selected thing.
    public enum Item: Equatable, Sendable {
        /// A point -- placed, a corner, a text's anchor.
        case point(SketchPointRef)
        /// A shape's edges, one line, or one circle or arc.
        case shape(Set<SketchEntityID>)
    }

    /// Lines `item` up with `target` (the thing tapped last), adding to
    /// `sketch` whatever that needs. False, and `sketch` unchanged, when
    /// either has no middle to line up (an odd-sided shape).
    ///
    /// A line's or shape's middle is a point of its own, held there -- found
    /// again if the shape already has one, made if not -- so it's there to
    /// line other things up with afterwards. Centring a shape on a point
    /// needs none: its corners mirror through the point (round 4).
    public static func align(_ item: Item, with target: Item, axis: Axis,
                             in sketch: inout Sketch, solved: SolvedSketch?) -> Bool {
        var draft = sketch
        guard let to = middle(of: target, in: &draft, solved: solved) else { return false }
        let constraint: SketchConstraint
        if axis == .centre, case .shape(let entities) = item,
           let hold = SketchCentring.constraint(centring: entities, on: to, in: draft, solved: solved) {
            constraint = hold
        } else {
            guard let from = middle(of: item, in: &draft, solved: solved), from != to else { return false }
            switch axis {
            case .centre: constraint = .coincident(from, to)
            case .vertical: constraint = .alignedVertically(from, to)
            case .horizontal: constraint = .alignedHorizontally(from, to)
            }
        }
        moveIntoPlace(item, onto: to, axis: axis, in: &draft, solved: solved)
        draft.addConstraint(constraint)
        sketch = draft
        return true
    }

    /// The thing tapped first is what moves: its points start where the new
    /// constraint wants them, so the solve leaves the target where it is
    /// (left to the solver, a free circle could move under the text instead).
    /// Something held in place -- a projected edge -- stays, and the target
    /// comes to it.
    private static func moveIntoPlace(_ item: Item, onto target: SketchPointRef, axis: Axis,
                                      in sketch: inout Sketch, solved: SolvedSketch?) {
        func at(_ id: SketchPointID) -> Point2? { solved?.points[id] ?? sketch.points[id] }
        var moving: Set<SketchPointID>
        switch item {
        case .point(.point(let id)): moving = [id]
        case .point: return
        case .shape(let entities): moving = Set(entities.compactMap { sketch.entities[$0] }.flatMap(\.pointIDs))
        }
        guard case .point(let targetID) = target, !moving.contains(targetID), let t = at(targetID) else { return }
        // A shape's middle point moves with it.
        if case .shape = item {
            for constraint in sketch.constraints.values {
                if case .symmetric(.point(let a), .point(let b), about: .point(let m)) = constraint,
                   moving.contains(a), moving.contains(b), m != targetID { moving.insert(m) }
            }
            // A text box carries its text's point.
            for text in sketch.texts.values {
                if let box = text.box, !moving.isDisjoint(with: box.corners),
                   case .atPoint(let anchor, _) = text.placement, anchor != targetID { moving.insert(anchor) }
            }
        }
        let fixed = Set(sketch.constraints.values.compactMap { c -> SketchPointID? in
            if case .fixed(let p) = c { return p }; return nil })
        guard moving.isDisjoint(with: fixed) else { return }
        var draft = sketch
        guard let from = middle(of: item, in: &draft, solved: solved), case .point(let fromID) = from,
              let m = at(fromID) ?? draft.points[fromID] else { return }
        let dx = axis == .horizontal ? 0 : t.x - m.x
        let dy = axis == .vertical ? 0 : t.y - m.y
        for id in moving { if let p = at(id) { sketch.points[id] = Point2(x: p.x + dx, y: p.y + dy) } }
    }

    /// The point standing for `item`'s middle: the point itself, a circle's
    /// centre, or a shape's middle point (found or made).
    public static func middle(of item: Item, in sketch: inout Sketch, solved: SolvedSketch?) -> SketchPointRef? {
        switch item {
        case .point(let ref):
            return ref
        case .shape(let entities):
            if entities.count == 1, let entity = sketch.entities[entities.first!] {
                if case .circle(let c, _) = entity { return .point(c) }
                if case .arc(let c, _, _, _) = entity { return .point(c) }
            }
            guard case .symmetric(let a, let b, _)? = SketchCentring.constraint(
                centring: entities, on: .point(SketchPointID()), in: sketch, solved: solved) else { return nil }
            // Already held about a point (centred on a circle, or a middle
            // made before): that point is its middle.
            for constraint in sketch.constraints.values {
                if case .symmetric(let x, let y, let about) = constraint, Set([x, y]) == Set([a, b]) { return about }
            }
            func at(_ ref: SketchPointRef) -> Point2? {
                guard case .point(let id) = ref else { return nil }
                return solved?.points[id] ?? sketch.points[id]
            }
            guard let pa = at(a), let pb = at(b) else { return nil }
            let mid = sketch.addPoint(Point2(x: (pa.x + pb.x) / 2, y: (pa.y + pb.y) / 2))
            sketch.addConstraint(.symmetric(a, b, about: .point(mid)))
            return .point(mid)
        }
    }
}
