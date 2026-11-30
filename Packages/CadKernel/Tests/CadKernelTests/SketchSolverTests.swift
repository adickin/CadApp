import XCTest
@testable import CadKernel

/// planegcs solve, exercised through `SketchSolver` -- headless, no device/
/// simulator needed (same pattern as every other Phase 1-3 validation
/// gate). Fixtures use known, deliberately-off-target seed positions so a
/// passing test proves the solver actually moved the geometry to satisfy
/// the constraints, not that the seed already happened to be correct.
final class SketchSolverTests: XCTestCase {
    func testRectangleWithDistanceConstraintsSolvesToExpectedCorners() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        // Seed positions are deliberately not a rectangle -- the solver has
        // to move them there via horizontal/vertical + distance constraints.
        let p0 = sketch.addPoint(Point2(x: 0.1, y: 0.2))
        let p1 = sketch.addPoint(Point2(x: 19, y: -0.3))
        let p2 = sketch.addPoint(Point2(x: 20.4, y: 9.6))
        let p3 = sketch.addPoint(Point2(x: 0.4, y: 10.1))

        let bottom = sketch.addEntity(.line(p1: p0, p2: p1))
        let right = sketch.addEntity(.line(p1: p1, p2: p2))
        let top = sketch.addEntity(.line(p1: p2, p2: p3))
        let left = sketch.addEntity(.line(p1: p3, p2: p0))

        sketch.addConstraint(.horizontal(bottom))
        sketch.addConstraint(.vertical(right))
        sketch.addConstraint(.horizontal(top))
        sketch.addConstraint(.vertical(left))
        sketch.addConstraint(.distance(.point(p0), .point(p1), 20))
        sketch.addConstraint(.distance(.point(p1), .point(p2), 10))
        // horizontal/vertical + these two distances fully determine shape
        // and size; absolute position/rotation is left free (v1's
        // constraint set has no "fix point" primitive), so this asserts
        // edge lengths and right angles, not absolute coordinates.

        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(solved.status, .success)

        let a = try XCTUnwrap(solved.points[p0])
        let b = try XCTUnwrap(solved.points[p1])
        let c = try XCTUnwrap(solved.points[p2])
        let d = try XCTUnwrap(solved.points[p3])

        XCTAssertEqual(a.distance(to: b), 20, accuracy: 1e-6)
        XCTAssertEqual(b.distance(to: c), 10, accuracy: 1e-6)
        XCTAssertEqual(c.distance(to: d), 20, accuracy: 1e-6)
        XCTAssertEqual(d.distance(to: a), 10, accuracy: 1e-6)

