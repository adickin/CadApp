import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U4: the new solver constraints (point-line distance,
/// tangency with full circles) and constraint glyph placement.
final class SketchU4Tests: XCTestCase {
    private func twoLines(_ sketch: inout Sketch) -> (SketchEntityID, SketchEntityID, SketchPointID) {
        let a1 = sketch.addPoint(Point2(x: 0, y: 0)), a2 = sketch.addPoint(Point2(x: 10, y: 0))
        let b1 = sketch.addPoint(Point2(x: 0, y: 4)), b2 = sketch.addPoint(Point2(x: 10, y: 4.5))
        let l1 = sketch.addEntity(.line(p1: a1, p2: a2))
        let l2 = sketch.addEntity(.line(p1: b1, p2: b2))
        return (l1, l2, b1)
    }

    func testParallelLinesDistance() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let (l1, l2, b1) = twoLines(&sketch)
        sketch.addConstraint(.horizontal(l1))
        sketch.addConstraint(.parallel(l1, l2))
        sketch.addConstraint(.pointLineDistance(.point(b1), l1, 7))
        let solved = try SketchSolver.solve(sketch)
        guard case .line(let p1, let p2) = sketch.entities[l2]! else { return XCTFail() }
        XCTAssertEqual(solved.points[p1]!.y - solved.points[sketch.entities[l1].flatMap { if case .line(let a, _) = $0 { return a } else { return nil } }!]!.y,
                       7, accuracy: 1e-6)
        XCTAssertEqual(solved.points[p1]!.y, solved.points[p2]!.y, accuracy: 1e-6, "still parallel to the horizontal line")
    }

    func testLineTangentToACircle() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let c = sketch.addPoint(Point2(x: 0, y: 0))
        let circle = sketch.addEntity(.circle(center: c, radius: 3))
        let p1 = sketch.addPoint(Point2(x: -10, y: 4)), p2 = sketch.addPoint(Point2(x: 10, y: 4))
        let line = sketch.addEntity(.line(p1: p1, p2: p2))
        sketch.addConstraint(.horizontal(line))
        sketch.addConstraint(.radius(circle, 3))
        sketch.addConstraint(.tangent(line, circle))
        let solved = try SketchSolver.solve(sketch)
        let centre = solved.points[c]!
        XCTAssertEqual(abs(solved.points[p1]!.y - centre.y), 3, accuracy: 1e-6, "the line touches the circle")
    }

    func testTwoCirclesTangent() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let c1 = sketch.addPoint(Point2(x: 0, y: 0)), c2 = sketch.addPoint(Point2(x: 9, y: 0))
        let a = sketch.addEntity(.circle(center: c1, radius: 2))
        let b = sketch.addEntity(.circle(center: c2, radius: 3))
        sketch.addConstraint(.radius(a, 2))
        sketch.addConstraint(.radius(b, 3))
        sketch.addConstraint(.tangent(a, b))
        let solved = try SketchSolver.solve(sketch)
        let d = solved.points[c1]!.distance(to: solved.points[c2]!)
        XCTAssertTrue(abs(d - 5) < 1e-5 || abs(d - 1) < 1e-5, "externally or internally tangent, got \(d)")
    }

    func testRemovingALineDropsItsPointLineDistance() {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let (l1, l2, b1) = twoLines(&sketch)
        sketch.addConstraint(.pointLineDistance(.point(b1), l1, 4))
        sketch.removeEntities([l1])
        XCTAssertTrue(sketch.constraints.isEmpty)
        XCTAssertNotNil(sketch.entities[l2])
    }

    func testGlyphsMarkEachConstrainedEntityAndStack() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let (l1, l2, _) = twoLines(&sketch)
        let h = sketch.addConstraint(.horizontal(l1))
        let par = sketch.addConstraint(.parallel(l1, l2))
        sketch.addConstraint(.distance(.point(SketchPointID()), .point(SketchPointID()), 3)) // a dimension: no glyph
        let solved = try SketchSolver.solve(SketchSolverTestsHelper.withoutBogusDistances(sketch))
        let glyphs = ConstraintGlyphs.glyphs(in: sketch, solved: solved, offset: 1)
        XCTAssertEqual(glyphs.filter { $0.constraint == par }.count, 2, "parallel marks both lines")
        XCTAssertEqual(glyphs.filter { $0.constraint == h }.map(\.symbol), [.horizontal])
        let onL1 = glyphs.filter { $0.constraint == h || ($0.constraint == par && $0.location.y < 2) }
        XCTAssertEqual(onL1.count, 2)
        XCTAssertGreaterThan(onL1[0].location.distance(to: onL1[1].location), 1, "two glyphs on one line don't overlap")
        _ = l2
    }

    func testCoincidentCentresAreConcentric() {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let c1 = sketch.addPoint(.zero), c2 = sketch.addPoint(Point2(x: 1, y: 0))
        sketch.addEntity(.circle(center: c1, radius: 2))
        sketch.addEntity(.circle(center: c2, radius: 3))
        let p = sketch.addPoint(Point2(x: 5, y: 5))
        XCTAssertEqual(ConstraintGlyphs.symbol(for: .coincident(.point(c1), .point(c2)), in: sketch), .concentric)
        XCTAssertEqual(ConstraintGlyphs.symbol(for: .coincident(.point(c1), .point(p)), in: sketch), .coincident)
        XCTAssertNil(ConstraintGlyphs.symbol(for: .radius(SketchEntityID(), 2), in: sketch))
    }
}

/// Test-only: a sketch minus distance constraints between points it doesn't have.
enum SketchSolverTestsHelper {
    static func withoutBogusDistances(_ sketch: Sketch) -> Sketch {
        var s = sketch
        s.constraints = s.constraints.filter { _, c in
            if case .distance(.point(let a), .point(let b), _) = c { return s.points[a] != nil && s.points[b] != nil }
            return true
        }
        return s
    }
}
