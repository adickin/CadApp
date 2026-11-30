import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U9: trim, offset into entities, polygon, points,
/// construction geometry, fixed and point-on constraints, suppression.
final class SketchToolsTests: XCTestCase {
    private func p(_ x: Double, _ y: Double) -> Point2 { Point2(x: x, y: y) }

    private func line(_ s: inout Sketch, _ a: Point2, _ b: Point2) -> SketchEntityID {
        s.addEntity(.line(p1: s.addPoint(a), p2: s.addPoint(b)))
    }

    private func ends(_ id: SketchEntityID, _ s: Sketch, _ solved: SolvedSketch) -> (Point2, Point2)? {
        guard case .line(let a, let b)? = s.entities[id], let pa = solved.points[a], let pb = solved.points[b] else { return nil }
        return (pa, pb)
    }

    // MARK: Trim

    func testTrimTheMiddleOfACrossedLineLeavesTwoPieces() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let h = line(&s, p(0, 0), p(30, 0))
        _ = line(&s, p(10, -5), p(10, 5))
        _ = line(&s, p(20, -5), p(20, 5))
        let solved = try SketchSolver.solve(s)
        XCTAssertTrue(SketchTrim.trim(h, at: p(15, 0), in: &s, solved: solved))
        let after = try SketchSolver.solve(s)
        XCTAssertEqual(s.entities.count, 4)
        let horizontals = s.entities.keys.compactMap { ends($0, s, after) }.filter { abs($0.0.y) < 1e-6 && abs($0.1.y) < 1e-6 }
        let spans = horizontals.map { [min($0.0.x, $0.1.x), max($0.0.x, $0.1.x)] }.sorted { $0[0] < $1[0] }
        XCTAssertEqual(spans.count, 2)
        XCTAssertEqual(spans[0][1], 10, accuracy: 1e-6)
        XCTAssertEqual(spans[1][0], 20, accuracy: 1e-6)
        XCTAssertEqual(s.constraints.values.filter { if case .pointOnEntity = $0 { true } else { false } }.count, 2,
                       "each new end held on its cutter")
    }

    func testTrimAnEndPiece() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let h = line(&s, p(0, 0), p(30, 0))
        _ = line(&s, p(10, -5), p(10, 5))
        XCTAssertTrue(SketchTrim.trim(h, at: p(3, 0), in: &s, solved: try SketchSolver.solve(s)))
        let (a, b) = try XCTUnwrap(ends(h, s, try SketchSolver.solve(s)))
        XCTAssertEqual(min(a.x, b.x), 10, accuracy: 1e-6)
        XCTAssertEqual(max(a.x, b.x), 30, accuracy: 1e-6)
        XCTAssertEqual(s.points.count, 4, "the cut-off end point went with it")
    }

    func testTrimWithNothingCrossingDeletes() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let h = line(&s, p(0, 0), p(30, 0))
        XCTAssertTrue(SketchTrim.trim(h, at: p(3, 0), in: &s, solved: try SketchSolver.solve(s)))
        XCTAssertTrue(s.entities.isEmpty)
    }

    func testTrimACircleLeavesAnArc() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let c = s.addEntity(.circle(center: s.addPoint(p(0, 0)), radius: 10))
        _ = line(&s, p(-20, 0), p(20, 0))
        XCTAssertTrue(SketchTrim.trim(c, at: p(0, -10), in: &s, solved: try SketchSolver.solve(s)))
        guard case .arc(_, _, let start, let end)? = s.entities[c] else { return XCTFail("\(String(describing: s.entities[c]))") }
        XCTAssertEqual(SketchGeometry.ccwSweep(from: start, to: end), .pi, accuracy: 1e-6)
        XCTAssertTrue(SketchGeometry.onArc(.pi / 2, start: start, end: end), "the top half stays")
        let solved = try SketchSolver.solve(s)
        XCTAssertEqual(try XCTUnwrap(solved.radii[c]), 10, accuracy: 1e-6)
    }

    /// Two overlapping squares trimmed to their union: one closed region.
    func testTrimmingOverlappingSquaresToTheirOutline() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let a = SketchConstructionHelpers.rectangle(in: &s, corner: p(0, 0), width: 20, height: 20)
        let b = SketchConstructionHelpers.rectangle(in: &s, corner: p(10, 10), width: 20, height: 20)
        // a = [bottom, right, top, left]; b likewise.
        SketchTrim.trim(a[1], at: p(20, 15), in: &s, solved: try SketchSolver.solve(s)) // A's right, inside B
        SketchTrim.trim(a[2], at: p(15, 20), in: &s, solved: try SketchSolver.solve(s)) // A's top, inside B
        SketchTrim.trim(b[0], at: p(15, 10), in: &s, solved: try SketchSolver.solve(s)) // B's bottom, inside A
        SketchTrim.trim(b[3], at: p(10, 15), in: &s, solved: try SketchSolver.solve(s)) // B's left, inside A
        let solved = try SketchSolver.solve(s)
        let regions = try SketchProfileBuilder.buildRegions(sketch: s, solved: solved)
        XCTAssertEqual(regions.count, 1)
        // Area of the union: 400 + 400 - 100.
        let poly = SketchProfileBuilder.flattened(regions[0])
        var area = 0.0
        for i in poly.indices { let q = poly[(i + 1) % poly.count]; area += poly[i].x * q.y - q.x * poly[i].y }
        XCTAssertEqual(abs(area) / 2, 700, accuracy: 1e-6)
    }

    // MARK: Offset into entities

    func testOffsetASquareIntoEntitiesMakesARegion() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let pieces = try SketchGeometry.offset([
            .line(from: p(0, 0), to: p(10, 0)), .line(from: p(10, 0), to: p(10, 10)),
            .line(from: p(10, 10), to: p(0, 10)), .line(from: p(0, 10), to: p(0, 0))], by: 2)
        let ids = SketchConstructionHelpers.add(pieces, to: &s)
        XCTAssertEqual(ids.count, 4)
        XCTAssertEqual(s.points.count, 4, "corners are shared")
        XCTAssertEqual(try SketchProfileBuilder.buildRegions(sketch: s, solved: try SketchSolver.solve(s)).count, 1)
    }

    func testOffsetASlotIntoEntitiesSolvesClosed() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let slot: [SketchGeometry.Piece] = [
            .line(from: p(0, 0), to: p(20, 0)),
            .arc(center: p(20, 5), radius: 5, from: p(20, 0), to: p(20, 10), ccw: true),
            .line(from: p(20, 10), to: p(0, 10)),
            .arc(center: p(0, 5), radius: 5, from: p(0, 10), to: p(0, 0), ccw: true),
        ]
        SketchConstructionHelpers.add(try SketchGeometry.offset(slot, by: 1), to: &s)
        let solved = try SketchSolver.solve(s)
        XCTAssertEqual(try SketchProfileBuilder.buildRegions(sketch: s, solved: solved).count, 1)
        XCTAssertTrue(s.standalonePoints.isEmpty, "arc joints aren't placed points")
    }

    // MARK: Polygon

    func testPolygonIsRegularAndStaysSoWhenSized() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let sides = SketchConstructionHelpers.polygon(in: &s, center: p(0, 0), corner: p(10, 0), sides: 6)
        XCTAssertEqual(sides.count, 6)
        XCTAssertEqual(s.construction.count, 6, "the spokes are construction")
        // Size one side: all of them follow.
        guard case .line(let a, let b)? = s.entities[sides[0]] else { return XCTFail() }
        s.addConstraint(.distance(.point(a), .point(b), 7))
        let solved = try SketchSolver.solve(s)
        for id in sides {
            guard case .line(let x, let y)? = s.entities[id] else { return XCTFail() }
            XCTAssertEqual(solved.points[x]!.distance(to: solved.points[y]!), 7, accuracy: 1e-6)
        }
        let regions = try SketchProfileBuilder.buildRegions(sketch: s, solved: solved)
        XCTAssertEqual(regions.count, 1, "spokes don't split the hexagon")
    }

    func testCircumscribedPolygonPutsAnEdgeMidpointAtThePoint() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let sides = SketchConstructionHelpers.polygon(in: &s, center: p(0, 0), corner: p(10, 0), sides: 4, circumscribed: true)
        guard case .line(let a, let b)? = s.entities[sides[0]] else { return XCTFail() }
        let mid = Point2(x: (s.points[a]!.x + s.points[b]!.x) / 2, y: (s.points[a]!.y + s.points[b]!.y) / 2)
        XCTAssertEqual(mid.x, 10, accuracy: 1e-9)
        XCTAssertEqual(mid.y, 0, accuracy: 1e-9)
    }

    // MARK: Points, construction, fixed, suppression

    func testAStandalonePointSurvivesDeletingAnEntity() {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let pt = s.addPoint(p(3, 3))
        let l = line(&s, p(0, 0), p(10, 0))
        s.removeEntities([l])
        XCTAssertEqual(Array(s.points.keys), [pt])
        XCTAssertEqual(s.standalonePoints, [pt])
        s.removePoints([pt])
        XCTAssertTrue(s.points.isEmpty)
    }

    func testConstructionLinesAreNotRegions() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &s, corner: p(0, 0), width: 10, height: 10)
        let diagonal = line(&s, p(0, 0), p(10, 10))
        XCTAssertThrowsError(try SketchProfileBuilder.buildRegions(sketch: s, solved: try SketchSolver.solve(s)))
        s.construction.insert(diagonal)
        XCTAssertEqual(try SketchProfileBuilder.buildRegions(sketch: s, solved: try SketchSolver.solve(s)).count, 1)
    }

    func testFixedPointsHoldWhileTheRestSolves() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let a = s.addPoint(p(0, 0)), b = s.addPoint(p(10, 0))
        s.addEntity(.line(p1: a, p2: b))
        s.addConstraint(.fixed(a))
        s.addConstraint(.distance(.point(a), .point(b), 20))
        let solved = try SketchSolver.solve(s)
        XCTAssertEqual(solved.points[a]!.distance(to: p(0, 0)), 0, accuracy: 1e-9)
        XCTAssertEqual(solved.points[b]!.x, 20, accuracy: 1e-6)
    }

    func testPointOnACircle() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let c = s.addEntity(.circle(center: s.addPoint(p(0, 0)), radius: 5))
        let q = s.addPoint(p(7, 1))
        s.addConstraint(.pointOnEntity(.point(q), c))
        s.addConstraint(.radius(c, 5))
        let solved = try SketchSolver.solve(s)
        XCTAssertEqual(solved.points[q]!.distance(to: solved.points.first { $0.key != q }!.value), 5, accuracy: 1e-6)
    }

    func testSuppressedConstraintsAreLeftOut() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let a = s.addPoint(p(0, 0)), b = s.addPoint(p(10, 3))
        let l = s.addEntity(.line(p1: a, p2: b))
        let h = s.addConstraint(.horizontal(l))
        XCTAssertEqual(try SketchSolver.solve(s).points[b]!.y, try SketchSolver.solve(s).points[a]!.y, accuracy: 1e-9)
        s.suppressed.insert(h)
        let free = try SketchSolver.solve(s)
        XCTAssertEqual(free.points[b]!.y - free.points[a]!.y, 3, accuracy: 1e-9)
        s.removeEntities([l])
        XCTAssertTrue(s.suppressed.isEmpty, "a deleted constraint isn't left suppressed")
    }

    func testNewFieldsRoundTripAndOldSketchesDecode() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let l = line(&s, p(0, 0), p(1, 0))
        s.construction.insert(l)
        let h = s.addConstraint(.horizontal(l))
        s.suppressed.insert(h)
        XCTAssertEqual(try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(s)), s)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        object["construction"] = nil
        object["suppressed"] = nil
        let old = try JSONDecoder().decode(Sketch.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(old.construction.isEmpty && old.suppressed.isEmpty)
    }
}

