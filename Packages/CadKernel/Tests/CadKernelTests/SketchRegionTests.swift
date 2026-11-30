import XCTest
@testable import CadKernel

/// ROADMAP.md Phase 6a: a sketch can hold several disjoint closed loops,
/// each independently extrudable, addressed by a `SketchRegionRef` seed
/// point rather than by index.
final class SketchRegionTests: XCTestCase {
    private func solved(_ sketch: Sketch) throws -> SolvedSketch {
        try SketchSolver.solve(sketch)
    }

    // MARK: - Decomposition

    func testSingleRectangleIsOneRegion() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 40, height: 30)

        let regions = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: try solved(sketch))
        XCTAssertEqual(regions.count, 1)
    }

    func testTwoDisjointRectanglesAreTwoRegions() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 50, y: 0), width: 10, height: 10)

        let regions = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: try solved(sketch))
        XCTAssertEqual(regions.count, 2)
    }

    func testTwoCirclesAreTwoRegions() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let c1 = sketch.addPoint(Point2(x: 0, y: 0))
        let c2 = sketch.addPoint(Point2(x: 50, y: 0))
        sketch.addEntity(.circle(center: c1, radius: 5))
        sketch.addEntity(.circle(center: c2, radius: 8))

        let regions = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: try solved(sketch))
        XCTAssertEqual(regions.count, 2)
    }

    /// A circle used to be rejected outright unless it was the sketch's only
    /// entity. Mixed content is now fine -- each closed thing is a region.
    func testCircleAlongsideRectangleIsTwoRegions() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)
        let center = sketch.addPoint(Point2(x: 50, y: 5))
        sketch.addEntity(.circle(center: center, radius: 4))

        let regions = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: try solved(sketch))
        XCTAssertEqual(regions.count, 2)
    }

    func testOpenChainThrows() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let p0 = sketch.addPoint(.zero)
        let p1 = sketch.addPoint(Point2(x: 10, y: 0))
        let p2 = sketch.addPoint(Point2(x: 10, y: 10))
        sketch.addEntity(.line(p1: p0, p2: p1))
        sketch.addEntity(.line(p1: p1, p2: p2))

        XCTAssertThrowsError(try SketchProfileBuilder.buildRegions(sketch: sketch, solved: try solved(sketch)))
    }

    /// A closed loop plus a stray dangling line is not "one region and some
    /// junk" -- it's a sketch the user hasn't finished, and guessing which
    /// part they meant would hide the mistake.
    func testClosedLoopPlusDanglingLineThrows() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)
        let a = sketch.addPoint(Point2(x: 50, y: 0))
        let b = sketch.addPoint(Point2(x: 60, y: 0))
        sketch.addEntity(.line(p1: a, p2: b))

        XCTAssertThrowsError(try SketchProfileBuilder.buildRegions(sketch: sketch, solved: try solved(sketch)))
    }

    // MARK: - Resolving a region reference

    func testSeedPointSelectsTheContainingRegion() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 50, y: 0), width: 20, height: 10)
        let solvedSketch = try solved(sketch)

        let left = try SketchProfileBuilder.buildProfile(
            sketch: sketch, solved: solvedSketch, region: SketchRegionRef(seedPoint: Point2(x: 5, y: 5)))
        let right = try SketchProfileBuilder.buildProfile(
            sketch: sketch, solved: solvedSketch, region: SketchRegionRef(seedPoint: Point2(x: 60, y: 5)))

        // The two regions are different widths, so their flattened bounds
        // are an unambiguous way to tell which one came back.
        func width(_ region: [ProfileSegment]) -> Double {
            let xs = SketchProfileBuilder.flattened(region).map(\.x)
            return (xs.max() ?? 0) - (xs.min() ?? 0)
        }
        XCTAssertEqual(width(left), 10, accuracy: 1e-6)
        XCTAssertEqual(width(right), 20, accuracy: 1e-6)
    }

    func testSeedPointOutsideEveryRegionThrows() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)

        XCTAssertThrowsError(
            try SketchProfileBuilder.buildProfile(
                sketch: sketch, solved: try solved(sketch),
                region: SketchRegionRef(seedPoint: Point2(x: 500, y: 500)))
        ) { error in
            guard case SketchProfileError.noRegionAtPoint = error else {
                return XCTFail("expected .noRegionAtPoint, got \(error)")
            }
        }
    }

    func testContainsIsInsideNotOutside() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)
        let region = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: try solved(sketch))[0]

        XCTAssertTrue(SketchProfileBuilder.contains(point: Point2(x: 5, y: 5), region: region))
        XCTAssertFalse(SketchProfileBuilder.contains(point: Point2(x: 15, y: 5), region: region))
        XCTAssertFalse(SketchProfileBuilder.contains(point: Point2(x: 5, y: -1), region: region))
    }

    func testContainsInsideACircularRegion() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let center = sketch.addPoint(Point2(x: 0, y: 0))
        sketch.addEntity(.circle(center: center, radius: 10))
        let region = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: try solved(sketch))[0]

        XCTAssertTrue(SketchProfileBuilder.contains(point: Point2(x: 3, y: 3), region: region))
        XCTAssertFalse(SketchProfileBuilder.contains(point: Point2(x: 9, y: 9), region: region))
    }

    // MARK: - The no-reference path

    /// `buildProfile` without a region is what an operation authored before
    /// multi-region sketches uses, so it has to keep refusing an ambiguous
    /// sketch rather than silently picking a region.
    func testBuildProfileWithoutRegionRefusesMultiRegionSketch() throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 50, y: 0), width: 10, height: 10)

        XCTAssertThrowsError(try SketchProfileBuilder.buildProfile(sketch: sketch, solved: try solved(sketch))) { error in
            guard case SketchProfileError.notASingleClosedLoop = error else {
                return XCTFail("expected .notASingleClosedLoop, got \(error)")
            }
        }
    }

    // MARK: - Persistence

    /// The `region` payload was added to an existing `Operation` case, so a
    /// document written before it must still decode -- with `region` nil,
    /// i.e. the single-region behavior it was authored under. Guards against
    /// silently losing every saved file to a decode failure.
    func testLegacyExtrudeJSONWithoutRegionStillDecodes() throws {
        let sketchID = SketchID()
        let legacy = """
        {"extrude":{"sketch":\(try encodedJSON(sketchID)),"distance":12,"direction":{"positive":{}}}}
        """
        let decoded = try JSONDecoder().decode(Operation.self, from: Data(legacy.utf8))

        guard case .extrude(let decodedSketch, let region, let distance, let direction) = decoded else {
            return XCTFail("expected .extrude, got \(decoded)")
        }
        XCTAssertEqual(decodedSketch, sketchID)
        XCTAssertNil(region)
        XCTAssertEqual(distance, 12)
        XCTAssertEqual(direction, .positive)
    }

    func testRegionRefSurvivesARoundTrip() throws {
        let operation = Operation.extrude(
            sketch: SketchID(), region: SketchRegionRef(seedPoint: Point2(x: 3.5, y: -2.25)),
            distance: 7, direction: .symmetric)
        let decoded = try JSONDecoder().decode(Operation.self, from: try JSONEncoder().encode(operation))
        XCTAssertEqual(decoded, operation)
    }

    private func encodedJSON<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
}