        // Horizontal/vertical: bottom/top edges have equal y at their two
        // endpoints, left/right edges have equal x.
        XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
        XCTAssertEqual(c.y, d.y, accuracy: 1e-6)
        XCTAssertEqual(b.x, c.x, accuracy: 1e-6)
        XCTAssertEqual(d.x, a.x, accuracy: 1e-6)
    }

    func testRectangleConstructionHelperProducesAValidRectangle() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 40, height: 30)

        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(solved.status, .success)
        // Seeded exactly as an already-valid rectangle -- the solver should
        // leave it essentially unchanged (near-zero residual movement).
        for (id, point) in sketch.points {
            let solvedPoint = try XCTUnwrap(solved.points[id])
            XCTAssertEqual(point.x, solvedPoint.x, accuracy: 1e-6)
            XCTAssertEqual(point.y, solvedPoint.y, accuracy: 1e-6)
        }
    }

    func testEqualRadiusConstraintMatchesTwoCircles() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let c1 = sketch.addPoint(Point2(x: 0, y: 0))
        let c2 = sketch.addPoint(Point2(x: 50, y: 0))
        let circle1 = sketch.addEntity(.circle(center: c1, radius: 5))
        let circle2 = sketch.addEntity(.circle(center: c2, radius: 12)) // deliberately different

        sketch.addConstraint(.equalRadius(circle1, circle2))
        sketch.addConstraint(.radius(circle1, 8))

        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(solved.status, .success)
        XCTAssertEqual(try XCTUnwrap(solved.radii[circle1]), 8, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(solved.radii[circle2]), 8, accuracy: 1e-6)
    }

    func testLineTangentToArcConstraintConverges() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let center = sketch.addPoint(Point2(x: 0, y: 0))
        let arc = sketch.addEntity(.arc(center: center, radius: 10, startAngle: 0, endAngle: .pi / 2))

        // A vertical-ish line seeded a bit off from the true tangent
        // position (x = 10, the arc's radius) that the solver must move.
        let lp1 = sketch.addPoint(Point2(x: 8, y: -5))
        let lp2 = sketch.addPoint(Point2(x: 12, y: 5))
        let line = sketch.addEntity(.line(p1: lp1, p2: lp2))

        sketch.addConstraint(.vertical(line))
        sketch.addConstraint(.tangent(line, arc))

        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(solved.status, .success)
        let p1 = try XCTUnwrap(solved.points[lp1])
        let p2 = try XCTUnwrap(solved.points[lp2])
        let solvedCenter = try XCTUnwrap(solved.points[center])
        let solvedRadius = try XCTUnwrap(solved.radii[arc])

        // Nothing pins the arc's center in place, so it's free to drift
        // slightly under solving -- assert the actual tangency condition
        // against the *solved* center/radius rather than a hardcoded
        // position: a vertical line is tangent to a circle iff its (equal)
        // x sits exactly `radius` from the center's x.
        XCTAssertEqual(p1.x, p2.x, accuracy: 1e-6, "constrained vertical")
        XCTAssertEqual(abs(p1.x - solvedCenter.x), solvedRadius, accuracy: 1e-4)
    }

    func testUnsatisfiableConstraintsThrow() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let p0 = sketch.addPoint(Point2(x: 0, y: 0))
        let p1 = sketch.addPoint(Point2(x: 10, y: 0))
        let line = sketch.addEntity(.line(p1: p0, p2: p1))

        // Contradictory: the same line can't be both exactly 10mm and
        // exactly 20mm long at once.
        sketch.addConstraint(.distance(.point(p0), .point(p1), 10))
        sketch.addConstraint(.distance(.point(p0), .point(p1), 20))
        _ = line

        XCTAssertThrowsError(try SketchSolver.solve(sketch)) { error in
            guard let solverError = error as? SketchSolverError else {
                XCTFail("expected SketchSolverError, got \(error)")
                return
            }
            if case .solveFailed = solverError {
                // expected
            } else {
                XCTFail("expected .solveFailed, got \(solverError)")
            }
        }
    }
}

/// HANDOFF 6.3: solving while a point is dragged.
final class SketchDragSolveTests: XCTestCase {
    /// A rectangle's corner dragged: the corner follows the finger and the
    /// rectangle stays a rectangle -- its neighbours move with it.
    func testADraggedCornerKeepsTheRectangleSquare() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let lines = SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)
        let corner = try XCTUnwrap(sketch.points.first { $0.value == Point2(x: 10, y: 10) }?.key)
        let solved = try SketchSolver.solve(sketch, dragging: [corner: Point2(x: 15, y: 14)])
        let p = try XCTUnwrap(solved.points[corner])
        XCTAssertEqual(p.x, 15, accuracy: 1e-6)
        XCTAssertEqual(p.y, 14, accuracy: 1e-6)
        for line in lines {
            guard case .line(let a, let b)? = sketch.entities[line], let pa = solved.points[a], let pb = solved.points[b] else {
                return XCTFail("a side")
            }
            XCTAssertTrue(abs(pa.x - pb.x) < 1e-6 || abs(pa.y - pb.y) < 1e-6, "every side still horizontal or vertical")
        }
        let xs = Set(solved.points.values.map { ($0.x * 1e6).rounded() }), ys = Set(solved.points.values.map { ($0.y * 1e6).rounded() })
        XCTAssertEqual(xs.count, 2, "two x positions: a rectangle")
        XCTAssertEqual(ys.count, 2)
    }

    /// The finger can't pull a point past what holds it: a fixed point stays.
    func testAFixedPointDoesNotFollow() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let p = sketch.addPoint(Point2(x: 3, y: 4))
        sketch.addConstraint(.fixed(p))
        let solved = try SketchSolver.solve(sketch, dragging: [p: Point2(x: 9, y: 9)])
        XCTAssertEqual(solved.points[p]?.x ?? 0, 3, accuracy: 1e-6)
        XCTAssertEqual(solved.points[p]?.y ?? 0, 4, accuracy: 1e-6)
    }
}

