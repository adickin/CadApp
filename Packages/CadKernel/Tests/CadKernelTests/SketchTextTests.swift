import XCTest
@testable import CadKernel

/// ROADMAP.md U13: text in a sketch, as real geometry.
final class SketchTextTests: XCTestCase {
    private func bounds(_ contours: [[Point2]]) -> (min: Point2, max: Point2) {
        let all = contours.flatMap { $0 }
        return (Point2(x: all.map(\.x).min()!, y: all.map(\.y).min()!),
                Point2(x: all.map(\.x).max()!, y: all.map(\.y).max()!))
    }

    private func straight(_ string: String, height: Double = 10, at origin: Point2 = .zero, angle: Double = 0) -> SketchText {
        SketchText(string: string, height: height, placement: .straight(origin: origin, angle: angle))
    }

    func testCapitalsAreTheSetHeightAndTextIsCentred() {
        let b = bounds(TextOutline.contours(of: straight("HH", height: 10, at: Point2(x: 50, y: 20)), circle: nil))
        XCTAssertEqual(b.max.y - b.min.y, 10, accuracy: 0.3, "an H is cap-height tall")
        XCTAssertEqual(b.min.y, 20, accuracy: 0.3, "standing on the baseline at the origin")
        XCTAssertEqual((b.min.x + b.max.x) / 2, 50, accuracy: 1.0, "centred on the origin")
    }

    func testAngleTurnsTheText() {
        let flat = bounds(TextOutline.contours(of: straight("HHHH"), circle: nil))
        let up = bounds(TextOutline.contours(of: straight("HHHH", angle: .pi / 2), circle: nil))
        XCTAssertGreaterThan(flat.max.x - flat.min.x, flat.max.y - flat.min.y)
        XCTAssertGreaterThan(up.max.y - up.min.y, up.max.x - up.min.x, "turned a quarter, it runs up the page")
    }

    /// Letters with holes are one face with holes; separate pieces are
    /// separate faces.
    func testHolesAndPieces() {
        let o = TextOutline.faces(of: straight("O"), circle: nil)
        XCTAssertEqual(o.count, 1)
        XCTAssertEqual(o.first?.holes.count, 1, "O has a hole")
        let b = TextOutline.faces(of: straight("B"), circle: nil)
        XCTAssertEqual(b.first?.holes.count, 2, "B has two")
        XCTAssertEqual(TextOutline.faces(of: straight("i"), circle: nil).count, 2, "i is a stem and a dot")
        XCTAssertEqual(TextOutline.faces(of: straight("A B"), circle: nil).count, 2, "a space has no shape")
    }

    func testTextAlongACircleStandsOnItOrHangsInside() {
        let circle: TextOutline.Circle = (Point2(x: 0, y: 0), 40)
        let id = SketchEntityID()
        let outside = SketchText(string: "HELLO", height: 5, placement: .alongCircle(id, centerAngle: .pi / 2, outside: true))
        let inside = SketchText(string: "HELLO", height: 5, placement: .alongCircle(id, centerAngle: .pi / 2, outside: false))
        let radii = { (t: SketchText) in TextOutline.contours(of: t, circle: circle).flatMap { $0 }.map { hypot($0.x, $0.y) } }
        XCTAssertGreaterThanOrEqual(radii(outside).min()!, 40, "all outside the circle")
        XCTAssertLessThanOrEqual(radii(inside).max()!, 40, "all inside it")
        let b = bounds(TextOutline.contours(of: outside, circle: circle))
        XCTAssertGreaterThan(b.min.y, 0, "centred at the top")
        XCTAssertEqual((b.min.x + b.max.x) / 2, 0, accuracy: 1.5)
        XCTAssertTrue(TextOutline.contours(of: outside, circle: nil).isEmpty, "no circle, no text")
    }

    func testATapOnALetterHitsItButNotItsHole() {
        let text = straight("O", height: 20)
        let b = bounds(TextOutline.contours(of: text, circle: nil))
        let middle = Point2(x: (b.min.x + b.max.x) / 2, y: (b.min.y + b.max.y) / 2)
        XCTAssertFalse(TextOutline.hit(middle, text: text, circle: nil), "the counter of the O is a hole")
        XCTAssertTrue(TextOutline.hit(Point2(x: b.min.x + 0.8, y: middle.y), text: text, circle: nil), "its stroke")
    }

    /// Extruded, the text is a solid with real holes: an O's volume is its
    /// outline's area less the hole's, times the depth.
    func testExtrudedTextHasRealHoles() async throws {
        var doc = Document()
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let id = SketchTextID()
        sketch.texts[id] = straight("O", height: 20)
        let sketchID = SketchID()
        doc.setSketch(sketch, id: sketchID)
        let body = doc.addBody(.extrude(sketch: sketchID, region: SketchRegionRef(seedPoint: .zero, text: id),
                                        distance: 2, direction: .positive))
        let shape = try await Evaluator().evaluate(doc, node: body)
        let face = TextOutline.faces(of: sketch.texts[id]!, circle: nil)[0]
        let outer = face.outerPolygon, holes = face.holePolygons
        func area(_ p: [Point2]) -> Double {
            abs(p.indices.reduce(0) { $0 + p[$1].x * p[($1 + 1) % p.count].y - p[($1 + 1) % p.count].x * p[$1].y } / 2)
        }
        let expected = (area(outer) - holes.map(area).reduce(0, +)) * 2
        // Exact curves now; the polygon is a close inscribed stand-in.
        XCTAssertEqual(shape.volume, expected, accuracy: expected * 0.02)
        XCTAssertLessThan(shape.volume, area(outer) * 2 * 0.8, "the hole is really cut out")
    }