/// HANDOFF 6.6.1: a loop inside another is a hole in it.
final class SketchHoleTests: XCTestCase {
    private func extrudedVolume(_ sketch: Sketch, seed: Point2) async throws -> Double {
        var doc = Document()
        let sid = SketchID()
        doc.sketches[sid] = sketch
        let body = doc.addBody(.extrude(sketch: sid, region: SketchRegionRef(seedPoint: seed), distance: 10, direction: .positive))
        let shape = try await Evaluator().evaluate(doc, node: body)
        return shape.volume
    }

    private func plateWithAHole() -> Sketch {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        _ = SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 40, height: 30)
        _ = sketch.addEntity(.circle(center: sketch.addPoint(Point2(x: 20, y: 15)), radius: 5))
        return sketch
    }

    func testACircleInARectangleIsAHole() async throws {
        let plate = try await extrudedVolume(plateWithAHole(), seed: Point2(x: 3, y: 3))
        let expected: Double = 12000 - Double.pi * 250
        XCTAssertEqual(plate, expected, accuracy: 1e-3, "a plate with a hole through it")
        let plug = try await extrudedVolume(plateWithAHole(), seed: Point2(x: 20, y: 15))
        XCTAssertEqual(plug, Double.pi * 250, accuracy: 1e-3, "inside the circle: the circle")
    }

    /// An island in the hole is the hole's, not a second hole in the plate.
    func testOnlyTheLoopsDirectlyInsideAreHoles() async throws {
        var sketch = plateWithAHole()
        _ = sketch.addEntity(.circle(center: sketch.addPoint(Point2(x: 20, y: 15)), radius: 2))
        let plate = try await extrudedVolume(sketch, seed: Point2(x: 3, y: 3))
        XCTAssertEqual(plate, 12000 - Double.pi * 250, accuracy: 1e-3)
        let ring = try await extrudedVolume(sketch, seed: Point2(x: 20, y: 18.5))
        XCTAssertEqual(ring, Double.pi * 210, accuracy: 1e-3, "between the circles: a ring")
    }

    func testTwoHoles() async throws {
        var sketch = plateWithAHole()
        _ = sketch.addEntity(.circle(center: sketch.addPoint(Point2(x: 6, y: 6)), radius: 2))
        let plate = try await extrudedVolume(sketch, seed: Point2(x: 35, y: 3))
        XCTAssertEqual(plate, 12000 - Double.pi * 290, accuracy: 1e-3)
    }
}
