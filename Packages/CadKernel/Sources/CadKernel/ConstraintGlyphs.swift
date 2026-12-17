import Foundation

/// ROADMAP.md Phase U4: where each geometric constraint's glyph goes (UI
/// design doc SS5: "Constraint glyphs show ... next to the geometry"; "Show
/// inferred constraints as faint glyphs before they are committed").
///
/// One glyph per constrained entity -- a parallel constraint marks both of
/// its lines -- placed beside the entity, `offset` (sketch units, a screen
/// distance the caller converts) off its middle, and stacked along it when
/// one entity carries several. Dimensions (distance, radius, angle) aren't
/// glyphs: they have their own labels. A coincidence is only marked where
/// it's an explicit constraint; points shared by construction (a rectangle's
/// corners) carry no constraint and so no glyph.
public enum ConstraintGlyphs {
    public enum Symbol: String, Sendable {
        case horizontal = "H"
        case vertical = "V"
        case parallel = "∥"
        case perpendicular = "⊥"
        case tangent = "T"
        case equal = "="
        case coincident = "●"
        case concentric = "◎"
        case fixed = "⚓︎"
        case onCurve = "⦿"
        /// Centred on a point (round 4's symmetric).
        case centred = "⌖"
        /// Lined up with another point (round 6): one above the other, or side by side.
        case alignedVertically = "⇅"
        case alignedHorizontally = "⇄"
        /// On one line with another.
        case collinear = "⫽"
    }

    public struct Glyph: Equatable, Sendable {
        /// Nil for an inferred constraint that isn't in the sketch yet.
        public let constraint: SketchConstraintID?
        public let symbol: Symbol
        public let location: Point2

        public init(constraint: SketchConstraintID?, symbol: Symbol, location: Point2) {
            self.constraint = constraint
            self.symbol = symbol
            self.location = location
        }
    }

    public static func symbol(for constraint: SketchConstraint, in sketch: Sketch) -> Symbol? {
        switch constraint {
        case .horizontal: return .horizontal
        case .vertical: return .vertical
        case .parallel: return .parallel
        case .perpendicular: return .perpendicular
        case .tangent: return .tangent
        case .equalLength, .equalRadius: return .equal
        case .coincident(let a, let b):
            func isCentre(_ ref: SketchPointRef) -> Bool {
                guard case .point(let id) = ref else { return false }
                return sketch.entities.values.contains {
                    switch $0 {
                    case .circle(let c, _), .arc(let c, _, _, _): return c == id
                    case .line: return false
                    }
                }
            }
            return isCentre(a) && isCentre(b) ? .concentric : .coincident
        case .fixed: return .fixed
        case .pointOnEntity: return .onCurve
        case .symmetric: return .centred
        case .alignedVertically: return .alignedVertically
        case .alignedHorizontally: return .alignedHorizontally
        case .collinear: return .collinear
        case .distance, .angle, .radius, .pointLineDistance:
            return nil
        }
    }

