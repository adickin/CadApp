import XCTest
@testable import CadKernel

/// Adam: "draw a box. then i want a groove in the box from top to bottom.
/// if I sketch on the top face of the box, I cant align using a constraint
/// to say this line should be exactly where the edge of the box is."
/// The box's edges come into a face sketch as fixed lines; Collinear puts a
/// drawn line on one.
final class SketchCollinearTests: XCTestCase {
    /// A fixed line, as a face sketch's projected edge is: y = 0, x 0...40.
    private func edge(in sketch: inout Sketch) -> SketchEntityID {
        let a = sketch.addPoint(Point2(x: 0, y: 0)), b = sketch.addPoint(Point2(x: 40, y: 0))
        sketch.addConstraint(.fixed(a)); sketch.addConstraint(.fixed(b))
        return sketch.addEntity(.line(p1: a, p2: b))
    }

    func testALineGoesOntoAFixedEdge() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let edge = edge(in: &sketch)
        let p = sketch.addPoint(Point2(x: 10, y: 1.3)), q = sketch.addPoint(Point2(x: 25, y: 2.1))
        let line = sketch.addEntity(.line(p1: p, p2: q))
        sketch.addConstraint(.collinear(line, edge))
        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(try XCTUnwrap(solved.points[p]).y, 0, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(solved.points[q]).y, 0, accuracy: 1e-7)
        XCTAssertEqual(solved.points[sketch.entities[edge].flatMap { if case .line(let a, _) = $0 { a } else { nil } }!]?.x ?? -1, 0, accuracy: 1e-9,
                       "the edge didn't move")
    }

    /// Either order: the edge first, the line second, the same result.
    func testTheOrderDoesNotMatter() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let edge = edge(in: &sketch)
        let p = sketch.addPoint(Point2(x: 10, y: -1.5)), q = sketch.addPoint(Point2(x: 25, y: -0.4))
        let line = sketch.addEntity(.line(p1: p, p2: q))
        sketch.addConstraint(.collinear(edge, line))
        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(try XCTUnwrap(solved.points[p]).y, 0, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(solved.points[q]).y, 0, accuracy: 1e-7)
    }

    /// The groove: a rectangle across the face, its near side on the edge.
    /// That side is already horizontal (redundant with Collinear), and the
    /// rectangle keeps its size -- it slides, it doesn't stretch.
    func testARectanglesSideOnTheEdgeKeepsItsShape() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let edge = edge(in: &sketch)
        let sides = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 15, y: 1.2), width: 6, height: 20)
        let before = try SketchSolver.solve(sketch)
        let bottom = try XCTUnwrap(sides.first { id in
            guard case .line(let a, let b)? = sketch.entities[id], let pa = before.points[a], let pb = before.points[b] else { return false }
            return abs(pa.y - 1.2) < 1e-6 && abs(pb.y - 1.2) < 1e-6
        })
        XCTAssertTrue(SketchCollinear.apply(bottom, edge, in: &sketch, solved: before))
        let solved = try SketchSolver.solve(sketch)
        guard case .line(let a, let b)? = sketch.entities[bottom] else { return XCTFail() }
        XCTAssertEqual(try XCTUnwrap(solved.points[a]).y, 0, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(solved.points[b]).y, 0, accuracy: 1e-7)
        XCTAssertTrue(solved.conflicting.isEmpty)
        let ys = sides.flatMap { id -> [Double] in
            guard case .line(let a, let b)? = sketch.entities[id] else { return [] }
            return [solved.points[a]!.y, solved.points[b]!.y]
        }
        XCTAssertEqual(ys.max()! - ys.min()!, 20, accuracy: 1e-6, "still 20 tall")
    }

    /// The edge tapped first: it's held, so the rectangle still comes to it.
    func testAHeldEdgeTappedFirstStays() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let edge = edge(in: &sketch)
        let sides = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 15, y: 1.2), width: 6, height: 20)
        let bottom = sides[0]
        guard case .line(let a, let b)? = sketch.entities[bottom] else { return XCTFail() }
        XCTAssertEqual(sketch.points[a]?.y ?? -1, 1.2, accuracy: 1e-9, "the helper's first side is the bottom")
        XCTAssertTrue(SketchCollinear.apply(edge, bottom, in: &sketch, solved: nil))
        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(try XCTUnwrap(solved.points[a]).y, 0, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(solved.points[b]).y, 0, accuracy: 1e-7)
        XCTAssertEqual(SketchCollinear.shape(of: bottom, in: sketch).count, 4, "the whole rectangle")
    }

    /// Both ends of a rectangle onto two edges: the second doesn't drag the
    /// first off its edge -- the rectangle stretches between them.
    func testBothEndsOnTwoEdges() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let front = edge(in: &sketch)
        let c = sketch.addPoint(Point2(x: 0, y: 30)), d = sketch.addPoint(Point2(x: 40, y: 30))
        sketch.addConstraint(.fixed(c)); sketch.addConstraint(.fixed(d))
        let back = sketch.addEntity(.line(p1: c, p2: d))
        let sides = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 17, y: 4), width: 6, height: 22)
        XCTAssertTrue(SketchCollinear.apply(sides[0], front, in: &sketch, solved: nil))
        XCTAssertTrue(SketchCollinear.isTied(SketchCollinear.shape(of: sides[0], in: sketch), in: sketch), "on the front edge now")
        let once = try SketchSolver.solve(sketch)
        XCTAssertTrue(SketchCollinear.apply(sides[2], back, in: &sketch, solved: once))
        let solved = try SketchSolver.solve(sketch)
        for (side, y) in [(sides[0], 0.0), (sides[2], 30.0)] {
            guard case .line(let a, let b)? = sketch.entities[side] else { return XCTFail() }
            XCTAssertEqual(solved.points[a]!.y, y, accuracy: 1e-7)
            XCTAssertEqual(solved.points[b]!.y, y, accuracy: 1e-7)
        }
        guard case .line(let a, let b)? = sketch.entities[sides[0]] else { return XCTFail() }
        XCTAssertEqual(abs(solved.points[a]!.x - solved.points[b]!.x), 6, accuracy: 1e-6, "still 6 wide")
    }

    /// Only lines.
    func testACircleIsNotALine() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let edge = edge(in: &sketch)
        let c = sketch.addPoint(Point2(x: 5, y: 5))
        let circle = sketch.addEntity(.circle(center: c, radius: 2))
        XCTAssertFalse(SketchCollinear.apply(circle, edge, in: &sketch, solved: nil))
        XCTAssertFalse(sketch.constraints.values.contains { if case .collinear = $0 { true } else { false } })
    }

    /// Lines that cross can't be one line; held fixed, both, it's a conflict.
    /// planegcs sometimes calls this "Converged" (its least-squares best),
    /// having moved the held points -- it used to be taken as solved, one
    /// run in four (by the ids' order), with the box's edges moved.
    func testTwoFixedCrossingEdgesConflict() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let a = edge(in: &sketch)
        let p = sketch.addPoint(Point2(x: 0, y: 0)), q = sketch.addPoint(Point2(x: 0, y: 30))
        sketch.addConstraint(.fixed(p)); sketch.addConstraint(.fixed(q))
        let b = sketch.addEntity(.line(p1: p, p2: q))
        sketch.addConstraint(.collinear(a, b))
        for _ in 0..<12 { // ids are random, and so the order planegcs sees: try a few
            var again = sketch
            again.constraints = Dictionary(uniqueKeysWithValues: sketch.constraints.values.map { (SketchConstraintID(), $0) })
            XCTAssertThrowsError(try SketchSolver.solve(again)) { error in
                XCTAssertFalse((error as? SketchSolverError)?.conflicting.isEmpty ?? true, "and says what conflicts")
            }
        }
    }

    func testItSavesAndLoads() throws {
        let c = SketchConstraint.collinear(SketchEntityID(), SketchEntityID())
        XCTAssertEqual(try JSONDecoder().decode(SketchConstraint.self, from: JSONEncoder().encode(c)), c)
    }
}
