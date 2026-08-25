import XCTest
@testable import CadKernel

/// SS5.4's four inference rules, tested against fixed-position fixtures --
/// pure geometry, no solve involved (SketchInference never touches
/// SketchSolver/planegcs).
final class SketchInferenceTests: XCTestCase {
    // MARK: - Coincident

    func testEndpointWithinSnapRadiusInfersCoincident() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let existing = sketch.addPoint(Point2(x: 10, y: 10))

        let newP1 = sketch.addPoint(Point2(x: 10.5, y: 10.3)) // within radius 2
        let newP2 = sketch.addPoint(Point2(x: 50, y: 50))
        let newLine = SketchEntity.line(p1: newP1, p2: newP2)
        let newID = SketchEntityID()

        let results = SketchInference.inferConstraints(for: newLine, newEntityID: newID, in: sketch)
        XCTAssertTrue(results.contains { $0.constraint == .coincident(.point(newP1), .point(existing)) })
    }

    func testEndpointOutsideSnapRadiusDoesNotInferCoincident() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let existing = sketch.addPoint(Point2(x: 10, y: 10))
        let newP1 = sketch.addPoint(Point2(x: 15, y: 15)) // ~7mm away, outside default radius
        let newP2 = sketch.addPoint(Point2(x: 50, y: 50))
        let newLine = SketchEntity.line(p1: newP1, p2: newP2)

        let results = SketchInference.inferConstraints(for: newLine, newEntityID: SketchEntityID(), in: sketch)
        XCTAssertFalse(results.contains { if case .coincident = $0.constraint { return true }; return false })
        _ = existing
    }

    // MARK: - Horizontal/vertical

    func testLineWithinToleranceOfXAxisInfersHorizontal() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let p1 = sketch.addPoint(Point2(x: 0, y: 0))
        let p2 = sketch.addPoint(Point2(x: 100, y: 2)) // ~1.15deg off horizontal
        let line = SketchEntity.line(p1: p1, p2: p2)

        let results = SketchInference.inferConstraints(for: line, newEntityID: SketchEntityID(), in: sketch)
        XCTAssertTrue(results.contains { if case .horizontal = $0.constraint { return true }; return false })
    }

    func testLineWithinToleranceOfYAxisInfersVertical() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let p1 = sketch.addPoint(Point2(x: 0, y: 0))
        let p2 = sketch.addPoint(Point2(x: 2, y: 100)) // ~1.15deg off vertical
        let line = SketchEntity.line(p1: p1, p2: p2)

        let results = SketchInference.inferConstraints(for: line, newEntityID: SketchEntityID(), in: sketch)
        XCTAssertTrue(results.contains { if case .vertical = $0.constraint { return true }; return false })
    }

    func testLineOutsideToleranceInfersNeitherHorizontalNorVertical() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let p1 = sketch.addPoint(Point2(x: 0, y: 0))
        let p2 = sketch.addPoint(Point2(x: 100, y: 20)) // ~11.3deg off horizontal -- outside 3deg tolerance
        let line = SketchEntity.line(p1: p1, p2: p2)

        let results = SketchInference.inferConstraints(for: line, newEntityID: SketchEntityID(), in: sketch)
        XCTAssertFalse(results.contains { if case .horizontal = $0.constraint { return true }; return false })
        XCTAssertFalse(results.contains { if case .vertical = $0.constraint { return true }; return false })
    }

    // MARK: - Parallel

    func testLineWithinToleranceOfAnotherLineInfersParallel() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let a1 = sketch.addPoint(Point2(x: 0, y: 0))
        let a2 = sketch.addPoint(Point2(x: 40, y: 30)) // an off-axis reference line (slope != 0/inf)
        let existingID = sketch.addEntity(.line(p1: a1, p2: a2))

        let b1 = sketch.addPoint(Point2(x: 100, y: 0))
        let b2 = sketch.addPoint(Point2(x: 139, y: 29.3)) // nearly the same direction as a1->a2
        let newLine = SketchEntity.line(p1: b1, p2: b2)

        let results = SketchInference.inferConstraints(for: newLine, newEntityID: SketchEntityID(), in: sketch)
        XCTAssertTrue(results.contains {
            if case .parallel(_, let other) = $0.constraint { return other == existingID }
            return false
        })
    }

    func testNonParallelLineDoesNotInferParallel() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let a1 = sketch.addPoint(Point2(x: 0, y: 0))
        let a2 = sketch.addPoint(Point2(x: 40, y: 0)) // horizontal reference
        _ = sketch.addEntity(.line(p1: a1, p2: a2))

        let b1 = sketch.addPoint(Point2(x: 100, y: 0))
        let b2 = sketch.addPoint(Point2(x: 100, y: 40)) // perpendicular, not parallel
        let newLine = SketchEntity.line(p1: b1, p2: b2)

        let results = SketchInference.inferConstraints(for: newLine, newEntityID: SketchEntityID(), in: sketch)
        XCTAssertFalse(results.contains { if case .parallel = $0.constraint { return true }; return false })
    }

    // MARK: - Tangent

    func testLineEndpointNearArcInfersTangent() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let center = sketch.addPoint(Point2(x: 0, y: 0))
        let arcID = sketch.addEntity(.arc(center: center, radius: 10, startAngle: 0, endAngle: .pi / 2))

        // Line endpoint landing right on the arc's circle (distance 10 from
        // center), well within the default snap radius.
        let lp1 = sketch.addPoint(Point2(x: 10.2, y: 0.1))
        let lp2 = sketch.addPoint(Point2(x: 30, y: 30))
        let newLine = SketchEntity.line(p1: lp1, p2: lp2)

        let results = SketchInference.inferConstraints(for: newLine, newEntityID: SketchEntityID(), in: sketch)
        XCTAssertTrue(results.contains {
            if case .tangent(_, let arc) = $0.constraint { return arc == arcID }
            return false
        })
    }

    func testLineFarFromArcDoesNotInferTangent() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let center = sketch.addPoint(Point2(x: 0, y: 0))
        _ = sketch.addEntity(.arc(center: center, radius: 10, startAngle: 0, endAngle: .pi / 2))

        let lp1 = sketch.addPoint(Point2(x: 100, y: 100))
        let lp2 = sketch.addPoint(Point2(x: 200, y: 200))
        let newLine = SketchEntity.line(p1: lp1, p2: lp2)

        let results = SketchInference.inferConstraints(for: newLine, newEntityID: SketchEntityID(), in: sketch)
        XCTAssertFalse(results.contains { if case .tangent = $0.constraint { return true }; return false })
    }
}