    /// Glyphs for `constraints` (the sketch's own, or inferred ones with nil
    /// ids) against the solved positions.
    public static func glyphs(
        for constraints: [(id: SketchConstraintID?, constraint: SketchConstraint)],
        in sketch: Sketch, solved: SolvedSketch, offset: Double, screen: SketchScreenMetric? = nil
    ) -> [Glyph] {
        // With `screen`, glyphs are spaced on screen (`offset` in points): on a
        // plane seen at an angle, an offset in millimetres across the view is
        // squashed to nothing, and the glyph landed on its line -- where a tap
        // meant for the line picked the glyph's constraint instead.
        let metric = screen ?? .isotropic(1)
        func toScreen(_ d: Point2) -> Point2 { metric.screen(d) }
        func toPlane(_ d: Point2) -> Point2 { metric.plane(d) }
        func unit(_ v: Point2) -> Point2 {
            let l = (v.x * v.x + v.y * v.y).squareRoot()
            return l > 1e-12 ? Point2(x: v.x / l, y: v.y / l) : Point2(x: 1, y: 0)
        }
        func plus(_ p: Point2, _ d: Point2) -> Point2 { Point2(x: p.x + d.x, y: p.y + d.y) }
        var perEntityCount: [SketchEntityID: Int] = [:]
        var perPointCount: [SketchPointID: Int] = [:]
        var result: [Glyph] = []

        func position(_ id: SketchPointID) -> Point2? { solved.points[id] ?? sketch.points[id] }
        // Glyphs go on the outside of the drawing, where they don't sit
        // on a shape's inside -- the place a tap to select it lands.
        let all = Array(solved.points.values)
        let middle = all.isEmpty ? Point2.zero
            : Point2(x: all.map(\.x).reduce(0, +) / Double(all.count), y: all.map(\.y).reduce(0, +) / Double(all.count))

        /// Beside entity `id`, the `k`th glyph on it.
        func beside(_ id: SketchEntityID) -> Point2? {
            let k = perEntityCount[id, default: 0]
            perEntityCount[id] = k + 1
            switch sketch.entities[id] {
            case .line(let p1, let p2)?:
                guard let a = position(p1), let b = position(p2) else { return nil }
                guard a.distance(to: b) > 1e-9 else { return a }
                // In screen terms: along the line as it looks, and out from it.
                let u = unit(toScreen(Point2(x: b.x - a.x, y: b.y - a.y)))
                var n = Point2(x: -u.y, y: u.x)
                let mid0 = toScreen(Point2(x: (a.x + b.x) / 2 - middle.x, y: (a.y + b.y) / 2 - middle.y))
                if mid0.x * n.x + mid0.y * n.y < 0 { n = Point2(x: -n.x, y: -n.y) }
                // Clear of the middle, where the line's dimension label sits
                // (also on the outside), then fanning out: +1, -1, +2, -2 ...
                let step = (2.4 + Double(k / 2) * 1.6) * (k % 2 == 0 ? 1 : -1) * offset
                let mid = Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                return plus(mid, toPlane(Point2(x: n.x * offset + u.x * step, y: n.y * offset + u.y * step)))
            case .circle(let c, let r)?, .arc(let c, let r, _, _)?:
                guard let centre = position(c) else { return nil }
                let radius = solved.radii[id] ?? r
                let angle = Double.pi / 4 + Double(k) * 0.5
                let dir = Point2(x: cos(angle), y: sin(angle))
                let rim = Point2(x: centre.x + dir.x * radius, y: centre.y + dir.y * radius)
                let out = unit(toScreen(dir))
                return plus(rim, toPlane(Point2(x: out.x * offset, y: out.y * offset)))
            case nil:
                return nil
            }
        }

        // A text box's corners as solved, for keeping glyphs off its letters.
        let textBoxes: [[Point2]] = sketch.texts.values.compactMap { text in
            guard let box = text.box else { return nil }
            let c = box.corners.compactMap(position)
            return c.count == 4 ? c : nil
        }
        func inside(_ p: Point2, _ q: [Point2]) -> Bool {
            var sign = 0.0
            for i in 0..<4 {
                let a = q[i], b = q[(i + 1) % 4]
                let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
                if abs(cross) > 1e-12 {
                    if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
                }
            }
            return true
        }
        func besidePoint(_ ref: SketchPointRef) -> Point2? {
            guard case .point(let id) = ref, let p = position(id) else { return nil }
            let k = perPointCount[id, default: 0]
            perPointCount[id] = k + 1
            // A point among a text's letters (the middle of its box, which
            // Line Up and Centre hold): the glyph goes beside the box, not
            // over the letters a tap is meant for.
            if let q = textBoxes.first(where: { inside(p, $0) }) {
                let rightMid = Point2(x: (q[1].x + q[2].x) / 2, y: (q[1].y + q[2].y) / 2)
                let u = unit(toScreen(Point2(x: q[1].x - q[0].x, y: q[1].y - q[0].y)))
                let n = unit(toScreen(Point2(x: q[3].x - q[0].x, y: q[3].y - q[0].y)))
                let out = 1.6 * offset, fan = (Double(k) - 0.5) * 1.6 * offset
                return plus(rightMid, toPlane(Point2(x: u.x * out + n.x * fan, y: u.y * out + n.y * fan)))
            }
            let angle = -Double.pi / 4 + Double(k) * 0.6
            let d = unit(toScreen(Point2(x: cos(angle), y: sin(angle))))
            return plus(p, toPlane(Point2(x: d.x * offset, y: d.y * offset)))
        }

        // ROADMAP.md Phase U9: a chain of equals (a polygon's sides) marks
        // each entity once, not once per constraint -- a hexagon's ten equal
        // constraints drew twenty glyphs over it -- and construction geometry
        // carries none.
        var markedEqual: Set<SketchEntityID> = []
        for (id, constraint) in constraints {
            guard let symbol = symbol(for: constraint, in: sketch) else { continue }
            switch constraint {
            case .horizontal(let e), .vertical(let e):
                guard !sketch.construction.contains(e) else { continue }
                if let p = beside(e) { result.append(Glyph(constraint: id, symbol: symbol, location: p)) }
            case .equalLength(let a, let b), .equalRadius(let a, let b):
                for e in [a, b] where !sketch.construction.contains(e) && markedEqual.insert(e).inserted {
                    if let p = beside(e) { result.append(Glyph(constraint: id, symbol: symbol, location: p)) }
                }
            case .parallel(let a, let b), .perpendicular(let a, let b), .tangent(let a, let b), .collinear(let a, let b):
                for e in [a, b] where !sketch.construction.contains(e) {
                    if let p = beside(e) { result.append(Glyph(constraint: id, symbol: symbol, location: p)) }
                }
            case .coincident(let a, _), .pointOnEntity(let a, _), .alignedVertically(let a, _), .alignedHorizontally(let a, _):
                if let p = besidePoint(a) { result.append(Glyph(constraint: id, symbol: symbol, location: p)) }
            case .symmetric(_, _, let centre):
                // Beside the centre the shape is held on.
                if let p = besidePoint(centre) { result.append(Glyph(constraint: id, symbol: symbol, location: p)) }
            default:
                break
            }
        }
        return result
    }

    /// The sketch's own constraints, in a stable order -- not a text box's,
    /// which are the text's business, not the user's.
    public static func glyphs(in sketch: Sketch, solved: SolvedSketch, offset: Double,
                              screen: SketchScreenMetric? = nil) -> [Glyph] {
        let own = sketch.textBoxConstraints
        let ordered = sketch.constraints
            .filter { !own.contains($0.key) }
            .sorted { $0.key.uuid.isOrdered(before: $1.key.uuid) }
            .map { (id: Optional($0.key), constraint: $0.value) }
        return glyphs(for: ordered, in: sketch, solved: solved, offset: offset, screen: screen)
    }
}
