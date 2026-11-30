import Foundation

/// A straight text's box (`SketchText.box`): four construction lines tight
/// round its letters, kept rigid and holding the text where it sits inside
/// -- so "the left letter 3 mm from the side of the rectangle" is a
/// distance between two lines, and Line Up / Centre take the text by its box.
///
/// The box turns with the text: its bottom edge is the text's baseline
/// direction (`TextOutline.frame` reads the angle from it), held level or
/// upright when the text is.
public struct SketchTextBox: Codable, Hashable, Sendable {
    /// Bottom-left, bottom-right, top-right, top-left, in the text's own turn.
    public var corners: [SketchPointID]
    /// Bottom, right, top, left.
    public var lines: [SketchEntityID]
    /// Opposite sides parallel, a right angle at the bottom-left.
    public var shape: [SketchConstraintID]
    /// The box's width and height -- the letters' size.
    public var width: SketchConstraintID
    public var height: SketchConstraintID
    /// Where the text's anchor (its baseline's middle) is, from the left
    /// and bottom sides.
    public var anchorFromLeft: SketchConstraintID
    public var anchorFromBottom: SketchConstraintID
    /// Level (text at 0° or 180°) or upright (90°, 270°); none for a slant.
    public var orientation: SketchConstraintID?

    public var bottom: SketchEntityID { lines[0] }
    public var right: SketchEntityID { lines[1] }
    public var top: SketchEntityID { lines[2] }
    public var left: SketchEntityID { lines[3] }

    /// Every constraint that's the box's own -- not the user's: never
    /// listed, drawn or labelled.
    public var constraintIDs: [SketchConstraintID] {
        shape + [width, height, anchorFromLeft, anchorFromBottom] + (orientation.map { [$0] } ?? [])
    }
}

extension TextOutline {
    /// The letters' extent in the text's own frame (its anchor at the
    /// origin, baseline along +x): min x, min y, max x, max y.
    public static func inkBounds(of text: SketchText) -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        let points = contours(of: text, frame: .line(origin: .zero, angle: 0)).flatMap { $0 }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
        return (minX, minY, maxX, maxY)
    }
}

extension Sketch {
    /// Every text box's lines.
    public var textBoxLines: Set<SketchEntityID> {
        Set(texts.values.flatMap { $0.box?.lines ?? [] })
    }

    /// Every text box's corners.
    public var textBoxCorners: Set<SketchPointID> {
        Set(texts.values.flatMap { $0.box?.corners ?? [] })
    }

    /// Every text box's own constraints.
    public var textBoxConstraints: Set<SketchConstraintID> {
        Set(texts.values.flatMap { $0.box?.constraintIDs ?? [] })
    }

    /// The text whose box `line` is a side of.
    public func text(withBoxLine line: SketchEntityID) -> SketchTextID? {
        texts.first { $0.value.box?.lines.contains(line) == true }?.key
    }

