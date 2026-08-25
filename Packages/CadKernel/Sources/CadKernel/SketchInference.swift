import Foundation

/// One rule's guess at what the user meant, before it's committed. Carries
/// enough to (a) drive a ghosted glyph in the UI and (b) become a real
/// `SketchConstraint` on stroke-lift -- rendering itself is App-layer, this
/// module only produces the data (SS5.4: "Show inferred constraints as
/// ghosted glyphs during the stroke and commit on lift").
public struct InferredConstraint: Equatable, Sendable {
    public var constraint: SketchConstraint
    /// The sketch-space point the glyph should be drawn at.
    public var glyphLocation: Point2

    public init(constraint: SketchConstraint, glyphLocation: Point2) {
        self.constraint = constraint
        self.glyphLocation = glyphLocation
    }
}

/// SS5: "entirely kernel-independent... a self-contained 2D subsystem" --
/// pure geometry over `Point2`/`SketchEntity`, no planegcs/OCCT involved,
/// so every rule here is headlessly unit-testable against fixed-position
/// fixtures (no solve needed to test inference itself).
public enum SketchInference {
    /// SS5.4's default snap radius, in sketch-plane millimetres -- "endpoint
    /// within snap radius of an existing point." Callers doing on-device
    /// hit-testing should convert their own screen-space snap radius into
    /// plane-space before calling `infer`, since this module has no notion
    /// of screen pixels or zoom level.
    public static let defaultSnapRadius: Double = 2.0

    /// SS5.4's default axis/parallel angular tolerance ("within 3 degrees").
    public static let defaultAngleToleranceDegrees: Double = 3.0

    /// Runs every SS5.4 rule applicable to `newEntity` against the sketch's
    /// *existing* entities/points (never against itself) and returns every
    /// match found -- the caller (App layer) decides how many ghosted
    /// glyphs to show and which to commit.
    public static func inferConstraints(
        for newEntity: SketchEntity,
        newEntityID: SketchEntityID,
        in sketch: Sketch,
        snapRadius: Double = defaultSnapRadius,
        angleToleranceDegrees: Double = defaultAngleToleranceDegrees
    ) -> [InferredConstraint] {
        var results: [InferredConstraint] = []

        switch newEntity {
        case .line(let p1, let p2):
            results += coincidentInferences(for: p1, in: sketch, snapRadius: snapRadius)
            results += coincidentInferences(for: p2, in: sketch, snapRadius: snapRadius)
            if let axisMatch = axisInference(p1: p1, p2: p2, in: sketch, angleToleranceDegrees: angleToleranceDegrees, entityID: newEntityID) {
                results.append(axisMatch)
            }
            results += parallelInferences(p1: p1, p2: p2, entityID: newEntityID, in: sketch, angleToleranceDegrees: angleToleranceDegrees)
            results += tangentInferences(lineP1: p1, lineP2: p2, lineID: newEntityID, in: sketch, snapRadius: snapRadius)

        case .circle(let center, _):
            results += coincidentInferences(for: center, in: sketch, snapRadius: snapRadius)

        case .arc(let center, _, _, _):
            results += coincidentInferences(for: center, in: sketch, snapRadius: snapRadius)
        }

        return results
    }

    // MARK: - Coincident (SS5.4: "endpoint within snap radius of an existing point")

    private static func coincidentInferences(for pointID: SketchPointID, in sketch: Sketch, snapRadius: Double) -> [InferredConstraint] {
        guard let point = sketch.points[pointID] else { return [] }
        var results: [InferredConstraint] = []
        for (otherID, otherPoint) in sketch.points where otherID != pointID {
            if point.distance(to: otherPoint) <= snapRadius {
                results.append(InferredConstraint(
                    constraint: .coincident(.point(pointID), .point(otherID)),
                    glyphLocation: otherPoint
                ))
            }
        }
        return results
    }

    // MARK: - Horizontal/vertical (SS5.4: "line within 3deg of axis")

    private static func axisInference(
        p1: SketchPointID, p2: SketchPointID, in sketch: Sketch,
        angleToleranceDegrees: Double, entityID: SketchEntityID
    ) -> InferredConstraint? {
        guard let a = sketch.points[p1], let b = sketch.points[p2] else { return nil }
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 1e-9 else { return nil }

        let angleFromXAxis = abs(atan2(dy, dx)) * 180 / .pi // [0, 180]
        let tolerance = angleToleranceDegrees
        let midpoint = Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)

        if angleFromXAxis <= tolerance || angleFromXAxis >= 180 - tolerance {
            return InferredConstraint(constraint: .horizontal(entityID), glyphLocation: midpoint)
        }
        if abs(angleFromXAxis - 90) <= tolerance {
            return InferredConstraint(constraint: .vertical(entityID), glyphLocation: midpoint)
        }
        return nil
    }

    // MARK: - Parallel (SS5.4: "line within 3deg of another line's direction")

    private static func parallelInferences(
        p1: SketchPointID, p2: SketchPointID, entityID: SketchEntityID,
        in sketch: Sketch, angleToleranceDegrees: Double
    ) -> [InferredConstraint] {
        guard let a = sketch.points[p1], let b = sketch.points[p2] else { return [] }
        let newDirection = direction(from: a, to: b)
        guard let newDirection else { return [] }

        var results: [InferredConstraint] = []
        for (otherID, otherEntity) in sketch.entities {
            guard otherID != entityID, case .line(let op1, let op2) = otherEntity,
                  let oa = sketch.points[op1], let ob = sketch.points[op2],
                  let otherDirection = direction(from: oa, to: ob)
            else { continue }

            let deviation = angleBetween(newDirection, otherDirection)
            if deviation <= angleToleranceDegrees {
                let midpoint = Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                results.append(InferredConstraint(constraint: .parallel(entityID, otherID), glyphLocation: midpoint))
            }
        }
        return results
    }

    // MARK: - Tangent (SS5.4: "arc endpoint meeting a line")

    /// A brand-new line's endpoint landing near an existing arc's
    /// perimeter -- the arc doesn't expose stored start/end points (SS5.1:
    /// derived, not stored; see `SketchEntity.arc`), so "meeting" is
    /// approximated as the line endpoint sitting within `snapRadius` of the
    /// arc's circle at all (v1 doesn't restrict to within the arc's angular
    /// span -- close enough for an inference hint the user can reject).
    private static func tangentInferences(
        lineP1: SketchPointID, lineP2: SketchPointID, lineID: SketchEntityID,
        in sketch: Sketch, snapRadius: Double
    ) -> [InferredConstraint] {
        var results: [InferredConstraint] = []
        for (otherID, otherEntity) in sketch.entities {
            guard case .arc(let center, let radius, _, _) = otherEntity, let c = sketch.points[center] else { continue }
            for endpoint in [lineP1, lineP2] {
                guard let p = sketch.points[endpoint] else { continue }
                if abs(p.distance(to: c) - radius) <= snapRadius {
                    results.append(InferredConstraint(constraint: .tangent(lineID, otherID), glyphLocation: p))
                }
            }
        }
        return results
    }

    // MARK: - Helpers

    private static func direction(from a: Point2, to b: Point2) -> Point2? {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 1e-9 else { return nil }
        return Point2(x: dx / length, y: dy / length)
    }

    /// Smallest angle (degrees, [0, 90]) between two directions treated as
    /// undirected lines -- parallel either forward or reversed.
    private static func angleBetween(_ u: Point2, _ v: Point2) -> Double {
        let dot = max(-1, min(1, u.x * v.x + u.y * v.y))
        let angle = acos(abs(dot)) * 180 / .pi
        return angle
    }
}