/// HANDOFF 6.4.4: the solver names what's wrong, and solves the same way
/// whatever order the sketch's dictionaries come in.
final class SketchDiagnosisTests: XCTestCase {
    func testConflictingConstraintsAreNamed() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let p0 = sketch.addPoint(Point2(x: 0, y: 0)), p1 = sketch.addPoint(Point2(x: 10, y: 0))
        _ = sketch.addEntity(.line(p1: p0, p2: p1))
        let ten = sketch.addConstraint(.distance(.point(p0), .point(p1), 10))
        let twenty = sketch.addConstraint(.distance(.point(p0), .point(p1), 20))
        XCTAssertThrowsError(try SketchSolver.solve(sketch)) { error in
            let conflicting = (error as? SketchSolverError)?.conflicting ?? []
            XCTAssertFalse(conflicting.isEmpty, "the solver says which")
            XCTAssertTrue(conflicting.isSubset(of: [ten, twenty]), "and it's one of the two lengths: \(conflicting)")
        }
    }

    func testRedundantConstraintsAreNamedAndStillSolve() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let lines = SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 5)
        // A rectangle's opposite sides are already parallel.
        sketch.addConstraint(.parallel(lines[0], lines[2]))
        let solved = try SketchSolver.solve(sketch)
        XCTAssertFalse(solved.redundant.isEmpty, "the extra parallel (or what implies it) is named redundant")
        XCTAssertTrue(solved.conflicting.isEmpty, "redundant isn't conflicting: it solved")
    }

    /// A fixed, fully dimensioned rectangle has nothing left free.
    func testFullyConstrained() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let lines = SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 5)
        XCTAssertFalse(try SketchSolver.solve(sketch).isFullyConstrained, "free to move and resize")
        guard case .line(let a, let b)? = sketch.entities[lines[0]], case .line(_, let c)? = sketch.entities[lines[1]] else {
            return XCTFail("sides")
        }
        sketch.addConstraint(.fixed(a))
        sketch.addConstraint(.distance(.point(a), .point(b), 10))
        sketch.addConstraint(.distance(.point(b), .point(c), 5))
        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(solved.dof, 0)
        XCTAssertTrue(solved.isFullyConstrained)
    }

    /// The same sketch solves to the same place however its dictionaries
    /// iterate: an under-constrained line with a length moves the same way.
    func testSolvingIsDeterministic() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let a = sketch.addPoint(Point2(x: 0, y: 0)), b = sketch.addPoint(Point2(x: 10, y: 3))
        _ = sketch.addEntity(.line(p1: a, p2: b))
        sketch.addConstraint(.distance(.point(a), .point(b), 20))
        let first = try SketchSolver.solve(sketch)
        for _ in 0..<10 {
            // A copy through JSON rebuilds the dictionaries, in a new order.
            let copy = try JSONDecoder().decode(Sketch.self, from: try JSONEncoder().encode(sketch))
            let again = try SketchSolver.solve(copy)
            for (id, p) in first.points {
                XCTAssertEqual(again.points[id]?.x ?? .nan, p.x, accuracy: 1e-9)
                XCTAssertEqual(again.points[id]?.y ?? .nan, p.y, accuracy: 1e-9)
            }
        }
    }
}