    /// Gives straight text its box, or fits the one it has to the letters
    /// as they are now (new words, font, size or turn). The box keeps its
    /// lines -- what the user dimensioned to them stays -- and its corners
    /// are moved to where the text is (`solved`, else stored), so the
    /// solver starts from the answer.
    public mutating func fitTextBox(_ id: SketchTextID, solved: SolvedSketch? = nil) {
        guard var text = texts[id], case .atPoint(let anchor, let angle) = text.placement,
              let at = solved?.points[anchor] ?? points[anchor] else { return }
        let fallback = (minX: -text.height / 2, minY: 0.0, maxX: text.height / 2, maxY: text.height)
        let b = TextOutline.inkBounds(of: text) ?? fallback
        let w = max(b.maxX - b.minX, 0.01), h = max(b.maxY - b.minY, 0.01)
        let c = cos(angle), s = sin(angle)

        // Refitting a box that's tied down on one side grows it from that
        // side -- longer words held 3 mm from an edge run on away from it
        // -- not about the middle, which could push the tied side past
        // what it's tied to (and the solver to the mirror answer).
        var origin = at
        if let box = text.box, let solved,
           let bl = solved.points[box.corners[0]], let tr = solved.points[box.corners[2]] {
            func local(_ p: Point2) -> (u: Double, v: Double) {
                let dx = p.x - at.x, dy = p.y - at.y
                return (dx * c + dy * s, -dx * s + dy * c)
            }
            let (oldMinU, oldMinV) = local(bl), (oldMaxU, oldMaxV) = local(tr)
            let tied = tiedSides(of: box)
            let du = tied.left && !tied.right ? oldMinU - b.minX : tied.right && !tied.left ? oldMaxU - b.maxX : 0
            let dv = tied.bottom && !tied.top ? oldMinV - b.minY : tied.top && !tied.bottom ? oldMaxV - b.maxY : 0
            if du != 0 || dv != 0 {
                origin = Point2(x: at.x + du * c - dv * s, y: at.y + du * s + dv * c)
                points[anchor] = origin
            }
        }
        func place(_ x: Double, _ y: Double) -> Point2 {
            Point2(x: origin.x + x * c - y * s, y: origin.y + x * s + y * c)
        }
        let positions = [place(b.minX, b.minY), place(b.maxX, b.minY), place(b.maxX, b.maxY), place(b.minX, b.maxY)]

        if var box = text.box, box.corners.allSatisfy({ points[$0] != nil }), box.lines.allSatisfy({ entities[$0] != nil }) {
            for (corner, position) in zip(box.corners, positions) { points[corner] = position }
            constraints[box.width] = .distance(.point(box.corners[0]), .point(box.corners[1]), w)
            constraints[box.height] = .distance(.point(box.corners[0]), .point(box.corners[3]), h)
            constraints[box.anchorFromLeft] = .pointLineDistance(.point(anchor), box.left, -b.minX)
            constraints[box.anchorFromBottom] = .pointLineDistance(.point(anchor), box.bottom, abs(b.minY))
            if let old = box.orientation { constraints[old] = nil }
            box.orientation = orientationConstraint(for: angle, bottom: box.bottom)
            text.box = box
        } else {
            let corners = positions.map { addPoint($0) }
            let lines = (0..<4).map { i in addEntity(.line(p1: corners[i], p2: corners[(i + 1) % 4])) }
            construction.formUnion(lines)
            let shape = [addConstraint(.parallel(lines[0], lines[2])),
                         addConstraint(.parallel(lines[1], lines[3])),
                         addConstraint(.perpendicular(lines[0], lines[3]))]
            text.box = SketchTextBox(
                corners: corners, lines: lines, shape: shape,
                width: addConstraint(.distance(.point(corners[0]), .point(corners[1]), w)),
                height: addConstraint(.distance(.point(corners[0]), .point(corners[3]), h)),
                anchorFromLeft: addConstraint(.pointLineDistance(.point(anchor), lines[3], -b.minX)),
                anchorFromBottom: addConstraint(.pointLineDistance(.point(anchor), lines[0], abs(b.minY))),
                orientation: orientationConstraint(for: angle, bottom: lines[0]))
        }
        texts[id] = text
    }

    /// Which of the box's sides the user's own constraints hold -- a side's
    /// line, or a corner on it.
    private func tiedSides(of box: SketchTextBox) -> (left: Bool, right: Bool, bottom: Bool, top: Bool) {
        let own = Set(box.constraintIDs)
        var lines: Set<SketchEntityID> = [], corners: Set<SketchPointID> = []
        for (id, constraint) in constraints where !own.contains(id) {
            lines.formUnion(constraint.referencedEntityIDs)
            corners.formUnion(constraint.referencedPointIDs)
        }
        func held(_ line: SketchEntityID, _ a: Int, _ b: Int) -> Bool {
            lines.contains(line) || corners.contains(box.corners[a]) || corners.contains(box.corners[b])
        }
        return (held(box.left, 0, 3), held(box.right, 1, 2), held(box.bottom, 0, 1), held(box.top, 2, 3))
    }

    /// Text at a quarter turn is held there; a slant is left to the box.
    private mutating func orientationConstraint(for angle: Double, bottom: SketchEntityID) -> SketchConstraintID? {
        let quarter = (angle / (.pi / 2)).rounded()
        guard abs(angle - quarter * .pi / 2) < 1e-6 else { return nil }
        let level = Int(quarter).isMultiple(of: 2)
        return addConstraint(level ? .horizontal(bottom) : .vertical(bottom))
    }

    /// Removes a text and its box -- and whatever the user tied to the box.
    public mutating func removeText(_ id: SketchTextID) {
        guard let text = texts[id] else { return }
        texts[id] = nil
        if let box = text.box { removeEntities(Set(box.lines)) }
        if case .atPoint(let p, _) = text.placement { removePoints([p]) }
    }

    /// A box missing a side (something removed it) is no box: what's left
    /// of it goes, and the text is fitted a new one next time it changes.
    mutating func dropBrokenTextBoxes() {
        for (id, text) in texts {
            guard let box = text.box else { continue }
            let intact = box.lines.allSatisfy { entities[$0] != nil } && box.corners.allSatisfy { points[$0] != nil }
                && box.constraintIDs.allSatisfy { constraints[$0] != nil }
            guard !intact else { continue }
            texts[id]?.box = nil
            for c in box.constraintIDs { constraints[c] = nil }
            let rest = Set(box.lines.filter { entities[$0] != nil })
            if !rest.isEmpty { removeEntities(rest) }
        }
    }
}