    /// A whole word extrudes as one step.
    func testAWordExtrudesInOneStep() async throws {
        var doc = Document()
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let id = SketchTextID()
        sketch.texts[id] = straight("CAD", height: 8)
        let sketchID = SketchID()
        doc.setSketch(sketch, id: sketchID)
        let body = doc.addBody(.extrude(sketch: sketchID, region: SketchRegionRef(seedPoint: .zero, text: id),
                                        distance: 1, direction: .positive))
        let shape = try await Evaluator().evaluate(doc, node: body)
        func area(_ p: [Point2]) -> Double {
            abs(p.indices.reduce(0) { $0 + p[$1].x * p[($1 + 1) % p.count].y - p[($1 + 1) % p.count].x * p[$1].y } / 2)
        }
        let faces = TextOutline.faces(of: sketch.texts[id]!, circle: nil)
        XCTAssertEqual(faces.count, 3, "C, A and D")
        let expected = faces.map { area($0.outerPolygon) - $0.holePolygons.map(area).reduce(0, +) }.reduce(0, +) * 1
        XCTAssertEqual(shape.volume, expected, accuracy: expected * 0.02, "every letter, holes and all")
    }

    /// Text set along a circle follows it when the circle changes size.
    func testTextFollowsItsCircle() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let c = sketch.addPoint(.zero)
        let circle = sketch.addEntity(.circle(center: c, radius: 30))
        let id = SketchTextID()
        sketch.texts[id] = SketchText(string: "AB", height: 4, placement: .alongCircle(circle, centerAngle: .pi / 2, outside: true))
        let small = TextOutline.circle(for: sketch.texts[id]!, in: sketch, solved: try SketchSolver.solve(sketch))
        sketch.entities[circle] = .circle(center: c, radius: 60)
        let big = TextOutline.circle(for: sketch.texts[id]!, in: sketch, solved: try SketchSolver.solve(sketch))
        XCTAssertEqual(small?.radius ?? 0, 30, accuracy: 1e-6)
        XCTAssertEqual(big?.radius ?? 0, 60, accuracy: 1e-6)
    }

    func testTextIsSavedAndOldSketchesStillLoad() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        sketch.texts[SketchTextID()] = straight("Hi")
        let data = try JSONEncoder().encode(sketch)
        let decoded = try JSONDecoder().decode(Sketch.self, from: data)
        XCTAssertEqual(decoded.texts.count, 1)
        XCTAssertEqual(decoded.texts.values.first?.string, "Hi")
        let old = try JSONEncoder().encode(Sketch(plane: .datum(BuiltInDatum.worldXY)))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("texts"), "no texts: nothing written")
        XCTAssertTrue(try JSONDecoder().decode(Sketch.self, from: old).texts.isEmpty)
    }

    /// Round 3: letters are the font's own curves, not hundreds of short
    /// lines -- an "O" is a handful of edges, which is what keeps booleans
    /// on text quick.
    func testLettersAreExactCurvesNotManyLines() async throws {
        let loops = TextOutline.loops(of: straight("O"), frame: .line(origin: .zero, angle: 0))
        XCTAssertEqual(loops.count, 2)
        let pieces = loops.map(\.count).reduce(0, +)
        let flattened = loops.map { TextOutline.polygon($0).count }.reduce(0, +)
        XCTAssertLessThan(pieces * 5, flattened, "\(pieces) curves, not the \(flattened) lines round 2 built")
        XCTAssertTrue(loops[0].contains { if case .line = $0 { return false } else { return true } }, "curves stay curves")
        let face = try Shape.faces(from: TextOutline.faces(of: straight("O"), circle: nil))
        XCTAssertEqual(face.faceCount, 1)
    }

    /// Round 3: straight text hangs off a sketch point -- the solver moves
    /// it, and a dimension to an edge places the text (Adam: "10 mm from a
    /// top edge").
    func testTextAtAPointFollowsThePointAndADimension() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let a = sketch.addPoint(Point2(x: 0, y: 50)), b = sketch.addPoint(Point2(x: 100, y: 50))
        let edge = sketch.addEntity(.line(p1: a, p2: b))
        sketch.addConstraint(.fixed(a)); sketch.addConstraint(.fixed(b))
        let anchor = sketch.addPoint(Point2(x: 50, y: 20))
        let id = SketchTextID()
        sketch.texts[id] = SketchText(string: "HI", height: 5, placement: .atPoint(anchor, angle: 0))
        sketch.addConstraint(.pointLineDistance(.point(anchor), edge, 10))
        let solved = try SketchSolver.solve(sketch)
        guard case .line(let origin, _)? = TextOutline.frame(for: sketch.texts[id]!, in: sketch, solved: solved) else {
            return XCTFail("a straight frame")
        }
        XCTAssertEqual(abs(origin.y - 50), 10, accuracy: 1e-6, "the text's baseline is 10 from the edge")
    }

    /// Round 2's fixed-position text loads as text at a new point there.
    func testOldFixedPositionTextBecomesTextAtAPoint() throws {
        var old = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let id = SketchTextID()
        old.texts[id] = straight("Hi", at: Point2(x: 7, y: 9))
        let loaded = try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(old))
        guard case .atPoint(let point, _)? = loaded.texts[id]?.placement else { return XCTFail("migrated") }
        XCTAssertEqual(loaded.points[point], Point2(x: 7, y: 9))
    }

    func testFontsAreListed() {
        let fonts = TextOutline.availableFonts()
        XCTAssertFalse(fonts.isEmpty)
        XCTAssertTrue(fonts.contains { $0.family == "Helvetica Neue" })
    }
}