/// HANDOFF 6.6.12: a slot is one closed region that solves as drawn and
/// stays a slot when resized.
final class SlotTests: XCTestCase {
    func testASlotIsOneRegionOfTheRightArea() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let entities = SketchConstructionHelpers.slot(in: &sketch, from: Point2(x: 0, y: 0), to: Point2(x: 20, y: 10), width: 6)
        XCTAssertEqual(entities.count, 4)
        let solved = try SketchSolver.solve(sketch)
        XCTAssertTrue(solved.conflicting.isEmpty)
        let regions = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved)
        XCTAssertEqual(regions.count, 1)
        let length = (400.0 + 100.0).squareRoot()
        XCTAssertEqual(SketchProfileBuilder.area(regions[0]), length * 6 + Double.pi * 9, accuracy: 0.2, "a rectangle and two half circles")
    }

    /// Wider: the ends grow with it, still tangent and joined.
    func testASlotStaysASlotWhenItsEndIsResized() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let entities = SketchConstructionHelpers.slot(in: &sketch, from: .zero, to: Point2(x: 20, y: 0), width: 6)
        sketch.addConstraint(.radius(entities[2], 5))
        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(solved.radii[entities[3]] ?? 0, 5, accuracy: 1e-6, "the other end too")
        let regions = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved)
        XCTAssertEqual(regions.count, 1, "still closed")
        guard case .arc(let ca, _, _, _)? = sketch.entities[entities[3]], case .arc(let cb, _, _, _)? = sketch.entities[entities[2]],
              let pa = solved.points[ca], let pb = solved.points[cb] else { return XCTFail("the ends") }
        let length = pa.distance(to: pb) // free: the solver may slide the ends apart a little
        XCTAssertEqual(SketchProfileBuilder.area(regions[0]), length * 10 + Double.pi * 25, accuracy: 0.3, "10 wide now, still a slot")
        XCTAssertEqual(solved.dof, 4, "a slot has five freedoms; the radius took one")
    }
}
